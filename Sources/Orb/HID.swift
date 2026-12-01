#if os(macOS)
import Foundation
import CoreFoundation
import IOKit
import IOKit.hid
import OrbCore
import Darwin

struct Candidate: Identifiable {
    let id: UInt64
    let device: IOHIDDevice
    let name: String
    let vendor: Int
    let product: Int
    let transport: String
    let identity: DeviceIdentity
    let usages: [Int]
    let relativeX: Bool
    let relativeY: Bool
    var label: String { "\(name) · \(transport) · \(String(format: "%04X:%04X", vendor, product)) · #\(id)" }
}

final class HIDCatalog {
    private var manager: IOHIDManager?
    private(set) var report = ""

    static func diagnose() {
        let catalog = HIDCatalog()
        _ = catalog.scan()
        print(catalog.report)
    }

    func scan() -> [Candidate] {
        // Enumerate all collections first: PrimaryUsage alone can hide a mouse
        // collection of a composite device. Never open or seize the manager.
        let m = IOHIDManagerCreate(kCFAllocatorDefault, 0)
        manager = m
        IOHIDManagerSetDeviceMatching(m, nil)
        let devices = IOHIDManagerCopyDevices(m) as? Set<IOHIDDevice> ?? []
        var lines = ["Orb HID discovery", "Total HID interfaces: \(devices.count)",
                     "Input monitoring: \(Permissions.canListen); event posting: \(Permissions.canPost)"]
        var results: [Candidate] = []
        var knownCount = 0
        var descriptions: [String] = []
        for d in devices {
            func str(_ key: String) -> String { IOHIDDeviceGetProperty(d, key as CFString) as? String ?? "" }
            func num(_ key: String) -> Int { (IOHIDDeviceGetProperty(d, key as CFString) as? NSNumber)?.intValue ?? 0 }
            let name = str("Product"), vendor = num("VendorID"), product = num("ProductID")
            let maker = str("Manufacturer"), transport = str("Transport")
            let isKensington = vendor == 0x047d || name.lowercased().contains("slimblade") ||
                maker.lowercased().contains("kensington") || name.lowercased().contains("kensington")
            let mouse = IOHIDDeviceConformsTo(d, 1, 2)
            // Include other mouse interfaces in the local diagnostic to help
            // identify receivers with unexpected VID/product strings. Never
            // make these eligible for seizure based on mouse usage alone.
            guard isKensington || mouse else { continue }
            if isKensington { knownCount += 1 }
            var details = ["\(name.isEmpty ? "(unnamed)" : name) [\(transport)] \(String(format: "%04X:%04X", vendor, product))",
                           "  manufacturer=\(maker) primary=\(num("PrimaryUsagePage"))/\(num("PrimaryUsage")) mouse=\(mouse)"]
            guard isKensington else {
                details.append("  REJECT: not identified as Kensington")
                descriptions.append(details.joined(separator: "\n")); continue
            }
            let keyboard = IOHIDDeviceConformsTo(d, 1, 6)
            let keypad = IOHIDDeviceConformsTo(d, 1, 7)
            let elements = IOHIDDeviceCopyMatchingElements(d, nil, 0) as? [IOHIDElement] ?? []
            let input = elements.filter { (1...4).contains(IOHIDElementGetType($0).rawValue) }
            // Keep the original safety conditions: a composite keyboard or
            // consumer-control interface must never be seized by Orb.
            let unsafe = input.contains { e in
                let page = IOHIDElementGetUsagePage(e), usage = IOHIDElementGetUsage(e)
                return page == 7 || (page == 0x0c && usage != 0x0238)
            }
            let buttons = Set(input.filter { IOHIDElementGetUsagePage($0) == 9 }
                .map { Int(IOHIDElementGetUsage($0)) }.filter { (1...32).contains($0) })
            func hasAxis(_ usage: UInt32) -> Bool {
                input.contains { IOHIDElementGetUsagePage($0) == 1 && IOHIDElementGetUsage($0) == usage && IOHIDElementIsRelative($0) }
            }
            let x = hasAxis(0x30), y = hasAxis(0x31), wheel = hasAxis(0x38)
            var id: UInt64 = 0
            let service = IOHIDDeviceGetService(d)
            let registryOK = service != 0 && IORegistryEntryGetRegistryEntryID(service, &id) == kIOReturnSuccess && id != 0
            details.append("  registry=\(id) keyboard=\(keyboard) keypad=\(keypad) X=\(x) Y=\(y) wheel=\(wheel) buttons=\(buttons.sorted())")
            var reasons: [String] = []
            if !mouse { reasons.append("no Mouse application collection") }
            if keyboard || keypad || unsafe { reasons.append("combined keyboard/keypad/consumer controls; unsafe to seize") }
            if !x || !y { reasons.append("missing relative X/Y") }
            if buttons.count < 4 { reasons.append("fewer than four standard button usages") }
            if !registryOK { reasons.append("invalid registry service ID") }
            if reasons.isEmpty {
                // The input layout is stable across reconnection of the same
                // interface; include report IDs so different layouts never share calibration.
                let layout = input.map { e in
                    "\(IOHIDElementGetType(e).rawValue)/\(IOHIDElementGetReportID(e))/\(IOHIDElementGetUsagePage(e))/\(IOHIDElementGetUsage(e))/\(IOHIDElementIsRelative(e))/\(IOHIDElementGetLogicalMin(e))/\(IOHIDElementGetLogicalMax(e))"
                }
                let identity = DeviceIdentity(vendor: vendor, product: product, name: name,
                                              transport: transport, serial: str("SerialNumber"), inputLayout: layout)
                results.append(Candidate(id: id, device: d, name: name.isEmpty ? "Kensington HID Mouse" : name,
                                         vendor: vendor, product: product, transport: transport, identity: identity,
                                         usages: buttons.sorted(), relativeX: true, relativeY: true))
                details.append("  ELIGIBLE")
            } else {
                details.append("  REJECT: \(reasons.joined(separator: "; "))")
            }
            for e in input {
                details.append("  page=\(IOHIDElementGetUsagePage(e)) usage=\(IOHIDElementGetUsage(e)) relative=\(IOHIDElementIsRelative(e)) report=\(IOHIDElementGetReportID(e))")
            }
            descriptions.append(details.joined(separator: "\n"))
        }
        lines.append("Kensington interfaces: \(knownCount); eligible interfaces: \(results.count)")
        lines.append(contentsOf: descriptions.sorted())
        lines.append("Discovery only; no device was opened or seized; no input values collected.")
        report = lines.joined(separator: "\n")
        return results.sorted { $0.id < $1.id }
    }
}

