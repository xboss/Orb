# Orb

专为 Kensington SlimBlade Pro 设计的 macOS 轨迹球增强工具。原生 Swift + AppKit/SwiftUI，无第三方依赖、无网络访问、无内核扩展。macOS 13+，支持在 Apple Silicon 或 Intel Mac 上本地编译。

**状态：可构建源码原型（alpha），尚未在 macOS SDK 或真实 SlimBlade Pro 上完成编译和硬件联调。** `OrbCore` 在 Linux Swift 6.2.1 下的 18 项 XCTest 全部通过；原生代码做了语法解析，不能替代 Mac 上的类型检查及实机测试。请保持内置触控板或另一只鼠标可用。

## 1. 构建与安装

需要 macOS 13+ 与 Xcode / Command Line Tools（Swift 5.9+）。

```sh
xcode-select --install             # 已安装则跳过
cd Orb
swift test
./scripts/package-macos.sh         # 本机架构
# ./scripts/package-macos.sh universal  # 可选：arm64 + x86_64
# 若目标路径已有 Orb.app，请先退出旧实例并移除旧应用。
ditto dist/Orb.app /Applications/Orb.app
open /Applications/Orb.app
```

默认 ad-hoc 签名，仅供本机使用；没有 Developer ID 公证。若有稳定签名身份，可在打包时指定 `ORB_SIGN_IDENTITY='Apple Development: ...' ./scripts/package-macos.sh`。先安装到固定路径再授权，避免移动程序导致权限失效。重新编译并 ad-hoc 签名后，macOS 可能要求重新授权。不要使用 sudo 启动。

## 2. 首次使用（务必保留另一个输入设备）

1. 退出 KensingtonWorks 及其他针对该轨迹球的增强软件；连接 SlimBlade Pro。
2. 启动 Orb。在设备与安全区域授予「输入监控」与「辅助功能」权限。如果系统弹窗后不生效，请退出并重新打开 Orb，再刷新权限及设备。
3. 选择 Kensington 鼠标接口。开始校准（只读取指定设备，不独占、不发送事件）。
4. **用触控板点击 UI 的「学习」**，依次按下并释放对应的四个物理键。校准时原生点击依然生效，请避免指针悬停在会触发危险操作的位置。
5. 正常转动球体，让 X/Y 均有移动；扭转球体触发滚动。确认三个检测项均亮起，点击「完成校准」。同一连接方式每次启动至少校准一次；重新连接或切换连接方式后建议重新校准。
6. 修改映射、指针和滚动参数，保存。启用 Orb 后进入 **20 秒试运行**。松开所有轨迹球按键后启动试运行。
7. 试运行期间验证光标、点击、拖拽、扭转滚动、左右桌面切换及内置触控板。只有确认正常时才点击「确认试运行」，否则到期自动停用。默认不自动启用或随系统启动。
8. 任意时刻按 **Control + Option + Command + Escape**（⌃⌥⌘Esc）停用，或从菜单栏停用 / 退出。紧急快捷键注册失败时禁止启用。如果应用卡死、快捷键无法响应，用独立键盘在活动监视器终止 Orb，或使用另一个输入设备关闭 / 拔掉轨迹球；进程退出时 OS 会释放 HID 独占连接。硬件异常时必要时断开并重连设备。

**每个运行会话使用的配置是启动时快照。修改参数前请先停用，修改后再试运行。**

## 3. 按键映射

初始动作：

| 物理位置 | 动作 | 初始 HID 编号（仅占位，实际需学习） |
| --- | --- | --- |
| 左上 | 左侧虚拟桌面（Ctrl+←） | 3 |
| 右上 | 右侧虚拟桌面（Ctrl+→） | 4 |
| 左下 | 左键、拖拽 | 1 |
| 右下 | 右键 | 2 |

可分别修改四键为左/右/中键、前进/后退、左右桌面、Mission Control、显示桌面、切换应用、复制/粘贴/剪切/撤销/重做、自定义快捷键、精确模式、二维滚动或禁用。

