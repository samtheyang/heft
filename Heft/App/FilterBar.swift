import UIKit

private extension Arrangement.Sort {
    var title: String {
        switch self {
        case .size: return "Size"
        case .date: return "Date"
        case .length: return "Length"
        }
    }

    func direction(ascending: Bool) -> String {
        switch self {
        case .size: return ascending ? "Smallest first" : "Largest first"
        case .date: return ascending ? "Oldest first" : "Newest first"
        case .length: return ascending ? "Shortest first" : "Longest first"
        }
    }
}

private extension Arrangement.Grouping {
    var title: String {
        switch self {
        case .none: return "None"
        case .day: return "Day"
        case .month: return "Month"
        case .year: return "Year"
        case .size: return "Size"
        case .length: return "Length"
        case .category: return "Category"
        }
    }
}

private extension Arrangement.Filter {
    var title: String {
        switch self {
        case .all: return "All"
        case .photos: return "Photos"
        case .videos: return "Videos"
        }
    }
}

/// How a grid is sorted, grouped and filtered.
final class FilterBar: PillBar {
    var onChange: ((Arrangement) -> Void)?
    /// Asks to hide or show the items of every group.
    var onHideGroups: ((_ isHidden: Bool) -> Void)?
    var arrangement: Arrangement {
        didSet { updateMenus() }
    }

    private let sort = UIButton(type: .system)
    private let group = UIButton(type: .system)
    private let show = UIButton(type: .system)

    init(_ arrangement: Arrangement) {
        self.arrangement = arrangement
        super.init([sort, group, show])
        updateMenus()
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    private func updateMenus() {
        let now = arrangement
        let dimensions = UIMenu(title: "", options: .displayInline, children: Arrangement.Sort.allCases.map { sort in
            choice(sort.title, sort == now.sort) { $0.setSort(sort) }
        })
        let directions = UIMenu(title: "", options: .displayInline, children: [false, true].map { ascending in
            choice(now.sort.direction(ascending: ascending), ascending == now.ascending) { $0.ascending = ascending }
        })
        sort.menu = UIMenu(title: "Sort by", children: [dimensions, directions])
        var groups: [UIMenuElement] = Arrangement.Grouping.allCases.map { grouping in
            choice(grouping.title, grouping == now.grouping) { $0.grouping = grouping }
        }
        if now.grouping != .none {
            groups.append(UIMenu(title: "", options: .displayInline, children: [
                UIAction(title: "Hide All Groups", image: UIImage(systemName: "chevron.right")) { [weak self] _ in
                    self?.onHideGroups?(true)
                },
                UIAction(title: "Show All Groups", image: UIImage(systemName: "chevron.down")) { [weak self] _ in
                    self?.onHideGroups?(false)
                },
            ]))
        }
        group.menu = UIMenu(title: "Group by", children: groups)
        let kinds = UIMenu(title: "", options: .displayInline, children: Arrangement.Filter.allCases.map { filter in
            choice(filter.title, filter == now.filter) { $0.filter = filter }
        })
        let favorites = UIMenu(title: "", options: .displayInline, children: [
            choice("Favorites Only", now.favoritesOnly) { $0.favoritesOnly.toggle() },
        ])
        show.menu = UIMenu(title: "Show", children: [kinds, favorites])
        sort.showPill(now.sort.title, now.ascending ? "arrow.up" : "arrow.down", isOn: true)
        group.showPill(now.grouping == .none ? "No groups" : now.grouping.title, "rectangle.grid.1x2",
                       isOn: now.grouping != .none)
        let shown = !now.favoritesOnly ? now.filter.title : now.filter == .all ? "Favorites" : "Favorite \(now.filter.title)"
        show.showPill(shown, now.favoritesOnly ? "heart.fill" : "line.3.horizontal.decrease",
                      isOn: now.filter != .all || now.favoritesOnly)
        sort.accessibilityLabel = "Sort by \(now.sort.title), \(now.sort.direction(ascending: now.ascending))"
        group.accessibilityLabel = "Group by \(now.grouping.title)"
        show.accessibilityLabel = "Show \(shown)"
    }

    private func choice(_ title: String, _ isOn: Bool, _ edit: @escaping (inout Arrangement) -> Void) -> UIAction {
        UIAction(title: title, state: isOn ? .on : .off) { [weak self] _ in
            guard let self = self else { return }
            var next = self.arrangement
            edit(&next)
            guard next != self.arrangement else { return }
            self.arrangement = next
            self.onChange?(next)
        }
    }
}
