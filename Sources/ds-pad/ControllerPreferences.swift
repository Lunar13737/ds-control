import DSRuntime
import Foundation

/// Preferences belonging to this installation only. The configuration,
/// including the actual bindings and droplets, stays in ConfigurationStore.
struct ControllerPreferences {
    private let store: UserDefaults
    private static let input = "controllers.preferredFamily"
    private static let layout = "controllers.lastXboxLayout"
    private static let additions = "controllers.xbox.additions.v1"
    init(store: UserDefaults = .standard) { self.store = store }

    var family: ConnectionRuntime.InputFamily {
        get { .init(rawValue: store.string(forKey: Self.input) ?? "") ?? .auto }
        nonmutating set { store.set(newValue.rawValue, forKey: Self.input) }
    }

    /// A layout is only a view preference. It cannot turn a missing pad
    /// into an input source or change which family Auto will admit.
    func offlineXbox(showXbox: Bool) -> Bool {
        switch family {
        case .auto: return (store.object(forKey: Self.layout) as? Bool) ?? showXbox
        case .xbox: return true
        case .dualsense: return false
        }
    }

    func rememberConnected(xbox: Bool) {
        guard (store.object(forKey: Self.layout) as? Bool) != xbox else { return }
        store.set(xbox, forKey: Self.layout)
    }

    /// Only the additions actually made by Expanded are eligible for undo.
    /// No baseline copy of a person's config, macros or app list is retained.
    private struct Addition: Codable {
        struct Cell: Codable { let action, name, symbol: String }
        let kind, input, action: String
        let previous: String?
        let cell: Cell?
        let existingWheel: Bool?

        var valid: Bool {
            switch kind {
            case "key":
                let actions = ["tap:r3": "cmd_grave", "seq:l1>l3": "keyboard_toggle"]
                return actions[input] == action && (previous == nil || previous == "none")
                    && cell == nil && existingWheel == nil
            case "wheel":
                let symbols = ["copy": "copy", "paste": "clipboard-paste", "undo": "undo-2", "redo": "redo-2",
                               "selectAll": "square-dashed", "cmd_tab": "app-window", "zoomIn": "plus", "zoomOut": "minus"]
                guard let cell, cell.action == action, symbols[action] == cell.symbol,
                      !cell.name.isEmpty, cell.name.utf8.count <= 192, previous == nil, existingWheel != nil else { return false }
                return ["up", "upRight", "right", "downRight", "down", "downLeft", "left", "upLeft"].contains(input)
            default: return false
            }
        }
    }
    private static func receipt(_ data: Data) -> Data? {
        guard data.count <= 8192, let items = try? JSONDecoder().decode([Addition].self, from: data),
              items.count <= 10, items.allSatisfy(\.valid),
              Set(items.map(\.input)).count == items.count else { return nil }
        return try? JSONEncoder().encode(items)
    }
    @discardableResult func record(_ payload: String) -> Bool {
        guard let data = Self.receipt(Data(payload.utf8)) else { return false }
        store.set(data, forKey: Self.additions)
        return true
    }
    var plan: String {
        guard let raw = store.data(forKey: Self.additions), let data = Self.receipt(raw) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }
}
