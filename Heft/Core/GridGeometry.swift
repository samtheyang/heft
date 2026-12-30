import Foundation

/// The room around the squares of a grid.
struct GridStyle: Equatable {
    /// Between two columns.
    var spacing: CGFloat = 0
    /// Between two rows, below the caption.
    var lineSpacing: CGFloat = 0
    /// Left and right of the outer columns.
    var margin: CGFloat = 0
    /// Below each square, for text.
    var caption: CGFloat = 0
    /// While a zoom makes the squares larger or smaller, all of the above keeps its size on screen. That matters
    /// for text and wide gaps. A hairline can grow with the squares, which costs less.
    var isSteady = false

    /// How much a grid with `count` columns has to be scaled for its squares to be as large as they are with
    /// `columns`, which can lie between two counts.
    func scale(of count: Int, as columns: Double, width: CGFloat) -> CGFloat {
        guard isSteady, width > 0 else { return CGFloat(Double(count) / columns) }
        let side = (width - 2 * margin + spacing) / CGFloat(columns) - spacing
        return (CGFloat(count) * side + 2 * margin + CGFloat(count - 1) * spacing) / width
    }

    /// What to lay out so that everything has its own size again once the grid is drawn at `scale`.
    func undoing(_ scale: CGFloat) -> GridStyle {
        guard isSteady else { return self }
        return GridStyle(spacing: spacing / scale, lineSpacing: lineSpacing / scale, margin: margin / scale,
                         caption: caption / scale, isSteady: true)
    }
}

/// Positions for a uniform square grid with section headers. Cost grows with the number of sections,
/// never with the number of items, so a 100,000 item library lays out as fast as a small one.
struct GridGeometry {
    let width: CGFloat
    let columns: Int
    let style: GridStyle
    let headerHeight: CGFloat
    let side: CGFloat
    let contentHeight: CGFloat
    private let counts: [Int]
    /// Top of each section's header.
    private let tops: [CGFloat]

    /// From the top of one row to the top of the next.
    private var pitch: CGFloat { side + style.caption + style.lineSpacing }

    /// `scale` is the screen scale. Cell edges land on whole pixels so thumbnails stay sharp. A steady style is
    /// not rounded, because its sizes change with every frame of a zoom and would jump from pixel to pixel.
    init(width: CGFloat, columns: Int, style: GridStyle, headerHeight: CGFloat, counts: [Int], scale: CGFloat) {
        self.width = width
        self.columns = max(1, columns)
        self.style = style
        self.headerHeight = headerHeight
        self.counts = counts
        let free = max(0, width - 2 * style.margin - style.spacing * CGFloat(self.columns - 1)) / CGFloat(self.columns)
        side = style.isSteady ? free : (free * scale).rounded(.down) / scale
        let pitch = side + style.caption + style.lineSpacing

        var tops: [CGFloat] = []
        tops.reserveCapacity(counts.count)
        var y: CGFloat = 0
        for count in counts {
            tops.append(y)
            let rows = (count + self.columns - 1) / self.columns
            y += headerHeight + CGFloat(rows) * pitch
        }
        self.tops = tops
        contentHeight = y
    }

    func headerFrame(section: Int) -> CGRect {
        CGRect(x: 0, y: tops[section], width: width, height: headerHeight)
    }

    func itemFrame(section: Int, row: Int) -> CGRect {
        let column = row % columns
        // The last column takes the leftover sub-point pixels, so the grid reaches the right edge.
        let x = style.margin + CGFloat(column) * (side + style.spacing)
        return CGRect(x: x,
                      y: tops[section] + headerHeight + CGFloat(row / columns) * pitch,
                      width: column == columns - 1 ? max(side, width - style.margin - x) : side,
                      height: side + style.caption)
    }

    /// The section whose header or cells cover `y`, clamped to the ends. Nil when there are no sections.
    func section(atY y: CGFloat) -> Int? {
        guard !tops.isEmpty else { return nil }
        var low = 0, high = tops.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if tops[middle] <= y { low = middle } else { high = middle - 1 }
        }
        return low
    }

    /// The first item of the grid row at `y`, clamped to a real item.
    func firstItem(atY y: CGFloat) -> (section: Int, row: Int)? {
        guard let section = section(atY: y), counts[section] > 0 else { return nil }
        let line = Int(max(0, (y - tops[section] - headerHeight) / pitch))
        return (section, min(line * columns, counts[section] - 1))
    }

    /// The item closest to a point: the last one of a row that ends early, and the last one of all below the end.
    /// Nil on a header and in a group without items.
    func item(near point: CGPoint) -> (section: Int, row: Int)? {
        guard let section = section(atY: point.y), let first = firstItem(atY: point.y),
              section == 0 && headerHeight == 0 || point.y >= tops[section] + headerHeight else { return nil }
        let column = Int(max(0, (point.x - style.margin) / (side + style.spacing)))
        let start = first.row / columns * columns
        return (section, min(start + min(column, columns - 1), counts[section] - 1))
    }

    /// Sections and item rows that touch the vertical span.
    func visible(minY: CGFloat, maxY: CGFloat) -> [(section: Int, rows: Range<Int>)] {
        guard let first = section(atY: minY), maxY >= 0, minY <= contentHeight else { return [] }
        var result: [(section: Int, rows: Range<Int>)] = []
        var section = first
        while section < tops.count, tops[section] <= maxY {
            let itemsTop = tops[section] + headerHeight
            let stride = pitch
            let firstLine = Int(max(0, ((minY - itemsTop) / stride).rounded(.down)))
            let lastLine = Int(((maxY - itemsTop) / stride).rounded(.down))
            let start = min(firstLine * columns, counts[section])
            let end = lastLine < 0 ? start : min((lastLine + 1) * columns, counts[section])
            result.append((section, start..<max(start, end)))
            section += 1
        }
        return result
    }
}
