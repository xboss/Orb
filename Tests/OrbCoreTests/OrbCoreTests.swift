import XCTest
@testable import OrbCore

final class OrbCoreTests: XCTestCase {
    func testDefaultsAndJSONRoundTrip() throws {
        let config = Configuration()
        try config.validate()
        XCTAssertEqual(try JSONDecoder().decode(Configuration.self, from: JSONEncoder().encode(config)), config)
    }
    func testDuplicateHIDRejected() {
        var c = Configuration(); c.buttons[0].usage = c.buttons[1].usage
        XCTAssertThrowsError(try c.validate())
    }
    func testInvalidParametersRejected() {
        var c = Configuration(); c.pointer.lowGain = .nan
        XCTAssertThrowsError(try c.validate())
        c.pointer.lowGain = 3; c.pointer.highGain = 1
        XCTAssertThrowsError(try c.validate())
    }
    func testShortcutParsing() throws {
        let s = try Shortcut.parse(" CTRL + Left ")
        XCTAssertEqual(s.keyCode, 123); XCTAssertEqual(s.modifiers, [.control])
        let custom = try Shortcut.parse("cmd+shift+a")
        XCTAssertEqual(custom.keyCode, 0); XCTAssertEqual(custom.modifiers, [.command, .shift])
    }
    func testInvalidAndEmergencyShortcutsRejected() {
        for text in ["", "cmd+", "cmd+cmd+a", "hyper+k", "ctrl+option+cmd+esc", "a+b"] {
            XCTAssertThrowsError(try Shortcut.parse(text), text)
        }
    }
    func testAllPresetShortcutsParse() throws {
        for action in Action.allCases { if let shortcut = action.shortcut { _ = try Shortcut.parse(shortcut) } }
    }
    func testPointerGainMonotoneBounded() {
        let s = PointerSettings()
        let values = stride(from: 0.0, through: 10000.0, by: 10).map { PointerEngine.gain(speed: $0, settings: s) }
        XCTAssertEqual(values.first!, s.lowGain, accuracy: 1e-9)
        XCTAssertTrue(values.allSatisfy { $0 >= s.lowGain && $0 <= s.highGain })
        for (a,b) in zip(values, values.dropFirst()) { XCTAssertLessThanOrEqual(a,b) }
    }
    func testPointerSubpixelAccumulates() {
        var engine = PointerEngine(), s = PointerSettings(); s.acceleration = false; s.lowGain = 0.1
        var total = 0.0
        for i in 0..<10 { total += engine.move(Delta(1,0), at: Double(i)*0.01, settings: s, precise: false).x }
        XCTAssertEqual(total, 1)
    }
    func testPrecisionIgnoresAcceleration() {
        var engine = PointerEngine(), s = PointerSettings(); s.lowGain = 1; s.precisionGain = 0.25
        XCTAssertEqual(engine.move(Delta(100,-100), at: 1, settings: s, precise: true), Delta(25,-25))
    }
    func testScrollConservesDistance() {
        var scroll = ScrollEngine(); scroll.push(Delta(-24,120)); var sum = Delta()
        for _ in 0..<300 {
            let d = scroll.step(dt: 1/120.0, tau: 0.035, smooth: true); sum.x += d.x; sum.y += d.y
        }
        XCTAssertEqual(sum, Delta(-24,120)); XCTAssertFalse(scroll.isActive)
    }
    func testScrollReverseCancelsPending() {
        var scroll = ScrollEngine(); scroll.push(Delta(0,100)); _ = scroll.step(dt: 0.01, tau: 0.05, smooth: true)
        scroll.push(Delta(0,-12))
        XCTAssertEqual(scroll.step(dt: 1, tau: 0, smooth: false), Delta(0,-12))
    }
    func testScrollFractionRetained() {
        var scroll = ScrollEngine()
        for _ in 0..<4 { scroll.push(Delta(0,0.2)); XCTAssertEqual(scroll.step(dt: 0.01,tau: 0,smooth: false), Delta()) }
        scroll.push(Delta(0,0.2)); XCTAssertEqual(scroll.step(dt: 0.01,tau: 0,smooth: false), Delta(0,1))
    }
    func testButtonDownUpAndDuplicate() {
        let c = Configuration(); var engine = ButtonEngine()
        XCTAssertEqual(engine.change(usage: 1, down: true, bindings: c.buttons), [.mouseDown(0)])
        XCTAssertEqual(engine.change(usage: 1, down: true, bindings: c.buttons), [])
        XCTAssertEqual(engine.change(usage: 1, down: false, bindings: c.buttons), [.mouseUp(0)])
        XCTAssertEqual(engine.change(usage: 1, down: false, bindings: c.buttons), [])
    }
    func testShortcutOnlyFiresOnDown() throws {
        let c = Configuration(); var engine = ButtonEngine()
        XCTAssertEqual(engine.change(usage: 3, down: true, bindings: c.buttons), [.shortcut(try Shortcut.parse("ctrl+left"))])
        XCTAssertEqual(engine.change(usage: 3, down: false, bindings: c.buttons), [])
    }
    func testPrecisionAndScrollHold() {
        var c = Configuration(); c.buttons[0].action = .precision; c.buttons[1].action = .trackScroll
        var engine = ButtonEngine()
        _ = engine.change(usage: 3, down: true, bindings: c.buttons); XCTAssertTrue(engine.precision)
        _ = engine.change(usage: 4, down: true, bindings: c.buttons); XCTAssertTrue(engine.trackScroll)
        _ = engine.change(usage: 3, down: false, bindings: c.buttons); XCTAssertFalse(engine.precision); XCTAssertTrue(engine.trackScroll)
        _ = engine.releaseAll(); XCTAssertFalse(engine.trackScroll)
    }
    func testTwoMappingsToSameMouseButton() {
        var c = Configuration(); c.buttons[0].action = .leftClick
        var engine = ButtonEngine()
        XCTAssertEqual(engine.change(usage: 1, down: true, bindings: c.buttons), [.mouseDown(0)])
        XCTAssertEqual(engine.change(usage: 3, down: true, bindings: c.buttons), [])
        XCTAssertEqual(engine.change(usage: 1, down: false, bindings: c.buttons), [])
        XCTAssertEqual(engine.releaseAll(), [.mouseUp(0)])
        XCTAssertEqual(engine.releaseAll(), [])
    }
    func testUnknownButtonPreservedAndDisabledNotEmitted() {
        var c = Configuration(); c.buttons[0].action = .disabled
        var engine = ButtonEngine()
        XCTAssertEqual(engine.change(usage: 3, down: true, bindings: c.buttons), [])
        XCTAssertEqual(engine.change(usage: 5, down: true, bindings: c.buttons), [.mouseDown(4)])
        XCTAssertEqual(engine.releaseAll(), [.mouseUp(4)])
    }
    func testInputFrameRelativeAxesAndButton() {
        var f = InputFrame(timestamp: 123)
        f.add(page: 1, usage: 0x30, value: 10, relative: true)
        f.add(page: 1, usage: 0x31, value: -5, relative: true)
        f.add(page: 1, usage: 0x31, value: 999, relative: false)
        f.add(page: 1, usage: 0x38, value: 1, relative: true)
        f.add(page: 0x0c, usage: 0x0238, value: -2, relative: true)
        f.add(page: 9, usage: 4, value: 1, relative: false)
        f.add(page: 7, usage: 4, value: 1, relative: false)
        XCTAssertEqual(f.motion, Delta(10,-5)); XCTAssertEqual(f.wheel, Delta(-2,1))
        XCTAssertEqual(f.buttons.count, 1); XCTAssertEqual(f.buttons.first?.usage,4)
    }
}

