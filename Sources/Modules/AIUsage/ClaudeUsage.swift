import Foundation

/// Claude usage, from files that are already on this Mac. Ported from Claude
/// Usage Bar, keeping only its credential-free sources: no network, no tokens,
/// no Keychain. Read-only.
///
/// 1. The iPhone widget's relay (Scriptable's iCloud folder): exact resets and
///    per-model caps, used while it is under 90 minutes old.
/// 2. Claude Desktop's own cache, plan-usage-history.json: the official session
///    and weekly percentages, with reset times worked out from the history.
struct ClaudeReading: Equatable {
    enum Source: String { case phoneRelay = "iPhone widget", desktopCache = "Claude Desktop" }
    var session: UsageWindow?
    var weekly: UsageWindow?
    var models: [Model] = []
    var at: Date
    var source: Source

    struct Model: Equatable {
        var name: String
        var window: UsageWindow
    }

    /// Claude Desktop only records while it is open; past this the reading is old.
    var isStale: Bool {
        Date().timeIntervalSince(at) > (source == .phoneRelay ? 45 * 60 : 25 * 60)
    }
}

enum ClaudeUsageReader {
    static let sessionLength: TimeInterval = 5 * 3600
    static let week: TimeInterval = 7 * 86400
    static let relayMaxAge: TimeInterval = 90 * 60

    static var home: URL { FileManager.default.homeDirectoryForCurrentUser }
    static var relayURL: URL {
        home.appendingPathComponent("Library/Mobile Documents/iCloud~dk~simonbs~Scriptable/Documents/claude-usage-reading.json")
    }
    static var cacheURL: URL {
        home.appendingPathComponent("Library/Application Support/Claude/plan-usage-history.json")
    }

    /// Both files are a few kilobytes; anything far bigger is not what we expect.
    private static let maxFileSize = 8 * 1024 * 1024

    static func read(now: Date = Date()) throws -> ClaudeReading {
        if let relay = loadRelay(), now.timeIntervalSince(relay.at) <= relayMaxAge { return relay }
        return try loadCache(now: now)
    }

    // MARK: iPhone widget relay

    private static func loadRelay() -> ClaudeReading? {
        guard let data = smallFile(relayURL),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let atMillis = root["at"] as? NSNumber,
              let raw = root["reading"] as? [String: Any] else { return nil }
        var r = ClaudeReading(at: Date(timeIntervalSince1970: atMillis.doubleValue / 1000), source: .phoneRelay)
        r.session = relayWindow(raw["session"]).map { var w = $0; w.length = sessionLength; return w }
        r.weekly = relayWindow(raw["weekly"]).map { var w = $0; w.length = week; return w }
        if let models = raw["models"] as? [[String: Any]] {
            r.models = models.compactMap { m in
                guard let w = relayWindow(m["window"]) else { return nil }
                let name = (m["name"] as? String) ?? (m["key"] as? String) ?? "Model"
                return ClaudeReading.Model(name: name, window: w)
            }
        }
        guard r.session != nil || r.weekly != nil || !r.models.isEmpty else { return nil }
        return r
    }

