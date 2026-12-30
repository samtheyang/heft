import UIKit

/// Where a cell goes, and how much it has to enlarge its text and symbols to undo a zoom.
final class GridCellAttributes: UICollectionViewLayoutAttributes {
    /// UIKit compares and copies attributes outside of the main actor as far as Swift can tell.
    nonisolated(unsafe) var undo: CGFloat = 1

    override func copy(with zone: NSZone? = nil) -> Any {
        let copy = super.copy(with: zone)
        (copy as? GridCellAttributes)?.undo = undo
        return copy
    }

    override func isEqual(_ object: Any?) -> Bool {
        super.isEqual(object) && (object as? GridCellAttributes)?.undo == undo
    }
}

/// Hands `GridGeometry` to the collection view. All the arithmetic lives there.
final class GridLayout: UICollectionViewLayout {
    /// What the geometry is made from. It is rebuilt only when one of these changes.
    private struct Inputs: Equatable {
        let width: CGFloat
        let scale: CGFloat
        let columns: Int
        let style: GridStyle
        let headerHeight: CGFloat
        let counts: [Int]
    }

    /// How the whole view is being scaled from outside. Headers undo it, so that during a zoom the titles
    /// keep their size and place while the cells grow. Two grids whose cells look equally large then line up.
    struct Pose {
        let scale: CGFloat
        /// Where the left edge of the content is on screen.
        let left: CGFloat
    }

    /// The hairlines between photos.
    var style = GridStyle(spacing: 2, lineSpacing: 2)
    var pose = Pose(scale: 1, left: 0)

    var columns = 4
    var headerHeight: CGFloat = 0
    /// Items per section. Set with every `reloadData`, so neither this nor UIKit has to ask per section.
    var counts: [Int] = []
    /// The content is at least this tall, so that a header can stay where it was tapped when its items go.
    var leastHeight: CGFloat = 0
    private(set) var geometry = GridGeometry(width: 0, columns: 1, style: GridStyle(), headerHeight: 0, counts: [], scale: 1)
    private var built: Inputs?

    /// Brings `geometry` up to date now, for callers that need new frames before the next layout pass.
    func refresh() {
        guard let view = collectionView else { return }
        let inputs = Inputs(width: view.bounds.width, scale: max(1, view.traitCollection.displayScale),
                            columns: columns, style: style.undoing(pose.scale), headerHeight: headerHeight / pose.scale, counts: counts)
        guard inputs != built else { return }
        built = inputs
        geometry = GridGeometry(width: inputs.width, columns: columns, style: inputs.style,
                                headerHeight: inputs.headerHeight, counts: counts, scale: inputs.scale)
    }

    /// What it would be like at rest with another column count.
    func geometry(columns: Int) -> GridGeometry {
        GridGeometry(width: geometry.width, columns: columns, style: style, headerHeight: headerHeight, counts: counts,
                     scale: max(1, collectionView?.traitCollection.displayScale ?? 1))
    }

    override class var layoutAttributesClass: AnyClass { GridCellAttributes.self }

    override func prepare() {
        super.prepare()
        refresh()
    }

    override var collectionViewContentSize: CGSize {
        CGSize(width: geometry.width, height: max(geometry.contentHeight, leastHeight))
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        newBounds.width != geometry.width
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        var result: [UICollectionViewLayoutAttributes] = []
        for (section, rows) in geometry.visible(minY: rect.minY, maxY: rect.maxY) {
            if headerHeight > 0 { result.append(header(section)) }
            for row in rows { result.append(cell(IndexPath(item: row, section: section))) }
        }
        return result
    }

    /// UIKit can ask about a path from before a reload, so paths are checked here.
    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard counts.indices.contains(indexPath.section), indexPath.item < counts[indexPath.section] else { return nil }
        return cell(indexPath)
    }

    override func layoutAttributesForSupplementaryView(ofKind elementKind: String,
                                                       at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard headerHeight > 0, counts.indices.contains(indexPath.section) else { return nil }
        return header(indexPath.section)
    }

    private func cell(_ path: IndexPath) -> UICollectionViewLayoutAttributes {
        let attributes = GridCellAttributes(forCellWith: path)
        attributes.undo = style.isSteady ? 1 / pose.scale : 1
        attributes.frame = geometry.itemFrame(section: path.section, row: path.item)
        return attributes
    }

    private func header(_ section: Int) -> UICollectionViewLayoutAttributes {
        let attributes = UICollectionViewLayoutAttributes(
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            with: IndexPath(item: 0, section: section))
        let slot = geometry.headerFrame(section: section)
        attributes.frame = CGRect(x: 0, y: 0, width: slot.width, height: headerHeight)
        attributes.center = CGPoint(x: (slot.width / 2 - pose.left) / pose.scale, y: slot.midY)
        attributes.transform = CGAffineTransform(scaleX: 1 / pose.scale, y: 1 / pose.scale)
        return attributes
    }
}
