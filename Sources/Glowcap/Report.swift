import KeyboardKit
import SwiftUI

/// For keyboards Glowcap doesn't know, and for known ones nobody has tried yet.
struct ReportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var copied = false

    private var isNew: Bool { model.unknown != nil || !model.unknownPaired.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isNew ? "Glowcap doesn't know this keyboard yet" : model.isMute ? "This keyboard doesn't answer" : "Nobody has tried this one yet").font(.system(size: 17, weight: .bold))
            Text(isNew ? "Send this report and it can be added. Glowcap has only read the names and numbers macOS already had, and sent nothing to the keyboard."
                 : model.isMute ? "Unplug it and plug it in again first. If it still doesn't answer, send this report."
                 : "Glowcap knows how the \(model.type.name) should work, but hasn't been used with a real one. If something looks wrong, or everything works, say so along with this report.")
                .fixedSize(horizontal: false, vertical: true)
            ScrollView { Text(model.report).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10) }
                .frame(height: 150).background(Color.ground, in: RoundedRectangle(cornerRadius: 8))
            Text("There is no serial number in it, and nothing about you.").font(.system(size: 12)).foregroundStyle(.secondary)
            HStack {
                Button(copied ? "Copied" : "Copy report") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(model.report, forType: .string); copied = true }
                Button("Open GitHub…") { openURL(URL(string: "https://github.com/Nelnamara/Glowcap/issues/new/choose")!) }.help("Paste the report into the form there")
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .font(.system(size: 13)).padding(22).frame(width: 560)
    }
}
