import Foundation

/// How the user asked for the library to be shown.
struct Arrangement: Codable, Equatable {
    enum Sort: String, Codable, CaseIterable {
        case size, date, length
    }

    enum Grouping: String, Codable, CaseIterable {
        case none, day, month, year, size, length, category

        /// The sort that runs along the same axis, so both can share one direction.
        var axis: Sort? {
            switch self {
            case .none, .category: return nil
            case .day, .month, .year: return .date
            case .size: return .size
            case .length: return .length
            }
        }
    }

    enum Filter: String, Codable, CaseIterable {
        case all, photos, videos

        func includes(_ kind: MediaKind) -> Bool {
            switch self {
            case .all: return true
            case .photos: return kind == .photo
            case .videos: return kind == .video
            }
        }
    }

    var sort: Sort = .size
    var ascending = false
    var grouping: Grouping = .size
    var filter: Filter = .all

    /// True when a newly read file size can change the order or the groups.
    var dependsOnSize: Bool { sort == .size || grouping == .size || grouping == .category }
}

extension Arrangement {
    /// Groups that ran along the old sort follow it to the new one. "Sort by date" over size groups
    /// would otherwise still lead with the largest files.
    mutating func setSort(_ next: Sort) {
        if grouping.axis == sort, next != sort {
            switch next {
            case .size: grouping = .size
            case .date: grouping = .month
            case .length: grouping = .length
            }
        }
        sort = next
    }
}
