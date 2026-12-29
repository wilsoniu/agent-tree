import Foundation

@main struct PromptCheck {
    static func main() throws {
        for locale in ["zh-Hans", "zh-Hant-TW", "zh_CN", "ZH", "zh-HK"] {
            precondition(resolveLanguage("auto", preferred: locale) == "zh")
            precondition(resolveLanguage(nil, preferred: locale) == "zh")
            precondition(resolveLanguage("en", preferred: locale) == "en")
        }
        for locale in ["en-US", "es", "fr-CA", "ja-JP", "zho", ""] {
            precondition(resolveLanguage("auto", preferred: locale) == "en")
            precondition(resolveLanguage("zh", preferred: locale) == "zh")
        }
        precondition(resolveLanguage(nil, preferred: nil) == "en")
        let values = [1,2,3,8,12,16,32,47,48,64,128,301,1024,Int.max]
        let defaults = UserDefaults.standard
        let saved = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
        // An explicit preview override takes precedence over the language picker.
        let forced = ProcessInfo.processInfo.environment["AGENT_TREE_LANGUAGE"]
        let languages = forced.map { [$0 == "zh" ? "zh" : "en"] } ?? ["en","zh"]
        for language in languages {
            var arguments = saved
            arguments["appLanguage"] = language
            defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
            let zh = language == "zh"
            precondition(StarterText.presets.first?.1 == (zh ? "小修排查" : "Small fixes"))
            for n in values {
                precondition(StarterText.parse(String(n)) == n)
                let prompt = StarterText.setup(n)
                let review = StarterText.tryIt(n)
                let noun = n == 1 ? "subagent" : "subagents"
                precondition(prompt.contains("max_concurrent_threads_per_session = \(n) "))
                precondition(prompt.contains(zh ? "合计最多 \(n) 个" : "All levels share a limit of \(n) \(noun)."))
                precondition(prompt.contains(zh ? "继续向下分工" : "delegate to their own subagents") == (n > 1))
                precondition(review.contains(zh ? "派 \(min(n,3)) 个" : "Assign \(min(n,3)) \(noun),"))
                precondition(review.contains(zh ? "构建与测试" : "build and tests") == (n >= 2))
                precondition(review.contains(zh ? "优先处理的风险" : "highest-priority risks") == (n >= 3))
                if !zh {
                    precondition((prompt + review).allSatisfy { $0.isASCII })
                }
                for text in [prompt, review] {
                    let draft = try decode(text)
                    precondition(draft == text)
                }
            }
        }
        for invalid in ["0","","-8","    ","1.2","52\nnew","nine","1e6","9_5",String(Int.max)+"9"] {
            precondition(StarterText.parse(invalid) == nil)
        }
        let special = "切换 + = # & ? / % 🥳\nconfig.toml"
        let decoded = try decode(special)
        precondition(decoded == special)
        precondition(StarterText.draftURL("") == nil)
        print("PASS: \(languages.joined(separator: ", ")), \(values.count) limits, 10 invalid inputs, \(languages.count * values.count * 2 + 1) draft round trips, no chat sent")
    }
    static func decode(_ str: String) throws -> String {
        let url = StarterText.draftURL(str)!
        let parts = URLComponents(url:url,resolvingAgainstBaseURL:false)!
        precondition(parts.scheme == "codex" && parts.host == "new" && parts.fragment == nil)
        precondition(parts.queryItems?.count == 1 && parts.queryItems?.first?.name == "prompt")
        return parts.queryItems!.first!.value!
    }
}
