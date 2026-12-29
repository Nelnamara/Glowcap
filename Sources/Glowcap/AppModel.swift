import AppKit
import KeyboardKit
import Observation
import os
import UniformTypeIdentifiers
import UserNotifications

@MainActor @Observable
final class AppModel {
    enum Status: Equatable { case searching, asleep, ready }
    enum Tool: String, CaseIterable { case paint = "Paint", select = "Select" }

    /// The keyboard in the window: the connected one, or the last one that was.
    private(set) var type = KeyboardModel.scopeII96
    private(set) var board = Board.scopeII96
    /// An ASUS keyboard that isn't on Glowcap's list.
    private(set) var unknown: UnknownKeyboard?
    /// The receiver is paired with something that isn't on the list: its numbers.
    private(set) var unknownPaired: [Int] = []
    /// Plugged in, but it says nothing back.
    private(set) var isMute = false
    var reportOpen = false
    /// Its USB number on the cable, which is what ASUS's firmware list goes by.
    private var product = KeyboardModel.scopeII96.cable[0]
    /// False until the first keyboard ever, so nobody is told they have one they don't.
    var hasMet: Bool { status != .searching || library.model != nil || library.profiles.contains { $0.lighting != nil } }
    private(set) var status = Status.searching
    private(set) var kind: ConnectionKind?
    private(set) var battery: Int?
    private(set) var charging = false
    private(set) var firmware = ""
    private(set) var receiverFirmware = ""
    private(set) var wheel = WheelState()
    private(set) var sleep: UInt8?
    private(set) var active = 0
    private(set) var library: Library
    private var unsaved: Set<Int> { get { library.unsaved } set { library.unsaved = newValue } }
    private(set) var saving = false
    var message: String?
    var themesOpen = false

    var tool = Tool.paint
    var brush = RGB(hex: 0xFF8A1F)
    var selection: Set<String> = ["Ins"]

    private struct Snapshot { var index: Int; var profile: Profile }
    private var history: [Snapshot] = []
    var canUndo: Bool { !history.isEmpty }

    private let keyboard = KeyboardConnection()
    private let filter = WheelFilter()
    private let queue = DispatchQueue(label: "keyboard.work", qos: .userInitiated)
    private var dirtyKeys: Set<String> = []
    private var painting = false
    private var alerted = false
    private var timer: Task<Void, Never>?

    var profile: Profile { library.profiles[active] }
    var selectedKeys: [PhysicalKey] { board.keys.filter { selection.contains($0.id) } }
    var needsSaving: Bool { unsaved.contains(active) }
    /// Unlike other key changes, the keyboard ignores a combo until it is saved.
    var combosWaiting: Bool { needsSaving && profile.jobs.values.contains { if case .combo = $0 { true } else { false } } }

