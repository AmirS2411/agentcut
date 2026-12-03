import Foundation
import Network

// MARK: - API token (defends the localhost API against browser CSRF)

enum APIToken {
    static var url: URL { ProjectStore.support.appendingPathComponent("api-token") }

    static let value: String = {
        if let s = try? String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            return s
        }
        let t = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        try? t.write(to: url, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return t
    }()

    /// Constant-time comparison so response timing does not leak how much of a guessed token matched.
    static func matches(_ candidate: String?) -> Bool {
        guard let candidate else { return false }
        let a = Array(candidate.utf8), b = Array(value.utf8)
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count { diff |= a[i] ^ b[i] }
        return diff == 0
    }
}

// MARK: - Minimal HTTP

struct HTTPRequest {
    var method: String
    var path: String
    var query: [String: String]
    var headers: [String: String]
    var body: Data
    /// Source port of the TCP connection, used to identify the calling program (ClientGate).
    var clientPort: UInt16 = 0

    /// True when the head is complete but unusable (bad Content-Length), so the caller can drop the connection.
    static func isInvalid(_ data: Data) -> Bool {
        guard let range = data.range(of: Data("\r\n\r\n".utf8)),
              let head = String(data: data.subdata(in: data.startIndex..<range.lowerBound), encoding: .utf8) else { return false }
        for l in head.components(separatedBy: "\r\n").dropFirst() {
            guard let i = l.firstIndex(of: ":"), l[..<i].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" else { continue }
            guard let n = Int(l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)), n >= 0, n <= ControlServer.maxBody else { return true }
        }
        return false
    }

    static func parse(_ data: Data) -> HTTPRequest? {
        guard let range = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        guard let head = String(data: data.subdata(in: data.startIndex..<range.lowerBound), encoding: .utf8) else { return nil }
        var lines = head.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return nil }
        let first = lines.removeFirst().split(separator: " ")
        guard first.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for l in lines {
            guard let i = l.firstIndex(of: ":") else { continue }
            headers[l[..<i].trimmingCharacters(in: .whitespaces).lowercased()] =
                l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
        }
        // Reject negative or oversized lengths: a negative value would build an invalid range and trap.
        guard let len = Int(headers["content-length"] ?? "0"), len >= 0, len <= ControlServer.maxBody else { return nil }
        let bodyStart = range.upperBound
        guard data.distance(from: bodyStart, to: data.endIndex) >= len else { return nil }
        let body = data.subdata(in: bodyStart..<data.index(bodyStart, offsetBy: len))

        let target = String(first[1])
        let parts = target.split(separator: "?", maxSplits: 1).map(String.init)
        var query: [String: String] = [:]
        if parts.count > 1 {
            for pair in parts[1].split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1).map { String($0).removingPercentEncoding ?? String($0) }
                if let k = kv.first { query[k] = kv.count > 1 ? kv[1] : "" }
            }
        }
        let path = (parts.first ?? "/").removingPercentEncoding ?? "/"
        return HTTPRequest(method: String(first[0]).uppercased(), path: path, query: query, headers: headers, body: body)
    }
}

struct HTTPResponse {
    var status: Int
    var body: Data

    static func json(_ obj: Any, status: Int = 200) -> HTTPResponse {
        let d = (try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]))
            ?? Data("{\"error\":\"serialization failed\"}".utf8)
        return HTTPResponse(status: status, body: d)
    }

    var data: Data {
        let reasons = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found", 409: "Conflict", 500: "Internal Server Error"]
        let head = "HTTP/1.1 \(status) \(reasons[status] ?? "OK")\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var d = Data(head.utf8)
        d.append(body)
        return d
    }
}

// MARK: - Server (127.0.0.1:7878)

final class ControlServer {
    static let shared = ControlServer()
    static let port: UInt16 = UInt16(ProcessInfo.processInfo.environment["AGENTCUT_PORT"] ?? "") ?? 7878
    static let maxBody = 10_000_000

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "agentcut.api")

    /// Binds 127.0.0.1 only. If the port is taken, the API stays off and the app says so;
    /// it never falls back to listening on all interfaces.
    func start() {
        _ = APIToken.value
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: Self.port)!)
            let l = try NWListener(using: params)
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            l.stateUpdateHandler = { state in
                if case .failed(let e) = state { Self.reportUnavailable("\(e)") }
            }
            l.start(queue: queue)
            listener = l
        } catch {
            Self.reportUnavailable("\(error)")
        }
    }

    private static func reportUnavailable(_ reason: String) {
        NSLog("AgentCut: API port 127.0.0.1:\(port) unavailable (\(reason)). Another process may be using it; set AGENTCUT_PORT to change it.")
        Task { @MainActor in
            AppModel.shared.show("Agent API unavailable: port \(port) is in use", error: true)
        }
    }

    private func isLocal(_ c: NWConnection) -> Bool {
        guard case .hostPort(let host, _) = c.endpoint else { return false }
        switch host {
        case .ipv4(let a): return a.isLoopback
        case .ipv6(let a): return a.isLoopback || (a.asIPv4?.isLoopback ?? false)
        case .name(let n, _): return n == "localhost" || n == "127.0.0.1" || n == "::1"
        @unknown default: return false
        }
    }

    private func accept(_ c: NWConnection) {
        guard isLocal(c) else { c.cancel(); return }
        c.start(queue: queue)
        receive(c, Data())
    }

    private func receive(_ c: NWConnection, _ buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, error in
            var buf = buffer
            if let d = data { buf.append(d) }
            if var req = HTTPRequest.parse(buf) {
                if case .hostPort(_, let port) = c.endpoint { req.clientPort = port.rawValue }
                Task {
                    let resp = await APIRouter.handle(req)
                    c.send(content: resp.data, completion: .contentProcessed { _ in c.cancel() })
                }
            } else if done || error != nil || buf.count > ControlServer.maxBody + 64 * 1024 || HTTPRequest.isInvalid(buf) {
                c.cancel()
            } else {
                self?.receive(c, buf)
            }
        }
    }
}
