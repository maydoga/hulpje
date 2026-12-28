import Foundation
import Observation

/// The list of replacements. Every change is saved and in use straight away.
@MainActor
@Observable
final class ReplacementStore {
    private static let key = "replacements.items"

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var onChange: ([Replacement]) -> Void = { _ in }

    var items: [Replacement] {
        didSet {
            guard items != oldValue else { return }
            save()
            onChange(items)
        }
    }

    /// The last removed row and where it stood, for Undo.
    private(set) var removed: (item: Replacement, index: Int)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([Replacement].self, from: data) {
            items = saved
        } else {
            items = Self.fromMacOS(defaults)
            save()
        }
        sort()
    }

    func add() -> Replacement.ID {
        if let empty = items.first(where: { $0.trigger.isEmpty && $0.text.isEmpty }) { return empty.id }
        let item = Replacement(trigger: "", text: "")
        items.append(item)
        return item.id
    }

    func remove(_ id: Replacement.ID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let item = items.remove(at: index)
        removed = item.trigger.isEmpty && item.text.isEmpty ? nil : (item, index)
    }

    func undoRemove() {
        guard let removed else { return }
        items.insert(removed.item, at: min(removed.index, items.count))
        self.removed = nil
    }

    /// Not while editing: a row must not jump away under the cursor.
    func tidy() {
        items.removeAll { $0.trigger.isEmpty && $0.text.isEmpty }
        removed = nil
        sort()
    }

    func isDuplicate(_ item: Replacement) -> Bool {
        guard !item.trigger.isEmpty, let first = items.first(where: { $0.trigger == item.trigger && $0.isComplete }) else { return false }
        return first.id != item.id
    }

    private func sort() {
        items.sort { $0.trigger.localizedStandardCompare($1.trigger) == .orderedAscending }
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(items), forKey: Self.key)
    }

    /// First launch: take over what stands in System Settings > Keyboard > Text
    /// Replacements. Read only; those keep syncing to the iPhone.
    private static func fromMacOS(_ defaults: UserDefaults) -> [Replacement] {
        let rows = defaults.array(forKey: "NSUserDictionaryReplacementItems") as? [[String: Any]] ?? []
        return rows.compactMap { row in
            guard (row["on"] as? NSNumber)?.boolValue ?? true,
                  let trigger = row["replace"] as? String, let text = row["with"] as? String else { return nil }
            return Replacement(trigger: trigger, text: text)
        }
    }
}