    init() {
        do { library = try Library.load() } catch {
            library = Library()
            // Never overwrite a library that exists but couldn't be read.
            if FileManager.default.fileExists(atPath: Library.file.path) {
                let aside = Library.folder.appending(path: "library-unreadable-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.moveItem(at: Library.file, to: aside)
                message = "Your saved profiles couldn't be read. The old file was kept as \(aside.lastPathComponent)."
            }
        }
        if library.addStartersOnce() { store() }
        if let last = KeyboardModel.with(id: library.model) { show(last, iso: nil) }
        keyboard.onChange = { [weak self] kind in Task { @MainActor in self?.connectionChanged(kind) } }
        keyboard.onEvent = { [weak self, filter] event in
            if case .wheel = event { filter.wheelTurned() }
            Task { @MainActor in await self?.heard(event) }
        }
        keyboard.start()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in try? await Task.sleep(for: .seconds(1)); await self?.refresh(relight: true) }
        }
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                await self?.tick()
            }
        }
    }

    // MARK: Talking to the keyboard

    private var lastAsked = Date.distantPast
    /// Key changes shown in the window that the keyboard hasn't taken yet.
    /// Counts down the quiet retries before saying so.
    private var jobRetries = 0
    private var lastKey = Date.distantPast

    /// Any question resets the keyboard's sleep timer, so an idle keyboard must be left alone.
    /// macOS tells us when a key was last pressed (not which one) without asking the keyboard.
    private func tick() async {
        filterWheel()
        if updating { return }
        lookForWaiting()
        lookForUnknown()
        if status == .asleep {
            // The receiver answers this one by itself.
            if Date().timeIntervalSince(lastAsked) >= 2 { await refresh() }
            return
        }
        if jobRetries > 0, status == .ready, Date().timeIntervalSince(lastAsked) >= 2 {
            lastAsked = Date()
            jobRetries = await sendJobs(profile.changedKeys, quietly: jobRetries > 1) ? 0 : jobRetries - 1
        }
        let quiet = min(CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown),
                        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .flagsChanged))
        resting = kind == .receiver && sleep != 0xFF && min(quiet, Date().timeIntervalSince(motionPicked)) > 30
        playIfNeeded()
        let key = Date().addingTimeInterval(-quiet)
        guard key.timeIntervalSince(lastKey) > 0.1 else { return }
        // After a long pause it may have slept. After a short one it may have been switched off and on:
        // it then comes back dark, while the receiver still says the computer is drawing.
        let pause = key.timeIntervalSince(lastKey)
        let mayHaveSlept = pause > 50 && key.timeIntervalSince(lastAsked) > 50
        lastKey = key
        if pause > 3 { repaintSoon() }
        if mayHaveSlept { await refresh(relight: true) } else if Date().timeIntervalSince(lastAsked) >= 30 { await refresh() }
    }

    @discardableResult
    private func run<T: Sendable>(_ work: @escaping @Sendable (KeyboardConnection) throws -> T) async throws -> T {
        guard !updating else { throw KeyboardError.notConnected }
        return try await withCheckedThrowingContinuation { c in
            queue.async { [keyboard] in c.resume(with: Result { try work(keyboard) }) }
        }
    }

    /// Puts a model's own keys and profiles in the window. `iso` is nil when the keyboard didn't say; then the last answer counts.
    private func show(_ new: KeyboardModel, iso: Bool?) {
        let key = "iso.\(new.id)", iso = iso ?? UserDefaults.standard.bool(forKey: key)
        UserDefaults.standard.set(iso, forKey: key)
        if new.id != type.id {
            library.use(model: new.id)
            history = []; dirtyKeys = []; active = 0
            firmware = ""; battery = nil; sleep = nil; wheel = WheelState()
            if !new.canPaint { tool = .select }
            store()
        }
        type = new
        // Editions of one model can have firmware of their own.
        product = (kind == .cable ? keyboard.product : nil) ?? (new.cable.contains(product) ? product : new.cable[0])
        if let l = latest, l.product != product { latest = nil; firmwareChecked = nil; firmwareTried = .distantPast }
        board = iso ? new.board(iso: true).relabeled(Legends.current()) : new.board(iso: false)
        keyboard.use(new, board: board)
        selection = selection.filter { board.byID[$0] != nil }
    }

    private var identified = false
    private func identify() async {
        guard let found = try? await run({ try $0.identify() }) else { return }
        let key = "receiverModel"
        switch found {
        case .known(let m, let iso):
            unknownPaired = []
            if kind == .receiver { UserDefaults.standard.set(m.id, forKey: key) }
            show(m, iso: iso)
        case .unknown(let numbers): unknownPaired = numbers; identified = false; status = .searching; return
        // Older receiver firmware may not list anything. Then it's most likely the same keyboard as last time.
        case .silent: unknownPaired = []; show(KeyboardModel.with(id: UserDefaults.standard.string(forKey: key)) ?? .scopeII96, iso: nil)
        }
        identified = true
    }

    private var scanned = Date.distantPast
    private func lookForUnknown() {
        guard Date().timeIntervalSince(scanned) >= 3 else { return }
        scanned = Date()
        let now = kind == nil ? UnknownKeyboard.find() : nil
        if now != unknown { unknown = now }
    }

    private func connectionChanged(_ kind: ConnectionKind?) {
        self.kind = kind
        identified = false; isMute = false; unknownPaired = []
        if kind == nil { status = .searching; battery = nil } else { Task { await refresh(relight: true) } }
    }

    /// Reads the keyboard's state. When it has just appeared or woken up, puts unsaved changes and own colors back.
    func refresh(relight: Bool = false) async {
        guard kind != nil, !updating else { return }
        lastAsked = Date()
        if !identified { await identify() }
        guard identified else { return }
        guard let info = try? await run({ try $0.info() }) else { if kind == .cable, status == .searching { isMute = true }; return }
        isMute = false
        // The receiver tells its own version even when the keyboard is asleep.
        if let r = info.receiver { receiverFirmware = r }
        if info.asleep { status = .asleep; return }
        let woke = status != .ready
        // While asleep it can't say what shape it has, and another keyboard may have been paired meanwhile.
        if woke, status == .asleep { await identify() }
        guard identified else { return }
        status = .ready
        if woke { wokeAt = Date() }
        if woke || relight { _ = try? await run { try $0.checkDrawing() } } else { await keepLights() }
        firmware = info.firmware
        if kind == .cable { receiverFirmware = (try? await run { try $0.receiverVersion() }) ?? "" }
        if checksFirmware, !checkingFirmware, Date().timeIntervalSince(max(firmwareChecked ?? .distantPast, firmwareTried)) > 86_400 { Task { await checkFirmware(quietly: true) } }
        let moved = info.profile != nil && info.profile != active
        if let p = info.profile { active = p }
        if library.profiles[active].lighting == nil, let e = Effect(rawValue: info.effect) { library.profiles[active].lighting = .effect(e) }
        if let p = try? await run({ try $0.power() }) { battery = p.percent; charging = p.charging; sleep = p.sleep; checkBattery() }
        if let w = try? await run({ try $0.wheelMode() }) { wheel.keyboard = w }
        if woke || relight || moved { await restore() }
    }

    private func restore() async {
        if unsaved.contains(active) { jobRetries = await sendJobs(profile.changedKeys, quietly: true) ? 0 : 5 }
        switch profile.lighting {
        case .myColors: repaintAll()
        case .effect where unsaved.contains(active): await sendEffect()
        case .effect(let e):
            let p = profile, commands = type.commands(for: e, brightness: p.brightness, color: p.effectColor)
            _ = try? await run { if try $0.checkDrawing() { try $0.stopDrawing(showing: $0.usesLamps ? nil : commands) } }
        default: break
        }
    }

    /// Now, and a few more times in case the keyboard was still starting up.
    private func repaintSoon() {
        guard profile.lighting == .myColors else { return }
        repaintAll()
        Task { for wait in [300, 500, 1000, 2000] { try? await Task.sleep(for: .milliseconds(wait)); await keepLights(); repaintAll() } }
    }

    /// The keyboard can take its lights back without a word, and then ignores every color sent to it.
    /// Asking also resets its sleep timer, so this runs only when something was just pressed or chosen.
    private func keepLights() async {
        guard status == .ready, profile.lighting == .myColors, (try? await run({ try $0.lostLights() })) == true else { return }
        Logger(subsystem: "com.nelnamara.glowcap", category: "lights").notice("the keyboard had taken its lights back, \(Int(Date().timeIntervalSince(self.wokeAt))) s after it woke")
        repaintAll()
    }
    private var wokeAt = Date()

    private func repaintAll() { dirtyKeys = Set(board.byID.keys); lastFrame = [:]; flushPaint() }

    // MARK: Motion

    /// True while frames are being sent. A still picture stays on the keys the rest of the time.
    private(set) var playing = false
    /// On the receiver, motion stops after 30 s without a key so the keyboard can go to sleep.
    private(set) var resting = false
    /// Choosing something in the window counts as activity, or a new motion would look broken.
    private var motionPicked = Date.distantPast
    private func startMotion() { motionPicked = Date(); resting = false; playIfNeeded() }
    private var quitting = false
    private var lastFrame: [String: RGB] = [:]
    /// Where the motion was at a moment, so changing the speed never makes it jump.
    private var anchor = (at: Date(), phase: 0.0)

    private var shouldPlay: Bool { type.canPaint && !updating && profile.motion != nil && profile.lighting == .myColors && status == .ready && !resting && !quitting }

    func phase(at date: Date) -> Double { anchor.phase + date.timeIntervalSince(anchor.at) * (profile.motion?.speed ?? 1) }

    private func playIfNeeded() {
        guard shouldPlay, !playing else { return }
        playing = true
        lastFrame = [:]
        anchor = (Date(), anchor.phase)
        // Without this macOS slows the app down when its window is out of sight.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Animating the keyboard")
        Task {
            defer { ProcessInfo.processInfo.endActivity(activity) }
            var asked = Date.distantPast
            while shouldPlay, let motion = profile.motion {
                if Date().timeIntervalSince(asked) > 2 { asked = Date(); await keepLights() }
                let started = Date(), p = profile
                let frame = motion.frame(p.colors, on: board, phase: phase(at: started))
                let changed = Set(frame.keys.filter { frame[$0] != lastFrame[$0] })
                if !changed.isEmpty {
                    lastFrame = frame
                    // One lost frame doesn't matter; the next one is on its way.
                    do { try await run { try $0.show(frame, brightness: p.brightness, only: changed) } } catch { lastFrame = [:] }
                }
                try? await Task.sleep(for: .seconds(max(0.005, 0.04 - Date().timeIntervalSince(started))))
            }
            anchor = (Date(), phase(at: Date()))
            playing = false
            if !quitting, status == .ready, profile.lighting == .myColors { repaintAll() }
        }
    }

    func setMotion(_ motion: Motion?) {
        remember()
        library.profiles[active].motion = motion
        storeSoon()
        startMotion()
    }

    func setSpeed(_ speed: Double) {
        guard profile.motion != nil else { return }
        anchor = (Date(), phase(at: Date()))
        library.profiles[active].motion?.speed = speed
        storeSoon()
        startMotion()
    }

    /// Sends only what changed since the last send; strokes that arrive meanwhile are merged into the next one.
    private func flushPaint() {
        // While motion plays, the next frame already carries the change.
        guard !playing, !painting, status == .ready, !dirtyKeys.isEmpty else { return }
        painting = true
        Task {
            while !dirtyKeys.isEmpty, profile.lighting == .myColors, !playing {
                let keys = dirtyKeys, p = profile
                dirtyKeys = []
                do { try await run { try $0.show(p.colors, brightness: p.brightness, only: keys) } } catch { report(error); break }
            }
            dirtyKeys = []
            painting = false
        }
    }

    private func sendEffect() async {
        guard case .effect(let e) = profile.lighting else { return }
        let p = profile, type = type
        do { try await run { kb in
            let commands = type.commands(for: e, brightness: p.brightness, color: p.effectColor)
            if try kb.checkDrawing() { try kb.stopDrawing(showing: commands) } else { try kb.send(commands) }
        } } catch { report(error) }
    }

    @discardableResult
    private func sendJobs(_ ids: Set<String>, quietly: Bool = false) async -> Bool {
        let jobs = profile.jobs
        let commands = board.keys.filter { ids.contains($0.id) }.flatMap { Job.commands(for: $0, job: jobs[$0.id]) }
        do { try await run { try $0.send(commands) }; return true } catch { if !quietly { report(error) }; return false }
    }

    private func report(_ error: Error) {
        if (error as? KeyboardError) == .rejected, let k = kind, k == .receiver {
            Task { await refresh(); if status == .ready { message = error.localizedDescription } }
        } else { message = error.localizedDescription }
    }

    // MARK: Firmware

    var firmwareOpen = false
    private(set) var latest: FirmwareList? = UserDefaults.standard.data(forKey: "firmwareList").flatMap { try? JSONDecoder().decode(FirmwareList.self, from: $0) }
    private(set) var firmwareChecked = UserDefaults.standard.object(forKey: "firmwareChecked") as? Date
    private(set) var checkingFirmware = false
    private(set) var firmwareProblem: String?
    private var firmwareTried = Date.distantPast
    private var firmwareAnnounced = UserDefaults.standard.stringArray(forKey: "firmwareSeen") ?? []
    var checksFirmware = UserDefaults.standard.object(forKey: "checksFirmware") as? Bool ?? true { didSet { UserDefaults.standard.set(checksFirmware, forKey: "checksFirmware") } }

    private var firmwareNews: [(name: String, version: String)] {
        guard let latest else { return [] }
        return [("Keyboard", latest.keyboard, firmware), ("Receiver", latest.receiver, receiverFirmware)].filter { FirmwareList.isNewer($0.1, than: $0.2) }.map { ($0.0, $0.1) }
    }
    /// Shown beside the keyboard's name until the versions have been looked at once.
    var firmwareNotice: String? {
        if isWaiting(.receiver) || isWaiting(.keyboard) { return "Update not finished" }
        let new = firmwareNews.filter { !firmwareAnnounced.contains("\($0.name) \($0.version)") }
        return new.isEmpty ? nil : new.map(\.name).joined(separator: " and ") + " update"
    }

    func firmwareSeen() {
        firmwareAnnounced = Array(Set(firmwareAnnounced + firmwareNews.map { "\($0.name) \($0.version)" }))
        UserDefaults.standard.set(firmwareAnnounced, forKey: "firmwareSeen")
    }

    func checkFirmware(quietly: Bool = false) async {
        guard !checkingFirmware else { return }
        checkingFirmware = true
        firmwareTried = Date()
        defer { checkingFirmware = false }
        do {
            let asked = product
            let list = try await FirmwareList.fetch(product: asked, omni: type.omni != nil)
            guard asked == product else { return }
            latest = list; firmwareChecked = Date(); firmwareProblem = nil
            UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: "firmwareList")
            UserDefaults.standard.set(firmwareChecked, forKey: "firmwareChecked")
        } catch { if !quietly { firmwareProblem = "ASUS's list couldn't be read." } }
    }

    private(set) var update: UpdateState?
    private(set) var updating = false
    private var waiting: Set<Int> = []
    private var looked = Date.distantPast

    /// An interrupted update leaves the device in update mode, also after a restart of the Mac or this app.
    func isWaiting(_ t: FirmwareTarget) -> Bool { waiting.contains(t.bootloader) }
    private func lookForWaiting() {
        guard Date().timeIntervalSince(looked) >= 3 else { return }
        looked = Date()
        let now = Set([FirmwareTarget.keyboard, .receiver].filter(USBBench.isWaiting).map(\.bootloader))
        if now != waiting { waiting = now }
    }

    func canUpdate(_ t: FirmwareTarget) -> Bool {
        guard let latest else { return false }
        return t == .keyboard ? FirmwareList.isNewer(latest.keyboard, than: firmware) : FirmwareList.isNewer(latest.receiver, than: receiverFirmware)
    }
    /// Every Omni receiver takes the same file. Of the keyboards, only one model's has been checked.
    func canInstall(_ t: FirmwareTarget) -> Bool { t == .receiver || type.installsFirmware }
    /// Each device is updated on its own: the receiver from its USB port, the keyboard over its cable.
    func canStart(_ t: FirmwareTarget) -> Bool { isWaiting(t) || (canInstall(t) && canUpdate(t) && USBBench.isPluggedIn(t)) }
    func updateSeen() { if !updating { update = nil } }

    /// Only ever called from the button behind the warning.
    func install(_ t: FirmwareTarget) {
        guard !updating, canStart(t) else { return }
        update = .working(t, "Getting the file from ASUS.", nil)
        Task {
            var package: FirmwarePackage?
            defer { package?.remove() }
            let image: FirmwareImage
            do {
                let list = try await FirmwareList.fetch(product: product, omni: true)
                latest = list
                let p = try await FirmwarePackage.download(list)
                package = p
                image = try p.image(for: t, version: t == .keyboard ? list.keyboard : list.receiver)
            } catch is URLError { update = .failed(t, "The file couldn't be downloaded. Nothing was changed."); return
            } catch { update = .failed(t, "ASUS's file isn't what Glowcap expects, so it wasn't used. Nothing was changed."); return }
            // It may have been unplugged during the download.
            guard canStart(t) else { update = .failed(t, "The \(t.name) is no longer plugged in. Nothing was changed."); return }
            await write(image)
        }
    }

    private func write(_ image: FirmwareImage) async {
        let t = image.target
        updating = true
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Updating firmware")
        let result: UpdateFailure? = await withCheckedContinuation { c in
            // The queue every other message goes through, so nothing else is being said meanwhile.
            queue.async { [weak self] in
                let bench = USBBench(t)
                defer { bench.close() }
                do {
                    try FirmwareUpdater(image: image, bench: bench).run { step in
                        let (what, part): (String, Double?) = switch step {
                        case .starting: ("Starting the update.", nil)
                        case .erasing(let p): ("Clearing the old version.", p * 0.3)
                        case .writing(let p): ("Writing \(image.version).", 0.3 + p * 0.7)
                        case .checking: ("Checking what was written.", nil)
                        case .restarting: ("Restarting the \(t.name).", nil)
                        }
                        Task { @MainActor in if self?.updating == true { self?.update = .working(t, what, part) } }
                    }
                    c.resume(returning: nil)
                } catch { c.resume(returning: error as? UpdateFailure ?? .unfinished) }
            }
        }
        ProcessInfo.processInfo.endActivity(awake)
        // Whatever comes next is read from the device again.
        if t == .keyboard { firmware = "" } else { receiverFirmware = "" }
        updating = false
        looked = .distantPast; lookForWaiting()
        switch result {
        case .nothingChanged: update = .failed(t, "The \(t.name) didn't start the update. It still has its old version.")
        case .unfinished: update = .failed(t, "The update stopped partway. Unplug the \(t.name), plug it back in, and choose Finish update.")
        case .didNotReturn: update = .failed(t, "Everything was written, but the \(t.name) hasn't come back. Unplug it and plug it in again.")
        case nil:
            for _ in 0..<10 {
                await refresh(relight: true)
                if !(t == .keyboard ? firmware : receiverFirmware).isEmpty { break }
                try? await Task.sleep(for: .milliseconds(700))
            }
            let now = t == .keyboard ? firmware : receiverFirmware
            update = now == image.version ? .done(t, now) : .failed(t, now.isEmpty ? "The update went through, but the \(t.name) hasn't said which version it has. Unplug it and plug it in again." : "The update ended, but the \(t.name) still says \(now).")
        }
        await refresh(relight: true)
    }

    // MARK: The wheel

    private func heard(_ event: KeyboardEvent) async {
        switch event {
        case .awake: await refresh(relight: true); repaintSoon()
        case .asleep: status = .asleep; lastAsked = Date()
        case .wheelMode(let m): wheel.buttonPressed(m)
        case .wheel(let up): motionPicked = Date(); turn(up ? 1 : -1)
        case .other: await refresh()
        }
    }

    private func turn(_ step: Int) {
        guard status == .ready else { return }
        if wheel.mode == 2, profile.lighting == .myColors {
            // The keyboard dims its own effects; colors drawn by the Mac are ours to dim.
            setBrightness(min(100, max(0, profile.brightness + step * 5)), done: true)
        } else if wheel.isCustom, let action = library.wheelAction {
            switch action {
            case .themes: nextTheme(step)
            case .profiles: spin(to: ((spinTarget ?? active) + step + 6) % 6) { [weak self] in self?.select(profile: $0); self?.wheel.held = true }
            case .effects:
                let all = type.effects.map(Profile.Lighting.effect) + (profile.colors.isEmpty ? [] : [.myColors])
                let now = spinTarget ?? all.firstIndex(of: profile.lighting ?? .myColors) ?? 0
                spin(to: (now + step + all.count) % all.count) { [weak self] in self?.choose(all[$0]) }
            }
        }
    }

    /// A quick spin sends many clicks. Only where it stops goes to the keyboard.
    private var spinTarget: Int?
    private var spinning: Task<Void, Never>?
    private func spin(to target: Int, then act: @escaping @MainActor (Int) -> Void) {
        spinTarget = target
        spinning?.cancel()
        spinning = Task { try? await Task.sleep(for: .milliseconds(180)); if !Task.isCancelled { spinTarget = nil; act(target) } }
    }

    /// Colors that aren't saved as a theme stay in the rotation, so the wheel can't lose them.
    private var looseLook: Theme?
    private func nextTheme(_ step: Int) {
        guard !library.themes.isEmpty else { return }
        if let l = looseLook, library.themes.contains(where: { let t = $0.fitted(to: board); return t.colors == l.colors && t.motion == l.motion }) { looseLook = nil }
        var looks = (looseLook.map { [$0] } ?? []) + library.themes
        var now = looks.firstIndex(where: isShowing)
        if now == nil, spinTarget == nil {
            if profile.lighting == .myColors, !profile.colors.isEmpty {
                looseLook = Theme(name: "Unsaved", colors: profile.colors, motion: profile.motion, board: board.id)
                looks = [looseLook!] + library.themes
                now = 0
            } else { now = step > 0 ? -1 : looks.count }
        }
        let shown = looks
        spin(to: ((spinTarget ?? now ?? 0) + step + looks.count) % looks.count) { [weak self] in self?.apply(theme: shown[$0]) }
    }

    /// True while the wheel switches things but macOS won't let Glowcap stop it scrolling as well.
    private(set) var wheelAlsoScrolls = false
    private func filterWheel() {
        let want = library.wheelAction != nil && type.hasWheel && !quitting
        // Only in custom mode, so nothing sits between a mouse and the Mac the rest of the time.
        let ok = !want || WheelFilter.allowed
        filter.set(want && ok && wheel.isCustom && status == .ready)
        if wheelAlsoScrolls == ok { wheelAlsoScrolls = !ok }
    }
    func stopScrolling() { WheelFilter.ask() }

    func setWheel(_ action: WheelAction?) {
        library.wheelAction = action
        if action == nil { wheel.held = false }
        store()
        if action == .themes, library.themes.isEmpty { message = "The wheel will switch between your saved themes. Save one first: click Themes, then Save as theme." }
    }

    // MARK: Editing

    private func remember() {
        history.append(Snapshot(index: active, profile: profile))
        if history.count > 100 { history.removeFirst() }
    }

    private func edit(_ change: (inout Profile) -> Void) {
        change(&library.profiles[active])
        unsaved.insert(active)
        storeSoon()
    }

    /// First time someone paints, start from every light off rather than from a guess.
    private func useMyColors() -> Bool {
        guard profile.lighting != .myColors else { return false }
        edit { $0.lighting = .myColors }
        return true
    }

    func beginStroke() { remember() }

    func paint(_ ids: Set<String>, with color: RGB? = nil) {
        let c = color ?? brush
        let fresh = useMyColors()
        edit { p in ids.forEach { p.colors[$0] = c } }
        dirtyKeys.formUnion(fresh ? Set(board.byID.keys) : ids)
        flushPaint()
    }

    func use(color: RGB) {
        brush = color
        if !type.canPaint { if case .effect = profile.lighting { choose(profile.lighting!) } }
        else if tool == .select { remember(); paint(selection, with: color) }
    }

    /// Everything someone needs to add or fix a model. No serial number, and nothing about the person.
    var report: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion, app = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        func hex(_ n: Int) -> String { String(format: "0B05:%04X", n) }
        var lines = ["Glowcap \(app), macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"]
        if let u = unknown { lines += ["Not on the list: \(u.name) (\(hex(u.product)))"] + u.interfaces }
        else if !unknownPaired.isEmpty { lines += ["Paired with the receiver, not on the list: " + unknownPaired.map(hex).joined(separator: ", ")] }
        else {
            let plugged = keyboard.product
            lines += ["\(type.name) (\(plugged.map(hex) ?? "not connected")), \(kind == .cable ? "cable" : "receiver"), \(board.isISO ? "European" : "American") shape",
                      "Firmware: \(firmware.isEmpty ? "not known" : firmware)" + (isMute ? ", doesn't answer" : "")]
            if let plugged { lines += UnknownKeyboard.interfaces(of: plugged) }
        }
        return lines.joined(separator: "\n")
    }

    func apply(group: Set<String>) {
        if tool == .paint { remember(); paint(group) } else { selection = group }
    }

    func choose(_ lighting: Profile.Lighting) {
        remember()
        edit { $0.lighting = lighting; if case .effect = lighting { $0.effectColor = brush } }
        if lighting == .myColors { repaintAll(); Task { await keepLights() } } else { Task { await sendEffect() } }
    }

    func setBrightness(_ value: Int, done: Bool) {
        edit { $0.brightness = value }
        if profile.lighting == .myColors { repaintAll() } else if done { Task { await sendEffect() } }
    }

    func assign(_ job: Job?) {
        let ids = Set(selectedKeys.filter { $0.code != nil }.map(\.id))
        guard !ids.isEmpty else { message = "That key can't be changed."; return }
        remember()
        let before = profile.jobs
        edit { $0.give(job, to: ids) }
        guard status == .ready else { return }
        Task { 
            guard await !sendJobs(ids) else { return }
            // Asleep is fine: unsaved changes are sent again when it wakes.
            await refresh()
            if status == .ready { edit { $0.jobs = before } }
         }
    }

    func resetAllJobs() {
        let ids = Set(profile.jobs.keys)
        guard !ids.isEmpty else { return }
        remember()
        edit { $0.give(nil, to: ids) }
        Task { await sendJobs(ids) }
    }

    func undo() {
        guard let last = history.popLast() else { return }
        if last.index != active { select(profile: last.index) }
        let now = library.profiles[last.index]
        library.profiles[last.index] = last.profile
        // Keys that lose their job by undoing have to be sent as resets too.
        library.profiles[last.index].resets = now.changedKeys.union(last.profile.resets ?? []).subtracting(last.profile.jobs.keys)
        unsaved.insert(last.index)
        guard last.index == active else { return }
        let changed = Set(now.jobs.keys).union(last.profile.jobs.keys).filter { now.jobs[$0] != last.profile.jobs[$0] }
        Task {
            if !changed.isEmpty { await sendJobs(changed) }
            if last.profile.lighting == .myColors { repaintAll() } else if now.lighting != last.profile.lighting || now.brightness != last.profile.brightness { await sendEffect() }
        }
    }

    // MARK: Profiles, saving, settings

    func select(profile n: Int) {
        guard n != active else { return }
        active = n
        wheel.held = false
        motionPicked = Date()
        Task {
            do { try await run { try $0.exchange(.selectProfile(UInt8(n))) }; await refresh(relight: true) } catch { report(error) }
        }
    }

    func rename(profile n: Int, to name: String) {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        library.profiles[n].name = String(t.prefix(24))
        store()
    }

    /// Writes the active profile to the keyboard's own memory and a copy to this Mac.
    func save() {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            // Send every key change again first, so what gets saved is what the window shows.
            guard await sendJobs(profile.changedKeys) else { return }
            do {
                try await run { try $0.exchange(.save, timeout: 2) }
                unsaved.remove(active)
                library.profiles[active].resets = nil
                store()
                if profile.lighting == .myColors { repaintAll() }
            } catch { report(error) }
        }
    }

    private var pendingStore: Task<Void, Never>?
    private func storeSoon() {
        pendingStore?.cancel()
        pendingStore = Task { try? await Task.sleep(for: .seconds(1)); if !Task.isCancelled { store() } }
    }

    /// Keeps unsaved work on the Mac and gives the lights back to the keyboard.
    func quit() {
        quitting = true
        store()
        guard status == .ready, profile.lighting == .myColors else { return }
        let p = profile
        try? queue.sync { try keyboard.stopDrawing(brightness: p.brightness, color: p.effectColor) }
    }

    private func store() {
        do { try library.write() } catch { message = "Your profiles couldn't be saved on this Mac: \(error.localizedDescription)" }
    }

    func setSleep(_ value: UInt8) {
        Task {
            do { try await run { try $0.exchange(.sleepAfter(value)) }; sleep = value; unsaved.insert(active); storeSoon() } catch { report(error) }
        }
    }

    func setBatteryAlert(_ percent: Int) {
        library.batteryAlert = percent
        alerted = false
        store()
        guard percent > 0 else { return }
        Task {
            let allowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
            // The level may have changed while macOS was asking.
            guard library.batteryAlert == percent else { return }
            guard allowed else {
                library.batteryAlert = 0
                store()
                message = "macOS is blocking Glowcap's notifications, so the battery alert is off. Allow them in System Settings, Notifications, Glowcap, then set the alert again."
                return
            }
            checkBattery()
            // Shows that notifications get through, without waiting for a low battery.
            if !alerted { notify("Battery alert is on", "You'll hear from Glowcap when the keyboard drops to \(percent)%.") }
        }
    }

    private func checkBattery() {
        guard let battery, library.batteryAlert > 0 else { return }
        if charging || battery > library.batteryAlert { alerted = false; return }
        guard !alerted else { return }
        alerted = true
        notify("Keyboard battery is at \(battery)%", "Plug it in soon.")
    }

    private func notify(_ title: String, _ body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "battery", content: c, trigger: nil))
    }

    // MARK: Themes and backups

    func saveTheme(named name: String) {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        library.themes.append(Theme(name: t, colors: profile.colors, motion: profile.motion, board: board.id == Board.scopeII96.id ? nil : board.id))
        store()
    }

    func apply(theme: Theme) {
        guard type.canPaint else { return }
        remember()
        let theme = theme.fitted(to: board)
        edit { $0.colors = theme.colors; $0.motion = theme.motion; $0.lighting = .myColors }
        repaintAll()
        startMotion()
        Task { await keepLights() }
    }

    func addStarters() { _ = library.add(library.missingStarters); store() }

    func rename(theme: Theme, to name: String) {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let i = library.themes.firstIndex(where: { $0.id == theme.id }) else { return }
        library.themes[i].name = t
        store()
    }

    /// True when the keyboard is showing exactly this theme.
    func isShowing(_ theme: Theme) -> Bool {
        guard profile.lighting == .myColors else { return false }
        let t = theme.fitted(to: board)
        return profile.colors == t.colors && profile.motion == t.motion
    }

    func export(themes: [Theme], named name: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-") + ".json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try ThemeFile.data(themes).write(to: url, options: .atomic) } catch { message = "The theme couldn't be exported: \(error.localizedDescription)" }
    }

    func importThemes() {
        let panel = NSOpenPanel()
        panel.message = "Choose Glowcap, iCUE (.cueprofile) or Razer (.ChromaEffects) themes"
        panel.allowedContentTypes = [.json] + ThemeImport.extensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        importThemes(from: panel.urls)
    }

    func importThemes(from urls: [URL]) {
        var found: [Theme] = [], foreign: [ImportedTheme] = [], bad: [String] = []
        for url in urls {
            do {
                let data = try Data(contentsOf: url)
                if let ours = try? ThemeFile.read(data), !ours.isEmpty { found += ours; continue }
                foreign += try ThemeImport.read(data, fileName: url.deletingPathExtension().lastPathComponent)
            } catch { bad.append("\(url.lastPathComponent) couldn't be imported: \((error as? ThemeImport.Problem ?? .notATheme).localizedDescription).") }
        }
        let added = library.add(found + foreign.map(\.theme)), all = found.count + foreign.count
        if added > 0 { store() }
        var lines = bad
        if added == 0, all > 0 { lines.append("You already have \(all == 1 ? "that theme" : "those themes").") } else { lines += ThemeImport.summary(foreign) }
        if !lines.isEmpty { message = lines.joined(separator: "\n\n") }
    }

    func delete(theme: Theme) { library.themes.removeAll { $0.id == theme.id }; store() }

    func exportBackup() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Keyboard backup.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try library.write(to: url) } catch { message = error.localizedDescription }
    }

    func importBackup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let old = profile.jobs
            library = try Library.load(from: url)
            library.shelves = library.shelves?.mapValues { var s = $0; s.unsaved = Set(0..<6); return s }
            // The backup may have been made with another keyboard in the window.
            library.use(model: type.id)
            _ = library.addStartersOnce()
            history = []
            unsaved = Set(0..<6)
            store()
            Task {
                await sendJobs(Set(old.keys).union(profile.jobs.keys))
                if profile.lighting == .myColors { repaintAll() } else { await sendEffect() }
            }
        } catch { message = "That file isn't a Glowcap backup." }
    }
}
