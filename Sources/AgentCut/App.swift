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

// MARK: - Recording HUD (floating, hidden from screen capture)

@MainActor
final class HUDController {
    static let shared = HUDController()
    private var panel: NSPanel?

    func show() {
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 56),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isFloatingPanel = true
            p.level = .statusBar
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            p.isMovableByWindowBackground = true
            p.sharingType = .none
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            p.contentView = NSHostingView(rootView: HUDView().environmentObject(AppModel.shared))
            panel = p
        }
        if let screen = NSScreen.main, let p = panel {
            let f = screen.visibleFrame
            p.setFrameOrigin(NSPoint(x: f.midX - p.frame.width / 2, y: f.maxY - p.frame.height - 12))
        }
        panel?.orderFrontRegardless()
    }

    func hide() { panel?.orderOut(nil) }
}

struct HUDView: View {
    @EnvironmentObject var model: AppModel
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 12) {
            if model.countdown > 0 {
                Text("Recording in \(model.countdown)…")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
            } else {
                Circle().fill(.red).frame(width: 10, height: 10)
                    .opacity(pulse ? 0.35 : 1)
                    .animation(.easeInOut(duration: 0.8).repeatForever(), value: pulse)
                    .onAppear { pulse = true }
                Text(formatDuration(model.elapsed)).font(.system(size: 15, weight: .semibold).monospacedDigit())
                Text("\(model.liveSteps) steps").font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button { model.quickStep() } label: { Label("Step", systemImage: "plus.viewfinder") }
                    .help("Add a step (⌃⌥⌘S)")
                Button { model.toggleRecording() } label: { Label("Stop", systemImage: "stop.fill") }
                    .tint(.red)
                    .help("Stop recording (⌃⌥⌘R)")
            }
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .padding(.horizontal, 16)
        .frame(width: 340, height: 56)
        .background(.regularMaterial, in: Capsule())
    }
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
        SettingsLink { Text("Settings…") }
        Divider()
        Button("Quit AgentCut") { NSApp.terminate(nil) }
    }
}
