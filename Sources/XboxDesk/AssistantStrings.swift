import Foundation

/// Native overlay strings are loaded independently of the web process.
enum AssistantCopy {
    private static let language = Locale.preferredLanguages.first?.hasPrefix("zh") == true ? 0 : 1
    private static let entries: [String: [String]] = {
        guard let url = Bundle.main.url(forResource: "Assistant", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let values = try? JSONDecoder().decode([String: [String]].self, from: data)
        else { return [:] }
        return values.filter { $0.value.count == 2 && !$0.value.contains("") }
    }()

    static var approvalAvailable: Bool {
        ["confirm", "guide", "up", "down", "choose", "deny", "approve", "emergency"]
            .allSatisfy { entries[$0] != nil }
    }

    static subscript(_ key: String) -> String {
        entries[key]?[language] ?? key
    }
}
