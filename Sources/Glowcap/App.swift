import KeyboardKit
import ServiceManagement
import SwiftUI
import UserNotifications

@main
struct GlowcapApp: App {
    @NSApplicationDelegateAdaptor private var delegate: Delegate
    @State private var model = AppModel()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("Glowcap", id: "main") {
            MainView().environment(model).onAppear { delegate.onQuit = { model.quit() }; delegate.mayQuit = { !model.updating } }.preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 850)
        .commands {
            CommandGroup(after: .appInfo) { Button("Keyboard Firmware…") { openWindow(id: "main"); NSApp.activate(); model.firmwareOpen = true } }
            CommandGroup(replacing: .undoRedo) { Button("Undo") { model.undo() }.keyboardShortcut("z").disabled(!model.canUndo) }
            CommandGroup(replacing: .saveItem) { Button("Save to Keyboard") { model.save() }.keyboardShortcut("s").disabled(!model.needsSaving || model.status != .ready) }
            CommandGroup(after: .saveItem) {
                Divider()
                Button("Export Backup…") { model.exportBackup() }
                Button("Import Backup…") { model.importBackup() }
            }
            CommandGroup(replacing: .help) {
                Link("Glowcap on GitHub", destination: URL(string: "https://github.com/Nelnamara/Glowcap")!)
                Link("Report a Problem…", destination: URL(string: "https://github.com/Nelnamara/Glowcap/issues/new/choose")!)
            }
        }
        MenuBarExtra {
            StatusMenu().environment(model).preferredColorScheme(.dark)
        } label: {
            Image(nsImage: .menuBarMushroom)
            if let b = model.battery, model.status == .ready, b <= 20 { Text("\(b)%") }
        }
        .menuBarExtraStyle(.window)
    }
}

final class Delegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    var onQuit: (() -> Void)?
    var mayQuit: (() -> Bool)?
    /// Quitting in the middle of a firmware update would leave the device half written.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { mayQuit?() ?? true ? .terminateNow : .terminateCancel }
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        // The window has no visible title bar, so a double-click on its empty top strip has to be handled here.
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            guard event.clickCount == 2, let w = event.window, w.styleMask.contains(.miniaturizable), w.attachedSheet == nil, let view = w.contentView,
                  view.bounds.height - event.locationInWindow.y < 40, event.locationInWindow.x > 80 else { return event }
            TitleBar.doubleClick(w)
            return nil
        }
    }
    // macOS hides an app's notifications while it is in front unless it says otherwise.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }
    func applicationWillTerminate(_ notification: Notification) { onQuit?() }
    // Your own colors only show while the app runs, so closing the window keeps it in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

enum TitleBar {
    /// Follows "Double-click a window's title bar to" in System Settings, and minimizes when nothing is chosen.
    @MainActor static func doubleClick(_ window: NSWindow?) {
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "Maximize", "Fill": window?.performZoom(nil)
        case "None": break
        default: window?.performMiniaturize(nil)
        }
    }
}

private struct StatusMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var atLogin = SMAppService.mainApp.status == .enabled

    private var showing: UUID? { model.library.themes.first(where: model.isShowing)?.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(model.hasMet ? model.type.name : "Glowcap").fontWeight(.bold)
                Spacer()
                Text(model.status == .ready ? model.battery.map { "\($0)%" } ?? "" : model.status == .asleep ? "Asleep" : "Not connected").foregroundStyle(.secondary)
            }
            Picker("Profile", selection: Binding(get: { model.active }, set: { model.select(profile: $0) })) {
                ForEach(0..<6, id: \.self) { Text(model.library.profiles[$0].name).tag($0) }
            }
            .disabled(model.status != .ready || model.updating)
            if model.type.canPaint { Picker("Theme", selection: Binding(get: { showing }, set: { id in if let t = model.library.themes.first(where: { $0.id == id }) { model.apply(theme: t) } })) {
                // Only there while the keys show something that isn't a saved theme.
                if showing == nil { Text(model.library.themes.isEmpty ? "None saved yet" : "Choose a theme").tag(UUID?.none) }
                ForEach(model.library.themes) { Text($0.name).tag(Optional($0.id)) }
            }
            .disabled(model.status != .ready || model.updating || model.library.themes.isEmpty) }
            BrightnessSlider().disabled(model.status != .ready || model.updating)
            Divider()
            Toggle("Open at login", isOn: Binding(get: { atLogin }, set: { on in
                do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { model.message = error.localizedDescription }
                atLogin = SMAppService.mainApp.status == .enabled
            }))
            HStack {
                Button("Open Glowcap") { openWindow(id: "main"); NSApp.activate() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(14).frame(width: 300)
    }
}
