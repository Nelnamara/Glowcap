import KeyboardKit
import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 18) {
            Header()
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { TitleBar.doubleClick(NSApp.keyWindow) }
            KeyboardView()
                .frame(maxWidth: 1320, maxHeight: .infinity)
                .layoutPriority(1)
            HStack(alignment: .top, spacing: 14) { ColorPanel(); JobPanel(); BoardPanel() }
                .frame(height: 264)
        }
        .padding(.horizontal, 28).padding(.top, 14).padding(.bottom, 22)
        .frame(minWidth: 1120, minHeight: 760)
        .background(Color.ground)
        .overlay(alignment: .trailing) { if model.themesOpen, model.type.canPaint { ThemesFlyout().transition(.move(edge: .trailing)) } }
        .animation(still ? nil : .easeOut(duration: 0.2), value: model.themesOpen)
        .foregroundStyle(Color.ink)
        .tint(.ink)
        .sheet(isPresented: Binding(get: { model.firmwareOpen }, set: { model.firmwareOpen = $0 })) { FirmwareSheet() }
        .sheet(isPresented: Binding(get: { model.reportOpen }, set: { model.reportOpen = $0 })) { ReportSheet() }
        .alert("Glowcap", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") {}
        } message: { Text(model.message ?? "") }
    }
}

private struct Header: View {
    @Environment(AppModel.self) private var model
    @State private var renaming: Int?
    @State private var name = ""

    /// What the report button beside the name says, when there is something to report.
    private var reportTitle: String? {
        if model.status == .searching { return model.unknown != nil || !model.unknownPaired.isEmpty ? "Get it added…" : model.isMute ? "Report it…" : nil }
        return model.type.tried ? nil : "Not tried yet…"
    }

    private var line: String {
        switch model.status {
        case .searching:
            if let u = model.unknown { "Found \"\(u.name)\", which Glowcap doesn't know yet." }
            else if !model.unknownPaired.isEmpty { "The receiver is paired with something Glowcap doesn't know yet." }
            else if model.isMute { "Plugged in, but it doesn't answer. Unplug it and plug it in again." }
            else { "Not connected. Plug in the cable or the receiver." }
        case .asleep: "Asleep. Press any key to wake it."
        case .ready: [model.battery.map { "Battery \($0)%" + (model.charging ? ", charging" : "") }, model.kind == .cable ? "USB cable" : "2.4 GHz receiver",
                       model.type.hasWheel ? "wheel: " + ["volume", "media", "brightness", "custom"][min(3, max(0, model.wheel.mode))] : nil].compactMap { $0 }.joined(separator: ", ")
        }
    }

    var body: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 10) {
                    Text(model.hasMet ? model.type.name : "Glowcap").font(.system(size: 19, weight: .bold))
                    if let n = model.firmwareNotice {
                        Button { model.firmwareOpen = true } label: { Label(n, systemImage: "arrow.up.circle.fill") }
                            .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange).help("A newer version is on ASUS's list")
                    }
                    if let reportTitle {
                        Button(reportTitle) { model.reportOpen = true }.buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange)
                            .help("Tell Glowcap's makers about this keyboard")
                    }
                }
                Text(line).font(.system(size: 13)).foregroundStyle(Color.soft)
            }
            Spacer(minLength: 12)
            HStack(spacing: 8) {
                ForEach(0..<6, id: \.self) { n in
                    let on = n == model.active
                    Button { model.select(profile: n) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(n + 1)").font(.system(size: 17, weight: .bold))
                            Text(model.library.profiles[n].name).font(.system(size: 12)).lineLimit(1)
                        }
                        .padding(.horizontal, 11).frame(width: 92, height: 54, alignment: .leading)
                        .foregroundStyle(on ? Color.ground : Color.ink)
                        .background(on ? Color.ink : .clear, in: RoundedRectangle(cornerRadius: 11))
                        .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(on ? Color.ink : Color.line) }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu { Button("Rename…") { name = model.library.profiles[n].name; renaming = n } }
                    .help("Right-click to rename")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .disabled(model.status != .ready)
            Button("Undo") { model.undo() }
                .buttonStyle(Block(fill: .clear, ink: model.canUndo ? .ink : Color(hex: 0x8F9196), border: .line)).disabled(!model.canUndo)
            Button(model.saving ? "Saving…" : model.needsSaving ? "Save to keyboard" : "Saved") { model.save() }
                .buttonStyle(Block(fill: model.needsSaving ? .signal : .panel, ink: model.needsSaving ? .ground : .soft, width: 150))
                .disabled(!model.needsSaving || model.status != .ready)
        }
        .alert("Rename profile", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $name)
            Button("Rename") { if let r = renaming { model.rename(profile: r, to: name) } }
            Button("Cancel", role: .cancel) {}
        }
    }
}

private struct Block: ButtonStyle {
    var fill: Color, ink: Color, border: Color = .clear, width: CGFloat? = nil
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 14, weight: .bold)).foregroundStyle(ink).lineLimit(1).fixedSize()
            .padding(.horizontal, 12).frame(width: width, height: 54)
            .background(fill, in: RoundedRectangle(cornerRadius: 11))
            .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(border) }
            .contentShape(Rectangle()).opacity(configuration.isPressed ? 0.7 : 1)
    }
}