extension OrbCoreTests {
    func testCalibrationRequiresEachPhysicalPosition() {
        var c = ButtonCalibration()
        XCTAssertFalse(c.matches(Configuration().buttons))
        for binding in Configuration().buttons {
            XCTAssertTrue(c.begin(binding.position))
            XCTAssertNil(c.change(usage: binding.usage, down: true))
            XCTAssertNil(c.change(usage: binding.usage, down: true))
            XCTAssertEqual(c.change(usage: binding.usage, down: false), .learned(binding.position, binding.usage))
        }
        XCTAssertTrue(c.matches(Configuration().buttons))
        var swapped = Configuration()
        swapped.buttons.swapAt(0, 1)
        XCTAssertTrue(c.matches(swapped.buttons))
        let u = swapped.buttons[0].usage
        swapped.buttons[0].usage = swapped.buttons[1].usage
        swapped.buttons[1].usage = u
        XCTAssertFalse(c.matches(swapped.buttons))
    }
    func testCalibrationRejectsDuplicateAndMultipleButtons() {
        var c = ButtonCalibration()
        XCTAssertTrue(c.begin(.topLeft))
        _ = c.change(usage: 1, down: true)
        XCTAssertEqual(c.change(usage: 1, down: false), .learned(.topLeft, 1))
        XCTAssertTrue(c.begin(.topRight))
        _ = c.change(usage: 1, down: true)
        guard case .retry? = c.change(usage: 1, down: false) else { return XCTFail("Duplicate HID must be rejected") }
        _ = c.change(usage: 2, down: true)
        XCTAssertFalse(c.begin(.bottomLeft))
        _ = c.change(usage: 3, down: true)
        XCTAssertNil(c.change(usage: 2, down: false))
        guard case .retry? = c.change(usage: 3, down: false) else { return XCTFail("Multi-button press must be rejected") }
        XCTAssertEqual(c.mapping, [.topLeft: 1])
        _ = c.change(usage: 2, down: true)
        XCTAssertEqual(c.change(usage: 2, down: false), .learned(.topRight, 2))
    }
    func testSpaceShortcutHasCompleteControlEdges() throws {
        for (key, code) in [("left", UInt16(123)), ("right", UInt16(124))] {
            let s = try Shortcut.parse("ctrl+\(key)")
            XCTAssertTrue(s.isArrow)
            let e = s.edges()
            XCTAssertEqual(e.map(\.keyCode), [59, code, code, 59])
            XCTAssertEqual(e.map(\.down), [true, true, false, false])
            XCTAssertEqual(e.map(\.modifier), [true, false, false, true])
            XCTAssertEqual(e.map(\.modifiers), [[.control], [.control], [.control], []])
        }
    }
    func testShortcutNeverReleasesAlreadyHeldModifier() throws {
        let s = try Shortcut.parse("cmd+shift+a")
        let e = s.edges(alreadyHeld: [.command])
        XCTAssertEqual(e.map(\.keyCode), [56, 0, 0, 56])
        XCTAssertEqual(e.last?.modifiers, [.command])
        XCTAssertFalse(s.isArrow)
    }
}

