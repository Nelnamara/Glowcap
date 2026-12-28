import KeyboardKit
import SwiftUI

/// Slides in from the right: every saved theme, with import and export.
struct ThemesFlyout: View {
    @Environment(AppModel.self) private var model
    @State private var naming = false
    @State private var renaming: Theme?
    @State private var deleting: Theme?
    @State private var name = ""
    @State private var dropping = false
    @Environment(\.accessibilityReduceMotion) private var still

    private var themes: [Theme] { model.library.themes }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Themes").font(.system(size: 19, weight: .bold))
                Spacer()
                Button { model.themesOpen = false } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).frame(width: 30, height: 30).contentShape(Rectangle()) }
                    .buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityLabel("Close themes").help("Close")
            }
            Flow {
                Button("Save as theme…") { name = ""; naming = true }.buttonStyle(Chip()).disabled(model.profile.lighting != .myColors)
                Button("Import…") { model.importThemes() }.buttonStyle(Chip())
                Button("Export all…") { model.export(themes: themes, named: "Keyboard themes") }.buttonStyle(Chip()).disabled(themes.isEmpty)
                if !model.library.missingStarters.isEmpty {
                    Button("Add ready-made") { model.addStarters() }.buttonStyle(Chip()).help("Puts back the themes Glowcap comes with that you deleted")
                }
            }
            MotionPicker()
            if themes.isEmpty {
                Text("No themes yet. Save what's on your keyboard now, or drop a theme file here. iCUE and Razer themes work too.")
                    .font(.system(size: 13)).foregroundStyle(Color.soft).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    VStack(spacing: 12) { ForEach(themes) { card($0) } }.padding(2)
                }
                .scrollIndicators(.automatic)
            }
        }
        .padding(18)
        .frame(width: 330).frame(maxHeight: .infinity, alignment: .top)
        .background(Color.panel)
        .overlay(alignment: .leading) { Rectangle().fill(dropping ? Color.signal : Color.line).frame(width: dropping ? 3 : 1) }
        .shadow(color: .black.opacity(0.45), radius: 18, x: -4)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in model.importThemes(from: urls); return true } isTargeted: { dropping = $0 }
        .alert("Name this theme", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Save") { model.saveTheme(named: name) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename theme", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { t in
            TextField("Name", text: $name)
            Button("Rename") { model.rename(theme: t, to: name) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete theme?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { t in
            Button("Delete", role: .destructive) { model.delete(theme: t) }
            Button("Cancel", role: .cancel) {}
        } message: { t in Text("\"\(t.name)\" will be gone for good. Export it first if you might want it back.") }
    }

    private func card(_ t: Theme) -> some View {
        let on = model.isShowing(t), board = model.board, seen = t.fitted(to: board)
        return VStack(spacing: 8) {
            Button { model.apply(theme: t) } label: {
                TimelineView(.animation(minimumInterval: 1 / 12, paused: t.motion == nil || still)) { time in Canvas { ctx, size in
                    let s = size.width / board.width
                    for (i, k) in board.keys.enumerated() {
                        let base = seen.colors[k.id] ?? .off
                        let c = still ? base : seen.motion.map { $0.color(board.canvas[i], index: i, base: base, phase: time.date.timeIntervalSinceReferenceDate * $0.speed) } ?? base
                        ctx.fill(k.shape(s), with: .color(c == .off ? Color(hex: 0x303236) : Color(c)))
                    }
                } }
                .aspectRatio(board.width / board.height, contentMode: .fit)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(model.status != .ready)
            .accessibilityLabel("Use \(t.name)").accessibilityAddTraits(on ? .isSelected : []).help("Use this theme")
            HStack(spacing: 2) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(t.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    if let m = t.motion { Text(m.title).font(.system(size: 12)).foregroundStyle(Color.soft).lineLimit(1) }
                }
                Spacer(minLength: 6)
                icon("square.and.arrow.up", "Export", t) { model.export(themes: [t], named: t.name) }
                icon("pencil", "Rename", t) { name = t.name; renaming = t }
                icon("trash", "Delete", t) { deleting = t }
            }
        }
        .padding(10)
        .background(Color.ground, in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(on ? Color.ink : .clear, lineWidth: 2) }
    }

    private func icon(_ symbol: String, _ word: String, _ t: Theme, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.soft).frame(width: 28, height: 28).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel("\(word) \(t.name)").help(word)
    }
}

/// How the current colors move.
private struct MotionPicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let mine = model.profile.lighting == .myColors, motion = model.profile.motion
        VStack(alignment: .leading, spacing: 10) {
            Text("Motion").font(.system(size: 14, weight: .bold))
            Flow {
                Button("Still") { model.setMotion(nil) }.buttonStyle(Chip(on: mine && motion == nil))
                ForEach([Motion.Kind.breathe, .wave, .twinkle], id: \.self) { k in
                    Button(k.title) { model.setMotion(Motion(kind: k, speed: motion?.speed ?? 1)) }.buttonStyle(Chip(on: mine && motion?.kind == k))
                }
                if mine, motion?.kind == .layers {
                    Button("Imported") {}.buttonStyle(Chip(on: true)).help("The theme's own motion. If you change it, choose the theme again to get it back.")
                }
                Menu(motion?.kind == .fade ? motion!.title : "Fade to…") {
                    ForEach(model.library.themes) { t in
                        Button(t.name) { model.setMotion(Motion(kind: .fade, speed: motion?.speed ?? 1, other: t.fitted(to: model.board).colors, otherName: t.name)) }
                    }
                }
                .menuStyle(.button).buttonStyle(Chip(on: mine && motion?.kind == .fade)).fixedSize()
                .disabled(model.library.themes.isEmpty)
                .help(model.library.themes.isEmpty ? "Save a theme first, then fade to it" : "Fade between these colors and a theme")
            }
            .disabled(!mine)
            if !mine {
                Text("Motion works with your own colors. Choose My colors first.").font(.system(size: 12)).foregroundStyle(Color.soft).fixedSize(horizontal: false, vertical: true)
            } else if let motion {
                HStack(spacing: 8) {
                    Text("Slow")
                    Slider(value: Binding(get: { motion.speed }, set: { model.setSpeed($0) }), in: Motion.speeds).accessibilityLabel("Speed")
                    Text("Fast")
                }
                .font(.system(size: 12)).foregroundStyle(Color.soft)
                if model.resting { Text("Paused until you type, so the keyboard can sleep.").font(.system(size: 12)).foregroundStyle(Color.soft) }
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ground, in: RoundedRectangle(cornerRadius: 12))
    }
}
