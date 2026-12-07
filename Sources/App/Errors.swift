import AppKit

/// Every failure a user can run into has a stable code, so it can be looked up
/// on the public error list (ERRORS.md) or pasted into an LLM. Add new codes
/// here and to ERRORS.md together, and never show a user an error without one.
/// Codes are never reused or renumbered.
enum ErrorCode: String, CaseIterable {
    // 1xx — updates
    case noUpdateSource = "PM-101"
    case badUpdateSource = "PM-102"
    case updateSourceUnreachable = "PM-103"
    case updateServerError = "PM-104"
    case updateInfoMalformed = "PM-105"
    case updateDownloadFailed = "PM-106"
    case updateUnpackFailed = "PM-107"
    case updateMissingApp = "PM-108"
    case updateWrongApp = "PM-109"
    case updateDamagedApp = "PM-110"
    case updateInstallerFailed = "PM-111"
    case updateSwapFailed = "PM-112"
    case updateStale = "PM-113"
    // 2xx — Charger module (reading the Mac's power information)
    case noBatteryService = "PM-201"
    case noPortData = "PM-202"
    // 3xx — the module host and its crash guard
    case moduleCrashedStarting = "PM-301"
    case crashLoopSafeMode = "PM-302"
    // 5xx — AI Usage module
    case claudeNoData = "PM-501"
    case claudeDataMalformed = "PM-502"
    case codexNotFound = "PM-503"
    case codexTimedOut = "PM-504"
    case codexFailed = "PM-505"
    case codexRefused = "PM-506"
    case codexMalformed = "PM-507"
    case antigravityNotRunning = "PM-508"
    case antigravityFailed = "PM-509"
    case antigravityMalformed = "PM-510"
    // Each future module gets its own hundred: 7xx, 8xx… (4xx, 6xx, 9xx are taken).
    // 4xx — login item
    case loginItemFailed = "PM-401"
    // 6xx — reserved for install.sh and the Install PimpMyMacbook.command script (release.sh)
    // 9xx — anything not covered above
    case unexpected = "PM-999"

    var summary: String {
        switch self {
        case .noUpdateSource: return "No update source is set."
        case .badUpdateSource: return "The update source isn't a web link or a file path."
        case .updateSourceUnreachable: return "Couldn't reach the update source."
        case .updateServerError: return "The update server returned an error."
        case .updateInfoMalformed: return "The update information is damaged or in the wrong format."
        case .updateDownloadFailed: return "Couldn't download the update."
        case .updateUnpackFailed: return "Couldn't unpack the downloaded update."
        case .updateMissingApp: return "The downloaded update doesn't contain PimpMyMacbook."
        case .updateWrongApp: return "The downloaded update is a different app."
        case .updateDamagedApp: return "The downloaded update is damaged."
        case .updateInstallerFailed: return "Couldn't start installing the update."
        case .updateSwapFailed: return "Installing the update failed, so the previous version was kept."
        case .updateStale: return "The download was an older version than the update announced, so nothing was installed."
        case .noBatteryService: return "This Mac doesn't report any power information (no battery or charger controller was found)."
        case .noPortData: return "This Mac doesn't report per-port charger information, so only the charger in use can be shown."
        case .claudeNoData: return "No Claude usage was found on this Mac."
        case .claudeDataMalformed: return "Claude Desktop's usage file is in a format PimpMyMacbook doesn't understand."
        case .codexNotFound: return "The Codex client isn't installed, so Codex usage can't be read."
        case .codexTimedOut: return "Codex didn't answer in time, so it was closed."
        case .codexFailed: return "Codex quit before reporting your usage."
        case .codexRefused: return "Codex couldn't read your usage limits."
        case .codexMalformed: return "Codex answered in a format PimpMyMacbook doesn't understand."
        case .antigravityNotRunning: return "Antigravity isn't running, so its limits can't be read."
        case .antigravityFailed: return "Antigravity didn't answer the usage request."
        case .antigravityMalformed: return "Antigravity answered in a format PimpMyMacbook doesn't understand."
        case .moduleCrashedStarting: return "A module made PimpMyMacbook quit while it was starting, so that module was turned off."
        case .crashLoopSafeMode: return "PimpMyMacbook quit unexpectedly twice in a row just after opening, so it started in safe mode with every module paused."
        case .loginItemFailed: return "Couldn't change Open at Login."
        case .unexpected: return "Something unexpected went wrong."
        }
    }

