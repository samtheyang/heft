import Foundation

/// Size groups, smallest first. Decimal units, matching iOS Settings.
enum SizeBucket: Int, CaseIterable {
    case under1MB, mb1to5, mb5to10, mb10to50, mb50to100, mb100to500, mb500to1GB, over1GB

    private static let upperBounds: [Int64] = [1, 5, 10, 50, 100, 500, 1000].map { $0 * 1_000_000 }

    init(bytes: Int64) {
        let index = Self.upperBounds.firstIndex { bytes < $0 } ?? Self.upperBounds.count
        self = Self(rawValue: index)!
    }

    var title: String {
        switch self {
        case .under1MB: return "Under 1 MB"
        case .mb1to5: return "1 to 5 MB"
        case .mb5to10: return "5 to 10 MB"
        case .mb10to50: return "10 to 50 MB"
        case .mb50to100: return "50 to 100 MB"
        case .mb100to500: return "100 to 500 MB"
        case .mb500to1GB: return "500 MB to 1 GB"
        case .over1GB: return "1 GB and over"
        }
    }
}

/// Video length groups, shortest first.
enum LengthBucket: Int, CaseIterable {
    case under10s, s10to30, s30to60, m1to5, m5to10, m10to30, over30m

    private static let upperBounds: [Double] = [10, 30, 60, 300, 600, 1800]

    init(seconds: Double) {
        let index = Self.upperBounds.firstIndex { seconds < $0 } ?? Self.upperBounds.count
        self = Self(rawValue: index)!
    }

    var title: String {
        switch self {
        case .under10s: return "Under 10 seconds"
        case .s10to30: return "10 to 30 seconds"
        case .s30to60: return "30 to 60 seconds"
        case .m1to5: return "1 to 5 minutes"
        case .m5to10: return "5 to 10 minutes"
        case .m10to30: return "10 to 30 minutes"
        case .over30m: return "30 minutes and over"
        }
    }
}
