import Foundation

/// Keeps a bad module or a crash loop from making PimpMyMacbook a nuisance.
///
/// - A module that crashes the app inside `start()` is turned off on the next
///   launch (PM-301).
/// - If the app quits unexpectedly within a minute of opening twice in a row,
///   the next launch is in safe mode: every module paused until "Resume
///   Modules" (PM-302). This stops a crash loop at login.
///
/// The markers are plain UserDefaults keys, written synchronously.
enum CrashGuard {
    private static let startingKey = "guard.startingModule"
    private static let launchKey = "guard.launchPending"
    private static let strikesKey = "guard.strikes"
    private static let settleTime: TimeInterval = 60

    static func checkAtLaunch(modules: [String], enterSafeMode: (String) -> Void) {
        let d = UserDefaults.standard
        if let id = d.string(forKey: startingKey) {
            d.removeObject(forKey: startingKey)
            if modules.contains(id) {
                ModulePrefs.setEnabled(id, false)
                ErrorReporter.shared.report(AppError(.moduleCrashedStarting, "module \"\(id)\""), surface: .menu)
            }
        }
        var strikes = d.integer(forKey: strikesKey)
        strikes = d.object(forKey: launchKey) != nil ? strikes + 1 : 0
        d.set(strikes, forKey: strikesKey)
        if strikes >= 2 {
            enterSafeMode("It quit unexpectedly \(strikes) times in a row just after opening.")
            ErrorReporter.shared.report(AppError(.crashLoopSafeMode, "\(strikes) unexpected quits in a row"), surface: .menu)
        }
        d.set(Date(), forKey: launchKey)
        d.synchronize()
        // Surviving the first minute counts as a good launch.
        DispatchQueue.main.asyncAfter(deadline: .now() + settleTime) { settled() }
    }

    static func willStart(_ id: String) {
        UserDefaults.standard.set(id, forKey: startingKey)
        UserDefaults.standard.synchronize()
    }

    static func didStart() {
        UserDefaults.standard.removeObject(forKey: startingKey)
    }

    static func cleanExit() { settled() }

    private static func settled() {
        let d = UserDefaults.standard
        d.removeObject(forKey: launchKey)
        d.set(0, forKey: strikesKey)
        d.synchronize()
    }
}
