import Foundation

/// The run of items between the one a finger started on and the one it is on now.
struct Sweep {
    /// What a move of the finger changed.
    struct Change: Equatable {
        /// Items that the run now covers.
        let entered: [Range<Int>]
        /// Items that it no longer covers. They go back to how they were before the sweep.
        let left: [Range<Int>]
    }

    private let anchor: Int
    private var run: Range<Int>

    init(from anchor: Int) {
        self.anchor = anchor
        run = anchor..<anchor + 1
    }

    /// The whole run so far, for when it starts.
    var start: Change { Change(entered: [run], left: []) }

    /// Nil when the finger is still on the same item.
    mutating func reach(_ index: Int) -> Change? {
        let next = min(anchor, index)..<max(anchor, index) + 1
        guard next != run else { return nil }
        defer { run = next }
        return Change(entered: Self.parts(of: next, outside: run), left: Self.parts(of: run, outside: next))
    }

    /// Both runs hold the anchor, so there is at most one part on either side.
    private static func parts(of run: Range<Int>, outside other: Range<Int>) -> [Range<Int>] {
        [run.lowerBound..<max(run.lowerBound, other.lowerBound), min(run.upperBound, other.upperBound)..<run.upperBound]
            .filter { !$0.isEmpty }
    }
}
