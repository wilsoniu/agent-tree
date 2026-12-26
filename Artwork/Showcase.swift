import AppKit
import SwiftUI

/// A fictional release team shared by the tree and table. Rates are in tokens per second.
private func releaseTeam() -> [Agent] {
    let now = Int(Date.now.timeIntervalSince1970 * 1_000)
    var team = [Agent]()
    func add(_ parent: Int?, _ name: String, _ role: String, _ work: String,
             _ seconds: Int, _ tokens: Int, _ calls: Int, _ rate: Double? = nil,
             status: String? = nil) {
        let manager = parent.map { team[$0] }
        let id = String(format: "00000000-0000-4000-8000-%012d", team.count)
        let path = (manager?.path ?? "") + "/" + role
        let duration = seconds * 1_000
        let start = now - duration - (rate == nil ? 12_000 : 0)
        let output = min(seconds * 16, tokens / 4)
        let input = tokens - output
        team.append(Agent(
            id: id, name: name, model: "gpt-5.4", effort: "high", path: path,
            status: status ?? (rate == nil ? "completed" : "inProgress"), task: work, activity: work,
            parentId: manager?.id, startedAt: start, createdAt: start, updatedAt: start + duration,
            endedAt: rate == nil ? start + duration : nil, durationMs: duration,
            total: tokens, input: input, output: output, cached: input / 2, reasoning: output / 2,
            context: tokens * 3 / 4, window: 128_000, calls: calls, turns: 1, rate: rate, events: []
        ))
    }

    add(nil, "Atlas", "root",   "Preparing the Atlas Maps release", 863, 114_510, 51, 28.6)
    add(0,   "Mira",  "maps",   "Tuning the map renderer",         789,  86_432, 38, 37.4)
    add(1,   "Felix", "tiles",  "Added tile prefetching",          328,  47_125, 19)
    add(1,   "Iris",  "labels", "Fixing overlapping street names", 312,  52_410, 17, 41.2)
    add(1,   "Hugo",  "theme",  "Matched night mode colors",       168,  24_317, 12)
    add(1,   "Liv",   "gpu",    "Profiling pan and zoom",          129,  15_230,  9, 23.7)

    add(0,   "Owen",  "sync",   "Testing offline route updates",   752,  72_620, 32, 31.9)
    add(6,   "Nia",   "cache",  "Verifying cache eviction",        554,  65_815, 25, 27.8)
    add(7,   "Kai",   "disk",   "Capped tile storage at 500 MB",   267,  34_070, 16)
    add(7,   "Ada",   "tests",  "Running low storage tests",       232,  22_513, 11, 34.5)
    add(6,   "Zoe",   "retry",  "Added retry backoff",             168,  18_060,  7)

    add(0,   "Lena",  "qa",     "Checking release readiness",      712,  63_960, 28, 38.1)
    add(11,  "Finn",  "routes", "Passed 126 navigation tests",     351,  35_880, 22)
    add(11,  "Mae",   "a11y",   "Testing VoiceOver directions",    289,  28_540, 14, 25.4)
    add(11,  "Sam",   "build",  "Simulator failed to boot",         54,   8_350,  4, status: "failed")
    add(11,  "Pia",   "docs",   "Wrote release notes",             123,  11_690,  6)
    return team
}

@main @MainActor
struct Showcase {
    static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let agents = releaseTeam()
        try capture("tree", width: 910, height: 522, dark: true) {
            Graph(nodes: agents, enabled: true, selected: agents[9].id, inspect: { _ in },
                  folded: .constant([]), fit: 0, zoom: 0)
        }
        try capture("list", width: 1178, height: 490) {
            AgentTable(nodes: agents, select: { _ in }, folded: .constant([]), searching: false)
        }
        let session = SetupSession()
        session.check = SetupCheck(limit: 16, enabled: true, guidance: true, nested: true)
        try capture("welcome") {
            Welcome(session: session, close: {})
        }
    }

    /// Render the actual native view at 2x. Its window is never ordered on screen.
    private static func capture<V: View>(_ name: String, width: CGFloat? = nil, height: CGFloat? = nil,
                                        dark: Bool = false, @ViewBuilder content: () -> V) throws {
        let view = NSHostingView(rootView: content()
            .frame(width: width, height: height)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.locale, Locale(identifier: "en_US"))
            .environment(\.colorScheme, dark ? .dark : .light))
        let area = CGRect(origin: .zero, size: view.fittingSize)
        let window = NSWindow(contentRect: area, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = view
        view.frame = area
        defer { window.contentView = nil }
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        view.layoutSubtreeIfNeeded()
        CATransaction.flush()
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(2 * area.width),
            pixelsHigh: Int(2 * area.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32)!
        bitmap.size = area.size
        view.cacheDisplay(in: area, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]), data.count > 30_000 else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "Empty render for \(name)"])
        }
        let destination = "docs/images/\(name).png"
        try data.write(to: URL(fileURLWithPath: destination), options: .atomic)
        print("\(destination)  \(bitmap.pixelsWide) × \(bitmap.pixelsHigh)")
    }
}
