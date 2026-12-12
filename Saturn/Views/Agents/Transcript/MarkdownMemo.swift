import SaturnCore
import SwiftUI

@MainActor
final class MemoCache<Key: Hashable, Value> {
    private let capacity: Int
    private var values: [Key: (value: Value, tick: Int)] = [:]
    private var tick = 0

    init(capacity: Int) {
        self.capacity = capacity
    }

    func value(for key: Key, make: () -> Value) -> Value {
        tick += 1
        if let hit = values[key] {
            values[key] = (hit.value, tick)
            return hit.value
        }
        let value = make()
        values[key] = (value, tick)
        if values.count > capacity, let oldest = values.min(by: { $0.value.tick < $1.value.tick })?.key {
            values[oldest] = nil
        }
        return value
    }
}

@MainActor
final class MarkdownMemo {
    static let shared = MarkdownMemo()

    private let cache = MemoCache<String, [MarkdownBlock]>(capacity: 500)
    private let parse: (String) -> [MarkdownBlock]

    init(parse: @escaping (String) -> [MarkdownBlock] = { MarkdownParser.blocks($0) }) {
        self.parse = parse
    }

    func blocks(_ text: String) -> [MarkdownBlock] {
        cache.value(for: text) { parse(text) }
    }
}
