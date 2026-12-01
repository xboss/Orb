import Foundation

public struct Delta: Equatable {
    public var x: Double
    public var y: Double
    public init(_ x: Double = 0, _ y: Double = 0) { self.x = x; self.y = y }
    public var isZero: Bool { x == 0 && y == 0 }
}

public struct PointerEngine {
    private var lastTime: Double?
    private var speed = 0.0
    private var remainder = Delta()
    public init() {}
    public mutating func reset() { lastTime = nil; speed = 0; remainder = Delta() }
    public static func gain(speed: Double, settings: PointerSettings) -> Double {
        guard settings.acceleration else { return settings.lowGain }
        let v = max(0, speed), t = max(1, settings.threshold)
        let ratio = v / t
        let r = ratio > 1e6 ? 1 : ratio * ratio / (1 + ratio * ratio)
        return settings.lowGain + (settings.highGain - settings.lowGain) * r
    }
    public mutating func move(_ raw: Delta, at time: Double, settings: PointerSettings, precise: Bool) -> Delta {
        guard !raw.isZero, raw.x.isFinite, raw.y.isFinite, time.isFinite else { return Delta() }
        let gap = lastTime.map { time - $0 } ?? 0.016
        let dt = min(0.1, max(0.001, gap))
        if gap > 0.12 || gap < 0 { speed = 0 }
        let instant = hypot(raw.x, raw.y) / dt
        let alpha = 1 - exp(-dt / 0.025)
        speed += (instant - speed) * alpha
        lastTime = time
        let g = precise ? settings.lowGain * settings.precisionGain : Self.gain(speed: speed, settings: settings)
        if remainder.x * raw.x < 0 { remainder.x = 0 }
        if remainder.y * raw.y < 0 { remainder.y = 0 }
        remainder.x += raw.x * g; remainder.y += raw.y * g
        func quantize(_ v: Double) -> Double {
            let nearest = v.rounded()
            return abs(v - nearest) < 1e-9 ? nearest : v.rounded(.towardZero)
        }
        let out = Delta(quantize(remainder.x), quantize(remainder.y))
        remainder.x -= out.x; remainder.y -= out.y
        return out
    }
}

public struct ScrollEngine {
    private var pending = Delta()
    private var remainder = Delta()
    public init() {}
    public var isActive: Bool { !pending.isZero }
    public mutating func reset() { pending = Delta(); remainder = Delta() }
    public mutating func push(_ d: Delta) {
        func add(_ value: Double, _ p: inout Double, _ r: inout Double) {
            guard value.isFinite, value != 0 else { return }
            if p * value < 0 { p = 0; r = 0 }
            else if r * value < 0 { r = 0 }
            p = min(20000, max(-20000, p + value))
        }
        add(d.x, &pending.x, &remainder.x); add(d.y, &pending.y, &remainder.y)
    }
    public mutating func step(dt: Double, tau: Double, smooth: Bool) -> Delta {
        guard dt.isFinite, tau.isFinite, dt > 0 else { return Delta() }
        let a = smooth && tau > 0 ? 1 - exp(-dt / tau) : 1.0
        func release(_ p: inout Double, _ r: inout Double) -> Double {
            var part = p * a
            p -= part
            if abs(p) < 0.01 { part += p; p = 0 }
            r += part
            // Avoid losing an integral pixel to floating-point roundoff.
            let nearest = r.rounded()
            let output = abs(r - nearest) < 1e-9 ? nearest : r.rounded(.towardZero)
            r -= output
            return output
        }
        return Delta(release(&pending.x, &remainder.x), release(&pending.y, &remainder.y))
    }
}

public enum ButtonOutput: Equatable {
    case mouseDown(Int), mouseUp(Int), shortcut(Shortcut)
}

public struct ButtonEngine {
    private enum Held { case mouse(Int), precision, scroll, none }
    private var pressed: [Int: Held] = [:]
    private var mouseCounts: [Int: Int] = [:]
    public init() {}
    public var precision: Bool { pressed.values.contains { if case .precision = $0 { return true }; return false } }
    public var trackScroll: Bool { pressed.values.contains { if case .scroll = $0 { return true }; return false } }
    public var heldMouseButtons: [Int] { mouseCounts.keys.sorted() }

