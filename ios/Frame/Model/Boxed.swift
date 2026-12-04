import Foundation

/// A big value kept on the heap, so the struct around it copies in a few
/// bytes. `PlayerView` held two works whole (`current`, and `delivery`'s
/// picture still on the frame), 3.5 KB, and every read of NowView's
/// `player` copied all of it onto the stack: optimised, the getters under
/// its body took some 300 KB of the main thread's 1 MB, and in 1.145.524
/// opening Ramka overflowed it ("Thread stack size exceeded"; the
/// simulator's main thread has 8 MB, and a Debug build never showed it).
///
/// The JSON is the value's own, as without the box: a missing key or null
/// is nil, nil is left out.
@propertyWrapper
struct Boxed<Value: Sendable>: Sendable {
    private final class Box: Sendable {
        let value: Value
        init(_ value: Value) { self.value = value }
    }

    private var box: Box

    init(wrappedValue: Value) {
        box = Box(wrappedValue)
    }

    var wrappedValue: Value {
        get { box.value }
        set { box = Box(newValue) }
    }
}

extension Boxed: Equatable where Value: Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.box === rhs.box || lhs.wrappedValue == rhs.wrappedValue
    }
}

extension Boxed: Hashable where Value: Hashable {
    func hash(into hasher: inout Hasher) {
        hasher.combine(wrappedValue)
    }
}

extension Boxed: Decodable where Value: Decodable {
    init(from decoder: Decoder) throws {
        self.init(wrappedValue: try decoder.singleValueContainer().decode(Value.self))
    }
}

extension Boxed: Encodable where Value: Encodable {
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue)
    }
}

extension KeyedDecodingContainer {
    /// An optional boxed: missing or null is nil, as a plain optional's
    /// synthesised decoding has it.
    func decode<Wrapped: Decodable & Sendable>(
        _ type: Boxed<Wrapped?>.Type, forKey key: Key
    ) throws -> Boxed<Wrapped?> {
        Boxed(wrappedValue: try decodeIfPresent(Wrapped.self, forKey: key))
    }
}

extension KeyedEncodingContainer {
    /// An optional boxed: nil is left out, as a plain optional's
    /// synthesised encoding has it.
    mutating func encode<Wrapped: Encodable & Sendable>(_ value: Boxed<Wrapped?>, forKey key: Key) throws {
        try encodeIfPresent(value.wrappedValue, forKey: key)
    }
}
