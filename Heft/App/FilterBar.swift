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

/// The row of menus under the title, with a hairline of progress while sizes are read.
final class FilterBar: UIView {
    var onChange: ((Arrangement) -> Void)?
    var arrangement = Arrangement() {
        didSet { updateMenus() }
    }

    private let sort = UIButton(type: .system)
    private let group = UIButton(type: .system)
    private let show = UIButton(type: .system)
    private let line = UIProgressView(progressViewStyle: .bar)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .systemBackground
        let row = UIStackView(arrangedSubviews: [sort, group, show])
        row.spacing = 8
        // Large text sizes can make the row wider than the screen.
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        // Tapping the status bar scrolls to the top only while one scroll view claims it.
        scroll.scrollsToTop = false
        scroll.contentInset = UIEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
        scroll.addSubview(row)
        for view in [scroll, row, line] as [UIView] { view.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(scroll)
        addSubview(line)
        line.alpha = 0
        line.trackTintColor = .clear
        for button in [sort, group, show] {
            button.showsMenuAsPrimaryAction = true
            button.maximumContentSizeCategory = .accessibilityLarge
        }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            scroll.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            row.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            row.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        updateMenus()
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    func showProgress(_ progress: Library.ScanProgress?) {
        if let progress = progress, progress.total > 0 {
            line.setProgress(Float(progress.done) / Float(progress.total), animated: line.alpha > 0)
        }
        line.alpha = progress == nil ? 0 : 1
    }

    private func updateMenus() {
        let now = arrangement
        let dimensions = UIMenu(title: "", options: .displayInline, children: Arrangement.Sort.allCases.map { sort in
            choice(sort.title, sort == now.sort) { $0.setSort(sort) }
        })
        let directions = UIMenu(title: "", options: .displayInline, children: [false, true].map { ascending in
            choice(now.sort.direction(ascending: ascending), ascending == now.ascending) { $0.ascending = ascending }
        })
        sort.menu = UIMenu(title: "Sort by", children: [dimensions, directions])
        group.menu = UIMenu(title: "Group by", children: Arrangement.Grouping.allCases.map { grouping in
            choice(grouping.title, grouping == now.grouping) { $0.grouping = grouping }
        })
        show.menu = UIMenu(title: "Show", children: Arrangement.Filter.allCases.map { filter in
            choice(filter.title, filter == now.filter) { $0.filter = filter }
        })
        style(sort, now.sort.title, now.ascending ? "arrow.up" : "arrow.down", isOn: true)
        style(group, now.grouping == .none ? "No groups" : now.grouping.title, "rectangle.grid.1x2",
              isOn: now.grouping != .none)
        style(show, now.filter.title, "line.3.horizontal.decrease", isOn: now.filter != .all)
        sort.accessibilityLabel = "Sort by \(now.sort.title), \(now.sort.direction(ascending: now.ascending))"
        group.accessibilityLabel = "Group by \(now.grouping.title)"
        show.accessibilityLabel = "Show \(now.filter.title)"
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

    private func style(_ button: UIButton, _ title: String, _ symbol: String, isOn: Bool) {
        var look: UIButton.Configuration = isOn ? .tinted() : .gray()
        look.title = title
        look.image = UIImage(systemName: symbol)
        look.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .footnote, scale: .small)
        look.imagePadding = 5
        look.cornerStyle = .capsule
        look.buttonSize = .small
        button.configuration = look
    }
}
