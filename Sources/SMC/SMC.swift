import Foundation
import IOKit

/// The System Management Controller, which runs the fans. Anyone may read its keys; only root may write
/// them, which is why fan speeds are set by the raymarch-fan helper.
public final class SMC {
    public struct KeyInfo: Equatable, Sendable {
        public let size: Int
        /// Four characters, e.g. "flt " (Apple silicon), "fpe2" (Intel), "ui8 ".
        public let type: String
    }

    public enum Failure: Error, CustomStringConvertible {
        case noService
        case open(kern_return_t)
        case call(String, kern_return_t)
        case status(String, UInt8)
        case notPrivileged

        public var description: String {
            switch self {
            case .noService: return "no AppleSMC service"
            case .open(let r): return String(format: "could not open the SMC (0x%08x)", UInt32(bitPattern: r))
            case .call(let k, let r): return String(format: "SMC call for %@ failed (0x%08x)", k, UInt32(bitPattern: r))
            case .status(let k, let s): return "SMC refused \(k) (status \(s))"
            case .notPrivileged: return "setting fan speeds needs root"
            }
        }
    }

    private let connection: io_connect_t

    public init() throws {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { throw Failure.noService }
        defer { IOObjectRelease(service) }
        var c: io_connect_t = 0
        let r = IOServiceOpen(service, mach_task_self_, 0, &c)
        guard r == kIOReturnSuccess else { throw Failure.open(r) }
        connection = c
    }

    deinit { IOServiceClose(connection) }

    // SMCKeyData_t from the kernel's AppleSMC user client: 80 bytes, laid out as C lays it out.
    private static let size = 80
    private enum Offset {
        static let key = 0, dataSize = 28, dataType = 32, result = 40, command = 42, bytes = 48
    }
    private enum Command: UInt8 { case read = 5, write = 6, keyInfo = 9 }

    private func call(_ key: String, _ command: Command, info: KeyInfo? = nil, bytes: [UInt8] = []) throws -> [UInt8] {
        var input = [UInt8](repeating: 0, count: Self.size)
        Self.put(Self.code(key), at: Offset.key, in: &input)
        input[Offset.command] = command.rawValue
        if let info {
            Self.put(UInt32(info.size), at: Offset.dataSize, in: &input)
            Self.put(Self.code(info.type), at: Offset.dataType, in: &input)
        }
        for (i, b) in bytes.prefix(32).enumerated() { input[Offset.bytes + i] = b }
        var output = [UInt8](repeating: 0, count: Self.size)
        var outSize = Self.size
        let r = input.withUnsafeBytes { i in
            output.withUnsafeMutableBytes { o in
                IOConnectCallStructMethod(connection, 2, i.baseAddress, Self.size, o.baseAddress, &outSize)
            }
        }
        if r == kIOReturnNotPrivileged { throw Failure.notPrivileged }
        guard r == kIOReturnSuccess else { throw Failure.call(key, r) }
        guard output[Offset.result] == 0 else { throw Failure.status(key, output[Offset.result]) }
        return output
    }

    /// nil when the Mac has no such key.
    public func info(_ key: String) -> KeyInfo? {
        guard let out = try? call(key, .keyInfo) else { return nil }
        let size = Int(Self.get(out, at: Offset.dataSize))
        return KeyInfo(size: size, type: Self.string(Self.get(out, at: Offset.dataType)))
    }

    public func read(_ key: String) throws -> (KeyInfo, [UInt8]) {
        guard let info = info(key) else { throw Failure.status(key, 0x84) }
        let out = try call(key, .read, info: info)
        return (info, Array(out[Offset.bytes..<(Offset.bytes + min(info.size, 32))]))
    }

    public func number(_ key: String) -> Double? {
        guard let (info, bytes) = try? read(key) else { return nil }
        return SMCValue.decode(type: info.type, bytes: bytes)
    }

    public func write(_ key: String, _ value: Double) throws {
        guard let info = info(key) else { throw Failure.status(key, 0x84) }
        guard let bytes = SMCValue.encode(value, type: info.type, size: info.size) else {
            throw Failure.status(key, 0xff)
        }
        _ = try call(key, .write, info: info, bytes: bytes)
    }

    private static func code(_ s: String) -> UInt32 {
        s.utf8.prefix(4).reduce(0) { $0 << 8 | UInt32($1) }
    }
    private static func string(_ c: UInt32) -> String {
        String(bytes: (0..<4).map { UInt8(truncatingIfNeeded: c >> (24 - 8 * $0)) }, encoding: .ascii) ?? ""
    }
    private static func put(_ v: UInt32, at o: Int, in b: inout [UInt8]) {
        withUnsafeBytes(of: v.littleEndian) { for i in 0..<4 { b[o + i] = $0[i] } }
    }
    private static func get(_ b: [UInt8], at o: Int) -> UInt32 {
        (0..<4).reduce(0) { $0 | UInt32(b[o + $1]) << (8 * $1) }
    }
}