private struct ColorPanel: View {
    @Environment(AppModel.self) private var model

    static let palette: [(String, RGB)] = [("Red", 0xFF0000), ("Orange", 0xFF8A1F), ("Yellow", 0xFFD60A), ("Green", 0x00E040), ("Aqua", 0x2CC7D6), ("Blue", 0x2F7BFF), ("Pink", 0xFF5FA2), ("White", 0xFFFFFF), ("Off", 0x000000)].map { ($0.0, RGB(hex: $0.1)) }
    static func groups(_ board: Board) -> [(String, Set<String>)] {
        let all = Set(board.keys.map(\.id))
        return [("all keys", all), ("WASD", ["W", "A", "S", "D"]), ("arrows", ["Up", "Down", "Left", "Right"]),
                ("number pad", all.filter { $0.hasPrefix("Num") }), ("function row", all.intersection((1...12).map { "F\($0)" }))].filter { !$0.1.isEmpty }
    }

    var body: some View {
        @Bindable var model = model
        Panel {
            HStack {
                Text("Color").font(.system(size: 16, weight: .bold))
                Spacer()
                if model.type.canPaint { HStack(spacing: 2) {
                    ForEach(AppModel.Tool.allCases, id: \.self) { t in Button(t.rawValue) { model.tool = t }.buttonStyle(Chip(on: model.tool == t, bordered: false)) }
                }
                .padding(3).background(Color.ground, in: Capsule()) }
            }
            HStack(spacing: 10) {
                ForEach(Self.palette, id: \.0) { n, c in
                    Button { model.use(color: c) } label: {
                        Circle().fill(c == .off ? Color(hex: 0x303236) : Color(c)).frame(width: 28, height: 28)
                            .overlay { Circle().strokeBorder(Color.line) }
                            .overlay { if model.brush == c { Circle().stroke(Color.white, lineWidth: 2.5).padding(-4) } }
                    }
                    .buttonStyle(.plain).accessibilityLabel(n).help(n)
                }
                ColorPicker("Other color", selection: Binding(get: { Color(model.brush) }, set: { model.use(color: RGB($0)) }), supportsOpacity: false).labelsHidden().help("Any color")
            }
            .padding(.leading, 4)
            if !model.type.canPaint {
                Text("This keyboard lights up in a few zones, so the color goes to its effect and not to single keys.").foregroundStyle(Color.soft).fixedSize(horizontal: false, vertical: true)
            } else { Flow {
                ForEach(Self.groups(model.board), id: \.0) { n, ids in Button((model.tool == .paint ? "Fill " : "Select ") + n) { model.apply(group: ids) }.buttonStyle(Chip()) }
                Button("Themes") { model.themesOpen.toggle() }.buttonStyle(Chip(on: model.themesOpen))
            } }
        }
    }
}

private struct JobPanel: View {
    @Environment(AppModel.self) private var model
    @State private var building = false

    private var title: String { model.selectedKeys.count == 1 ? model.selectedKeys[0].name : "\(model.selection.count) keys" }
    private var jobs: Set<Job?> { Set(model.selectedKeys.map { model.profile.jobs[$0.id] }) }
    private var current: Job? { jobs.count == 1 ? jobs.first! : nil }
    private let quick: [Job] = [.screenshot, .media(.playPause), .media(.next), .media(.mute), .copy, .paste]

    var body: some View {
        let locked = model.selectedKeys.allSatisfy { $0.code == nil }
        Panel {
            Text(model.selection.isEmpty ? "Choose a key" : "What \(title) does").font(.system(size: 16, weight: .bold)).lineLimit(1)
            if locked {
                Text(model.selection.isEmpty ? "Click a key above to see or change what it does." : model.type.canPaint ? "This one can't be changed, only colored." : "This one can't be changed.").foregroundStyle(Color.soft)
            } else {
                Flow {
                    Button("Normal") { model.assign(nil) }.buttonStyle(Chip(on: jobs == [nil]))
                    ForEach(quick, id: \.self) { j in Button(j.title(on: model.board)) { model.assign(j) }.buttonStyle(Chip(on: current == j)) }
                    Menu(custom("Media", ifCase: { if case .media = $0 { true } else { false } })) { ForEach(Job.Media.allCases, id: \.self) { m in Button(m.title) { model.assign(.media(m)) } } }
                        .menuStyle(.button).buttonStyle(Chip(on: isCustom { if case .media = $0 { true } else { false } })).fixedSize()
                    Menu(custom("Mouse", ifCase: { if case .mouse = $0 { true } else { false } })) { ForEach(Job.Mouse.allCases, id: \.self) { m in Button(m.title) { model.assign(.mouse(m)) } } }
                        .menuStyle(.button).buttonStyle(Chip(on: isCustom { if case .mouse = $0 { true } else { false } })).fixedSize()
                    Button(custom("Key or combo…", ifCase: { switch $0 { case .key, .combo: true; default: false } })) { building = true }
                        .buttonStyle(Chip(on: isCustom { switch $0 { case .key, .combo: true; default: false } }))
                        .popover(isPresented: $building, arrowEdge: .top) { ComboBuilder(board: model.board) { model.assign($0); building = false } }
                }
            }
            Spacer(minLength: 0)
            HStack {
                Text(model.combosWaiting ? "Combos start working once you save" : "Changed keys: \(model.profile.jobs.count)")
                    .foregroundStyle(model.combosWaiting ? Color.signal : Color.soft)
                Spacer()
                Button("Reset all") { model.resetAllJobs() }.buttonStyle(.plain).underline().fontWeight(.semibold).disabled(model.profile.jobs.isEmpty)
            }
            .font(.system(size: 13))
        }
    }

