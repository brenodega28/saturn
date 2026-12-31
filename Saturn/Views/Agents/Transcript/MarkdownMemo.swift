import SaturnCore
import SwiftUI

@MainActor
final class MemoCache<Key: Hashable, Value> {
    private final class Node {
        let key: Key
        var value: Value
        weak var prev: Node?
        var next: Node?

        init(key: Key, value: Value) {
            self.key = key
            self.value = value
        }
    }

    private let capacity: Int
    private var map: [Key: Node] = [:]
    private var head: Node?
    private var tail: Node?

    init(capacity: Int) {
        self.capacity = max(1, capacity)
        self.map.reserveCapacity(self.capacity)
    }

    var count: Int { map.count }

    func get(_ key: Key) -> Value? {
        guard let node = map[key] else { return nil }
        moveToFront(node)
        return node.value
    }

    func value(for key: Key, make: () -> Value) -> Value {
        if let node = map[key] {
            moveToFront(node)
            return node.value
        }
        let value = make()
        insertFront(key: key, value: value)
        return value
    }

    func removeAll() {
        var current = head
        while let node = current {
            let next = node.next
            node.prev = nil
            node.next = nil
            current = next
        }
        head = nil
        tail = nil
        map.removeAll(keepingCapacity: true)
    }

    private func insertFront(key: Key, value: Value) {
        if let existing = map[key] {
            existing.value = value
            moveToFront(existing)
            return
        }
        let node = Node(key: key, value: value)
        map[key] = node
        if let currentHead = head {
            node.next = currentHead
            currentHead.prev = node
            head = node
        } else {
            head = node
            tail = node
        }
        if map.count > capacity, let evicted = tail {
            removeTail(evicted)
        }
    }

    private func moveToFront(_ node: Node) {
        guard node !== head else { return }
        let prev = node.prev
        let next = node.next
        prev?.next = next
        if let next {
            next.prev = prev
        } else {
            tail = prev
        }
        node.prev = nil
        node.next = head
        head?.prev = node
        head = node
    }

    private func removeTail(_ node: Node) {
        map[node.key] = nil
        let prev = node.prev
        prev?.next = nil
        node.prev = nil
        tail = prev
        if tail == nil { head = nil }
    }
}

@MainActor
final class MarkdownMemo {
    static let shared = MarkdownMemo()

    private let cache = MemoCache<String, [MarkdownBlock]>(capacity: 500)
    private let parse: (String) -> [MarkdownBlock]
    private let usesIncremental: Bool
    private var streamingParsers: [IncrementalMarkdownParser] = []
    private static let maxStreamingParsers = 8

    init() {
        self.parse = { MarkdownParser.blocks($0) }
        self.usesIncremental = true
    }

    init(parse: @escaping (String) -> [MarkdownBlock]) {
        self.parse = parse
        self.usesIncremental = false
    }

    var cachedEntryCount: Int { cache.count }

    func blocks(_ text: String, isStreaming: Bool = false) -> [MarkdownBlock] {
        if isStreaming {
            guard usesIncremental else { return parse(text) }
            if let index = streamingParsers.firstIndex(where: { $0.matchesPrefix(of: text) }) {
                var parser = streamingParsers.remove(at: index)
                let result = parser.parse(text)
                streamingParsers.insert(parser, at: 0)
                return result
            }
            var parser = IncrementalMarkdownParser()
            let result = parser.parse(text)
            streamingParsers.insert(parser, at: 0)
            if streamingParsers.count > Self.maxStreamingParsers {
                streamingParsers.removeLast()
            }
            return result
        }

        return cache.value(for: text) {
            if usesIncremental, let index = streamingParsers.firstIndex(where: { $0.matchesPrefix(of: text) }) {
                var parser = streamingParsers.remove(at: index)
                return parser.parse(text)
            }
            return parse(text)
        }
    }
}