    private static func relayWindow(_ any: Any?) -> UsageWindow? {
        guard let d = any as? [String: Any], let u = (d["utilization"] as? NSNumber)?.intValue else { return nil }
        let reset = (d["resetsAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
        return UsageWindow(percent: u, resetsAt: reset)
    }

    // MARK: Claude Desktop cache

    struct Sample { let t: Date; let fh: Int; let sd: Int }

    private static func loadCache(now: Date) throws -> ClaudeReading {
        guard FileManager.default.fileExists(atPath: cacheURL.path) else {
            throw AppError(.claudeNoData, "plan-usage-history.json not found")
        }
        guard let data = smallFile(cacheURL) else { throw AppError(.claudeDataMalformed, "unreadable or too large") }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = root["samples"] as? [[String: Any]] else {
            throw AppError(.claudeDataMalformed, "no samples array")
        }
        var parsed: [(org: String, s: Sample)] = []
        for row in raw {
            guard let ms = (row["t"] as? NSNumber)?.doubleValue, let u = row["u"] as? [String: Any] else { continue }
            parsed.append(((row["org"] as? String) ?? "",
                           Sample(t: Date(timeIntervalSince1970: ms / 1000),
                                  fh: (u["fh"] as? NSNumber)?.intValue ?? 0,
                                  sd: (u["sd"] as? NSNumber)?.intValue ?? 0)))
        }
        guard let org = parsed.last?.org else { throw AppError(.claudeNoData, "cache has no samples") }
        // Switching organisations restarts both counters, so never mix them.
        let s = parsed.filter { $0.org == org }.map(\.s).sorted { $0.t < $1.t }
        guard let last = s.last else { throw AppError(.claudeNoData, "cache has no samples") }

        var r = ClaudeReading(at: last.t, source: .desktopCache)
        // A sample older than five hours belongs to a session that has ended.
        if now.timeIntervalSince(last.t) < sessionLength { r.session = sessionWindow(s, now: now) }
        else { r.session = UsageWindow(percent: 0, resetsAt: nil) }
        r.weekly = weeklyWindow(s, now: now)
        return r
    }

    /// The current 5-hour window. Its start is only known to within one sampling
    /// gap, so the reset is marked as an estimate.
    private static func sessionWindow(_ s: [Sample], now: Date) -> UsageWindow? {
        guard let last = s.last else { return nil }
        var w = UsageWindow(percent: last.fh, resetsAt: nil, resetIsEstimate: true, length: sessionLength)
        guard last.fh > 0 else { return w }
        var idx = 0
        var i = s.count - 1
        while i >= 0 {
            if s[i].fh == 0 { idx = min(i + 1, s.count - 1); break }
            if i > 0 && s[i - 1].fh > s[i].fh { idx = i; break }
            i -= 1
        }
        let firstSeen = s[idx].t
        // Without a clean boundary the window may have opened before we saw it; the
        // midpoint of the sampling gap is the best guess.
        var start = firstSeen
        if idx > 0 { start = firstSeen.addingTimeInterval(-firstSeen.timeIntervalSince(s[idx - 1].t) / 2) }
        let reset = start.addingTimeInterval(sessionLength)
        if reset > now { w.resetsAt = reset }
        return w
    }

    /// Weekly limits reset at a fixed weekday and hour, found from past drops in
    /// the weekly percentage (Sunday 00:00 local when none has been seen yet).
    private static func weeklyWindow(_ s: [Sample], now: Date, cal: Calendar = .current) -> UsageWindow? {
        guard let last = s.last else { return nil }
        var offsets: [Int: Int] = [:]
        if s.count > 1 {
            for i in 1..<s.count where s[i].sd < s[i - 1].sd - 1 {
                let lo = s[i - 1].t, hi = s[i].t
                guard hi.timeIntervalSince(lo) <= 2 * 3600 else { continue }
                let mid = Date(timeIntervalSince1970: (lo.timeIntervalSince1970 + hi.timeIntervalSince1970) / 2)
                offsets[weekOffset(mid, cal), default: 0] += 1
            }
        }
        let anchor = offsets.max { a, b in a.value == b.value ? a.key > b.key : a.value < b.value }?.key
        var w = UsageWindow(percent: last.sd, resetsAt: nil, resetIsEstimate: anchor == nil, length: week)

        let midnight = cal.startOfDay(for: now)
        let weekday = cal.component(.weekday, from: now)
        guard let weekStart = cal.date(byAdding: .day, value: -(weekday - 1), to: midnight) else { return w }
        var reset = weekStart.addingTimeInterval(TimeInterval(anchor ?? 0))
        if reset <= now { reset = reset.addingTimeInterval(week) }
        // The last sample predates the most recent reset: the week has started over.
        if last.t < reset.addingTimeInterval(-week) { w.percent = 0 }
        w.resetsAt = reset
        return w
    }

    private static func weekOffset(_ date: Date, _ cal: Calendar) -> Int {
        let c = cal.dateComponents([.weekday, .hour, .minute], from: date)
        let raw = ((c.weekday ?? 1) - 1) * 86400 + (c.hour ?? 0) * 3600 + (c.minute ?? 0) * 60
        let rounded = Int((Double(raw) / 3600).rounded()) * 3600
        return ((rounded % Int(week)) + Int(week)) % Int(week)
    }

    private static func smallFile(_ url: URL) -> Data? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.intValue, size <= maxFileSize else { return nil }
        return try? Data(contentsOf: url)
    }
}
