import Foundation
import IOKit

/// One power offer a charger advertises over USB Power Delivery (a "PDO").
struct PowerOffer: Equatable {
    enum Kind: Equatable { case fixed, variable, battery, pps, avs }
    let kind: Kind
    let minVolts: Double
    let maxVolts: Double
    let maxAmps: Double
    let maxWatts: Double

    /// Decodes a raw 32-bit PDO as defined by the USB PD 3.x specification.
    init?(raw: UInt32) {
        let fifty = { (v: UInt32) in Double(v) * 0.05 }
        let ten = { (v: UInt32) in Double(v) * 0.01 }
        switch raw >> 30 {
        case 0: // Fixed supply
            let v = fifty((raw >> 10) & 0x3FF), a = ten(raw & 0x3FF)
            guard v > 0 else { return nil }
            kind = .fixed; minVolts = v; maxVolts = v; maxAmps = a; maxWatts = v * a
        case 1: // Battery: min/max volts, max watts
            let maxV = fifty((raw >> 20) & 0x3FF), minV = fifty((raw >> 10) & 0x3FF)
            let w = Double(raw & 0x3FF) * 0.25
            kind = .battery; minVolts = minV; maxVolts = maxV; maxWatts = w
            maxAmps = maxV > 0 ? w / maxV : 0
        case 2: // Variable: min/max volts, max amps
            let maxV = fifty((raw >> 20) & 0x3FF), minV = fifty((raw >> 10) & 0x3FF), a = ten(raw & 0x3FF)
            kind = .variable; minVolts = minV; maxVolts = maxV; maxAmps = a; maxWatts = maxV * a
        default: // Augmented: PPS or EPR AVS
            switch (raw >> 28) & 0x3 {
            case 0: // SPR PPS
                let maxV = Double((raw >> 17) & 0xFF) * 0.1, minV = Double((raw >> 8) & 0xFF) * 0.1
                let a = Double(raw & 0x7F) * 0.05
                kind = .pps; minVolts = minV; maxVolts = maxV; maxAmps = a; maxWatts = maxV * a
            case 1: // EPR AVS
                let maxV = Double((raw >> 17) & 0x1FF) * 0.1, minV = Double((raw >> 8) & 0xFF) * 0.1
                let w = Double(raw & 0xFF)
                kind = .avs; minVolts = minV; maxVolts = maxV; maxWatts = w
                maxAmps = maxV > 0 ? w / maxV : 0
            default:
                return nil
            }
        }
    }

    var label: String {
        switch kind {
        case .fixed:
            return "\(Fmt.volts(maxVolts)) × \(Fmt.amps(maxAmps))  =  \(Fmt.watts(maxWatts))"
        case .pps:
            return "\(Fmt.volts(minVolts))–\(Fmt.volts(maxVolts)) × \(Fmt.amps(maxAmps))  =  up to \(Fmt.watts(maxWatts))  (PPS)"
        case .avs:
            return "\(Fmt.volts(minVolts))–\(Fmt.volts(maxVolts))  =  up to \(Fmt.watts(maxWatts))  (AVS)"
        case .variable, .battery:
            return "\(Fmt.volts(minVolts))–\(Fmt.volts(maxVolts))  =  up to \(Fmt.watts(maxWatts))"
        }
    }
}

/// One charging-capable port on the Mac and whatever is plugged into it.
struct ChargePort: Equatable {
    let index: Int
    let name: String
    let offers: [PowerOffer]
    /// The power this port's contract was negotiated for, when it is the one in use.
    let negotiatedWatts: Double
    /// USB vendor ID of the thing plugged in, from its PD identity, if it sent one.
    let vendorID: Int?

    var hasSource: Bool { !offers.isEmpty || negotiatedWatts > 0 }
    var inUse: Bool { negotiatedWatts > 0 }
    var bestWatts: Double { max(negotiatedWatts, offers.map(\.maxWatts).max() ?? 0) }

    var vendorName: String? {
        guard let vid = vendorID, vid != 0 else { return nil }
        if let known = Self.vendors[vid] { return known }
        return String(format: "USB vendor 0x%04X", vid)
    }

