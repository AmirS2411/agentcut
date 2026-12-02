import Foundation
import AppKit
import CryptoKit
import Darwin
import Security

// Per-program approval for the local API.
//
// The API token only stops browsers (CSRF). Any program running as the user can read it, and
// AgentCut holds Screen Recording, Microphone and Accessibility grants, so without this gate any
// such program could record through AgentCut without its own permission. Each new program that
// calls the API is identified from its TCP connection and the user is asked once.
//
// Approvals are HMAC-signed with a key kept in the login keychain, so a program cannot approve
// itself by editing the approvals file.

struct ClientIdentity: Hashable, Sendable {
    /// Stable id: executable path, plus the script path for interpreters (node, python...).
    let key: String
    /// Short name shown to the user.
    let name: String
    /// Process chain from the client down to the connecting process, for the prompt.
    let chain: String
}

// MARK: - Which process owns the other end of a loopback connection

enum PeerLookup {
    /// PID of the local process whose TCP socket is (local clientPort, remote serverPort).
    static func pid(clientPort: UInt16, serverPort: UInt16) -> pid_t? {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(estimate) + 128)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard count > 0 else { return nil }
        let me = getpid()
        for pid in pids.prefix(Int(count)) where pid > 0 && pid != me {
            if owns(pid, clientPort: clientPort, serverPort: serverPort) { return pid }
        }
        return nil
    }

    private static func owns(_ pid: pid_t, clientPort: UInt16, serverPort: UInt16) -> Bool {
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return false }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / stride + 16)
        let used = fds.withUnsafeMutableBytes { proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count)) }
        guard used > 0 else { return false }
        for fd in fds.prefix(Int(used) / stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size,
                  info.psi.soi_kind == Int32(SOCKINFO_TCP) else { continue }
            let ini = info.psi.soi_proto.pri_tcp.tcpsi_ini
            let local = UInt16(bigEndian: UInt16(truncatingIfNeeded: ini.insi_lport))
            let remote = UInt16(bigEndian: UInt16(truncatingIfNeeded: ini.insi_fport))
            if local == clientPort && remote == serverPort { return true }
        }
        return false
    }
}

// MARK: - Process details

enum ProcDetails {
    static func path(_ pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let n = proc_pidpath(pid, &buf, UInt32(buf.count))
        return n > 0 ? String(cString: buf) : nil
    }

    static func parent(_ pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        let pp = pid_t(info.pbi_ppid)
        return pp > 1 ? pp : nil
    }

    /// argv of a process owned by the same user (KERN_PROCARGS2).
    static func arguments(_ pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > 4 else { return [] }
        let argc = buf.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        var i = 4
        while i < size && buf[i] != 0 { i += 1 }   // executable path
        while i < size && buf[i] == 0 { i += 1 }   // padding
        var args: [String] = []
        while args.count < Int(argc) && i < size {
            let start = i
            while i < size && buf[i] != 0 { i += 1 }
            args.append(String(decoding: buf[start..<i], as: UTF8.self))
            i += 1
        }
        return args
    }
}

// MARK: - From connecting process to the program the user would recognise

enum ClientResolver {
    /// Launchers skipped when walking up to the real client. Skipping only ever moves the check
    /// to the parent, which must itself be approved, so a renamed binary gains nothing.
    static let passThrough: Set<String> = [
        "agentcut-mcp", "sh", "bash", "zsh", "dash", "fish", "ksh", "tcsh", "csh",
        "env", "login", "nohup", "timeout", "caffeinate",
    ]
    static let interpreters: Set<String> = ["node", "bun", "deno", "ruby", "perl", "php", "osascript", "uv", "uvx"]

    /// Case-insensitive: /usr/bin/python3 runs Xcode's ".../Python.app/Contents/MacOS/Python".
    static func isInterpreter(_ name: String) -> Bool {
        let n = name.lowercased()
        return interpreters.contains(n) || n.hasPrefix("python") || n.hasPrefix("node") || n.hasPrefix("ruby")
    }

    /// Flags that run inline code, so there is no script file to name the client by.
    static let inlineCodeFlags: Set<String> = ["-e", "-c", "-p", "--eval", "--print", "-m"]

    /// The script an interpreter runs, or nil for inline code / REPL.
    static func script(_ args: [String]) -> String? {
        var it = args.dropFirst().makeIterator()
        while let a = it.next() {
            if inlineCodeFlags.contains(a) { return a == "-m" ? it.next().map { "-m " + $0 } : nil }
            if a.hasPrefix("-") { continue }
            return a
        }
        return nil
    }

    static func displayName(_ path: String) -> String {
        // Innermost bundle: ".../Xcode.app/.../Python.app/Contents/MacOS/Python" is "Python".
        if let r = path.range(of: ".app/", options: .backwards) {
            return ((String(path[..<r.lowerBound])) as NSString).lastPathComponent
        }
        return (path as NSString).lastPathComponent
    }

    static func resolve(pid start: pid_t) -> ClientIdentity? {
        var pid = start
        var chain: [String] = []
        for _ in 0..<12 {
            guard let path = ProcDetails.path(pid) else { return nil }
            let base = (path as NSString).lastPathComponent
            chain.append(path)
            if !passThrough.contains(base) {
                var key = path
                var name = displayName(path)
                if isInterpreter(base), let script = script(ProcDetails.arguments(pid)) {
                    key += "\u{1F}" + script
                    name += " " + (script as NSString).lastPathComponent
                    chain[chain.count - 1] = path + " " + script
                }
                return ClientIdentity(key: key, name: name, chain: chain.reversed().joined(separator: "\n  → "))
            }
            guard let p = parent(pid) else { break }
            pid = p
        }
        return nil
    }

