import Foundation

private let languageOverride = ProcessInfo.processInfo.environment["AGENT_TREE_LANGUAGE"]

func tr(_ english: String, _ chinese: String) -> String {
    (languageOverride ?? UserDefaults.standard.string(forKey: "appLanguage")) == "zh" ? chinese : english
}
