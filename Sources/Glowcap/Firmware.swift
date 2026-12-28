import Foundation
import KeyboardKit
import SwiftUI

/// The newest versions on ASUS's public list.
struct FirmwareList: Codable, Equatable {
    var keyboard: String
    var receiver: String
    /// The name of ASUS's package with both files.
    var file: String?
    /// The keyboard this list is about. nil in lists kept from when there was only one.
    var pid: Int?
    var product: Int { pid ?? Self.packaged }

    /// The Scope II 96 (6830). Its package also holds the one file for every Omni receiver.
    static let packaged = 0x1AAE
    /// The same list ASUS's Gear Link page reads.
    static func source(_ product: Int) -> URL { URL(string: "https://gearlink.asus.com/api/v1/firmware-update-tools/manifests?pids%5B%5D=\(product)&os=Windows")! }
    static let gearLink = URL(string: "https://gearlink.asus.com/")!
    static let guide = URL(string: "https://www.asus.com/support/faq/1054795/")!
    static let folder = URL(string: "https://gearlink.asus.com/firmware-update-tools/6830/windows/")!

    init(keyboard: String, receiver: String, file: String? = nil) { self.keyboard = keyboard; self.receiver = receiver; self.file = file }

    init(asus data: Data) throws {
        struct Entry: Decodable { var pid: String; var deviceFWVersion: String; var dongleFWVersion: String; var filename: String? }
        guard let e = try JSONDecoder().decode([Entry].self, from: data).first(where: { $0.pid == String(Self.packaged) }),
              Self.parts(e.deviceFWVersion) != nil, Self.parts(e.dongleFWVersion) != nil else { throw CocoaError(.fileReadCorruptFile) }
        self.init(keyboard: e.deviceFWVersion, receiver: e.dongleFWVersion, file: e.filename)
    }

    /// Another model's version, only to compare with. Empty when it isn't on the list.
    static func version(asus data: Data, product: Int) throws -> String {
        struct Entry: Decodable { var pid: String?; var deviceFWVersion: String? }
        let v = try JSONDecoder().decode([Entry].self, from: data).first { $0.pid == String(product) }?.deviceFWVersion ?? ""
        return parts(v) == nil ? "" : v
    }

    static func fetch(product: Int, omni: Bool) async throws -> FirmwareList {
        if product == packaged { return try FirmwareList(asus: await get(source(packaged))) }
        let version = try version(asus: await get(source(product)), product: product)
        var list = omni ? try FirmwareList(asus: await get(source(packaged))) : FirmwareList(keyboard: "", receiver: "")
        list.keyboard = version; list.pid = product
        return list
    }

    static func get(_ url: URL) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.httpAdditionalHeaders = ["User-Agent": "Glowcap", "Accept-Language": "en"]
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.scheme == "https", response.url?.host() == gearLink.host() else { throw URLError(.badServerResponse) }
        return data
    }

    private static func parts(_ version: String) -> [Int]? {
        let p = version.split(separator: ".").map { Int($0, radix: 16) }
        return p.count == 3 && !p.contains(nil) ? p.compactMap { $0 } : nil
    }

    /// False when either version makes no sense, so a bad reading never announces an update.
    static func isNewer(_ a: String, than b: String) -> Bool {
        guard let a = parts(a), let b = parts(b) else { return false }
        return b.lexicographicallyPrecedes(a)
    }
}

/// ASUS's update package: a zip with a Windows program, which is never run, and the plain firmware files.
struct FirmwarePackage {
    enum Problem: Error { case unreadable, unexpected }

    private let zip: URL
    private let names: [String]
    private let settings: [String: [String: String]]

    /// Takes the package as a file, because the system's unzip can't read one from memory.
    init(zip: URL) throws {
        self.zip = zip
        names = try Self.unzip(["-Z1", zip.path]).split(separator: 10).map { String(decoding: $0, as: UTF8.self) }
        guard let ini = names.first(where: { $0.hasSuffix("/config.ini") || $0 == "config.ini" }) else { throw Problem.unexpected }
        settings = Self.sections(String(decoding: try Self.unzip(["-p", zip.path, Self.literal(ini)]), as: UTF8.self))
    }

    static func download(_ list: FirmwareList) async throws -> FirmwarePackage {
        guard let name = list.file, name.lowercased().hasSuffix(".zip"), !name.contains("/"), !name.contains("\\"), !name.hasPrefix(".") else { throw Problem.unexpected }
        let data = try await FirmwareList.get(FirmwareList.folder.appending(path: name))
        guard data.count < 50 << 20 else { throw Problem.unexpected }
        let folder = FileManager.default.temporaryDirectory.appending(path: "Glowcap-firmware-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let zip = folder.appending(path: "package.zip")
        try data.write(to: zip)
        return try FirmwarePackage(zip: zip)
    }
    func remove() { try? FileManager.default.removeItem(at: zip.deletingLastPathComponent()) }

    /// Refuses a package that describes the device in any way this app doesn't know.
    func image(for target: FirmwareTarget, version: String) throws -> FirmwareImage {
        guard let s = settings[target.section], s["Cmd 1"] == target.layout, (s["Cmd 2"] ?? "").isEmpty, s["Version"] == version, let bin = s["Bin Name"], !bin.isEmpty,
              let path = names.first(where: { $0.hasSuffix("/" + bin) }) else { throw Problem.unexpected }
        return try FirmwareImage(file: [UInt8](try Self.unzip(["-p", zip.path, Self.literal(path)])), for: target, version: version)
    }

    static func sections(_ ini: String) -> [String: [String: String]] {
        var all: [String: [String: String]] = [:], name = ""
        for line in ini.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("["), line.hasSuffix("]") { name = String(line.dropFirst().dropLast()) }
            else if !line.hasPrefix(";"), let eq = line.firstIndex(of: "=") {
                all[name, default: [:]][line[..<eq].trimmingCharacters(in: .whitespaces)] = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            }
        }
        return all
    }

