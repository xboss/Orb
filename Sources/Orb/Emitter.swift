#if os(macOS)
import AppKit
import CoreGraphics
import OrbCore

final class Emitter {
    private let source = CGEventSource(stateID: .privateState)
    private let keyboardSource = CGEventSource(stateID: .hidSystemState)
    private var downInfo: [Int: (number: Int64, count: Int64)] = [:]
    private var previousClick: [Int: (time: Double, point: CGPoint, count: Int64)] = [:]
    private var eventNumber: Int64 = 1
    private var displays: [CGRect] = []
    var onFailure: (() -> Void)?
    var onTrace: ((String) -> Void)?

    init() {
        source?.localEventsSuppressionInterval = 0
        keyboardSource?.localEventsSuppressionInterval = 0
        let permit: CGEventFilterMask = [.permitLocalKeyboardEvents, .permitLocalMouseEvents, .permitSystemDefinedEvents]
        source?.setLocalEventsFilterDuringSuppressionState(permit, state: .eventSuppressionStateSuppressionInterval)
        source?.setLocalEventsFilterDuringSuppressionState(permit, state: .eventSuppressionStateRemoteMouseDrag)
        keyboardSource?.setLocalEventsFilterDuringSuppressionState(permit, state: .eventSuppressionStateSuppressionInterval)
        keyboardSource?.setLocalEventsFilterDuringSuppressionState(permit, state: .eventSuppressionStateRemoteMouseDrag)
        refreshDisplays()
    }

    func refreshDisplays() {
        // CGDisplayBounds uses Quartz global coordinates (top-left origin).
        displays = NSScreen.screens.compactMap { s in
            guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return CGDisplayBounds(n.uint32Value)
        }
    }

    func reset() { previousClick.removeAll(); downInfo.removeAll() }

