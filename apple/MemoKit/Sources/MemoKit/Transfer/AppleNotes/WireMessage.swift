import Foundation
import MemoCore

/// A message in the binary form of Protocol Buffers. Apple does not say what the fields are called, so they go by their numbers.
struct WireMessage {
    private enum Value {
        case number(UInt64)
        case bytes(ArraySlice<UInt8>)
    }

    private var fields: [Int: [Value]] = [:]

    /// `nil` when the bytes are something else.
    init?(_ bytes: ArraySlice<UInt8>) {
        var rest = bytes
        while !rest.isEmpty {
            guard let key = Self.readNumber(&rest), key >> 3 > 0 else { return nil }
            let value: Value
            switch key & 7 {
            case 0:
                guard let number = Self.readNumber(&rest) else { return nil }
                value = .number(number)
            case 1:
                guard let bytes = Self.take(8, &rest) else { return nil }
                value = .bytes(bytes)
            case 2:
                guard let count = Self.readNumber(&rest), let bytes = Self.take(count, &rest) else { return nil }
                value = .bytes(bytes)
            case 5:
                guard let bytes = Self.take(4, &rest) else { return nil }
                value = .bytes(bytes)
            default: return nil
            }
            fields[Int(truncatingIfNeeded: key >> 3), default: []].append(value)
        }
    }

    init?(packed data: Data) {
        guard let bytes = try? unpackGzip(data: data) else { return nil }
        self.init(Array(bytes)[...])
    }

    private static func readNumber(_ rest: inout ArraySlice<UInt8>) -> UInt64? {
        var number: UInt64 = 0
        for shift in stride(from: 0, to: 70, by: 7) {
            guard let byte = rest.popFirst() else { return nil }
            number |= UInt64(byte & 0x7f) << UInt64(shift)
            if byte < 0x80 { return number }
        }
        return nil
    }

    private static func take(_ count: UInt64, _ rest: inout ArraySlice<UInt8>) -> ArraySlice<UInt8>? {
        guard count <= UInt64(rest.count) else { return nil }
        defer { rest = rest.dropFirst(Int(count)) }
        return rest.prefix(Int(count))
    }

    func number(_ field: Int) -> Int? {
        if case .number(let number) = fields[field]?.last { Int(truncatingIfNeeded: number) } else { nil }
    }

    func bytes(_ field: Int) -> ArraySlice<UInt8>? {
        if case .bytes(let bytes) = fields[field]?.last { bytes } else { nil }
    }

    func text(_ field: Int) -> String? { bytes(field).map { String(decoding: $0, as: UTF8.self) } }
    func message(_ field: Int) -> WireMessage? { bytes(field).flatMap(WireMessage.init) }

    func messages(_ field: Int) -> [WireMessage] {
        (fields[field] ?? []).compactMap { if case .bytes(let bytes) = $0 { WireMessage(bytes) } else { nil } }
    }

    func texts(_ field: Int) -> [String] { lists(field).map { String(decoding: $0, as: UTF8.self) } }

    func lists(_ field: Int) -> [ArraySlice<UInt8>] {
        (fields[field] ?? []).compactMap { if case .bytes(let bytes) = $0 { bytes } else { nil } }
    }
}
