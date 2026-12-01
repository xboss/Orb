import Foundation

public enum Action: String, Codable, CaseIterable, Identifiable {
    case leftClick, rightClick, middleClick, back, forward
    case previousSpace, nextSpace, missionControl, showDesktop, appSwitcher
    case copy, paste, cut, undo, redo, customShortcut, precision, trackScroll, disabled
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .leftClick: return "左键 / 拖拽"
        case .rightClick: return "右键"
        case .middleClick: return "中键"
        case .back: return "后退 (Cmd+[)"
        case .forward: return "前进 (Cmd+])"
        case .previousSpace: return "左侧桌面 (Ctrl+←)"
        case .nextSpace: return "右侧桌面 (Ctrl+→)"
        case .missionControl: return "调度中心 (Ctrl+↑)"
        case .showDesktop: return "显示桌面 (F11)"
        case .appSwitcher: return "切换应用 (Cmd+Tab)"
        case .copy: return "复制"
        case .paste: return "粘贴"
        case .cut: return "剪切"
        case .undo: return "撤销"
        case .redo: return "重做"
        case .customShortcut: return "自定义快捷键"
        case .precision: return "按住：精确模式"
        case .trackScroll: return "按住：二维滚动"
        case .disabled: return "禁用"
        }
    }
    public var shortcut: String? {
        switch self {
        case .back: return "cmd+["
        case .forward: return "cmd+]"
        case .previousSpace: return "ctrl+left"
        case .nextSpace: return "ctrl+right"
        case .missionControl: return "ctrl+up"
        case .showDesktop: return "f11"
        case .appSwitcher: return "cmd+tab"
        case .copy: return "cmd+c"
        case .paste: return "cmd+v"
        case .cut: return "cmd+x"
        case .undo: return "cmd+z"
        case .redo: return "cmd+shift+z"
        default: return nil
        }
    }
}

public enum Position: String, Codable, CaseIterable, Identifiable {
    case topLeft, topRight, bottomLeft, bottomRight
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .topLeft: return "左上"
        case .topRight: return "右上"
        case .bottomLeft: return "左下"
        case .bottomRight: return "右下"
        }
    }
}

public struct ButtonBinding: Codable, Equatable, Identifiable {
    public var position: Position
    public var usage: Int
    public var action: Action
    public var shortcut: String
    public var id: Position { position }
    public init(_ position: Position, _ usage: Int, _ action: Action, shortcut: String = "") {
        self.position = position; self.usage = usage; self.action = action; self.shortcut = shortcut
    }
}

public struct PointerSettings: Codable, Equatable {
    public var lowGain = 0.35
    public var highGain = 2.4
    public var threshold = 650.0 // HID counts/second; not physical DPI
    public var acceleration = true
    public var precisionGain = 0.25
    public init() {}
}

public struct ScrollSettings: Codable, Equatable {
    public var pixelsPerTick = 12.0
    public var smooth = true
    public var smoothMilliseconds = 35.0
    public var reverseVertical = false
    public var reverseHorizontal = false
    public var ballScrollGain = 0.8
    public init() {}
}

public struct Configuration: Codable, Equatable {
    public var schemaVersion = 1
    public var buttons: [ButtonBinding] = [
        .init(.topLeft, 3, .previousSpace), .init(.topRight, 4, .nextSpace),
        .init(.bottomLeft, 1, .leftClick), .init(.bottomRight, 2, .rightClick)
    ]
    public var pointer = PointerSettings()
    public var scroll = ScrollSettings()
    // Optional for backward compatibility with configuration files from 0.1.0-0.1.2.
    // These records are hardware facts, not user preferences.
    public var calibrations: [DeviceCalibration]? = nil
    public init() {}

    public mutating func applyCalibration(_ calibration: ButtonCalibration) {
        guard calibration.isComplete else { return }
        for i in buttons.indices {
            if let usage = calibration.mapping[buttons[i].position] { buttons[i].usage = usage }
        }
    }

    public mutating func rememberCalibration(_ record: DeviceCalibration, unambiguous: Bool) {
        var records = calibrations ?? []
        records.removeAll { $0.identity == record.identity }
        if unambiguous { records.append(record) }
        calibrations = records
    }

    public mutating func resetPreferences() {
        let records = calibrations
        self = Configuration()
        calibrations = records
    }