    private func cursor() -> CGPoint? { CGEvent(source: nil)?.location }
    private func clamp(_ p: CGPoint) -> CGPoint {
        if displays.contains(where: { $0.contains(p) }) { return p }
        let options = displays.map { rect in
            CGPoint(x: min(max(rect.minX, p.x), rect.maxX - 1), y: min(max(rect.minY, p.y), rect.maxY - 1))
        }
        return options.min { hypot($0.x - p.x, $0.y - p.y) < hypot($1.x - p.x, $1.y - p.y) } ?? p
    }
    private func type(_ n: Int, down: Bool) -> CGEventType {
        switch (n, down) {
        case (0, true): return .leftMouseDown
        case (0, false): return .leftMouseUp
        case (1, true): return .rightMouseDown
        case (1, false): return .rightMouseUp
        case (_, true): return .otherMouseDown
        case (_, false): return .otherMouseUp
        }
    }
    private func mouseEvent(_ kind: CGEventType, _ point: CGPoint, _ n: Int) -> CGEvent? {
        let button: CGMouseButton = n == 0 ? .left : (n == 1 ? .right : .center)
        guard let e = CGEvent(mouseEventSource: source, mouseType: kind, mouseCursorPosition: point, mouseButton: button) else { return nil }
        e.setIntegerValueField(.mouseEventButtonNumber, value: Int64(n))
        e.flags = Self.mouseFlags()
        return e
    }
    func send(_ output: ButtonOutput) {
        switch output {
        case let .mouseDown(n): click(n, down: true)
        case let .mouseUp(n): click(n, down: false)
        case let .shortcut(s): shortcut(s)
        }
    }
    private func click(_ n: Int, down: Bool) {
        guard let p = cursor(), let e = mouseEvent(type(n, down: down), p, n) else { onFailure?(); return }
        let info: (number: Int64, count: Int64)
        if down {
            let now = ProcessInfo.processInfo.systemUptime
            let old = previousClick[n]
            let count: Int64
            if let old, now - old.time <= NSEvent.doubleClickInterval,
               hypot(old.point.x-p.x, old.point.y-p.y) <= 4 { count = min(3, old.count+1) }
            else { count = 1 }
            info = (eventNumber, count)
            eventNumber &+= 1
            downInfo[n] = info
            previousClick[n] = (now, p, count)
        } else {
            info = downInfo.removeValue(forKey: n) ?? (eventNumber, 1)
        }
        e.setIntegerValueField(.mouseEventNumber, value: info.number)
        e.setIntegerValueField(.mouseEventClickState, value: info.count)
        if down {
            let label = n == 0 ? "leftMouseDown" : n == 1 ? "rightMouseDown" : "otherMouseDown"
            onTrace?("\(label) button=\(e.getIntegerValueField(.mouseEventButtonNumber)) control=\(e.flags.contains(.maskControl))")
        }
        e.post(tap: .cghidEventTap)
    }
    func move(_ delta: Delta, held: [Int]) {
        guard !delta.isZero else { return }
        guard let actual = cursor() else { onFailure?(); return }
        // Always read the system cursor so an external mouse or trackpad can take over.
        let start = actual
        let end = clamp(CGPoint(x: start.x + delta.x, y: start.y + delta.y))
        let n = held.first ?? 0
        let kind: CGEventType = held.isEmpty ? .mouseMoved : (n == 0 ? .leftMouseDragged : (n == 1 ? .rightMouseDragged : .otherMouseDragged))
        guard let e = mouseEvent(kind, end, n) else { onFailure?(); return }
        if let info = downInfo[n], !held.isEmpty {
            e.setIntegerValueField(.mouseEventNumber, value: info.number)
            e.setIntegerValueField(.mouseEventClickState, value: info.count)
            if let old = previousClick[n], hypot(end.x-old.point.x, end.y-old.point.y) > 4 { previousClick.removeValue(forKey: n) }
        }
        e.setIntegerValueField(.mouseEventDeltaX, value: Int64(end.x - start.x))
        e.setIntegerValueField(.mouseEventDeltaY, value: Int64(end.y - start.y))
        // CGWarp synchronously updates the cursor without generating a second event.
        // Posting the matching absolute event delivers movement/drag to applications.
        guard CGWarpMouseCursorPosition(end) == .success else { onFailure?(); return }
        e.post(tap: .cghidEventTap)
    }
    // Read the current key state rather than copying possibly stale session flags.
    private static func heldModifiers() -> Set<Shortcut.Modifier> {
        Set(Shortcut.modifierKeys.compactMap { m in
            (CGEventSource.keyState(.hidSystemState, key: m.left) ||
             CGEventSource.keyState(.hidSystemState, key: m.right)) ? m.modifier : nil
        })
    }
    private static func flags(_ modifiers: Set<Shortcut.Modifier>) -> CGEventFlags {
        var flags = CGEventFlags()
        for mod in modifiers {
            switch mod {
            case .command: flags.insert(.maskCommand)
            case .control: flags.insert(.maskControl)
            case .option: flags.insert(.maskAlternate)
            case .shift: flags.insert(.maskShift)
            }
        }
        return flags
    }
    private static func mouseFlags() -> CGEventFlags {
        let current = CGEventSource.flagsState(.hidSystemState)
        // Fast path: no modifier keys down, just one system-state query per event.
        let modifierFlags: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]
        var result = CGEventFlags()
        if !current.intersection(modifierFlags).isEmpty { result = flags(heldModifiers()) }
        if current.contains(.maskAlphaShift) { result.insert(.maskAlphaShift) }
        return result
    }
    private func shortcut(_ s: Shortcut) {
        guard let keyboardSource else { onFailure?(); return }
        let held = Self.heldModifiers()
        let edges = s.edges(alreadyHeld: held)
        var events: [CGEvent] = []
        // Prepare every event before posting any of them. A creation failure
        // must not leave a synthetic modifier held down.
        for edge in edges {
            guard let e = CGEvent(keyboardEventSource: keyboardSource, virtualKey: edge.keyCode, keyDown: edge.down) else {
                onFailure?(); return
            }
            if edge.modifier { e.type = .flagsChanged }
            var flags = Self.flags(edge.modifiers)
            if !edge.modifier && s.isArrow { flags.formUnion([.maskSecondaryFn, .maskNumericPad]) }
            e.flags = flags
            events.append(e)
        }
        for e in events { e.post(tap: .cghidEventTap) }
        onTrace?("shortcut key=\(s.keyCode) modifiers=\(s.modifiers.map(\.rawValue).sorted().joined(separator: "+")) edges=\(events.count)")
    }
    func scroll(_ delta: Delta) {
        guard !delta.isZero else { return }
        guard let e = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                              wheel1: Int32(delta.y), wheel2: Int32(delta.x), wheel3: 0) else { onFailure?(); return }
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        e.flags = Self.mouseFlags()
        e.post(tap: .cghidEventTap)
    }
}
#endif