    public mutating func change(usage: Int, down: Bool, bindings: [ButtonBinding]) -> [ButtonOutput] {
        guard (1...32).contains(usage) else { return [] }
        if !down {
            guard let held = pressed.removeValue(forKey: usage) else { return [] }
            if case .mouse(let number) = held {
                let count = (mouseCounts[number] ?? 1) - 1
                if count <= 0 { mouseCounts.removeValue(forKey: number); return [.mouseUp(number)] }
                mouseCounts[number] = count
            }
            return []
        }
        guard pressed[usage] == nil else { return [] }
        let binding = bindings.first { $0.usage == usage }
        let action = binding?.action
        let mouse: Int?
        switch action {
        case .leftClick?: mouse = 0
        case .rightClick?: mouse = 1
        case .middleClick?: mouse = 2
        case nil: mouse = usage - 1
        default: mouse = nil
        }
        if let mouse {
            pressed[usage] = .mouse(mouse)
            let count = mouseCounts[mouse, default: 0]
            mouseCounts[mouse] = count + 1
            return count == 0 ? [.mouseDown(mouse)] : []
        }
        if action == .precision { pressed[usage] = .precision; return [] }
        if action == .trackScroll { pressed[usage] = .scroll; return [] }
        pressed[usage] = Held.none
        let text = action == .customShortcut ? binding?.shortcut : action?.shortcut
        if let text, let shortcut = try? Shortcut.parse(text) { return [.shortcut(shortcut)] }
        return []
    }
    public mutating func releaseAll() -> [ButtonOutput] {
        let outputs = heldMouseButtons.map { ButtonOutput.mouseUp($0) }
        pressed.removeAll(); mouseCounts.removeAll()
        return outputs
    }
}

// IOHID value callbacks arrive per element; group by the raw HID timestamp.
public struct InputFrame {
    public let timestamp: UInt64
    public var motion = Delta()
    public var wheel = Delta()
    public var buttons: [(usage: Int, down: Bool)] = []
    public init(timestamp: UInt64) { self.timestamp = timestamp }
    public mutating func add(page: UInt32, usage: UInt32, value: Int, relative: Bool) {
        if page == 9 && (1...32).contains(usage) { buttons.append((Int(usage), value != 0)); return }
        guard relative else { return }
        switch (page, usage) {
        case (1, 0x30): motion.x += Double(value)
        case (1, 0x31): motion.y += Double(value)
        case (1, 0x38): wheel.y += Double(value)
        case (0x0c, 0x0238): wheel.x += Double(value)
        default: break
        }
    }
}


public struct ButtonCalibration {
    public enum Result: Equatable {
        case learned(Position, Int)
        case retry(String)
    }
    public private(set) var mapping: [Position: Int] = [:]
    public private(set) var pressed = Set<Int>()
    public private(set) var waiting: Position?
    private var candidate: Int?
    private var ambiguous = false
    public init() {}
    public init?(restoring mapping: [Position: Int]) {
        guard Set(mapping.keys) == Set(Position.allCases),
              Set(mapping.values).count == Position.allCases.count,
              mapping.values.allSatisfy({ (1...32).contains($0) }) else { return nil }
        self.mapping = mapping
    }
    public var isComplete: Bool { mapping.count == Position.allCases.count && pressed.isEmpty && waiting == nil }

    public mutating func begin(_ position: Position) -> Bool {
        guard pressed.isEmpty else { return false }
        waiting = position; candidate = nil; ambiguous = false
        return true
    }
    public mutating func change(usage: Int, down: Bool) -> Result? {
        guard (1...32).contains(usage) else { return nil }
        if down {
            guard pressed.insert(usage).inserted else { return nil }
            guard waiting != nil else { return nil }
            if candidate == nil && pressed.count == 1 { candidate = usage }
            else { ambiguous = true }
            return nil
        }
        guard pressed.remove(usage) != nil, pressed.isEmpty,
              let position = waiting, let button = candidate else { return nil }
        candidate = nil
        if ambiguous || button != usage {
            ambiguous = false
            return .retry("检测到多个按键，请只按下并释放一个物理键。")
        }
        if mapping.contains(where: { $0.key != position && $0.value == button }) {
            return .retry("此 HID 编号已被另一个物理位置使用，请重新学习。")
        }
        mapping[position] = button; waiting = nil
        return .learned(position, button)
    }
    public func matches(_ bindings: [ButtonBinding]) -> Bool {
        isComplete && bindings.count == Position.allCases.count && bindings.allSatisfy { mapping[$0.position] == $0.usage }
    }
}
