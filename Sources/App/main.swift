import AppKit

// `PimpMyMacbook --dump` prints what every module would show and exits, for
// testing from Terminal without clicking anything.
// `PimpMyMacbook --bars out.png` draws the AI Usage menu bar picture (4×, dark) to a file.
if let i = CommandLine.arguments.firstIndex(of: "--bars"), i + 1 < CommandLine.arguments.count {
    signal(SIGPIPE, SIG_IGN)
    let ai = AIUsageModule()
    _ = ai.dumpRows()
    if let png = ai.barsPNG() {
        try? png.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
        print("Wrote \(CommandLine.arguments[i + 1])")
    }
    exit(0)
}

if CommandLine.arguments.contains("--dump") {
    signal(SIGPIPE, SIG_IGN)
    for m in ModuleRegistry.make() {
        print("=== \(m.name) (\(ModulePrefs.enabled(m.id) ? "on" : "off"), menu bar \(ModulePrefs.inMenuBar(m.id) ? "shown" : "hidden"))")
        for row in m.dumpRows() {
            print((row.bold ? "## " : "") + row.title)
            for line in row.sub { print("      " + line) }
        }
    }
    exit(0)
}

// Writing to a program that has quit (the AI Usage module talks to Codex over a
// pipe) must give an error, not kill the whole app.
signal(SIGPIPE, SIG_IGN)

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