    public func validate() throws {
        guard schemaVersion == 1 else { throw ConfigError("不支持此配置版本") }
        guard buttons.count == 4, Set(buttons.map(\.position)).count == 4 else {
            throw ConfigError("需要四个不同的物理按键位置")
        }
        guard Set(buttons.map(\.usage)).count == 4, buttons.allSatisfy({ (1...32).contains($0.usage) }) else {
            throw ConfigError("四个 HID 按键编号必须不同，且介于 1 和 32")
        }
        for b in buttons where b.action == .customShortcut {
            do { _ = try Shortcut.parse(b.shortcut) }
            catch { throw ConfigError("\(b.position.title)：\(error.localizedDescription)") }
        }
        func valid(_ n: Double, _ range: ClosedRange<Double>) -> Bool { n.isFinite && range.contains(n) }
        guard valid(pointer.lowGain, 0.05...4), valid(pointer.highGain, 0.05...8),
              pointer.highGain >= pointer.lowGain, valid(pointer.threshold, 50...5000),
              valid(pointer.precisionGain, 0.05...1), valid(scroll.pixelsPerTick, 1...100),
              valid(scroll.smoothMilliseconds, 5...150), valid(scroll.ballScrollGain, 0.05...5) else {
            throw ConfigError("指针或滚动参数越界，且高速增益必须不小于低速增益")
        }
    }
}

public struct ConfigError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct Shortcut: Equatable {
    public enum Modifier: String, Hashable { case command, control, option, shift }
    public let keyCode: UInt16
    public let modifiers: Set<Modifier>
    public static func parse(_ text: String) throws -> Shortcut {
        let tokens = text.lowercased().split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let key = tokens.last, let code = keyCodes[key] else {
            throw ConfigError("快捷键无效；例如 ctrl+left、cmd+shift+a、f11")
        }
        var modifiers = Set<Modifier>()
        for token in tokens.dropLast() {
            let mod: Modifier
            switch token {
            case "cmd", "command", "super": mod = .command
            case "ctrl", "control": mod = .control
            case "alt", "opt", "option": mod = .option
            case "shift": mod = .shift
            default: throw ConfigError("未知修饰键：\(token)")
            }
            guard modifiers.insert(mod).inserted else { throw ConfigError("重复修饰键：\(token)") }
        }
        if code == 53 && modifiers == [.control, .option, .command] {
            throw ConfigError("此快捷键保留给 Orb 紧急停用")
        }
        return Shortcut(keyCode: code, modifiers: modifiers)
    }
    // macOS ANSI virtual key positions; independent of the selected input source.
    private static let keyCodes: [String: UInt16] = [
        "a":0,"s":1,"d":2,"f":3,"h":4,"g":5,"z":6,"x":7,"c":8,"v":9,
        "b":11,"q":12,"w":13,"e":14,"r":15,"y":16,"t":17,"1":18,"2":19,
        "3":20,"4":21,"6":22,"5":23,"=":24,"9":25,"7":26,"-":27,"8":28,
        "0":29,"]":30,"o":31,"u":32,"[":33,"i":34,"p":35,"return":36,"enter":36,
        "l":37,"j":38,"'":39,"k":40,";":41,"\\":42,",":43,"/":44,"n":45,
        "m":46,".":47,"tab":48,"space":49,"`":50,"backspace":51,"esc":53,"escape":53,
        "f17":64,"f18":79,"f19":80,"f20":90,"f5":96,"f6":97,"f7":98,"f3":99,
        "f8":100,"f9":101,"f11":103,"f13":105,"f16":106,"f14":107,"f10":109,
        "f12":111,"f15":113,"home":115,"pageup":116,"delete":117,"f4":118,
        "end":119,"f2":120,"pagedown":121,"f1":122,"left":123,"right":124,"down":125,"up":126
    ]
}


public extension Shortcut {
    struct Edge: Equatable {
        public let keyCode: UInt16
        public let down: Bool
        public let modifier: Bool
        public let modifiers: Set<Modifier>
    }
    static let modifierKeys: [(modifier: Modifier, left: UInt16, right: UInt16)] = [
        (.control, 59, 62), (.option, 58, 61), (.shift, 56, 60), (.command, 55, 54)
    ]
    var isArrow: Bool { (123...126).contains(keyCode) }
    func edges(alreadyHeld: Set<Modifier> = []) -> [Edge] {
        var flags = alreadyHeld
        var result: [Edge] = []
        let added = Self.modifierKeys.filter { modifiers.contains($0.modifier) && !alreadyHeld.contains($0.modifier) }
        for m in added {
            flags.insert(m.modifier)
            result.append(Edge(keyCode: m.left, down: true, modifier: true, modifiers: flags))
        }
        result.append(Edge(keyCode: keyCode, down: true, modifier: false, modifiers: flags))
        result.append(Edge(keyCode: keyCode, down: false, modifier: false, modifiers: flags))
        for m in added.reversed() {
            flags.remove(m.modifier)
            result.append(Edge(keyCode: m.left, down: false, modifier: true, modifiers: flags))
        }
        return result
    }
}