- 桌面切换指 macOS Spaces，而非移动光标到物理显示器。需在系统设置 → 键盘 → 键盘快捷键 → 调度中心中开启对应快捷键，并有至少两个桌面。
- 其他预设同样使用系统或应用快捷键；例如前进/后退用 Cmd+[ / Cmd+]，显示桌面默认 F11。如果系统配置不同，请用「自定义快捷键」覆盖。
- 左/右/中键保持按下和释放语义，拖动时生成对应 dragged 事件。双击通过点击时间与距离判定。
- 未映射的 HID Button usage 会尝试按原编号重放；厂商专有组合键或报告目前不解析。
- 自定义快捷键为单个键和可选修饰键，使用 macOS ANSI 虚拟键位置，例如 `ctrl+left`、`cmd+shift+a`、`opt+tab`、`f11`。支持 cmd/control/option/shift 及常用别名，字母、数字、方向键、功能键和常见符号。不是文本输入、任意多步宏，也不是任意物理键盘布局的字符映射。

## 4. 指针与滚动调参

| 参数 | 初始值 | 用途 |
| --- | ---: | --- |
| 低速灵敏度 | 0.35 | 慢转时的精细定位（Quartz 坐标单位 / HID count） |
| 高速灵敏度 | 2.4 | 快转时的最大增益 |
| 加速阈值 | 650 counts/s | 低速和高速增益的过渡中心 |
| 精确模式倍率 | 0.25 | 按住精确模式键后，低速增益的额外倍率 |
| 每格滚动距离 | 12 | 每个原始 wheel count 的滚动像素数 |
| 平滑时间 | 35 ms | 指数释放滚动距离的时间常数 |
| 二维滚动倍率 | 0.8 | 将普通 X/Y 移动转换为水平和垂直滚动 |

光标速度曲线：`gain(v) = low + (high-low)*v²/(v²+threshold²)`。速度按 HID 时间戳计算并作 EMA。关闭加速即固定使用 low。保留小数坐标余量；精确模式锁定为 `low * precisionGain`，不再应用高速加速，松开立即恢复。

希望更精细时先降低低速灵敏度（例如 0.2）；希望光标移动范围更大时提高高速灵敏度；如果慢转也容易加速则提高阈值。增益取决于硬件 DPI 和 report rate，以上均是未经真机标定的起始值，非物理 DPI 设置。

扭转滚动：原始 Wheel/AC Pan → 方向/倍率 → 指数平滑 → CoreGraphics 连续像素事件。平滑输出按实际时间间隔计算，目标更新频率 120 Hz，空闲时停止定时器；不增加额外惯性距离。反向滚动清除旧方向尚未输出的量；按下任意键取消旧滚动动画。由于实际窗口/应用刷新率不同，不保证 120 FPS 画面刷新。

二维滚动：将一个键设为「按住：二维滚动」，按住该键滚动普通球体，释放后恢复指针控制。上下、左右反转可单独设置。

## 5. 配置与诊断

配置自动保存到：

```
~/Library/Application Support/Orb/config.json
```

程序会验证配置版本、四键唯一性、快捷键及数值范围；写入使用原子替换。无效配置启动时不会静默覆盖，必须先恢复默认值或修复原文件重启。建议在 UI 修改，或在 Orb 退出后编辑文件。

若看不到设备，可执行以下只读诊断（枚举 Kensington 候选接口和 HID 输入元素描述，不监听键盘、不接管设备）：

```sh
/Applications/Orb.app/Contents/MacOS/Orb --diagnose
# 或在源码工程中
swift run Orb --diagnose
```

诊断输出含设备名、VID/PID、连接方式、usage page/usage、report ID 和相对轴标志；不记录按键内容。请分别验证 USB、蓝牙 LE、2.4 GHz（如果使用）。权限检查针对实际启动的进程，因此终端运行的权限可能与 .app 不同。

## 6. 架构

```
Sources/
  OrbCore/
    Configuration.swift   # 配置、动作与 ANSI 快捷键解析
    Engine.swift          # HID frame、按键状态机、指针/滚动数学
  Orb/
    HID.swift             # 发现、选择、校准、独占与释放
    Emitter.swift         # 合成 CGEvent、光标坐标和拖拽
    Controller.swift      # 运行状态、配置持久化和定时器
    Safety.swift          # 权限和全局紧急停用热键
    Settings.swift        # SwiftUI 原生设置界面
    main.swift            # AppKit 菜单栏宿主、诊断入口
Tests/OrbCoreTests/        # 纯逻辑单元测试
scripts/                  # 本地 app 打包脚本和 Info.plist
```

为避免 CGEventTap 事件设备归属的猜测，本原型选择显式授权后仅独占指定的 Kensington **鼠标 HID 接口**，从原始 HID values 重建 CGEvent。发现阶段不打开全局设备集合；候选接口要求相对 X/Y、至少四个 Button usages，并排除键盘/常见消费者控制组合接口；启动前再次核对 registry entry ID，且需要校准观测到四键、X/Y、wheel。