    /// unzip reads names as patterns.
    private static func literal(_ name: String) -> String { name.reduce(into: "") { if "*?[]\\".contains($1) { $0 += "\\" }; $0.append($1) } }

    private static func unzip(_ arguments: [String]) throws -> Data {
        let p = Process(), out = Pipe()
        p.executableURL = URL(filePath: "/usr/bin/unzip"); p.arguments = arguments
        p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw Problem.unreadable }
        return data
    }
}

/// Where an update stands, for the window.
enum UpdateState: Equatable {
    case working(FirmwareTarget, String, Double?)
    case done(FirmwareTarget, String)
    case failed(FirmwareTarget, String)

    var target: FirmwareTarget { switch self { case .working(let t, _, _), .done(let t, _), .failed(let t, _): t } }
}

struct FirmwareSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var asking: FirmwareTarget?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Firmware").font(.system(size: 17, weight: .bold))
            Grid(alignment: .leading, horizontalSpacing: 26, verticalSpacing: 12) {
                GridRow { Text(""); Text("Yours"); Text("On ASUS's list"); Text("") }.font(.system(size: 12)).foregroundStyle(.secondary)
                row("Keyboard", .keyboard, model.firmware, model.latest?.keyboard)
                if model.type.omni != nil || model.isWaiting(.receiver) { row("Receiver", .receiver, model.receiverFirmware, model.latest?.receiver) }
            }
            switch model.update {
            case .working(let t, let what, let part):
                VStack(alignment: .leading, spacing: 6) {
                    if let part { ProgressView(value: part) } else { ProgressView().progressViewStyle(.linear) }
                    Text("\(what) Leave the \(t.name) plugged in, and don't flip a USB switch.")
                }
            case .done(let t, let version): Label("The \(t.name) is now on \(version).", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed(_, let why): Text(why).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            case nil:
                if !model.type.installsFirmware {
                    Text("Glowcap doesn't update this keyboard itself. ASUS's own tools do.").foregroundStyle(.secondary)
                } else if model.canUpdate(.keyboard) && model.kind != .cable {
                    Text("To update the keyboard, plug in its cable and set the switch on it to USB.").fixedSize(horizontal: false, vertical: true)
                }
                if model.type.omni != nil && model.kind == .cable && model.receiverFirmware.isEmpty && !model.isWaiting(.receiver) {
                    Text("The receiver isn't plugged in. Plug it into the Mac to see its version and update it. The keyboard doesn't need its cable for that.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Toggle("Look at ASUS's list once a day", isOn: Binding(get: { model.checksFirmware }, set: { model.checksFirmware = $0 }))
            HStack {
                Link("Open ASUS's guide", destination: FirmwareList.guide)
                Spacer()
                if let p = model.firmwareProblem { Text(p).font(.system(size: 12)).foregroundStyle(.orange) }
                else if let d = model.firmwareChecked { Text("Checked \(d.formatted(.relative(presentation: .named)))").font(.system(size: 12)).foregroundStyle(.secondary) }
                Button(model.checkingFirmware ? "Checking…" : "Check now") { Task { await model.refresh(); await model.checkFirmware() } }.disabled(model.checkingFirmware || model.updating)
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).disabled(model.updating)
            }
        }
        .font(.system(size: 13)).padding(22).frame(width: 600)
        .interactiveDismissDisabled(model.updating)
        .task {
            if model.latest == nil { await model.checkFirmware() }
            model.firmwareSeen()
            // The receiver may be plugged in while this window is open, and needs a moment before it answers.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                if model.kind == .cable, model.receiverFirmware.isEmpty, !model.updating { await model.refresh() }
            }
        }
        .onDisappear { model.updateSeen() }
        .confirmationDialog(asking.map { "Update the \($0.name)'s firmware?" } ?? "", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { t in
            Button("Update the \(t.name)") { model.install(t) }
            Button("Cancel", role: .cancel) {}
        } message: { t in
            Text((t == .receiver ? "The keyboard, and anything else that uses this receiver, stops working until it's done and may need pairing again. Use a mouse or trackpad that doesn't need the receiver. If something goes wrong, the keyboard still works over its cable." : "The keyboard won't type until it's done, so keep a mouse or trackpad at hand. Glowcap has only ever done this in tests, never on a real keyboard. If you don't want to be the first, use ASUS's Windows tool.")
                 + " If it's connected through a USB switch, leave the switch on this Mac until Glowcap says it's done. Glowcap downloads the file from ASUS and checks it first. There is no way back to the old version. Glowcap is not made by ASUS, and a failed update could leave the \(t.name) unusable.")
        }
    }

    @ViewBuilder private func row(_ name: String, _ target: FirmwareTarget, _ mine: String, _ latest: String?) -> some View {
        let waiting = model.isWaiting(target)
        GridRow {
            Text(name).fontWeight(.semibold)
            Text(waiting ? "Update not finished" : mine.isEmpty ? "Not known" : mine).monospacedDigit()
            Text(latest.map { $0.isEmpty ? "Not on it" : $0 } ?? "Not known").monospacedDigit()
            if waiting { Button("Finish update…") { asking = target }.disabled(model.updating) }
            else if mine.isEmpty || (latest ?? "").isEmpty { Text("") }
            else if model.canUpdate(target), !model.canInstall(target) { Link("Update at ASUS…", destination: FirmwareList.gearLink) }
            else if model.canUpdate(target) { Button("Update…") { asking = target }.disabled(model.updating || !model.canStart(target)) }
            else { Label("Up to date", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
        }
    }
}