    private func isCustom(_ match: (Job) -> Bool) -> Bool { current.map { !quick.contains($0) && match($0) } ?? false }
    private func custom(_ label: String, ifCase match: (Job) -> Bool) -> String { isCustom(match) ? "\(label.replacingOccurrences(of: "…", with: "")): \(current!.title(on: model.board))" : label }
}

private struct ComboBuilder: View {
    var board: Board
    var done: (Job) -> Void
    @State private var mods: Set<String> = []
    @State private var key = "A"
    private let modifiers = [("LCtrl", "Control ⌃"), ("LAlt", "Option ⌥"), ("LShift", "Shift ⇧"), ("Win", "Command ⌘")]

    /// Every key there is, also those this keyboard doesn't have. The two European ones only where they exist.
    private var keys: [KeyInfo] { KeyInfo.all.filter { $0.code != nil && (board.byID[$0.id] != nil || !["#", "<"].contains($0.id)) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Press another key or a combo").font(.headline)
            HStack { ForEach(modifiers, id: \.0) { id, n in Toggle(n, isOn: Binding(get: { mods.contains(id) }, set: { if $0 { mods.insert(id) } else { mods.remove(id) } })).toggleStyle(.button) } }
            Picker("Key", selection: $key) { ForEach(keys) { Text(board.name($0.id)).tag($0.id) } }
            HStack { Spacer(); Button("Use this") { done(mods.isEmpty ? .key(key) : .combo(modifiers.map(\.0).filter(mods.contains) + [key])) }.keyboardShortcut(.defaultAction) }
        }
        .padding(18).frame(width: 440)
    }
}

private struct BoardPanel: View {
    @Environment(AppModel.self) private var model
    static let sleeps: [(UInt8, String)] = [(0, "1 min"), (1, "2 min"), (2, "3 min"), (3, "5 min"), (4, "10 min"), (255, "Never")]

    var body: some View {
        Panel {
            HStack {
                Text("Whole keyboard").font(.system(size: 16, weight: .bold))
                Spacer()
                if model.wheelAlsoScrolls {
                    Button { model.stopScrolling() } label: { Label("Wheel also scrolls. Fix…", systemImage: "exclamationmark.triangle.fill") }
                        .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange)
                        .help("In custom mode the keyboard scrolls the window too. To block that, add Glowcap under Privacy & Security, \(WheelFilter.setting).")
                }
            }
            Flow {
                if model.type.canPaint { Button("My colors") { model.choose(.myColors) }.buttonStyle(Chip(on: model.profile.lighting == .myColors)).help("Shows while Glowcap is running") }
                ForEach(model.type.effects, id: \.self) { e in Button(e.title) { model.choose(.effect(e)) }.buttonStyle(Chip(on: model.profile.lighting == .effect(e))) }
            }
            BrightnessSlider()
            HStack(spacing: 10) {
                if model.type.hasWheel { pick("Custom wheel", Binding(get: { model.library.wheelAction }, set: { model.setWheel($0) }), [(nil, "Off")] + WheelAction.allCases.map { ($0, $0.title) })
                    .help("What the wheel switches in its custom mode. Press the button beside the wheel until the top of this window says so.") }
                if model.type.battery != nil { pick("Sleep after", Binding(get: { model.sleep ?? 2 }, set: { model.setSleep($0) }), Self.sleeps)
                pick("Battery alert", Binding(get: { model.library.batteryAlert }, set: { model.setBatteryAlert($0) }), [(0, "Off"), (10, "10%"), (20, "20%"), (30, "30%")]) }
            }
            .disabled(model.status != .ready)
        }
    }

    private func pick<T: Hashable>(_ label: String, _ value: Binding<T>, _ options: [(T, String)]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 12)).foregroundStyle(Color.soft)
            Picker(label, selection: value) { ForEach(options, id: \.0) { Text($0.1).tag($0.0) } }.labelsHidden()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct BrightnessSlider: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 10) {
            Text("Brightness").font(.system(size: 13)).foregroundStyle(Color.soft)
            Slider(value: Binding(get: { Double(model.profile.brightness) }, set: { model.setBrightness(Int($0), done: false) }), in: 0...100) { editing in
                if !editing { model.setBrightness(model.profile.brightness, done: true) }
            }
            .accessibilityLabel("Brightness")
            Text("\(model.profile.brightness)%").font(.system(size: 13)).monospacedDigit().frame(width: 40, alignment: .trailing)
        }
    }
}
