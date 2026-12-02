import AppKit

/// AI Usage: Claude and Codex plan limits side by side. Claude comes from files
/// already on this Mac (no network, no credentials); Codex from the installed
/// Codex client's own sign-in (see CodexUsage.swift for how that is fenced in).
/// Each can be switched off on its own.
final class AIUsageModule: Module {
    let id = "aiusage"
    let name = "AI Usage"
    let summary = "Claude and Codex session and weekly limits"
    let symbol = "gauge.medium"

    private weak var host: ModuleHost?
    private var timer: Timer?
    /// Separate queues, so a slow Codex never holds up Claude.
    private let claudeQueue = DispatchQueue(label: "com.jonpike.pimpmymacbook.aiusage.claude", qos: .utility)
    private let codexQueue = DispatchQueue(label: "com.jonpike.pimpmymacbook.aiusage.codex", qos: .utility)
    private let codexReader = CodexUsageReader()
    /// Bumped by stop(), so a read that finishes after the module was turned off is dropped.
    private var generation = 0

    private var claudeBusy = false
    private var claude: ClaudeReading?
    private var claudeError: AppError?
    private var claudeTried = false

    private var codexBusy = false
    private var codex: CodexReading?
    private var codexError: AppError?
    private var codexLastTry: Date?

    /// Codex starts a program for each check, so it's asked every two minutes,
    /// and when a menu opens if the last check is over a minute old.
    private let codexInterval: TimeInterval = 120
    private let codexOnOpen: TimeInterval = 60

    private enum Key {
        static let claude = "aiusage.showClaude"
        static let codex = "aiusage.showCodex"
        static let percent = "aiusage.showPercent"
    }
    private func pref(_ key: String) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    private var showClaude: Bool { pref(Key.claude) }
    private var showCodex: Bool { pref(Key.codex) }
    private var showPercent: Bool { pref(Key.percent) }

    // MARK: Lifecycle