    var hint: String {
        switch self {
        case .noUpdateSource, .badUpdateSource:
            return "Set one with “Update Source…” in the menu, or leave it empty to use the built-in source."
        case .updateSourceUnreachable:
            return "Check your internet connection and try again."
        case .updateServerError, .updateDownloadFailed:
            return "Try again in a few minutes. If it keeps happening, download the latest version from GitHub."
        case .updateInfoMalformed, .updateUnpackFailed, .updateMissingApp, .updateWrongApp, .updateDamagedApp:
            return "The published update is broken. Download the latest version from GitHub instead."
        case .updateStale:
            return "GitHub was still serving a cached copy. Wait five minutes and choose Check for Updates again."
        case .updateInstallerFailed, .updateSwapFailed:
            return "Make sure PimpMyMacbook is in ~/Applications and that the folder isn't locked, then try again."
        case .noBatteryService:
            return "PimpMyMacbook needs a MacBook (Apple silicon). Desktop Macs have no battery or charger ports to report."
        case .noPortData:
            return "Per-port details come from Apple silicon MacBooks. On this Mac PimpMyMacbook can still show the charger in use and the live power draw."
        case .claudeNoData:
            return "Open Claude Desktop and sign in: it records your usage every few minutes while it's open. Or turn off Show Claude in the AI Usage menu."
        case .claudeDataMalformed:
            return "Claude Desktop may have changed how it stores usage. Check for a PimpMyMacbook update."
        case .codexNotFound:
            return "Install Codex (the Codex app, the ChatGPT app's Codex, or `brew install codex`), or turn off Show Codex in the AI Usage menu."
        case .codexTimedOut, .codexFailed:
            return "PimpMyMacbook tries again in two minutes. If it keeps happening, open Codex and check that you're signed in."
        case .codexRefused:
            return "Open Codex and sign in with your ChatGPT account. Codex usage needs a ChatGPT plan that includes Codex."
        case .codexMalformed:
            return "Your Codex version may have changed how it reports limits. Update Codex, then check for a PimpMyMacbook update."
        case .antigravityNotRunning:
            return "Open Antigravity: it reports its limits only while it's running. Or turn off Show Antigravity in the AI Usage menu."
        case .antigravityFailed:
            return "PimpMyMacbook tries again in a minute. If it keeps happening, quit and reopen Antigravity."
        case .antigravityMalformed:
            return "Antigravity may have changed how it reports limits. Check for a PimpMyMacbook update."
        case .moduleCrashedStarting:
            return "Turn the module back on from its submenu to try again. If it happens again, leave it off and copy these details so the module can be fixed."
        case .crashLoopSafeMode:
            return "Choose “Resume Modules” to start them again. If PimpMyMacbook keeps quitting, turn modules off one at a time to find the cause and copy these details."
        case .loginItemFailed:
            return "You can add PimpMyMacbook yourself in System Settings → General → Login Items."
        case .unexpected:
            return "Try again. If it keeps happening, copy the details and ask for help."
        }
    }
}

struct AppError: LocalizedError {
    let code: ErrorCode
    /// Technical specifics (paths, system error text). Never user content.
    let detail: String?

    init(_ code: ErrorCode, _ detail: String? = nil) {
        self.code = code
        self.detail = detail
    }

    init(wrapping error: Error, as code: ErrorCode = .unexpected) {
        if let e = error as? AppError { self = e } else { self.init(code, error.localizedDescription) }
    }

    var errorDescription: String? { "\(code.summary) (\(code.rawValue))" }
}

/// Logs every error to ~/Library/Application Support/PimpMyMacbook/errors.log and
/// shows it to the user with its code: in an alert, or as a menu bar row for
/// background failures.
final class ErrorReporter {
    enum Surface {
        case alert     // shown right away
        case menu      // "⚠️ Problem PM-xxx" row in the menu bar dropdown
        case logOnly   // e.g. an automatic update check while offline
    }