final class HIDSession {
    private var device: IOHIDDevice?
    private var frame: InputFrame?
    private var scheduled = false
    private var seized = false
    private var generation: UInt64 = 0
    private var scale: Double = 1
    var onFrame: ((InputFrame, Double) -> Void)?
    var onFailure: ((String) -> Void)?

    init() {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        if tb.denom != 0 { scale = Double(tb.numer) / Double(tb.denom) / 1e9 }
    }

    func open(_ candidate: Candidate, exclusive: Bool) throws {
        close()
        let service = IOHIDDeviceGetService(candidate.device)
        var currentID: UInt64 = 0
        guard service != 0, IORegistryEntryGetRegistryEntryID(service, &currentID) == kIOReturnSuccess,
              currentID == candidate.id else {
            throw ConfigError("设备已断开，请刷新设备列表")
        }
        let created: IOHIDDevice? = IOHIDDeviceCreate(kCFAllocatorDefault, service)
        guard let d = created else { throw ConfigError("无法创建 HID 设备连接") }
        let options = IOOptionBits(exclusive ? kIOHIDOptionsTypeSeizeDevice : kIOHIDOptionsTypeNone)
        let status = IOHIDDeviceOpen(d, options)
        guard status == kIOReturnSuccess else {
            throw ConfigError("打开 HID 失败：\(String(format: "0x%08X", UInt32(bitPattern: status)))。检查输入监控权限、连接方式及 KensingtonWorks。")
        }
        device = d
        seized = exclusive
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputValueCallback(d, { context, result, _, value in
            guard let context else { return }
            let owner = Unmanaged<HIDSession>.fromOpaque(context).takeUnretainedValue()
            guard result == kIOReturnSuccess else { owner.fail("HID 输入读取失败"); return }
            let input: IOHIDValue? = value
            if let input { owner.receive(input) }
        }, context)
        IOHIDDeviceRegisterRemovalCallback(d, { context, _, _ in
            guard let context else { return }
            Unmanaged<HIDSession>.fromOpaque(context).takeUnretainedValue().fail("轨迹球已断开")
        }, context)
        IOHIDDeviceScheduleWithRunLoop(d, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    }

    func close() {
        generation &+= 1
        frame = nil; scheduled = false
        guard let d = device else { return }
        device = nil
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceUnscheduleFromRunLoop(d, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDDeviceRegisterInputValueCallback(d, nil, context)
        IOHIDDeviceRegisterRemovalCallback(d, nil, context)
        // Close even when a device was unplugged. The OS releases on process exit too.
        IOHIDDeviceClose(d, IOOptionBits(seized ? kIOHIDOptionsTypeSeizeDevice : kIOHIDOptionsTypeNone))
        seized = false
    }

    private func fail(_ message: String) {
        let g = generation
        // Never tear down the IOKit object from inside its C callback.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == g, self.device != nil else { return }
            self.onFailure?(message)
        }
    }

    private func receive(_ value: IOHIDValue) {
        guard device != nil else { return }
        let e = IOHIDValueGetElement(value)
        let page = IOHIDElementGetUsagePage(e), usage = IOHIDElementGetUsage(e)
        let relative = IOHIDElementIsRelative(e)
        let supported = (page == 9 && (1...32).contains(usage)) ||
            (relative && ((page == 1 && [0x30, 0x31, 0x38].contains(usage)) || (page == 0x0c && usage == 0x0238)))
        guard supported, IOHIDValueGetLength(value) <= MemoryLayout<Int>.size else { return }
        let ts = IOHIDValueGetTimeStamp(value)
        if frame?.timestamp != ts { flush(); frame = InputFrame(timestamp: ts) }
        frame?.add(page: page, usage: usage, value: IOHIDValueGetIntegerValue(value), relative: relative)
        if !scheduled {
            scheduled = true
            let g = generation
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == g else { return }
                self.scheduled = false
                self.flush()
            }
        }
    }

    private func flush() {
        guard let f = frame else { return }
        frame = nil
        onFrame?(f, f.timestamp == 0 ? ProcessInfo.processInfo.systemUptime : Double(f.timestamp) * scale)
    }
    deinit { close() }
}
#endif
