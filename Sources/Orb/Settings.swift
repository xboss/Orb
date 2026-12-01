#if os(macOS)
import SwiftUI
import OrbCore

struct SettingsView: View {
    @ObservedObject var c: Controller
    private var editable: Bool { c.mode == .idle || c.mode == .probe }
    private var adjustable: Bool { c.mode == .idle }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(22)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    deviceSection
                    Divider()
                    buttonsSection
                    Divider()
                    pointerSection
                    Divider()
                    scrollSection
                }.padding(22)
            }
            Divider()
            footer.padding(16)
        }.frame(minWidth: 670, minHeight: 650)
    }
    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .controlBackgroundColor)).frame(width: 48, height: 48)
                Image(systemName: "circle.circle.fill").font(.system(size: 29)).foregroundStyle(.red)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Orb").font(.system(size: 24, weight: .semibold))
                Text("SlimBlade Pro · 轨迹球控制中心").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Circle().fill(c.isRunning ? Color.green : (c.mode == .probe ? Color.orange : Color.gray)).frame(width: 8, height: 8)
            Text(c.mode.rawValue).font(.callout.weight(.medium))
        }
    }
    private var deviceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("设备与安全").font(.headline)
            HStack {
                Picker("轨迹球", selection: Binding(get: { c.selectedID }, set: { c.select($0) })) {
                    if c.candidates.isEmpty { Text("未发现设备").tag(UInt64(0)) }
                    ForEach(c.candidates) { d in Text(d.label).tag(d.id) }
                }.disabled(!adjustable)
                Button("刷新设备") { c.refreshPermissions(); c.refreshDevices() }.disabled(!adjustable)
                Button("复制设备诊断") { c.copyDiscoveryReport() }.disabled(c.discoveryReport.isEmpty)
            }
            HStack(spacing: 10) {
                permission("输入监控", granted: c.listenGranted, action: c.requestListen)
                permission("辅助功能", granted: c.postGranted, action: c.requestPost)
                Button("刷新权限") { c.refreshPermissions() }
            }
            HStack {
                Label(c.hotkeyReady ? "⌃⌥⌘Esc 紧急停用已注册" : "紧急快捷键注册失败；禁止启用", systemImage: c.hotkeyReady ? "checkmark.shield" : "exclamationmark.shield")
                    .foregroundStyle(c.hotkeyReady ? Color.secondary : Color.red)
                Spacer()
                if c.mode == .probe {
                    Button("取消校准") { c.stop("校准已取消。") }
                    Button("完成校准") { c.finishProbe() }.buttonStyle(.borderedProminent)
                } else {
                    Button(c.hasCalibration ? "重新校准" : "开始校准") { c.beginProbe() }.disabled(!adjustable || c.candidate == nil || !c.listenGranted)
                }
            }.font(.callout)
            if c.mode == .probe || !c.seenButtons.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 16) {
                        check("X 移动", c.seenX); check("Y 移动", c.seenY); check("扭转滚动", c.seenWheel)
                        Spacer()
                    }
                    Text("已观察按键：\(c.seenButtons.sorted().map(String.init).joined(separator: ", "))").foregroundStyle(.secondary)
                    Text(c.hasCalibration && c.mode != .probe ? "校准已完成 · 无需重复学习" : "已确认物理键：\(c.learnedPositions.count)/4").foregroundStyle(.secondary)
                }.font(.caption).padding(10).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }
    private func permission(_ label: String, granted: Bool, action: @escaping () -> Void) -> some View {
        HStack(spacing: 5) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle").foregroundStyle(granted ? Color.green : Color.orange)
            Text(label)
            if !granted { Button("授权", action: action).controlSize(.small).disabled(!adjustable) }
        }.font(.callout)
    }
    private func check(_ label: String, _ ok: Bool) -> some View {
        Label(label, systemImage: ok ? "checkmark.circle.fill" : "circle").foregroundStyle(ok ? Color.green : Color.secondary)
    }
    private var buttonsSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("按键映射").font(.headline)
            Text("首次校准时请用触控板点击「学习」，再按下并释放对应物理按键。校准成功后自动保存，修改按键功能无需重新校准。")
                .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 22) {
                ballDiagram.frame(width: 160, height: 160)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach($c.config.buttons) { $b in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(b.position.title).frame(width: 32, alignment: .leading)
                                Text("HID \(c.displayedUsage(b))").monospacedDigit().frame(width: 56, alignment: .leading)
                                Picker("", selection: $b.action) {
                                    ForEach(Action.allCases) { action in Text(action.title).tag(action) }
                                }.labelsHidden().disabled(!editable)
                                if c.mode == .probe {
                                    Button(c.learning == b.position ? "等待…" : (c.learnedPositions.contains(b.position) ? "重学 ✓" : "学习")) { c.learn(b.position) }.controlSize(.small)
                                } else if c.mode == .idle && c.postGranted && (b.action.shortcut != nil || b.action == .customShortcut) {
                                    Button("测试") { c.testShortcut(b.action, custom: b.shortcut) }.controlSize(.small)
                                }
                            }
                            if b.action == .customShortcut {
                                TextField("例如 cmd+shift+a", text: $b.shortcut).textFieldStyle(.roundedBorder)
                                    .disabled(!editable).padding(.leading, 84)
                            }
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("最近输入：\(c.lastButton)")
                Text("最近输出：\(c.lastOutput)")
            }.font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
        }
    }
    private var ballDiagram: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 26).fill(Color(nsColor: .controlBackgroundColor))
            VStack(spacing: 8) {
                HStack(spacing: 8) { buttonTile(.topLeft); buttonTile(.topRight) }
                HStack(spacing: 8) { buttonTile(.bottomLeft); buttonTile(.bottomRight) }
            }.padding(9)
            Circle().fill(Color(red: 0.53, green: 0.12, blue: 0.15)).frame(width: 78, height: 78)
                .overlay(Circle().strokeBorder(.white.opacity(0.15), lineWidth: 2))
                .overlay(Circle().fill(.white.opacity(0.10)).frame(width: 28, height: 28).offset(x: -13,y: -13))
                .allowsHitTesting(false)
        }
    }
    private func buttonTile(_ p: Position) -> some View {
        RoundedRectangle(cornerRadius: 10).fill(c.learning == p ? Color.accentColor.opacity(0.35) : Color.gray.opacity(0.18))
            .overlay(alignment: p == .topLeft ? .topLeading : p == .topRight ? .topTrailing : p == .bottomLeft ? .bottomLeading : .bottomTrailing) {
                Text(p.title).font(.caption2.weight(.medium)).padding(8)
            }
    }
    private var pointerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("指针控制").font(.headline)
            Text("慢转精细定位，快转大范围移动。增益单位为每个 HID count 对应的 Quartz 坐标单位。")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("非线性加速", isOn: $c.config.pointer.acceleration)
            control("低速灵敏度", $c.config.pointer.lowGain, 0.05...4, step: 0.05, unit: "×")
            control("高速灵敏度", $c.config.pointer.highGain, 0.05...8, step: 0.05, unit: "×").disabled(!c.config.pointer.acceleration)
            control("加速阈值", $c.config.pointer.threshold, 50...5000, step: 50, unit: " /s", decimals: 0).disabled(!c.config.pointer.acceleration)
            control("精确模式倍率", $c.config.pointer.precisionGain, 0.05...1, step: 0.05, unit: "×")
        }.disabled(!adjustable)
    }
    private var scrollSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("滚动控制").font(.headline)
            Text("球体扭转滚动使用像素级输出。二维滚动模式需映射一个按键并按住。")
                .font(.caption).foregroundStyle(.secondary)
            control("每格滚动距离", $c.config.scroll.pixelsPerTick, 1...100, step: 1, unit: " px", decimals: 0)
            Toggle("平滑滚动", isOn: $c.config.scroll.smooth)
            control("平滑时间", $c.config.scroll.smoothMilliseconds, 5...150, step: 5, unit: " ms", decimals: 0).disabled(!c.config.scroll.smooth)
            control("二维滚动倍率", $c.config.scroll.ballScrollGain, 0.05...5, step: 0.05, unit: "×")
            HStack(spacing: 20) { Toggle("反转垂直滚动", isOn: $c.config.scroll.reverseVertical); Toggle("反转水平滚动", isOn: $c.config.scroll.reverseHorizontal) }
        }.disabled(!adjustable)
    }
    private func control(_ label: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, step: Double, unit: String, decimals: Int = 2) -> some View {
        HStack {
            Text(label).frame(width: 112, alignment: .leading)
            Slider(value: value, in: range, step: step).accessibilityLabel(label)
            Text(String(format: "%.*f", decimals, value.wrappedValue) + unit).monospacedDigit().frame(width: 76, alignment: .trailing)
        }.font(.callout)
    }
    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(c.status).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("恢复默认") { c.resetDefaults() }.disabled(!adjustable)
                Button("配置文件") { c.revealConfig() }
                Spacer()
                Button("保存") { c.save() }.disabled(!adjustable)
                if c.mode == .trial {
                    Button("停止") { c.stop() }
                    Button("确认试运行 (\(c.secondsLeft)s)") { c.confirmTrial() }.buttonStyle(.borderedProminent)
                } else if c.isRunning || c.mode == .probe {
                    Button("停止") { c.stop() }.buttonStyle(.borderedProminent)
                } else {
                    Button("启用 Orb") { c.start() }.buttonStyle(.borderedProminent).disabled(!c.canStart)
                }
            }
        }
    }
}
#endif
