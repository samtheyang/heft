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

    }

    var sort: Sort = .size
    var ascending = false
    var grouping: Grouping = .size
    var filter: Filter = .all
    /// Narrows `filter` further, so that favorite videos are one choice of each.
    var favoritesOnly = false

    func includes(_ item: MediaItem) -> Bool {
        if favoritesOnly, !item.isFavorite { return false }
        switch filter {
        case .all: return true
        case .photos: return item.kind == .photo
        case .videos: return item.kind == .video
        }
    }

    /// True when a newly read file size can change the order or the groups.
    var dependsOnSize: Bool { sort == .size || grouping == .size || grouping == .category }
}

extension Arrangement {
    /// Settings saved by an older version lack what came later. Those start at their defaults, so an
    /// update never resets the rest.
    init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        sort = try saved.decodeIfPresent(Sort.self, forKey: .sort) ?? sort
        ascending = try saved.decodeIfPresent(Bool.self, forKey: .ascending) ?? ascending
        grouping = try saved.decodeIfPresent(Grouping.self, forKey: .grouping) ?? grouping
        filter = try saved.decodeIfPresent(Filter.self, forKey: .filter) ?? filter
        favoritesOnly = try saved.decodeIfPresent(Bool.self, forKey: .favoritesOnly) ?? favoritesOnly
    }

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