    /// Well-known USB vendor IDs; anything else shows as its hex ID.
    static let vendors: [Int: String] = [
        0x05AC: "Apple", 0x050D: "Belkin", 0x04E8: "Samsung", 0x18D1: "Google",
        0x291A: "Anker", 0x413C: "Dell", 0x17EF: "Lenovo", 0x03F0: "HP",
        0x045E: "Microsoft", 0x2188: "CalDigit", 0x1D5C: "Fresco Logic (dock/hub chip)",
        0x0BDA: "Realtek (dock/hub chip)", 0x2109: "VIA Labs (dock/hub chip)",
        0x0451: "Texas Instruments", 0x8087: "Intel",
    ]
}

/// Everything ChargerBar shows, read in one go.
struct PowerSnapshot: Equatable {
    var externalConnected = false
    var isCharging = false
    var fullyCharged = false
    var batteryPercent: Int?
    /// The charger macOS is running from: rated watts and the negotiated voltage/current.
    var adapterWatts: Double = 0
    var adapterVolts: Double = 0
    var adapterAmps: Double = 0
    /// Live power coming in from the charger, right now.
    var inputWatts: Double = 0
    var inputVolts: Double = 0
    var inputAmps: Double = 0
    /// What the whole Mac is using right now (from the charger and/or battery).
    var systemWatts: Double = 0
    /// Positive while charging, negative while the battery is being drained.
    var batteryWatts: Double = 0
    var ports: [ChargePort] = []
    var hasPortData = false

    var activePort: ChargePort? { ports.first(where: \.inUse) }
}

enum PowerReader {
    static func read() throws -> PowerSnapshot {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { throw AppError(.noBatteryService, "IOService AppleSmartBattery not found") }
        defer { IOObjectRelease(service) }
        var unmanaged: Unmanaged<CFMutableDictionary>?
        let kr = IORegistryEntryCreateCFProperties(service, &unmanaged, kCFAllocatorDefault, 0)
        guard kr == KERN_SUCCESS, let dict = unmanaged?.takeRetainedValue() as? [String: Any] else {
            throw AppError(.noBatteryService, "IORegistryEntryCreateCFProperties returned \(kr)")
        }
        return snapshot(from: dict, portNames: portNames())
    }

    /// Pure decoding step, separate so it can be tested with saved data.
    static func snapshot(from d: [String: Any], portNames: [(name: String, vendorID: Int?)]) -> PowerSnapshot {
        var s = PowerSnapshot()
        s.externalConnected = bool(d["ExternalConnected"])
        s.isCharging = bool(d["IsCharging"])
        s.fullyCharged = bool(d["FullyCharged"])
        if let pct = int(d["CurrentCapacity"]), let max = int(d["MaxCapacity"]), max > 0 {
            // On Apple silicon these are already percentages (MaxCapacity = 100).
            s.batteryPercent = max == 100 ? pct : Int((Double(pct) / Double(max) * 100).rounded())
        }
        if let a = d["AdapterDetails"] as? [String: Any] {
            s.adapterWatts = Double(int(a["Watts"]) ?? 0)
            s.adapterVolts = Double(int(a["AdapterVoltage"]) ?? 0) / 1000
            s.adapterAmps = Double(int(a["Current"]) ?? 0) / 1000
        }
        if let t = d["PowerTelemetryData"] as? [String: Any] {
            s.inputWatts = Double(int(t["SystemPowerIn"]) ?? 0) / 1000
            s.inputVolts = Double(int(t["SystemVoltageIn"]) ?? 0) / 1000
            s.inputAmps = Double(int(t["SystemCurrentIn"]) ?? 0) / 1000
            s.systemWatts = Double(int(t["SystemLoad"]) ?? 0) / 1000
        }
        if let mA = int(d["InstantAmperage"]) ?? int(d["Amperage"]), let mV = int(d["Voltage"]) {
            s.batteryWatts = Double(mA) * Double(mV) / 1_000_000
        }
        if !s.externalConnected {
            s.inputWatts = 0; s.inputVolts = 0; s.inputAmps = 0
            s.adapterWatts = 0; s.adapterVolts = 0; s.adapterAmps = 0
        }

        if let info = d["PortControllerInfo"] as? [[String: Any]] {
            s.hasPortData = true
            for (i, p) in info.enumerated() {
                let count = int(p["PortControllerNPDOs"]) ?? 0
                let raw = (p["PortControllerPortPDO"] as? [NSNumber] ?? []).prefix(max(0, count))
                let offers = raw.compactMap { PowerOffer(raw: UInt32(truncatingIfNeeded: $0.int64Value)) }
                let negotiated = Double(int(p["PortControllerMaxPower"]) ?? 0) / 1000
                let named = i < portNames.count ? portNames[i] : (name: "Port \(i + 1)", vendorID: nil)
                s.ports.append(ChargePort(index: i, name: named.name, offers: offers,
                                          negotiatedWatts: s.externalConnected ? negotiated : 0,
                                          vendorID: named.vendorID))
            }
        }
        return s
    }

