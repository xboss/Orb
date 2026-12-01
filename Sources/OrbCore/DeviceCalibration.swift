import Foundation

/// Registry entry IDs are only valid for a live HID service. Persist a
/// descriptor-based identity instead. Without a serial number this identifies
/// a model/interface profile, not a particular physical unit.
public struct DeviceIdentity: Codable, Equatable {
    public let vendor: Int
    public let product: Int
    public let name: String
    public let transport: String
    public let serial: String
    public let inputLayout: [String]

    public init(vendor: Int, product: Int, name: String, transport: String,
                serial: String, inputLayout: [String]) {
        self.vendor = vendor; self.product = product; self.name = name
        self.transport = transport; self.serial = serial
        self.inputLayout = inputLayout.sorted()
    }
}

public struct DeviceCalibration: Codable, Equatable {
    public let identity: DeviceIdentity
    public let mapping: [Position: Int]

    public init?(identity: DeviceIdentity, calibration: ButtonCalibration,
                 availableUsages: [Int], observedMotionAndWheel: Bool) {
        guard observedMotionAndWheel, calibration.isComplete,
              Set(calibration.mapping.values).isSubset(of: Set(availableUsages)) else { return nil }
        self.identity = identity; self.mapping = calibration.mapping
    }

    public func restore(availableUsages: [Int]) -> ButtonCalibration? {
        guard Set(mapping.values).isSubset(of: Set(availableUsages)) else { return nil }
        return ButtonCalibration(restoring: mapping)
    }

    /// Never guess between simultaneously present interfaces with the same
    /// identity, or between conflicting records in a configuration file.
    public static func matching(_ records: [DeviceCalibration], identity: DeviceIdentity,
                                connected: [DeviceIdentity], availableUsages: [Int]) -> ButtonCalibration? {
        guard connected.filter({ $0 == identity }).count == 1 else { return nil }
        let matches = records.filter { $0.identity == identity }
        guard matches.count == 1 else { return nil }
        return matches[0].restore(availableUsages: availableUsages)
    }
}
