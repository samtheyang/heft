import Foundation

/// The groups whose items the user hid, by `GroupKey.name`. Kept between launches.
struct HiddenGroups {
    private let key: String
    private(set) var names: Set<String>

    init(key: String) {
        self.key = key
        names = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    mutating func toggle(_ name: String) {
        if names.remove(name) == nil { names.insert(name) }
        save()
    }

    mutating func set(_ group: [String], isHidden: Bool) {
        if isHidden { names.formUnion(group) } else { names.subtract(group) }
        save()
    }

    private func save() { UserDefaults.standard.set(Array(names), forKey: key) }
}
