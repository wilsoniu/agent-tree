import Foundation

/// Run with swiftc SetupCheck.swift tests/SetupCheckTests.swift -o /tmp/setup-check
/// All samples use their own temporary Codex home. No real settings are consulted.
@main struct SetupCheckTests {
    static func main() throws {
        let fm = FileManager.default
        let sandbox = fm.temporaryDirectory.appendingPathComponent("SetupCheck-" + UUID().uuidString)
        try fm.createDirectory(at: sandbox, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: sandbox) }
        let key = "max_concurrent_threads_per_session"
        let base = "[agents]\n\(key) = 48\n"
        let english = "Proactively launch subagents in parallel. Subagents can delegate work to their own subagents."
        let chinese = "主动并行调用子 Agent。负责大模块的子 Agent 应主动再派自己的子 Agent。"
        var count = 0
        var failures: [String] = []

        func files(_ home: URL) throws -> [String: Data] {
            var contents = [String: Data]()
            for url in try fm.contentsOfDirectory(at: home, includingPropertiesForKeys: nil) {
                contents[url.lastPathComponent] = try Data(contentsOf: url)
            }
            return contents
        }
        func check(_ label: String, _ config: String?, _ instructions: String? = nil,
                   override: String? = nil, _ matches: (SetupCheck) -> Bool) throws {
            count += 1
            let home = sandbox.appendingPathComponent("test \(count)")
            try fm.createDirectory(at: home, withIntermediateDirectories: false)
            let entries = [("config.toml", config), ("AGENTS.md", instructions),
                           ("AGENTS.override.md", override)]
            for (name, content) in entries {
                if let content {
                    try Data(content.utf8).write(to: home.appendingPathComponent(name))
                }
            }
            let before = try files(home)
            let result = SetupCheck.read(home: home)
            let sameResult = SetupCheck.read(home: home) == result
            let after = try files(home)
            if before != after { failures.append("\(label): settings changed") }
            if !sameResult { failures.append("\(label): different results for identical input") }
            if !matches(result) { failures.append("\(label): \(result)") }
        }

        try check("empty directory", nil) { !$0.ready && !$0.configReady && $0.limit == nil }
        try check("instructions missing", base) {
            $0.configReady && !$0.guidance && !$0.nested && !$0.ready
        }
        try check("English, default enabled", base, english) {
            $0.ready && $0.limit == 48 && $0.enabled != false && !$0.legacy && !$0.conflict &&
            $0.guidance && $0.nested && $0.instructionFile == "AGENTS.md"
        }
        try check("Chinese, custom limit", "[agents]\nenabled = true\n\(key) = 96", chinese) {
            $0.ready && $0.guidance && $0.nested && $0.limit == 96
        }
        try check("comment and quoted table", """
            # agents.enabled = false
            ["agents"] # concurrency
            '\(key)' = 4_8 # enabled = false
            """, english) { $0.ready && $0.limit == 48 && !$0.conflict }
        try check("dotted keys", """
            agents.\(key) = 48
            agents.enabled = true
            [agents.reviewer]
            enabled = false
            """, english) { $0.ready && $0.limit == 48 && !$0.conflict }
        try check("old key", "[agents]\nmax_threads = 48", english) {
            $0.ready && $0.legacy && !$0.conflict && $0.limit == 48
        }
        try check("both keys", base + "max_threads = 64", english) {
            $0.conflict && !$0.configReady && !$0.ready
        }
        try check("duplicate key", base + "\(key) = 48", english) {
            $0.conflict && !$0.ready
        }
        try check("disabled", base + "enabled = false", english) {
            $0.enabled == false && !$0.configReady && !$0.ready
        }
        for limit in [1, 3, 8, 12, 47, 48, 60, 512] {
            let config = "[agents]\n\(key) = \(limit)"
            try check("custom limit \(limit)", config, limit.isMultiple(of: 2) ? chinese : english) {
                $0.limit == limit && $0.configReady && $0.guidance && $0.nested && $0.ready
            }
        }
        for value in ["0", "-1", "3.5", "true", "04", "1__2"] {
            try check("invalid limit \(value)", "[agents]\n\(key) = \(value)", english) {
                !$0.configReady && !$0.ready
            }
        }
        try check("missing config does not infer a limit", nil, english) {
            $0.limit == nil && !$0.configReady && $0.guidance && $0.nested && !$0.ready
        }
        try check("unconfigured limit despite a numeric suggestion", "[agents]\nenabled = true",
                  "Proactively launch 4-8 subagents in parallel. Subagents can delegate work to their own subagents.") {
            $0.limit == nil && !$0.configReady && $0.guidance && $0.nested && !$0.ready
        }
        try check("same level twice", base, "Proactively launch subagents in parallel and assign tasks to subagents.") {
            $0.configReady && $0.guidance && !$0.nested && !$0.ready
        }
        try check("nested delegation with no parallel instruction", base, "Subagents can delegate work to their own subagents.") {
            $0.configReady && !$0.guidance && $0.nested && !$0.ready
        }
        try check("legacy small limit", "[agents]\nmax_threads = 3", chinese) {
            $0.configReady && $0.limit == 3 && $0.legacy && $0.ready
        }
        try check("inactive examples", """
            # [agents]
            # \(key) = 48
            [profiles.demo.agents]
            \(key) = 48
            """, english) { !$0.configReady && !$0.ready }
        try check("integer required", "[agents]\n\(key) = \"48\"", english) { !$0.ready }
        try check("unsupported inline table", "agents = { \(key) = 48 }", english) { !$0.ready }
        for quotes in ["'''", "\"\"\""] {
            try check("multiline string \(quotes)", """
                description = \(quotes)
                [agents]
                \(key) = 48
                \(quotes)
                """, english) { !$0.configReady && !$0.ready }
        }
        try check("nonempty override wins", base, "No active instructions.", override: chinese) {
            $0.ready && $0.instructionFile == "AGENTS.override.md"
        }
        try check("override replaces existing guidance", base, english, override: "Write brief answers.") {
            !$0.ready && !$0.guidance && $0.instructionFile == "AGENTS.override.md"
        }
        try check("blank override", base, english, override: " \n\t ") {
            $0.ready && $0.instructionFile == "AGENTS.md"
        }
        try check("one level only", base, "Proactively launch subagents in parallel.") {
            $0.guidance && !$0.nested && !$0.ready
        }
        try check("English prohibition", base, """
            Never launch up to 48 subagents in parallel. Subagents must not delegate work to their own subagents.
            """) { !$0.guidance && !$0.nested && !$0.ready }
        try check("Chinese prohibition", base, """
            禁止主动并行调用最多 48 个子 Agent。负责大模块的子 Agent 不得主动再派自己的子 Agent。
            """) { !$0.guidance && !$0.nested && !$0.ready }

        if !failures.isEmpty {
            FileHandle.standardError.write(Data((failures.joined(separator: "\n") + "\n").utf8))
            exit(1)
        }
        print("OK: \(count) setup fixtures, repeat reads, no file changes")
    }
}
