import AppKit

// `PimpMyMacbook --dump` prints what every module would show and exits, for
// testing from Terminal without clicking anything.
if CommandLine.arguments.contains("--dump") {
    for m in ModuleRegistry.make() {
        print("=== \(m.name) (\(ModulePrefs.enabled(m.id) ? "on" : "off"), menu bar \(ModulePrefs.inMenuBar(m.id) ? "shown" : "hidden"))")
        for row in m.dumpRows() {
            print((row.bold ? "## " : "") + row.title)
            for line in row.sub { print("      " + line) }
        }
    }
    exit(0)
}

let app = NSApplication.shared
let host = ModuleHost()

// A plain `kill`/`pkill` (SIGTERM, also used by install.sh) quits through
// NSApp.terminate, so modules stop cleanly and the crash guard doesn't count it
// as a crash.
signal(SIGTERM, SIG_IGN)
let sigterm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
sigterm.setEventHandler { NSApp.terminate(nil) }
sigterm.resume()
app.delegate = host
app.setActivationPolicy(.accessory)
app.run()
