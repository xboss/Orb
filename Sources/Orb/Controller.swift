#if os(macOS)
import AppKit
import SwiftUI
import CoreGraphics
import OrbCore

final class Controller: ObservableObject {
    enum Mode: String { case idle = "已停用", probe = "校准中", trial = "试运行", active = "运行中" }
    @Published var config = Configuration()
    @Published var candidates: [Candidate] = []
    @Published private(set) var discoveryReport = ""
    @Published var selectedID: UInt64 = 0
    @Published private(set) var mode: Mode = .idle
    @Published private(set) var status = "请连接 SlimBlade Pro 并刷新设备。"
    @Published private(set) var listenGranted = false
    @Published private(set) var postGranted = false
    @Published private(set) var hotkeyReady = false
    @Published private(set) var seenButtons = Set<Int>()
    @Published private(set) var seenX = false
    @Published private(set) var seenY = false
    @Published private(set) var seenWheel = false
    @Published private(set) var lastButton = "—"
    @Published private(set) var lastOutput = "—"
    @Published private(set) var learnedPositions = Set<Position>()
    @Published private(set) var learning: Position?
    @Published private(set) var secondsLeft = 0
    private var calibratedID: UInt64?
    private var calibration = ButtonCalibration()
    private var runtimePressed = Set<Int>()
    private var deviceHasWheel = false
    private var activeConfig = Configuration()
    private let catalog = HIDCatalog()
    private let hid = HIDSession()
    private let emitter = Emitter()
    private var hotkey: EmergencyHotKey?
    private var pointer = PointerEngine()
    private var scroll = ScrollEngine()
    private var buttons = ButtonEngine()
    private var scrollTimer: Timer?
    private var healthTimer: Timer?
    private var trialTimer: Timer?
    private var trialDeadline = 0.0
    private var lastScrollTime = 0.0
    private var observers: [NSObjectProtocol] = []
    private var displayObserver: NSObjectProtocol?
    private var configLoadFailed = false
    var onModeChange: (() -> Void)?
    var isRunning: Bool { mode == .active || mode == .trial }
    var candidate: Candidate? { candidates.first { $0.id == selectedID } }
    var hasCalibration: Bool {
        guard let candidate, calibratedID == selectedID, deviceHasWheel else { return false }
        return calibration.matches(config.buttons) && Set(calibration.mapping.values).isSubset(of: Set(candidate.usages))
    }
    var canStart: Bool {
        mode == .idle && !configLoadFailed && listenGranted && postGranted && hotkeyReady && hasCalibration
    }
    func displayedUsage(_ binding: ButtonBinding) -> Int {
        if mode == .probe { return calibration.mapping[binding.position] ?? binding.usage }
        return binding.usage
    }
    static var configURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Orb/config.json")
    }
    init() {
        load()
        hid.onFrame = { [weak self] f, t in self?.receive(f, at: t) }
        hid.onFailure = { [weak self] message in self?.stop(message) }
        emitter.onTrace = { [weak self] message in
            self?.lastOutput = message
            print("[Orb] output \(message)")
        }
        emitter.onFailure = { [weak self] in
            DispatchQueue.main.async { self?.stop("事件生成或光标移动失败，已释放设备。") }
        }
        hotkey = EmergencyHotKey { [weak self] in self?.stop("紧急停用：已释放设备。") }
        hotkeyReady = hotkey?.ready == true
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.screensDidSleepNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.stop("系统休眠或会话切换，已释放设备；唤醒后需手动重新启用。")
            })
        }
        observers.append(nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refreshPermissions(); self?.refreshDevices()
        })
        displayObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                  object: nil, queue: .main) { [weak self] _ in
            self?.emitter.refreshDisplays()
        }
        refreshPermissions()
        refreshDevices()
    }
    deinit {
        for o in observers { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        if let o = displayObserver { NotificationCenter.default.removeObserver(o) }
        scrollTimer?.invalidate(); trialTimer?.invalidate(); healthTimer?.invalidate(); hid.close()
    }
    private func setMode(_ m: Mode) { mode = m; onModeChange?() }
    func refreshPermissions() {
        listenGranted = Permissions.canListen; postGranted = Permissions.canPost
        if isRunning && (!listenGranted || !postGranted) { stop("权限失效，已释放设备。") }
    }
    func requestListen() { Permissions.requestListen(); refreshPermissions() }
    func requestPost() { Permissions.requestPost(); refreshPermissions() }
    func refreshDevices() {
        guard mode == .idle else { return }
        let old = selectedID
        candidates = catalog.scan()
        discoveryReport = catalog.report
        selectedID = candidates.contains { $0.id == old } ? old : (candidates.first?.id ?? 0)
        if old != selectedID || !hasCalibration { restoreCalibration() }
        if configLoadFailed { return }
        if candidates.isEmpty {
            status = "未发现符合安全条件的 Kensington 鼠标接口。请复制设备诊断；检查连接、权限及 KensingtonWorks。"
        } else if hasCalibration {
            status = "设备已校准，可以直接启用 Orb，无需重新学习。"
        } else { status = "当前设备没有可安全恢复的校准记录，请校准一次。" }
    }
    func copyDiscoveryReport() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(discoveryReport, forType: .string)
    }
    func select(_ id: UInt64) {
        guard mode == .idle, id != selectedID else { return }
        selectedID = id; restoreCalibration()
        status = hasCalibration ? "已恢复当前设备的校准。" : "请校准当前设备。"
    }
    private func restoreCalibration() {
        clearCalibration()
        guard !configLoadFailed, let candidate,
              let restored = DeviceCalibration.matching(config.calibrations ?? [], identity: candidate.identity,
                 connected: candidates.map(\.identity), availableUsages: candidate.usages) else { return }
        config.applyCalibration(restored)
        activateCalibration(restored, id: candidate.id)
    }
    private func activateCalibration(_ value: ButtonCalibration, id: UInt64) {
        calibration = value; calibratedID = id; deviceHasWheel = true
        seenX = true; seenY = true; seenWheel = true
        seenButtons = Set(value.mapping.values); learnedPositions = Set(value.mapping.keys)
        learning = nil
    }
    private func clearCalibration() {
        calibratedID = nil; calibration = ButtonCalibration(); learnedPositions.removeAll(); deviceHasWheel = false
        seenButtons.removeAll(); seenX = false; seenY = false; seenWheel = false; lastButton = "—"; lastOutput = "—"; learning = nil
    }
    func beginProbe() {
        guard mode == .idle, let candidate else { return }
        refreshPermissions()
        guard listenGranted else { status = "请先授予输入监控权限。"; return }
        clearCalibration()
        do {
            try hid.open(candidate, exclusive: false)
            setMode(.probe)
            status = "普通输入仍由 macOS 处理。请用触控板操作界面，依次学习四键、滚球 X/Y、扭转滚动。"
        } catch { restoreCalibration(); status = error.localizedDescription }
    }
    func learn(_ position: Position) {
        guard mode == .probe else { return }
        guard calibration.begin(position) else { status = "请先释放轨迹球所有按键，再用触控板点击学习。"; return }
        learning = position
        status = "请按下轨迹球的\(position.title)物理按键，然后释放。"
    }
    func finishProbe() {
        guard mode == .probe, let candidate else { return }
        guard let record = DeviceCalibration(identity: candidate.identity, calibration: calibration,
                   availableUsages: candidate.usages, observedMotionAndWheel: seenX && seenY && seenWheel) else {
            status = "校准未完成：必须逐个学习并释放四个不同物理按键，同时检测 X/Y 移动和扭转滚动。"; return
        }
        // Commit hardware mapping and proof together, not piecemeal while learning.
        var next = config
        next.applyCalibration(calibration)
        let unique = candidates.filter { $0.identity == candidate.identity }.count == 1
        next.rememberCalibration(record, unambiguous: unique)
        do { try saveToDisk(next) } catch { status = error.localizedDescription; return }
        config = next
        activateCalibration(calibration, id: candidate.id)
        hid.close(); learning = nil; setMode(.idle)
        status = unique ? "校准成功并已自动保存。以后重新启动无需校准。" :
            "校准成功，但有多个无法区分的相同接口；仅本次连接有效。"
    }
    func start() {
        guard mode == .idle else { return }
        refreshPermissions()
        guard canStart, let candidate, deviceHasWheel else {
            status = "启用前需完成设备校准、权限授权及紧急快捷键注册。"; return
        }
        do {
            try config.validate()
            try saveToDisk()
            activeConfig = config
            runtimePressed.removeAll(); lastOutput = "—"
            pointer.reset(); scroll.reset(); buttons = ButtonEngine(); emitter.reset(); emitter.refreshDisplays()
            try hid.open(candidate, exclusive: true)
            trialDeadline = ProcessInfo.processInfo.systemUptime + 20
            secondsLeft = 20
            setMode(.trial)
            status = "试运行：请验证光标、点击和滚动，20 秒内确认，否则自动释放。⌃⌥⌘Esc 可立即停用。"
            let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.checkTrial() }
            trialTimer = timer; RunLoop.main.add(timer, forMode: .common)
            let health = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.refreshPermissions() }
            healthTimer = health; RunLoop.main.add(health, forMode: .common)
        } catch { status = error.localizedDescription; hid.close() }
    }
    private func checkTrial() {
        guard mode == .trial else { return }
        secondsLeft = max(0, Int(ceil(trialDeadline - ProcessInfo.processInfo.systemUptime)))
        if secondsLeft == 0 { stop("试运行超时，已自动释放设备。") }
    }
    func confirmTrial() {
        guard mode == .trial else { return }
        trialTimer?.invalidate(); trialTimer = nil; secondsLeft = 0
        setMode(.active); status = "Orb 正在增强当前轨迹球。⌃⌥⌘Esc 随时停用。"
    }
    func stop(_ reason: String = "已停用，设备恢复 macOS 原生处理。") {
        let wasProbe = mode == .probe
        let wasRunning = isRunning
        trialTimer?.invalidate(); trialTimer = nil; secondsLeft = 0
        healthTimer?.invalidate(); healthTimer = nil
        stopScrollTimer(); pointer.reset(); scroll.reset()
        // Release synthetic buttons while we still own the physical HID interface.
        if wasRunning { for output in buttons.releaseAll() { emitter.send(output) } }
        hid.close(); emitter.reset(); runtimePressed.removeAll(); learning = nil
        if wasProbe { restoreCalibration() }
        setMode(.idle); status = reason
    }
    private func receive(_ f: InputFrame, at time: Double) {
        if mode == .probe {
            if f.motion.x != 0 && !seenX { seenX = true }
            if f.motion.y != 0 && !seenY { seenY = true }
            if !f.wheel.isZero && !seenWheel { seenWheel = true }
            for (usage, down) in f.buttons {
                if down && !calibration.pressed.contains(usage) {
                    seenButtons.insert(usage); lastButton = "HID \(usage) down"
                    print("[Orb] probe HID \(usage) down")
                }
                if let result = calibration.change(usage: usage, down: down) {
                    switch result {
                    case let .learned(position, id):
                        learnedPositions.insert(position); learning = nil
                        status = "\(position.title)已确认 HID \(id)。请学习其余物理键。"
                    case let .retry(message): status = message
                    }
                }
            }
            return
        }
        guard isRunning else { return }
        if f.buttons.contains(where: { $0.down }) {
            scroll.reset(); stopScrollTimer()
        }
        let oldPrecise = buttons.precision, oldTrack = buttons.trackScroll
        // Apply down transitions before movement and release transitions afterward.
        // This preserves the final motion of a drag and the first motion of a hold.
        for (usage, down) in f.buttons where down {
            if runtimePressed.insert(usage).inserted {
                let binding = activeConfig.buttons.first { $0.usage == usage }
                lastButton = "HID \(usage) → \(binding?.position.title ?? "未映射") / \(binding?.action.rawValue ?? "passThrough")"
                lastOutput = "—"
                print("[Orb] input \(lastButton)")
            }
            for output in buttons.change(usage: usage, down: true, bindings: activeConfig.buttons) { emitter.send(output) }
        }
        if oldPrecise != buttons.precision || oldTrack != buttons.trackScroll { pointer.reset() }
        if !f.motion.isZero {
            if buttons.trackScroll {
                let g = activeConfig.scroll.ballScrollGain * (buttons.precision ? activeConfig.pointer.precisionGain : 1)
                enqueueScroll(Delta(-f.motion.x*g, -f.motion.y*g))
            } else {
                let output = pointer.move(f.motion, at: time, settings: activeConfig.pointer, precise: buttons.precision)
                emitter.move(output, held: buttons.heldMouseButtons)
            }
        }
        if !f.wheel.isZero {
            let g = activeConfig.scroll.pixelsPerTick * (buttons.precision ? activeConfig.pointer.precisionGain : 1)
            enqueueScroll(Delta(-f.wheel.x*g, f.wheel.y*g))
        }
        let beforePrecise = buttons.precision, beforeTrack = buttons.trackScroll
        for (usage, down) in f.buttons where !down {
            runtimePressed.remove(usage)
            for output in buttons.change(usage: usage, down: false, bindings: activeConfig.buttons) { emitter.send(output) }
        }
        if beforePrecise != buttons.precision || beforeTrack != buttons.trackScroll { pointer.reset() }
    }
    private func enqueueScroll(_ d: Delta) {
        let s = activeConfig.scroll
        let adjusted = Delta(s.reverseHorizontal ? -d.x : d.x, s.reverseVertical ? -d.y : d.y)
        scroll.push(adjusted)
        if !s.smooth { emitter.scroll(scroll.step(dt: 1, tau: 0, smooth: false)); return }
        guard scrollTimer == nil else { return }
        lastScrollTime = ProcessInfo.processInfo.systemUptime
        let t = Timer(timeInterval: 1/120.0, repeats: true) { [weak self] _ in self?.tickScroll() }
        scrollTimer = t; RunLoop.main.add(t, forMode: .common)
    }
    private func tickScroll() {
        guard isRunning else { stopScrollTimer(); return }
        let now = ProcessInfo.processInfo.systemUptime
        let dt = now - lastScrollTime; lastScrollTime = now
        if dt > 0.25 { scroll.reset(); stopScrollTimer(); return }
        emitter.scroll(scroll.step(dt: dt, tau: activeConfig.scroll.smoothMilliseconds/1000, smooth: true))
        if !scroll.isActive { stopScrollTimer() }
    }
    private func stopScrollTimer() { scrollTimer?.invalidate(); scrollTimer = nil }
    func testShortcut(_ action: Action, custom: String) {
        guard mode == .idle, Permissions.canPost else { return }
        guard let text = action == .customShortcut ? custom : action.shortcut else { return }
        do {
            let shortcut = try Shortcut.parse(text)
            emitter.send(.shortcut(shortcut))
        } catch { status = error.localizedDescription }
    }
    func resetDefaults() {
        guard mode == .idle else { return }
        let hadCalibration = hasCalibration
        config.resetPreferences(); configLoadFailed = false
        if hadCalibration { config.applyCalibration(calibration) }
        else { restoreCalibration() }
        do {
            try saveToDisk()
            status = hasCalibration ? "已恢复并保存默认设置，保留硬件校准。" : "已恢复并保存默认设置；当前设备尚未校准。"
        } catch { status = error.localizedDescription }
    }
    private func load() {
        let url = Self.configURL
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let decoded = try JSONDecoder().decode(Configuration.self, from: Data(contentsOf: url))
            try decoded.validate(); config = decoded
        } catch { configLoadFailed = true; status = "配置无效，未覆盖原文件：\(error.localizedDescription)。请恢复默认值或修复配置后重启。" }
    }
    private func saveToDisk(_ value: Configuration? = nil) throws {
        let value = value ?? config
        guard !configLoadFailed else { throw ConfigError("原配置加载失败，请先恢复默认值或修复后重启。") }
        try value.validate()
        let url = Self.configURL
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }
    func save() {
        guard mode == .idle else { return }
        do { try saveToDisk(); status = "设置已保存。" } catch { status = error.localizedDescription }
    }
    func revealConfig() {
        if FileManager.default.fileExists(atPath: Self.configURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([Self.configURL])
        } else { status = "请先保存配置文件。" }
    }
}
#endif
