import Foundation

private let languageOverride = ProcessInfo.processInfo.environment["AGENT_TREE_LANGUAGE"]
private let preferredLanguage = Locale.preferredLanguages.first

// Honor the first system choice only. Unsupported languages fall back to English.
func resolveLanguage(_ choice: String?, preferred: String?) -> String {
    if let choice, choice == "en" || choice == "zh" { return choice }
    let primary = preferred?.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first
    return primary == "zh" ? "zh" : "en"
}

func appLanguage(_ choice: String?) -> String {
    resolveLanguage(languageOverride ?? choice, preferred: preferredLanguage)
}

func tr(_ english: String, _ chinese: String) -> String {
    appLanguage(UserDefaults.standard.string(forKey: "appLanguage")) == "zh" ? chinese : english
}

let projectURL = URL(string: "https://github.com/wilsoniu/agent-tree")!