/// Numbers in the SMC's encodings.
public enum SMCValue {
    public static func decode(type: String, bytes: [UInt8]) -> Double? {
        switch type {
        case "flt ":
            guard bytes.count >= 4 else { return nil }
            let bits = (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[$1]) << (8 * $1) }
            return Double(Float(bitPattern: bits))
        case "fpe2":
            guard bytes.count >= 2 else { return nil }
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) / 4
        case "ui8 ", "si8 ":
            guard let b = bytes.first else { return nil }
            return type == "ui8 " ? Double(b) : Double(Int8(bitPattern: b))
        case "ui16":
            guard bytes.count >= 2 else { return nil }
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1]))
        case "ui32":
            guard bytes.count >= 4 else { return nil }
            return Double((0..<4).reduce(UInt32(0)) { $0 << 8 | UInt32(bytes[$1]) })
        default:
            return nil
        }
    }

    public static func encode(_ value: Double, type: String, size: Int) -> [UInt8]? {
        guard value.isFinite, value >= 0 else { return nil }
        let bytes: [UInt8]
        switch type {
        case "flt ":
            let bits = Float(value).bitPattern
            bytes = (0..<4).map { UInt8(truncatingIfNeeded: bits >> (8 * $0)) }
        case "fpe2":
            let v = UInt16(min(value * 4, Double(UInt16.max)).rounded())
            bytes = [UInt8(v >> 8), UInt8(v & 0xff)]
        case "ui8 ":
            bytes = [UInt8(min(value, 255).rounded())]
        case "ui16":
            let v = UInt16(min(value, Double(UInt16.max)).rounded())
            bytes = [UInt8(v >> 8), UInt8(v & 0xff)]
        case "ui32":
            let v = UInt32(min(value, Double(UInt32.max)).rounded())
            bytes = (0..<4).map { UInt8(truncatingIfNeeded: v >> (24 - 8 * $0)) }
        default:
            return nil
        }
        return bytes.count == size ? bytes : nil
    }
}

/// The fans as the SMC reports them, and the writes that set them.
public enum SMCFans {
    public struct Fan: Equatable, Sendable {
        public let index: Int
        public let actual: Double
        public let minimum: Double
        public let maximum: Double
        public let target: Double
        public let manual: Bool

        public init(index: Int, actual: Double, minimum: Double, maximum: Double, target: Double, manual: Bool) {
            self.index = index
            self.actual = actual
            self.minimum = minimum
            self.maximum = maximum
            self.target = target
            self.manual = manual
        }
    }

    /// The mode key: "F0Md" on most Macs, "F0md" on some.
    static func modeKey(_ smc: SMC, _ i: Int) -> String? {
        ["F\(i)Md", "F\(i)md"].first { smc.info($0) != nil }
    }

    public static func read(_ smc: SMC) -> [Fan] {
        let count = Int(smc.number("FNum") ?? 0)
        return (0..<max(0, min(count, 8))).compactMap { i in
            guard let actual = smc.number("F\(i)Ac") else { return nil }
            // 1 is manual; 0 is automatic, and Apple silicon reports 3 while thermalmonitord runs it.
            let manual = modeKey(smc, i).flatMap { smc.number($0) } == 1
            return Fan(index: i, actual: actual, minimum: smc.number("F\(i)Mn") ?? 0,
                       maximum: smc.number("F\(i)Mx") ?? 0, target: smc.number("F\(i)Tg") ?? 0, manual: manual)
        }
    }

    /// Sets fans (all when `index` is nil) to `rpm`, clamped to each fan's range. Needs root.
    public static func set(_ smc: SMC, rpm: Double, index: Int? = nil) throws {
        let fans = read(smc).filter { index == nil || $0.index == index }
        guard !fans.isEmpty else { throw SMC.Failure.status("F\(index ?? 0)Ac", 0x84) }
        // On Apple silicon thermalmonitord owns the fans until Ftst is set; then manual mode is
        // accepted once it lets go, which can take a few seconds.
        let unlock = smc.info("Ftst") != nil
        if unlock { try smc.write("Ftst", 1) }
        for fan in fans {
            guard let mode = modeKey(smc, fan.index) else { continue }
            var tries = 0
            while true {
                do {
                    try smc.write(mode, 1)
                    if smc.number(mode) == 1 { break }
                } catch SMC.Failure.notPrivileged {
                    throw SMC.Failure.notPrivileged
                } catch {
                    if !unlock || tries >= 40 { throw error }
                }
                tries += 1
                if tries > 40 { break }
                usleep(250_000)
            }
        }
        for fan in fans {
            let target = fan.maximum > fan.minimum ? min(max(rpm, fan.minimum), fan.maximum) : rpm
            try smc.write("F\(fan.index)Tg", target)
        }
    }

    /// Gives every fan back to macOS. Needs root.
    public static func automatic(_ smc: SMC) throws {
        for fan in read(smc) {
            if let mode = modeKey(smc, fan.index) { try smc.write(mode, 0) }
        }
        if smc.info("Ftst") != nil { try smc.write("Ftst", 0) }
    }
}
