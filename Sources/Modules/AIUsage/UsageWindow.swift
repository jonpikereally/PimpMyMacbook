import Foundation

/// One usage limit (a 5-hour session or a week): how much is used and when it resets.
struct UsageWindow: Equatable {
    var percent: Int
    var resetsAt: Date?
    /// true when the reset time is worked out from history rather than reported.
    var resetIsEstimate = false
    /// How long the window lasts (5 h, 7 days), when known: places the time marker.
    var length: TimeInterval?

    /// How far through its window we are, 0…1, or nil when unknown.
    func elapsed(_ now: Date = Date()) -> Double? {
        guard let resetsAt, let length, length > 0 else { return nil }
        return min(1, max(0, 1 - resetsAt.timeIntervalSince(now) / length))
    }
}

enum UsageFmt {
    static func percent(_ w: UsageWindow?) -> String {
        guard let w else { return "—" }
        return "\(min(100, max(0, w.percent)))%"
    }

    /// "resets in 2h 14m", "resets Sun 12:00 AM", or "" when unknown.
    static func reset(_ w: UsageWindow?, now: Date = Date()) -> String {
        guard let date = w?.resetsAt else { return "" }
        let left = date.timeIntervalSince(now)
        let about = (w?.resetIsEstimate ?? false) ? "about " : ""
        if left <= 0 { return "reset due now" }
        if left < 24 * 3600 { return "resets in \(about)\(duration(left))" }
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEE h:mm a")
        return "resets \(about.isEmpty ? "" : "around ")\(f.string(from: date))"
    }

    /// "2h 14m", "45m", "under a minute".
    static func duration(_ seconds: TimeInterval) -> String {
        let mins = Int(seconds / 60)
        if mins < 1 { return "under a minute" }
        if mins < 60 { return "\(mins)m" }
        let h = mins / 60, m = mins % 60
        if h >= 48 { return "\(h / 24) days" }
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    /// "just now", "12 min ago", "3 h ago".
    static func age(_ date: Date, now: Date = Date()) -> String {
        let s = now.timeIntervalSince(date)
        if s < 90 { return "just now" }
        if s < 3600 { return "\(Int(s / 60)) min ago" }
        if s < 48 * 3600 { return "\(Int(s / 3600)) h ago" }
        return "\(Int(s / 86400)) days ago"
    }

    /// One line: "Session 42% · resets in 2h 14m".
    static func line(_ label: String, _ w: UsageWindow?) -> String {
        let r = reset(w)
        return "\(label): \(percent(w))" + (r.isEmpty ? "" : " · \(r)")
    }
}
