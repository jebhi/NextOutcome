import Foundation

enum NativePagePosition {
    /// Recovered onScrollProgress producer. Overscroll remains part of the raw coordinate.
    static func progress(offset: Double, width: Double) -> Double? {
        guard width > 0 else { return nil }
        return offset / width
    }

    static func pageIndex(progress: Double) -> Int? {
        Int(exactly: progress.rounded(.toNearestOrAwayFromZero))
    }

    /// Prepare both ends of a long animated jump. Include the old active page once
    /// so its subscriptions and accessibility are switched off before it is parked.
    static func hostIndices(count: Int, selected: Int?, viewport: Int?, previouslyActive: Int?) -> [Int] {
        guard count > 0 else { return [] }
        var indices = Set<Int>()
        for index in [selected ?? 0, viewport].compactMap({ $0 }) where (0..<count).contains(index) {
            indices.formUnion(max(0, index - 1)...min(count - 1, index + 1))
        }
        if let previouslyActive, (0..<count).contains(previouslyActive) { indices.insert(previouslyActive) }
        return indices.sorted()
    }

    /// Use the pager's installed catalog. Its indices can differ from a pending catalog during a drag.
    static func span(_ position: Double, count: Int) -> (lower: Int, upper: Int, fraction: Double)? {
        guard position.isFinite, count > 0 else { return nil }
        let bounded = min(Double(count - 1), max(0, position))
        let lower = Int(bounded)
        return (lower, min(lower + 1, count - 1), bounded - Double(lower))
    }

    static func physicalIndex(_ index: Int, count: Int, rightToLeft: Bool) -> Double {
        let clamped = min(max(0, count - 1), max(0, index))
        return Double(rightToLeft ? max(0, count - 1 - clamped) : clamped)
    }

    static func logicalPosition(offset: Double, width: Double, count: Int, rightToLeft: Bool) -> Double {
        guard let physical = progress(offset: offset, width: width), physical.isFinite, count > 0 else { return 0 }
        let logical = rightToLeft ? Double(count - 1) - physical : physical
        return min(Double(count - 1), max(0, logical))
    }
}
