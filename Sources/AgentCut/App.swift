import SwiftUI
import AppKit
import Carbon.HIToolbox

@main
struct AgentCutApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        WindowGroup("AgentCut", id: "main") {
            MainView()
                .environmentObject(model)
                .frame(minWidth: 960, minHeight: 640)
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { UpdateChecker.shared.checkFromMenu() }
            }
        }

        Settings {
            SettingsView()
        }

        MenuBarExtra {
            MenuContent().environmentObject(model)
        } label: {
            Image(systemName: model.isRecording ? "record.circle.fill" : "record.circle")
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        DeviceScreens.enable()
        ControlServer.shared.start()
        Task { await ClientGate.shared.loadIfNeeded() }
        UpdateChecker.shared.start()
        HotKeys.shared.install()
        // ⌃⌥⌘R start/stop, ⌃⌥⌘S add step
        let mods = UInt32(controlKey | optionKey | cmdKey)
        HotKeys.shared.register(id: 1, keyCode: UInt32(kVK_ANSI_R), modifiers: mods) { AppModel.shared.toggleRecording() }
        HotKeys.shared.register(id: 2, keyCode: UInt32(kVK_ANSI_S), modifiers: mods) { AppModel.shared.quickStep() }
        AppModel.shared.refreshProjects()
        // Launched by an agent (agentcut-mcp passes --background): stay invisible, no main window.
        if CommandLine.arguments.contains("--background") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                for w in NSApp.windows where w.identifier?.rawValue.hasPrefix("main") == true { w.close() }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

// MARK: - Global hotkeys (Carbon, no Accessibility needed)

@MainActor
final class HotKeys {
    static let shared = HotKeys()
    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef?] = []
    private var installed = false

    func install() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let id = hk.id
            Task { @MainActor in HotKeys.shared.fire(id) }
            return noErr
        }, 1, &spec, nil, nil)
    }

    func register(id: UInt32, keyCode: UInt32, modifiers: UInt32, handler: @escaping () -> Void) {
        handlers[id] = handler
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: OSType(0x5354_5252), id: id)
        RegisterEventHotKey(keyCode, modifiers, hkID, GetApplicationEventTarget(), 0, &ref)
        refs.append(ref)
    }

    func fire(_ id: UInt32) { handlers[id]?() }
}

struct MenuContent: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if model.isRecording {
            Button("Stop Recording (⌃⌥⌘R)") { model.toggleRecording() }
            Button("Add Step (⌃⌥⌘S)") { model.quickStep() }
        } else {
            Button("Start Recording (⌃⌥⌘R)") { model.toggleRecording() }
        }
        Divider()
        Button("Open AgentCut") {
            openWindow(id: "main")
            NSApp.activate()
        }
        Button("Open Recordings Folder") { NSWorkspace.shared.open(ProjectStore.root) }
        Divider()
        Button("Check for Updates…") { UpdateChecker.shared.checkFromMenu() }
        Text("AgentCut \(UpdateChecker.shared.currentVersion)")
        SettingsLink { Text("Settings…") }
        Divider()
        Button("Quit AgentCut") { NSApp.terminate(nil) }
    }
}
