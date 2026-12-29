import Foundation

/// What one screen asks of the library: everything or one album, in the arrangement picked there.
/// The screen owns it and uses it on the main thread.
final class Feed {
    enum Scope: Equatable {
        case library
        case album(String)

        /// One arrangement for the library, and one that all albums share.
        fileprivate var arrangementKey: String { self == .library ? "arrangement" : "albumArrangement" }
        fileprivate var firstArrangement: Arrangement {
            self == .library ? Arrangement() : Arrangement(sort: .size, grouping: .none)
        }
    }

    enum Update {
        case snapshot(Snapshot)
        /// The album no longer exists.
        case gone
    }

    let scope: Scope
    /// Called with the current state soon after the feed is made, and then after every change.
    var onUpdate: ((Update) -> Void)?
    var arrangement: Arrangement {
        didSet {
            guard arrangement != oldValue else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(arrangement), forKey: scope.arrangementKey)
            library.publish(to: self)
        }
    }

    private let library: Library

    init(_ scope: Scope, of library: Library) {
        self.scope = scope
        self.library = library
        let saved = UserDefaults.standard.data(forKey: scope.arrangementKey)
        arrangement = saved.flatMap { try? JSONDecoder().decode(Arrangement.self, from: $0) } ?? scope.firstArrangement
        library.publish(to: self)
    }
}