这一选择可以避免一般性的全局事件重映射，但 **HID 独占与 CGEvent 重建本身比系统原生路径更具风险**，不能保证其他硬件或所有应用完全无影响。某些复合接收器可能使用共享接口；当前无法在真机验证。只做显式手动启用，任何不满足安全校准条件的连接方式不会强行接管。睡眠、会话切换、设备移除、权限检查失败时尝试释放设备；不自动接管重连设备。

## 7. 尚未验证 / 暂不支持

- 未在 macOS SDK 完成编译、链接、运行或真机测试；需要确认 Swift/IOKit 桥接、真实 HID 报告、Quartz 光标注入和 TCC 权限行为。
- 首次运行必须先校准；若硬件第四键走厂商自定义 report 或 consumer/keyboard collection，当前安全筛选会拒绝，不尝试猜测。
- 目前不支持 Kensington 厂商协议、硬件 DPI 写入、组合键 / 长按触发区分、按应用配置、多键序列宏、自动开机启动或自动重连接管。
- 物理屏幕跨越按 Quartz 显示器全局坐标裁剪；不同屏幕布局、拖拽、第三方工具及安全输入场景尚未实测。短时回调卡顿可能造成 HID 队列丢失，原型无独立 watchdog 进程。紧急快捷键和试运行计时器依赖应用事件循环，因此无法替代另一个可用输入设备。
- 平滑滚动不模拟完整的触控板 scroll phase/momentum phase；不同 App 的滚动兼容性需实机调整。
- 名称 Orb 仅作为项目代号，未做商标或重名核查。

## 8. 测试

```sh
swift test
```

18 项核心 XCTest 已在 Linux 通过，覆盖配置校验、快捷键、HID frame 解析、鼠标按键配对与复用、模式状态、指针增益与小数余量、滚动距离守恒和反向清除。macOS 原生行为需按第 2 节进行验收。

API 参考：
- Apple IOHIDDeviceOpen: https://developer.apple.com/documentation/iokit/1588670-iohiddeviceopen
- Apple IOHIDManager: https://developer.apple.com/documentation/iokit/iohidmanager_h
- Apple CGEvent: https://developer.apple.com/documentation/coregraphics/cgevent
- Apple CGWarpMouseCursorPosition: https://developer.apple.com/documentation/coregraphics/cgwarpmousecursorposition(_:)


## 0.1.1 修复与诊断

- 修复 IOKit RunLoop 参数的 Swift SDK 类型兼容问题。
- Spaces 快捷键现在发送完整的修饰键按下/释放事件，并为方向键设置 Fn 和 NumericPad 标志；快捷键使用 HID 系统事件源。
- 鼠标事件根据当前 HID 键状态设置修饰键，避免直接复制 combinedSessionState 的残留标志。保留真实 Ctrl+点击功能。
- 强制对四个物理位置逐个学习完整的按下/释放，拒绝重复编号和多键同时学习；默认编号不再视为完成校准。
- 设置界面显示最近 HID 输入、映射动作及合成输出；停用时可用「测试」直接测试快捷键，绕过轨迹球输入。通过终端运行 App 可见相同的按键诊断输出（不记录键盘输入）。
- 若左右键仍异常，请停用后检查系统鼠标主键设置、关闭 KensingtonWorks，并记录实际 HID 编号和输出中的 button 与 control。快捷键需在系统设置 > 键盘 > 键盘快捷键 > 调度中心中启用 Ctrl+左/右，并有相邻桌面。
- Linux 核心测试不代表 macOS 原生或设备行为已经验证。


## 0.1.2 设备发现修订

- 枚举所有 HID 接口，不再在 IOHIDManager 层按 PrimaryUsage 预过滤。仍要求 Kensington 标识、鼠标集合、相对 X/Y、四个标准按钮及有效 registry ID，并排除键盘/消费者控制组合接口。未放宽独占安全条件。
- 设置中的「复制设备诊断」与 `--diagnose` 使用同一套发现逻辑，输出枚举总数、权限状态、候选数及每个相关接口被拒绝的原因。诊断仅查看元数据，不打开或独占设备，不采集实际输入。
- 重新安装后检查系统设置中的输入监控和辅助功能授权。旧版默认临时签名可能导致新版本需要重新授权。
- 尚未在 macOS SDK 或 SlimBlade Pro 真机上验证此修订。
