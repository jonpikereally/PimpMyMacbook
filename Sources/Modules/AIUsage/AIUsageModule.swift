import AppKit

/// AI Usage: Claude, Codex and Google Antigravity plan limits side by side.
/// - Claude: files already on this Mac (no network, no credentials).
/// - Codex: the installed Codex client's own sign-in (CodexUsage.swift says how
///   that program is fenced in).
/// - Antigravity: Antigravity's own language server on 127.0.0.1, only while
///   Antigravity is running.
/// Each can be switched off on its own. The menu bar shows Week and Session bars
/// for one or more of them, picked in the settings.
final class AIUsageModule: Module {
    let id = "aiusage"
    let name = "AI Usage"
    let summary = "Claude, Codex and Antigravity limits"
    let symbol = "gauge.medium"

    private weak var host: ModuleHost?
    private var timer: Timer?
    /// Separate queues, so a slow Codex never holds up the others.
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

    private var agBusy = false
    private var antigravity: AntigravityReading?
    private var agError: AppError?
    private var agTried = false

    /// Codex starts a program for each check, so it's asked every two minutes,
    /// and when a menu opens if the last check is over a minute old.
    private let codexInterval: TimeInterval = 120
    private let codexOnOpen: TimeInterval = 60

    private enum Service: String, CaseIterable {
        case claude, codex, antigravity
        var title: String {
            switch self {
            case .claude: return "Claude"
            case .codex: return "Codex"
            case .antigravity: return "Antigravity"
            }
        }
    }

    private enum Key {
        static let claude = "aiusage.showClaude"
        static let codex = "aiusage.showCodex"
        static let antigravity = "aiusage.showAntigravity"
        static let bars = "aiusage.menuBarServices"
        static let legacyBar = "aiusage.menuBarService"
        /// Antigravity's Claude (and GPT) group, off by default: Gemini only.
        static let agClaude = "aiusage.antigravityClaude"
        static func show(_ s: Service) -> String {
            switch s {
            case .claude: return claude
            case .codex: return codex
            case .antigravity: return antigravity
            }
        }
    }
    private func pref(_ key: String) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    private func shows(_ s: Service) -> Bool { pref(Key.show(s)) }
    private var agClaude: Bool { UserDefaults.standard.object(forKey: Key.agClaude) as? Bool ?? false }

    /// The services picked for the menu bar bars, in display order.
    /// Falls back to the legacy single-service setting, or Claude by default.
    private var pickedBarServices: [Service] {
        if let raw = UserDefaults.standard.stringArray(forKey: Key.bars) {
            let picked = Service.allCases.filter { raw.contains($0.rawValue) }
            if !picked.isEmpty { return picked }
        }
        let legacy = Service(rawValue: UserDefaults.standard.string(forKey: Key.legacyBar) ?? "") ?? .claude
        return [legacy]
    }

    /// The picked services that are currently turned on, or the first shown one
    /// if every picked service is hidden.
    private var barServices: [Service] {
        let active = pickedBarServices.filter { shows($0) }
        if !active.isEmpty { return active }
        if let first = Service.allCases.first(where: { shows($0) }) { return [first] }
        return pickedBarServices
    }

