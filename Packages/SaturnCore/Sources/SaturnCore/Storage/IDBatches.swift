extension [Int64] {
    var queryBatches: [[Int64]] {
        stride(from: 0, to: count, by: 400).map { Array(self[$0..<Swift.min($0 + 400, count)]) }
    }

    var placeholders: String {
        [String](repeating: "?", count: count).joined(separator: ", ")
    }
}
