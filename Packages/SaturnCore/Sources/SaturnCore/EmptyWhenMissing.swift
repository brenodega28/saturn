public protocol EmptyDefault: Codable {
    init()
}

extension Array: EmptyDefault where Element: Codable {}
extension Dictionary: EmptyDefault where Key: Codable, Value: Codable {}
extension String: EmptyDefault {}
extension Bool: EmptyDefault {}
extension Double: EmptyDefault {}

@propertyWrapper
public struct EmptyWhenMissing<Value: EmptyDefault>: Codable {
    public var wrappedValue: Value

    public init() { wrappedValue = Value() }
    fileprivate init(value: Value) { wrappedValue = value }
    public init(from decoder: Decoder) throws { wrappedValue = try decoder.singleValueContainer().decode(Value.self) }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue)
    }
}

extension EmptyWhenMissing: Sendable where Value: Sendable {}
extension EmptyWhenMissing: Equatable where Value: Equatable {}
extension EmptyWhenMissing: Hashable where Value: Hashable {}

extension KeyedDecodingContainer {
    public func decode<Value>(_ type: EmptyWhenMissing<Value>.Type, forKey key: Key) throws -> EmptyWhenMissing<Value> {
        EmptyWhenMissing(value: try decodeIfPresent(Value.self, forKey: key) ?? Value())
    }
}

extension KeyedEncodingContainer {
    public mutating func encode<Value>(_ value: EmptyWhenMissing<Value>, forKey key: Key) throws {
        try encode(value.wrappedValue, forKey: key)
    }
}