extension OrbCoreTests {
    private func testDevice(transport: String = "USB", serial: String = "", layout: [String] = ["X", "Y", "Wheel", "Buttons"]) -> DeviceIdentity {
        DeviceIdentity(vendor: 0x047d, product: 1234, name: "SlimBlade Pro", transport: transport, serial: serial, inputLayout: layout)
    }
    private func learnedCalibration() throws -> ButtonCalibration {
        // Non-default hardware mapping is essential for testing reset behavior.
        let mapping: [Position: Int] = [.topLeft: 1, .topRight: 2, .bottomLeft: 3, .bottomRight: 4]
        var learned = ButtonCalibration()
        for (position, usage) in mapping {
            XCTAssertTrue(learned.begin(position))
            _ = learned.change(usage: usage, down: true)
            XCTAssertEqual(learned.change(usage: usage, down: false), .learned(position, usage))
        }
        return learned
    }
    func testLegacyConfigurationHasNoCalibrationProof() throws {
        let legacy = Configuration()
        let data = try JSONEncoder().encode(legacy)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(object["calibrations"])
        let decoded = try JSONDecoder().decode(Configuration.self, from: data)
        XCTAssertNil(decoded.calibrations)
        XCTAssertNil(DeviceCalibration.matching(decoded.calibrations ?? [], identity: testDevice(), connected: [testDevice()], availableUsages: [1,2,3,4]))
    }
    func testCalibrationRoundTripAndRestoreAfterRestart() throws {
        let identity = testDevice(), learned = try learnedCalibration()
        let record = try XCTUnwrap(DeviceCalibration(identity: identity, calibration: learned, availableUsages: [1,2,3,4], observedMotionAndWheel: true))
        var c = Configuration(); c.buttons[0].action = .copy; c.pointer.lowGain = 0.55
        c.applyCalibration(learned); c.rememberCalibration(record, unambiguous: true)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try JSONEncoder().encode(c).write(to: url, options: .atomic)
        var loaded = try JSONDecoder().decode(Configuration.self, from: Data(contentsOf: url))
        try loaded.validate()
        let restored = try XCTUnwrap(DeviceCalibration.matching(loaded.calibrations ?? [], identity: identity, connected: [identity], availableUsages: [1,2,3,4]))
        loaded.applyCalibration(restored)
        XCTAssertTrue(restored.matches(loaded.buttons)); XCTAssertEqual(loaded, c)
        XCTAssertEqual(loaded.buttons[0].action, .copy); XCTAssertEqual(loaded.pointer.lowGain, 0.55)
    }
    func testChangingPreferencesDoesNotInvalidateCalibration() throws {
        let learned = try learnedCalibration(); var c = Configuration(); c.applyCalibration(learned)
        c.buttons[0].action = .paste; c.pointer.lowGain = 0.45; c.scroll.smooth = false
        XCTAssertTrue(learned.matches(c.buttons)); try c.validate()
    }
    func testResetPreferencesPreservesCalibrationRecords() throws {
        let identity = testDevice(), learned = try learnedCalibration()
        let record = try XCTUnwrap(DeviceCalibration(identity: identity, calibration: learned, availableUsages: [1,2,3,4], observedMotionAndWheel: true))
        var c = Configuration(); c.applyCalibration(learned); c.rememberCalibration(record, unambiguous: true)
        c.buttons[0].action = .copy; c.pointer.lowGain = 0.8
        c.resetPreferences()
        let restored = try XCTUnwrap(DeviceCalibration.matching(c.calibrations ?? [], identity: identity, connected: [identity], availableUsages: [1,2,3,4]))
        c.applyCalibration(restored)
        XCTAssertEqual(c.buttons[0].action, .previousSpace); XCTAssertEqual(c.pointer, PointerSettings())
        XCTAssertTrue(restored.matches(c.buttons)); XCTAssertEqual(c.calibrations, [record]); try c.validate()
    }
    func testCalibrationRejectsChangedDeviceOrAmbiguousInterface() throws {
        let identity = testDevice(), learned = try learnedCalibration()
        let record = try XCTUnwrap(DeviceCalibration(identity: identity, calibration: learned, availableUsages: [1,2,3,4], observedMotionAndWheel: true))
        for other in [testDevice(transport: "Bluetooth"), testDevice(serial: "other"), testDevice(layout: ["changed"])] {
            XCTAssertNil(DeviceCalibration.matching([record], identity: other, connected: [other], availableUsages: [1,2,3,4]))
        }
        XCTAssertNil(DeviceCalibration.matching([record], identity: identity, connected: [identity,identity], availableUsages: [1,2,3,4]))
        XCTAssertNil(DeviceCalibration.matching([record,record], identity: identity, connected: [identity], availableUsages: [1,2,3,4]))
        XCTAssertNil(record.restore(availableUsages: [1,2,3,5]))
        XCTAssertEqual(identity, testDevice(layout: ["Buttons", "Wheel", "Y", "X"]))
    }
    func testCalibrationMustBeCompleteAndObserveMotionAndWheel() throws {
        let identity = testDevice(), learned = try learnedCalibration()
        XCTAssertNil(DeviceCalibration(identity: identity, calibration: ButtonCalibration(), availableUsages: [1,2,3,4], observedMotionAndWheel: true))
        XCTAssertNil(DeviceCalibration(identity: identity, calibration: learned, availableUsages: [1,2,3,4], observedMotionAndWheel: false))
        XCTAssertNil(DeviceCalibration(identity: identity, calibration: learned, availableUsages: [1,2,3], observedMotionAndWheel: true))
        XCTAssertNil(ButtonCalibration(restoring: [.topLeft:1,.topRight:1,.bottomLeft:3,.bottomRight:4]))
        XCTAssertNil(ButtonCalibration(restoring: [.topLeft:1]))
    }
    func testSeparateCalibrationsForConnectionModes() throws {
        let usb = testDevice(), bt = testDevice(transport: "Bluetooth")
        let a = try learnedCalibration(), b = try XCTUnwrap(ButtonCalibration(restoring: [.topLeft:3,.topRight:4,.bottomLeft:1,.bottomRight:2]))
        let recordA = try XCTUnwrap(DeviceCalibration(identity: usb, calibration: a, availableUsages: [1,2,3,4], observedMotionAndWheel: true))
        let recordB = try XCTUnwrap(DeviceCalibration(identity: bt, calibration: b, availableUsages: [1,2,3,4], observedMotionAndWheel: true))
        var c = Configuration(); c.rememberCalibration(recordA, unambiguous: true); c.rememberCalibration(recordB, unambiguous: true)
        XCTAssertEqual(c.calibrations?.count, 2)
        XCTAssertEqual(DeviceCalibration.matching(c.calibrations ?? [], identity: usb, connected: [usb,bt], availableUsages: [1,2,3,4])?.mapping, a.mapping)
        XCTAssertEqual(DeviceCalibration.matching(c.calibrations ?? [], identity: bt, connected: [usb,bt], availableUsages: [1,2,3,4])?.mapping, b.mapping)
        c.rememberCalibration(recordA, unambiguous: false)
        XCTAssertEqual(c.calibrations, [recordB])
    }
}