    static let shared = ErrorReporter()
    /// The public error list. Both URLs work without a GitHub account; the raw
    /// one is plain text, which AI assistants read most reliably.
    static let helpURL = "https://github.com/jonpikereally/PimpMyMacbook/blob/main/ERRORS.md"
    static let plainTextHelpURL = "https://raw.githubusercontent.com/jonpikereally/PimpMyMacbook/main/ERRORS.md"

    /// Hover text for anything that shows an error.
    static let tooltip = "Look up this error code on the PimpMyMacbook error list: \(helpURL)\n"
        + "You can also give that page and the copied error details to an AI assistant for help."

    /// Latest background problem waiting in the menu, if any.
    private(set) var pending: AppError?
    var onChange: () -> Void = {}
    private var lastLogged: [ErrorCode: Date] = [:]

    static let logURL: URL = {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PimpMyMacbook", isDirectory: true)
            .appendingPathComponent("errors.log")
    }()

    func report(_ error: AppError, surface: Surface, title: String = "PimpMyMacbook ran into a problem") {
        DispatchQueue.main.async {
            self.log(error)
            switch surface {
            case .alert:
                self.present(error, title: title)
            case .menu:
                self.pending = error
                self.onChange()
            case .logOnly:
                break
            }
        }
    }

    func clearPending() {
        pending = nil
        onChange()
    }

    /// Shows the error with its code. `actions` become extra buttons; returns
    /// the index of the action picked, or nil for OK.
    @discardableResult
    func present(_ error: AppError, title: String, actions: [String] = []) -> Int? {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        var text = error.code.summary
        if let d = error.detail, !d.isEmpty { text += "\n\n\(d)" }
        text += "\n\n\(error.code.hint)\n\nError code: \(error.code.rawValue)"
        alert.informativeText = text
        alert.addButton(withTitle: "OK")
        for a in actions { alert.addButton(withTitle: a) }
        alert.addButton(withTitle: "Copy Error Details")
        alert.addButton(withTitle: "Open Error List")
        Self.addTooltips(to: alert)
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        if response == actions.count + 1 {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(Self.details(error), forType: .string)
            return nil
        }
        if response == actions.count + 2 {
            if let url = URL(string: Self.helpURL) { NSWorkspace.shared.open(url) }
            return nil
        }
        if response >= 1 && response <= actions.count { return response - 1 }
        return nil
    }

    /// Puts the error-list hover text on every piece of text in the alert,
    /// and on the alert itself for the space between them.
    static func addTooltips(to alert: NSAlert) {
        alert.layout()
        func walk(_ view: NSView) {
            if view is NSTextField { view.toolTip = tooltip }
            view.subviews.forEach(walk)
        }
        if let content = alert.window.contentView {
            content.toolTip = tooltip
            walk(content)
        }
    }

    /// Copyable report: everything needed to troubleshoot, nothing private.
    static func details(_ error: AppError) -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        #if arch(arm64)
        let arch = "Apple Silicon"
        #else
        let arch = "Intel"
        #endif
        var lines = ["PimpMyMacbook error \(error.code.rawValue): \(error.code.summary)"]
        if let d = error.detail, !d.isEmpty { lines.append("Details: \(d)") }
        lines.append("Suggested fix: \(error.code.hint)")
        lines.append("PimpMyMacbook v\(AppVersion.version) (built \(AppVersion.built)), macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion), \(arch)")
        lines.append("Time: \(ISO8601DateFormatter().string(from: Date()))")
        lines.append("Error code list: \(helpURL)")
        lines.append("Plain-text error list for AI assistants: \(plainTextHelpURL)")
        return lines.joined(separator: "\n")
    }

    private func log(_ error: AppError) {
        // The same code repeating (e.g. a full disk failing every save) is
        // logged at most once a minute.
        let now = Date()
        if let last = lastLogged[error.code], now.timeIntervalSince(last) < 60 { return }
        lastLogged[error.code] = now

        let line = "\(ISO8601DateFormatter().string(from: now)) \(error.code.rawValue) v\(AppVersion.version) "
            + error.code.summary + (error.detail.map { " — \($0)" } ?? "") + "\n"
        let url = Self.logURL
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 512 * 1024 {
            let old = url.deletingPathExtension().appendingPathExtension("old.log")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: url, to: old)
        }
        guard let data = line.data(using: .utf8) else { return }
        if let h = try? FileHandle(forWritingTo: url) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }
}