    func start(host: ModuleHost) {
        self.host = host
        refresh(forceCodex: true)
        let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.refresh(forceCodex: false) }
        t.tolerance = 10
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        generation += 1
        claudeBusy = false
        codexBusy = false
        codexReader.cancel()
        host = nil
    }

    func setWatched(_ watched: Bool) {
        guard watched, timer != nil else { return }
        refresh(forceCodex: false, opening: true)
    }

    private func refresh(forceCodex: Bool, opening: Bool = false) {
        if showClaude { refreshClaude() }
        if showCodex {
            let age = codexLastTry.map { Date().timeIntervalSince($0) } ?? .greatestFiniteMagnitude
            if forceCodex || age >= (opening ? codexOnOpen : codexInterval) { refreshCodex() }
        }
    }

    private func refreshClaude() {
        guard !claudeBusy else { return }
        claudeBusy = true
        let gen = generation
        claudeQueue.async { [weak self] in
            let result = Result { try ClaudeUsageReader.read() }
            DispatchQueue.main.async {
                guard let self, gen == self.generation, self.host != nil else { return }
                self.claudeBusy = false
                self.claudeTried = true
                switch result {
                case .success(let r): self.claude = r; self.claudeError = nil
                case .failure(let e): self.claude = nil; self.note(AppError(wrapping: e), &self.claudeError)
                }
                self.host?.moduleDidChange(self)
            }
        }
    }

    private func refreshCodex() {
        guard !codexBusy else { return }
        codexBusy = true
        codexLastTry = Date()
        let gen = generation
        let reader = codexReader
        codexQueue.async { [weak self] in
            let result = Result { try reader.read() }
            DispatchQueue.main.async {
                guard let self, gen == self.generation, self.host != nil else { return }
                self.codexBusy = false
                switch result {
                case .success(let r): self.codex = r; self.codexError = nil
                case .failure(let e): self.note(AppError(wrapping: e), &self.codexError)
                }
                self.host?.moduleDidChange(self)
            }
        }
    }

    /// Logs each new problem once; the module's own rows show it with its code.
    private func note(_ e: AppError, _ slot: inout AppError?) {
        if slot?.code != e.code { ErrorReporter.shared.report(e, surface: .logOnly) }
        slot = e
    }

    // MARK: Menu bar

    var statusSymbol: String { symbol }

    var statusTitle: String {
        guard showPercent else { return "" }
        var parts: [String] = []
        if showClaude { parts.append("C " + (claude.map { UsageFmt.percent($0.session) } ?? "—")) }
        if showCodex && (codex != nil || CodexUsageReader.isInstalled) {
            parts.append("X " + (codex.map { UsageFmt.percent($0.session) } ?? "—"))
        }
        return parts.joined(separator: "  ")
    }

    var statusToolTip: String {
        var lines: [String] = []
        if showClaude {
            lines.append("Claude (C): session \(UsageFmt.percent(claude?.session)), week \(UsageFmt.percent(claude?.weekly)) used")
        }
        if showCodex {
            lines.append("Codex (X): session \(UsageFmt.percent(codex?.session)), week \(UsageFmt.percent(codex?.weekly)) used")
        }
        return lines.isEmpty ? "AI Usage: Claude and Codex are both hidden" : lines.joined(separator: "\n")
    }

    func settings() -> [ModuleSetting] {
        func toggle(_ title: String, _ key: String) -> ModuleSetting {
            ModuleSetting(title: title, isOn: { [weak self] in self?.pref(key) ?? true }, toggle: { [weak self] in
                guard let self else { return }
                UserDefaults.standard.set(!self.pref(key), forKey: key)
                if key == Key.codex && !self.showCodex { self.codexReader.cancel() }
                self.refresh(forceCodex: key == Key.codex)
                self.host?.moduleDidChange(self)
            })
        }
        return [toggle("Show Claude", Key.claude),
                toggle("Show Codex", Key.codex),
                toggle("Show Percentages in Menu Bar", Key.percent)]
    }

    // MARK: Menu content

    func rows() -> [Row] {
        var rows: [Row] = []
        if showClaude { rows += claudeRows() }
        if showCodex { rows += codexRows() }
        if rows.isEmpty { rows.append(Row(title: "Claude and Codex are both turned off below.")) }
        return rows
    }

    private func claudeRows() -> [Row] {
        var rows = [Row(title: "Claude", bold: true, symbol: "sparkle")]
        if let r = claude {
            rows.append(Row(title: UsageFmt.line("Session", r.session), prominent: true))
            rows.append(Row(title: UsageFmt.line("Week", r.weekly), prominent: true))
            for m in r.models { rows.append(Row(title: UsageFmt.line("\(m.name) week", m.window))) }
            var from = "From \(r.source.rawValue), \(UsageFmt.age(r.at))"
            if r.isStale && r.source == .desktopCache { from += " (Claude Desktop records only while it's open)" }
            rows.append(Row(title: from))
        } else if let e = claudeError {
            rows.append(errorRow("No Claude usage", e))
        } else {
            rows.append(Row(title: claudeTried ? "No Claude usage yet" : "Reading…"))
        }
        return rows
    }

    private func codexRows() -> [Row] {
        var rows = [Row(title: "Codex", bold: true, symbol: "chevron.left.forwardslash.chevron.right")]
        if let r = codex {
            rows.append(Row(title: UsageFmt.line("Session", r.session), prominent: true))
            rows.append(Row(title: UsageFmt.line("Week", r.weekly), prominent: true))
            var from = "Checked \(UsageFmt.age(r.at))"
            if let e = codexError { from += ", last check failed (\(e.code.rawValue))" }
            rows.append(Row(title: from))
        } else if let e = codexError {
            rows.append(errorRow("No Codex usage", e))
        } else {
            rows.append(Row(title: "Asking Codex…"))
        }
        return rows
    }

    private func errorRow(_ title: String, _ e: AppError) -> Row {
        var sub = [e.code.summary]
        if let d = e.detail, !d.isEmpty { sub.append("Details: \(d)") }
        sub += ["—", e.code.hint, "Look up \(e.code.rawValue) at \(ErrorReporter.helpURL)"]
        return Row(title: "\(title) (\(e.code.rawValue))", symbol: "exclamationmark.triangle", sub: sub)
    }

    /// For `PimpMyMacbook --dump`: one synchronous read of each.
    func dumpRows() -> [Row] {
        claudeTried = true
        if showClaude {
            do { claude = try ClaudeUsageReader.read() } catch { claudeError = AppError(wrapping: error) }
        }
        if showCodex {
            do { codex = try codexReader.read() } catch { codexError = AppError(wrapping: error) }
        }
        return rows()
    }
}