    private static func parent(_ pid: pid_t) -> pid_t? { ProcDetails.parent(pid) }
}

// MARK: - Signing key in the keychain

enum ApprovalKey {
    static let service = "com.amiros.agentcut.agent-approvals"

    /// Loads the HMAC key, creating it on first use. Nil if the keychain refused (approvals then last for this run only).
    static func load() -> SymmetricKey? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "hmac",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        if status == errSecSuccess, let d = out as? Data, d.count == 32 { return SymmetricKey(data: d) }
        guard status == errSecItemNotFound else {
            NSLog("AgentCut: approvals key unavailable (\(status)); approvals last for this run only")
            return nil
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return nil }
        let data = Data(bytes)
        let add: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "hmac",
            kSecAttrLabel as String: "AgentCut agent approvals",
            kSecValueData as String: data,
        ]
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { return nil }
        return SymmetricKey(data: data)
    }
}

// MARK: - Gate

@MainActor
final class ClientGate: ObservableObject {
    static let shared = ClientGate()

    struct ApprovedClient: Codable, Hashable, Identifiable {
        var key: String
        var name: String
        var approvedAt: Date
        var id: String { key }
        var displayKey: String { key.replacingOccurrences(of: "\u{1F}", with: " ") }
    }

    private struct Store: Codable {
        var clients: [ApprovedClient]
        var mac: String
    }

    @Published private(set) var clients: [ApprovedClient] = []
    private var hmacKey: SymmetricKey?
    private var loaded = false
    private var loading: Task<Void, Never>?
    private var deniedThisRun: Set<String> = []
    private var pending: [String: Task<Bool, Never>] = [:]

    private var fileURL: URL { ProjectStore.support.appendingPathComponent("agent-approvals.json") }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// Loads approvals once. The keychain read runs off the main thread (it can show a system prompt after an update).
    func loadIfNeeded() async {
        if loaded { return }
        if let t = loading { await t.value; return }
        let t = Task {
            let key = await Task.detached(priority: .userInitiated) { ApprovalKey.load() }.value
            self.hmacKey = key
            self.clients = self.readStore(key: key)
            self.loaded = true
        }
        loading = t
        await t.value
    }

    private func signature(_ clients: [ApprovedClient], key: SymmetricKey) -> String? {
        guard let body = try? Self.encoder.encode(clients) else { return nil }
        return Data(HMAC<SHA256>.authenticationCode(for: body, using: key)).base64EncodedString()
    }

    private func readStore(key: SymmetricKey?) -> [ApprovedClient] {
        guard let key, let data = try? Data(contentsOf: fileURL),
              let store = try? Self.decoder.decode(Store.self, from: data) else { return [] }
        guard let expected = signature(store.clients, key: key),
              let a = Data(base64Encoded: store.mac), let b = Data(base64Encoded: expected),
              a.count == b.count, zip(a, b).reduce(0, { $0 | ($1.0 ^ $1.1) }) == 0 else {
            NSLog("AgentCut: agent approvals file failed its signature check and was ignored")
            return []
        }
        return store.clients
    }

    private func save() {
        guard let key = hmacKey, let mac = signature(clients, key: key),
              let data = try? Self.encoder.encode(Store(clients: clients, mac: mac)) else { return }
        try? data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    func remove(_ key: String) {
        clients.removeAll { $0.key == key }
        save()
    }

    /// Nil when the caller may proceed, else the reason it was refused.
    func check(clientPort: UInt16) async -> String? {
        await loadIfNeeded()
        let serverPort = ControlServer.port
        let ident = await Task.detached(priority: .userInitiated) { () -> ClientIdentity? in
            guard clientPort != 0, let pid = PeerLookup.pid(clientPort: clientPort, serverPort: serverPort) else { return nil }
            return ClientResolver.resolve(pid: pid)
        }.value
        guard let ident else {
            return "AgentCut could not identify the program that sent this request, so it was refused."
        }
        if clients.contains(where: { $0.key == ident.key }) { return nil }
        if deniedThisRun.contains(ident.key) { return refusal(ident) }

        let task = pending[ident.key] ?? Task { self.ask(ident) }
        pending[ident.key] = task
        let allowed = await task.value
        pending[ident.key] = nil
        return allowed ? nil : refusal(ident)
    }

    private func refusal(_ ident: ClientIdentity) -> String {
        "\(ident.name) is not allowed to control AgentCut. The user declined it or has not answered the AgentCut prompt yet. Ask the user to allow it (AgentCut shows the prompt again after relaunch, and approvals are managed in AgentCut > AI Agents), then retry."
    }

    private func ask(_ ident: ClientIdentity) -> Bool {
        if clients.contains(where: { $0.key == ident.key }) { return true }
        if deniedThisRun.contains(ident.key) { return false }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Allow \u{201C}\(ident.name)\u{201D} to control AgentCut?"
        alert.informativeText = """
        This program is calling AgentCut's agent API:

          \(ident.chain)

        If you allow it, it can start screen, system audio and microphone recordings and read your AgentCut recordings. Only allow programs you use as AI agents. You can remove it later in AgentCut > AI Agents.
        """
        alert.addButton(withTitle: "Don\u{2019}t Allow")
        alert.addButton(withTitle: "Allow")
        alert.window.sharingType = .none
        NSApp.activate()
        let allowed = alert.runModal() == .alertSecondButtonReturn
        if allowed {
            if !clients.contains(where: { $0.key == ident.key }) {
                clients.append(ApprovedClient(key: ident.key, name: ident.name, approvedAt: Date()))
                save()
            }
        } else {
            deniedThisRun.insert(ident.key)
        }
        return allowed
    }
}
