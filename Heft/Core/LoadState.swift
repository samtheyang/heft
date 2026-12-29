import Foundation

/// Where one asset's full-quality load has got to. Photos reports progress and results on different
/// queues, so events can arrive late. The transitions here ignore the ones that no longer apply.
enum LoadState: Equatable {
    /// Asked for, and nothing says yet whether iCloud is involved.
    case opening
    /// Coming from iCloud. 0 to 1, and never goes backward.
    case downloading(Double)
    case ready
    case failed(String)

    enum Event {
        case progress(Double)
        case finished
        case error(String)
        case retry
    }

    mutating func apply(_ event: Event) {
        switch (self, event) {
        case (_, .retry):
            self = .opening
        case (.ready, _), (.failed, .progress):
            break
        case (.downloading(let current), .progress(let value)):
            self = .downloading(max(current, Self.clamp(value)))
        case (_, .progress(let value)):
            self = .downloading(Self.clamp(value))
        case (_, .finished):
            self = .ready
        case (_, .error(let message)):
            self = .failed(message)
        }
    }

    private static func clamp(_ value: Double) -> Double { value.isFinite ? min(1, max(0, value)) : 0 }
}
