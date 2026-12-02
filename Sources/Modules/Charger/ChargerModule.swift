import AppKit

/// Charger: every charger plugged into the MacBook, by port. Shows what each
/// one offers, which one is in use, and the live power draw. Read-only: it only
/// reads the AppleSmartBattery entry of the I/O Registry, and needs no permissions.
final class ChargerModule: Module {
    let id = "charger"
    let name = "Charger"
    let summary = "Every connected charger by port, and live watts"
    let symbol = "bolt.fill"

    private weak var host: ModuleHost?
    private var timer: Timer?
    private let queue = DispatchQueue(label: "com.jonpike.pimpmymacbook.charger", qos: .utility)
    private var reading = false
    private var watchers = 0
    private var snapshot = PowerSnapshot()
    private var hasRead = false
    private var lastError: ErrorCode?

    private var showWatts: Bool {
        get { UserDefaults.standard.object(forKey: "charger.showWatts") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "charger.showWatts") }
    }

    // MARK: Lifecycle

    func start(host: ModuleHost) {
        self.host = host
        refresh()
        schedule(every: 5)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        watchers = 0
        host = nil
    }

    func setWatched(_ watched: Bool) {
        watchers = max(0, watchers + (watched ? 1 : -1))
        guard timer != nil else { return }
        if watched { refresh() }
        schedule(every: watchers > 0 ? 1 : 5)
    }

    private func schedule(every seconds: TimeInterval) {
        timer?.invalidate()
        let t = Timer(timeInterval: seconds, repeats: true) { [weak self] _ in self?.refresh() }
        t.tolerance = seconds * 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Reads off the main thread. If a read is still running (it never should
    /// take more than a few milliseconds), this tick is skipped rather than queued.
    private func refresh() {
        guard !reading else { return }
        reading = true
        queue.async { [weak self] in
            let result = Result { try PowerReader.read() }
            DispatchQueue.main.async {
                guard let self else { return }
                self.reading = false
                guard self.host != nil else { return } // stopped meanwhile
                switch result {
                case .success(let s):
                    self.snapshot = s
                    self.hasRead = true
                    if !s.hasPortData { self.reportOnce(AppError(.noPortData, "PortControllerInfo missing"), .logOnly) }
                    else { self.lastError = nil }
                case .failure(let error):
                    self.snapshot = PowerSnapshot()
                    self.reportOnce(AppError(wrapping: error), .menu)
                }
                self.host?.moduleDidChange(self)
            }
        }
    }

    private func reportOnce(_ e: AppError, _ surface: ErrorReporter.Surface) {
        guard lastError != e.code else { return }
        lastError = e.code
        ErrorReporter.shared.report(e, surface: surface)
    }

    // MARK: Menu bar

    var statusSymbol: String { snapshot.externalConnected ? "bolt.fill" : "bolt.slash" }

    var statusTitle: String {
        guard showWatts, snapshot.externalConnected else { return "" }
        return Fmt.watts(snapshot.inputWatts).replacingOccurrences(of: " ", with: "")
    }

    var statusToolTip: String {
        snapshot.externalConnected
            ? "Drawing \(Fmt.watts(snapshot.inputWatts)) from \(snapshot.activePort?.name ?? "the charger")"
            : "On battery"
    }

    func settings() -> [ModuleSetting] {
        [ModuleSetting(title: "Show Watts in Menu Bar", isOn: { [weak self] in self?.showWatts ?? true },
                       toggle: { [weak self] in
                           guard let self else { return }
                           self.showWatts.toggle()
                           self.host?.moduleDidChange(self)
                       })]
    }

    // MARK: Menu content

    func rows() -> [Row] {
        guard hasRead else { return [Row(title: "Reading…")] }
        let s = snapshot
        var rows: [Row] = []
        if s.externalConnected {
            let from = s.activePort.map { " from \($0.name)" } ?? " from the charger"
            rows.append(Row(title: "Drawing \(Fmt.watts(s.inputWatts))\(from)", bold: true))
            if s.inputVolts > 0 {
                rows.append(Row(title: "Right now: \(Fmt.volts(s.inputVolts)) × \(Fmt.amps(s.inputAmps))"))
            }
            if s.adapterWatts > 0 {
                var t = "Charger rated \(Fmt.watts(s.adapterWatts))"
                if s.adapterVolts > 0 { t += ", running at \(Fmt.volts(s.adapterVolts)) × \(Fmt.amps(s.adapterAmps))" }
                rows.append(Row(title: t))
            }
        } else {
            rows.append(Row(title: "On battery: no charger in use", bold: true))
        }
        rows.append(Row(title: "Mac is using \(Fmt.watts(s.systemWatts))"))
        rows.append(Row(title: batteryLine(s)))

        rows.append(Row(title: "Chargers by Port", bold: true))
        if !s.hasPortData {
            rows.append(Row(title: "Per-port details aren't available on this Mac (\(ErrorCode.noPortData.rawValue))"))
        }
        for p in s.ports { rows.append(portRow(p, s)) }
        if s.ports.filter(\.hasSource).count > 1 {
            rows.append(Row(title: "A MacBook takes power from one charger at a time."))
        }
        return rows
    }

    private func batteryLine(_ s: PowerSnapshot) -> String {
        let pct = s.batteryPercent.map { "Battery \($0)%" } ?? "Battery"
        if !s.externalConnected { return "\(pct) · supplying \(Fmt.watts(abs(s.batteryWatts)))" }
        if s.batteryWatts > 0.3 { return "\(pct) · charging at \(Fmt.watts(s.batteryWatts))" }
        if s.batteryWatts < -0.3 { return "\(pct) · helping the charger with \(Fmt.watts(-s.batteryWatts))" }
        return "\(pct) · \(s.fullyCharged ? "full, " : "")not charging"
    }

    private func portRow(_ p: ChargePort, _ s: PowerSnapshot) -> Row {
        guard p.hasSource else {
            return Row(title: "\(p.name): no power source", symbol: "circle.dashed")
        }
        var sub: [String] = []
        if let v = p.vendorName { sub.append("Made by: \(v)") }
        sub.append("Most it can give: \(Fmt.watts(p.bestWatts))")
        sub.append(p.inUse ? "Status: in use, the Mac is drawing \(Fmt.watts(s.inputWatts)) from it"
                           : "Status: standby (the Mac is using another charger)")
        if !p.offers.isEmpty {
            sub.append("—")
            sub.append("Voltages it offers:")
            for o in p.offers {
                let chosen = p.inUse && o.kind == .fixed && s.adapterVolts > 0 && abs(o.maxVolts - s.adapterVolts) < 0.3
                sub.append((chosen ? "✓ " : "") + o.label)
            }
        }
        let kind = p.inUse ? "\(Fmt.watts(p.bestWatts)) charger" : "up to \(Fmt.watts(p.bestWatts))"
        return Row(title: "\(p.name): \(kind) · \(p.inUse ? "in use" : "standby")",
                   symbol: p.inUse ? "bolt.fill" : "bolt", sub: sub)
    }

    /// For `PimpMyMacbook --dump`: one synchronous read.
    func dumpRows() -> [Row] {
        do {
            snapshot = try PowerReader.read()
            hasRead = true
        } catch {
            let e = AppError(wrapping: error)
            return [Row(title: "Error \(e.code.rawValue): \(e.code.summary)")]
        }
        return rows()
    }
}
