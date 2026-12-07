import AppKit

/// A PimpMyMacbook module: one small quality-of-life tool.
///
/// Stability rules every module must follow (see AGENTS.md):
/// - User space only, and read-only by default: no kernel or system
///   extensions, no root helpers, no event taps, no private APIs that write,
///   and no system setting changed except by an explicit click.
/// - Never block the main thread: do slow work on your own serial queue and
///   skip a refresh if the previous one hasn't finished.
/// - No force-unwraps, `as!` or `try!`. A crash takes down every module.
/// - `stop()` must leave nothing running (timers, observers, queues).
protocol Module: AnyObject {
    /// Stable id, used for settings keys. Never change it after release.
    var id: String { get }
    var name: String { get }
    /// One line shown under the module's switch.
    var summary: String { get }
    /// SF Symbol for the module in menus.
    var symbol: String { get }

    /// Called on the main thread when the module is turned on (or at launch).
    func start(host: ModuleHost)
    /// Called on the main thread when the module is turned off or the app quits.
    func stop()

    /// Its own menu bar item, when "Show in Menu Bar" is on.
    var statusSymbol: String { get }
    var statusTitle: String { get }
    var statusToolTip: String { get }
    /// A drawn menu bar image that replaces the symbol and title (nil = use them).
    var statusImage: NSImage? { get }

    /// What its menus show right now.
    func rows() -> [Row]
    /// Module-specific on/off settings, shown under its switches.
    func settings() -> [ModuleSetting]
    /// A menu showing this module opened (true) or closed (false): refresh
    /// faster while someone is looking.
    func setWatched(_ watched: Bool)
    /// One synchronous read for `PimpMyMacbook --dump` (Terminal testing only).
    func dumpRows() -> [Row]
}

extension Module {
    var statusImage: NSImage? { nil }
}

/// A module-specific checkbox setting. The host draws it in every menu that
/// shows the module and refreshes its tick each time a menu opens.
struct ModuleSetting {
    let title: String
    let isOn: () -> Bool
    let toggle: () -> Void
}

/// A menu item that runs a closure when chosen.
final class ActionItem: NSMenuItem {
    private let handler: () -> Void
    init(_ title: String, key: String = "", _ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
    }
    required init(coder: NSCoder) { fatalError("not used") }
    @objc private func fire() { handler() }
}

/// One line of a module's live menu content.
struct Row: Equatable {
    var title: String
    var bold = false
    /// Normal text colour (false = secondary, informational).
    var prominent = false
    var symbol: String?
    /// Submenu lines; "—" is a separator, a "✓ " prefix shows a checkmark.
    var sub: [String] = []
}

/// Keeps a run of live rows inside a menu, just before `end`. Titles change in
/// place when only the numbers moved, so an open submenu stays open; the run
/// is rebuilt when its shape changes.
final class LiveSection {
    private weak var menu: NSMenu?
    private let end: NSMenuItem
    private var items: [NSMenuItem] = []
    private var rows: [Row] = []

    init(menu: NSMenu, end: NSMenuItem) {
        self.menu = menu
        self.end = end
    }

    func update(_ newRows: [Row]) {
        guard let menu else { return }
        let sameShape = newRows.count == rows.count
            && zip(newRows, rows).allSatisfy { $0.sub == $1.sub && $0.bold == $1.bold }
        if sameShape {
            for (item, row) in zip(items, newRows) { Self.style(item, row) }
            rows = newRows
            return
        }
        for item in items where menu.index(of: item) >= 0 { menu.removeItem(item) }
        items = []
        var at = menu.index(of: end)
        guard at >= 0 else { return }
        for row in newRows {
            let item = NSMenuItem(title: row.title, action: nil, keyEquivalent: "")
            Self.style(item, row)
            if !row.sub.isEmpty {
                let sub = NSMenu()
                sub.autoenablesItems = false
                for line in row.sub {
                    if line == "—" { sub.addItem(.separator()); continue }
                    let checked = line.hasPrefix("✓ ")
                    let s = NSMenuItem(title: checked ? String(line.dropFirst(2)) : line, action: nil, keyEquivalent: "")
                    s.isEnabled = false
                    s.state = checked ? .on : .off
                    sub.addItem(s)
                }
                item.submenu = sub
            }
            menu.insertItem(item, at: at)
            at += 1
            items.append(item)
        }
        rows = newRows
    }

    func clear() { update([]) }

    private static func style(_ item: NSMenuItem, _ row: Row) {
        // Rows with a submenu must be enabled or the submenu won't open; the
        // rest are informational and disabled, so clicking does nothing.
        item.isEnabled = !row.sub.isEmpty
        let font = row.bold ? NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)
                            : NSFont.menuFont(ofSize: NSFont.systemFontSize)
        let color: NSColor = (row.bold || row.prominent || !row.sub.isEmpty) ? .labelColor : .secondaryLabelColor
        item.attributedTitle = NSAttributedString(string: row.title, attributes: [.font: font, .foregroundColor: color])
        item.image = row.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
    }
}

/// Per-module switches, stored in UserDefaults as module.<id>.enabled / .menuBar.
enum ModulePrefs {
    static func enabled(_ id: String) -> Bool {
        UserDefaults.standard.object(forKey: "module.\(id).enabled") as? Bool ?? true
    }
    static func setEnabled(_ id: String, _ on: Bool) {
        UserDefaults.standard.set(on, forKey: "module.\(id).enabled")
    }
    static func inMenuBar(_ id: String) -> Bool {
        UserDefaults.standard.object(forKey: "module.\(id).menuBar") as? Bool ?? true
    }
    static func setInMenuBar(_ id: String, _ on: Bool) {
        UserDefaults.standard.set(on, forKey: "module.\(id).menuBar")
    }
}
