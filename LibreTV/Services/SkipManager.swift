import Foundation

struct SkipRule: Codable, Hashable {
    var introSeconds: Double
    var outroSeconds: Double
    var isEnabled: Bool

    init(introSeconds: Double = 0, outroSeconds: Double = 0, isEnabled: Bool = true) {
        self.introSeconds = max(0, introSeconds)
        self.outroSeconds = max(0, outroSeconds)
        self.isEnabled = isEnabled
    }

    var hasActiveRule: Bool {
        isEnabled && (introSeconds > 1 || outroSeconds > 1)
    }
}

@MainActor
final class SkipManager: ObservableObject {
    static let shared = SkipManager()

    @Published var globalAutoSkipEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(globalAutoSkipEnabled, forKey: Keys.globalEnabled)
            CloudSyncManager.shared.scheduleSkipRulesPush()
        }
    }
    @Published var rules: [String: SkipRule] = [:]

    private enum Keys {
        static let globalEnabled = "pandatv_auto_skip_enabled_v1"
        static let rules = "pandatv_skip_rules_v1"
    }

    init() {
        if UserDefaults.standard.object(forKey: Keys.globalEnabled) != nil {
            globalAutoSkipEnabled = UserDefaults.standard.bool(forKey: Keys.globalEnabled)
        }
        load()
    }

    func rule(for showTitle: String) -> SkipRule {
        let key = normalizedKey(showTitle)
        return rules[key] ?? SkipRule()
    }

    func setRule(_ rule: SkipRule, for showTitle: String) {
        let key = normalizedKey(showTitle)
        guard !key.isEmpty else { return }
        if rule.introSeconds <= 0 && rule.outroSeconds <= 0 {
            rules.removeValue(forKey: key)
        } else {
            rules[key] = rule
        }
        save()
    }

    func clearRule(for showTitle: String) {
        let key = normalizedKey(showTitle)
        rules.removeValue(forKey: key)
        save()
    }

    func applyCloudMerge(globalEnabled: Bool, rules newRules: [String: SkipRule]) {
        globalAutoSkipEnabled = globalEnabled
        rules = newRules
        persistOnly()
    }

    private func normalizedKey(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: Keys.rules),
              let decoded = try? JSONDecoder().decode([String: SkipRule].self, from: data) else {
            return
        }
        rules = decoded
    }

    private func save() {
        persistOnly()
        CloudSyncManager.shared.scheduleSkipRulesPush()
    }

    private func persistOnly() {
        if let data = try? JSONEncoder().encode(rules) {
            UserDefaults.standard.set(data, forKey: Keys.rules)
        }
    }
}