    private func toggleBar(_ s: Service) {
        var next = Set(barServices)
        if next.contains(s) {
            // Keep at least one service in the bars; "Hide from Menu Bar" hides the whole item.
            guard next.count > 1 else { return }
            next.remove(s)
        } else {
            next.insert(s)
            if !shows(s) {
                UserDefaults.standard.set(true, forKey: Key.show(s))
                let ordered = Service.allCases.filter { next.contains($0) }.map(\.rawValue)
                UserDefaults.standard.set(ordered, forKey: Key.bars)
                refresh(forceCodex: s == .codex)
                return
            }
        }
        let ordered = Service.allCases.filter { next.contains($0) }.map(\.rawValue)
        UserDefaults.standard.set(ordered, forKey: Key.bars)
        host?.moduleDidChange(self)
    }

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
        agBusy = false
        codexReader.cancel()
        host = nil
    }

    func setWatched(_ watched: Bool) {
        guard watched, timer != nil else { return }
        refresh(forceCodex: false, opening: true)
    }

    private func refresh(forceCodex: Bool, opening: Bool = false) {
        if shows(.claude) { refreshClaude() }
        if shows(.antigravity) { refreshAntigravity() }
        if shows(.codex) {
            let age = codexLastTry.map { Date().timeIntervalSince($0) } ?? .greatestFiniteMagnitude
            if forceCodex || age >= (opening ? codexOnOpen : codexInterval) { refreshCodex() }
        }
        // Moves the time markers along even when nothing new was read.
        host?.moduleDidChange(self)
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

    private func refreshAntigravity() {
        guard !agBusy else { return }
        agBusy = true
        let gen = generation
        AntigravityUsageReader.read { [weak self] result in
            DispatchQueue.main.async {
                guard let self, gen == self.generation, self.host != nil else { return }
                self.agBusy = false
                self.agTried = true
                switch result {
                case .success(let r): self.antigravity = r; self.agError = nil
                case .failure(let e):
                    let err = AppError(wrapping: e)
                    // Closing Antigravity clears its numbers; other failures keep the last ones.
                    if err.code == .antigravityNotRunning { self.antigravity = nil }
                    self.note(err, &self.agError)
                }
                self.host?.moduleDidChange(self)
            }
        }
    }

    /// Logs each new problem once; the module's own rows show it with its code.
    private func note(_ e: AppError, _ slot: inout AppError?) {
        if slot?.code != e.code && e.code != .antigravityNotRunning {
            ErrorReporter.shared.report(e, surface: .logOnly)
        }
        slot = e
    }

    // MARK: Menu bar

    var statusSymbol: String { symbol }
    var statusTitle: String { "" }

    var statusImage: NSImage? {
        let services = barServices
        let multiple = services.count > 1
        return UsageBars.image(services.map { barGroup(for: $0, multiple: multiple) })
    }

    private func barGroup(for service: Service, multiple: Bool) -> UsageBars.Group {
        switch service {
        case .claude:
            let w = multiple ? "Claude W" : "Week"
            let s = multiple ? "Claude S" : "Session"
            return UsageBars.Group(bars: [.init(label: w, window: claude?.weekly),
                                          .init(label: s, window: claude?.session)],
                                   stale: claude?.isStale ?? false)
        case .codex:
            let w = multiple ? "Codex W" : "Week"
            let s = multiple ? "Codex S" : "Session"
            return UsageBars.Group(bars: [.init(label: w, window: codex?.weekly),
                                          .init(label: s, window: codex?.session)],
                                   stale: codexError != nil)
        case .antigravity:
            let w = multiple ? "AG W" : "Week"
            let s = multiple ? "AG S" : "Session"
            var bars: [UsageBars.Bar] = [.init(label: w, window: antigravity?.gemini?.weekly),
                                         .init(label: s, window: antigravity?.gemini?.session)]
            if agClaude {
                let cw = multiple ? "AG Cl W" : "Claude W"
                let cs = multiple ? "AG Cl S" : "Claude S"
                bars += [.init(label: cw, window: antigravity?.claude?.weekly),
                         .init(label: cs, window: antigravity?.claude?.session)]
            }
            return UsageBars.Group(bars: bars, stale: agError != nil && antigravity != nil)
        }
    }

    var statusToolTip: String {
        var lines = ["Bars: \(barServices.map(\.title).joined(separator: ", "))"]
        if shows(.claude) {
            lines.append("Claude: session \(UsageFmt.percent(claude?.session)), week \(UsageFmt.percent(claude?.weekly)) used")
        }
        if shows(.codex) {
            lines.append("Codex: session \(UsageFmt.percent(codex?.session)), week \(UsageFmt.percent(codex?.weekly)) used")
        }
        if shows(.antigravity) {
            if let r = antigravity {
                for g in r.groups where g.kind == .gemini || agClaude {
                    lines.append("Antigravity \(g.name): session \(UsageFmt.percent(g.session)), week \(UsageFmt.percent(g.weekly)) used")
                }
            } else {
                lines.append("Antigravity: not running")
            }
        }
        lines.append("Fill = used; white line = time through the window")
        return lines.joined(separator: "\n")
    }

    func settings() -> [ModuleSetting] {
        var list = Service.allCases.map { s in
            ModuleSetting(title: "Show \(s.title)", isOn: { [weak self] in self?.shows(s) ?? true }, toggle: { [weak self] in
                guard let self else { return }
                let key = Key.show(s)
                UserDefaults.standard.set(!self.pref(key), forKey: key)
                if s == .codex && !self.shows(.codex) { self.codexReader.cancel() }
                self.refresh(forceCodex: s == .codex)
            })
        }
        list.append(ModuleSetting(title: "Antigravity: Include Claude", isOn: { [weak self] in self?.agClaude ?? false },
                                  toggle: { [weak self] in
                                      guard let self else { return }
                                      UserDefaults.standard.set(!self.agClaude, forKey: Key.agClaude)
                                      self.host?.moduleDidChange(self)
                                  }))
        list += Service.allCases.map { s in
            ModuleSetting(title: "Menu Bar Bars: \(s.title)",
                          isOn: { [weak self] in self?.barServices.contains(s) ?? false },
                          toggle: { [weak self] in self?.toggleBar(s) })
        }
        return list
    }

    // MARK: Menu content

    func rows() -> [Row] {
        var rows: [Row] = []
        if shows(.claude) { rows += claudeRows() }
        if shows(.codex) { rows += codexRows() }
        if shows(.antigravity) { rows += antigravityRows() }
        if rows.isEmpty { rows.append(Row(title: "Claude, Codex and Antigravity are all turned off below.")) }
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

    private func antigravityRows() -> [Row] {
        var rows = [Row(title: "Antigravity", bold: true, symbol: "arrow.up.circle")]
        if let r = antigravity {
            for g in r.groups where g.kind == .gemini || agClaude {
                rows.append(Row(title: UsageFmt.line("\(g.name) session", g.session), prominent: true))
                rows.append(Row(title: UsageFmt.line("\(g.name) week", g.weekly), prominent: true))
            }
            var from = "Checked \(UsageFmt.age(r.at))"
            if let e = agError { from += ", last check failed (\(e.code.rawValue))" }
            rows.append(Row(title: from))
        } else if let e = agError {
            rows.append(errorRow(e.code == .antigravityNotRunning ? "Open Antigravity to see its limits" : "No Antigravity usage", e))
        } else {
            rows.append(Row(title: agTried ? "No Antigravity usage yet" : "Asking Antigravity…"))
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
        agTried = true
        if shows(.claude) {
            do { claude = try ClaudeUsageReader.read() } catch { claudeError = AppError(wrapping: error) }
        }
        if shows(.codex) {
            do { codex = try codexReader.read() } catch { codexError = AppError(wrapping: error) }
        }
        if shows(.antigravity) {
            let done = DispatchSemaphore(value: 0)
            var result: Result<AntigravityReading, Error> = .failure(AppError(.antigravityFailed, "no answer"))
            AntigravityUsageReader.read { result = $0; done.signal() }
            if done.wait(timeout: .now() + 12) == .timedOut { result = .failure(AppError(.antigravityFailed, "timed out")) }
            switch result {
            case .success(let r): antigravity = r
            case .failure(let e): agError = AppError(wrapping: e)
            }
        }
        return rows()
    }

    /// For `PimpMyMacbook --bars <file.png>`: the menu bar picture, as a file.
    func barsPNG() -> Data? {
        guard let image = statusImage else { return nil }
        let scale: CGFloat = 4
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
            NSColor(white: 0.16, alpha: 1).setFill()
            NSRect(origin: .zero, size: size).fill()
            image.draw(in: NSRect(origin: .zero, size: size))
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