    /// Physical names for the port controllers, in the same order as
    /// PortControllerInfo: the hpmN bus devices sorted by N, each holding one
    /// port's "Power In" feature ("Port-USB-C@2/Power In") and, when something
    /// that speaks USB PD is plugged in, its identity ("SOP", with a vendor ID).
    static func portNames() -> [(name: String, vendorID: Int?)] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleHPMBusDevice"), &iterator) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iterator) }
        var found: [(order: Int, name: String, vendorID: Int?)] = []
        while case let bus = IOIteratorNext(iterator), bus != 0 {
            defer { IOObjectRelease(bus) }
            var nameBuf = [CChar](repeating: 0, count: 128)
            IORegistryEntryGetName(bus, &nameBuf)
            let busName = String(cString: nameBuf)
            let order = Int(busName.drop(while: { !$0.isNumber })) ?? Int.max
            var portName: String?
            var vendor: Int?
            var children: io_iterator_t = 0
            if IORegistryEntryCreateIterator(bus, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &children) == KERN_SUCCESS {
                while case let c = IOIteratorNext(children), c != 0 {
                    if portName == nil, IOObjectConformsTo(c, "IOPortFeaturePowerIn") != 0,
                       let desc = property(c, "Description") as? String {
                        portName = prettyPortName(desc)
                    }
                    if vendor == nil, IOObjectConformsTo(c, "IOPortTransportComponentCCUSBPDSOP") != 0 {
                        vendor = int(property(c, "Vendor ID"))
                    }
                    IOObjectRelease(c)
                }
                IOObjectRelease(children)
            }
            if let portName { found.append((order, portName, vendor)) }
        }
        return found.sorted { $0.order < $1.order }.map { ($0.name, $0.vendorID) }
    }

    /// "Port-USB-C@2/Power In" → "USB-C port 2"; "Port-MagSafe 3@1/Power In" → "MagSafe".
    static func prettyPortName(_ desc: String) -> String {
        var s = desc
        if s.hasPrefix("Port-") { s.removeFirst(5) }
        if let slash = s.firstIndex(of: "/") { s = String(s[..<slash]) }
        let parts = s.split(separator: "@", maxSplits: 1).map(String.init)
        let type = parts.first ?? s
        if type.hasPrefix("MagSafe") { return "MagSafe" }
        return parts.count == 2 ? "\(type) port \(parts[1])" : type
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func int(_ v: Any?) -> Int? {
        (v as? NSNumber).map { Int(truncatingIfNeeded: $0.int64Value) }
    }

    private static func bool(_ v: Any?) -> Bool { (v as? NSNumber)?.boolValue ?? false }
}

enum Fmt {
    static func watts(_ w: Double) -> String {
        let r = (w * 10).rounded() / 10
        return r == r.rounded() ? "\(Int(r)) W" : String(format: "%.1f W", r)
    }
    static func volts(_ v: Double) -> String {
        let r = (v * 100).rounded() / 100
        return r == r.rounded() ? "\(Int(r)) V" : trimmed(r) + " V"
    }
    static func amps(_ a: Double) -> String { String(format: "%.2f A", a) }
    private static func trimmed(_ x: Double) -> String {
        var s = String(format: "%.2f", x)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }
}
