import AppKit
import ServiceManagement

/// Every module in the app. Add new ones here (see AGENTS.md).
enum ModuleRegistry {
    static func make() -> [Module] { [ChargerModule(), AIUsageModule()] }
}

/// Runs the modules: the main menu bar icon, each module's own menu bar item,
/// the on/off switches, and the crash guard.
final class ModuleHost: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let modules = ModuleRegistry.make()
    private var running: Set<String> = []
    private var safeMode = false
    private var safeModeReason = ""

    private var mainItem: NSStatusItem!
    private let mainMenu = NSMenu()
    private var updateMenuItem: NSMenuItem!
    private var loginMenuItem: NSMenuItem!
    private var problemMenuItem: NSMenuItem!
    private var safeModeItems: [NSMenuItem] = []

    /// Per module: its own status item and menu, and the submenu in the main menu.
    private final class Slot {
        var statusItem: NSStatusItem?
        let ownMenu = NSMenu()
        let ownEnd = NSMenuItem.separator()
        var ownLive: LiveSection!
        let mainEntry = NSMenuItem()
        let subMenu = NSMenu()
        /// Hidden marker: live rows go just above it, at the bottom of the submenu.
        let subEnd: NSMenuItem = { let i = NSMenuItem(); i.isHidden = true; return i }()
        var subLive: LiveSection!
        var enabledItem: NSMenuItem!
        var menuBarItem: NSMenuItem!
        var settingItems: [(NSMenuItem, ModuleSetting)] = []
        var ownSettingItems: [(NSMenuItem, ModuleSetting)] = []
    }
    private var slots: [String: Slot] = [:]
    /// Menus currently open, mapped to the module they show (for faster refresh).
    private var openMenus: [ObjectIdentifier: String] = [:]

    // MARK: - Launch and quit

    func applicationDidFinishLaunching(_ notification: Notification) {
        CrashGuard.checkAtLaunch(modules: modules.map(\.id)) { [weak self] reason in
            self?.safeMode = true
            self?.safeModeReason = reason
        }
        if NSEvent.modifierFlags.contains(.option) {
            safeMode = true
            safeModeReason = "Option (⌥) was held at launch."
        }

        mainItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        mainItem.autosaveName = "PimpMyMacbook.main"
        buildMainMenu()
        mainItem.menu = mainMenu
        refreshMainIcon()

        ErrorReporter.shared.onChange = { [weak self] in self?.refreshProblemItem() }
        Updater.shared.onChange = { [weak self] in self?.refreshUpdateItem() }
        Updater.shared.startAutomaticChecks()
        reportFailedUpdateIfAny()

        for m in modules { applyState(m) }
        refreshSafeModeItems()
    }

    func applicationWillTerminate(_ notification: Notification) {
        for m in modules where running.contains(m.id) { m.stop() }
        CrashGuard.cleanExit()
    }

    // MARK: - Module state

    /// Starts or stops the module and shows or hides its menu bar item to
    /// match its switches (and safe mode).
    private func applyState(_ m: Module) {
        guard let slot = slots[m.id] else { return }
        let shouldRun = ModulePrefs.enabled(m.id) && !safeMode
        if shouldRun && !running.contains(m.id) {
            CrashGuard.willStart(m.id)
            m.start(host: self)
            CrashGuard.didStart()
            running.insert(m.id)
        } else if !shouldRun && running.contains(m.id) {
            m.stop()
            running.remove(m.id)
        }

        let wantsItem = shouldRun && ModulePrefs.inMenuBar(m.id)
        if wantsItem && slot.statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.autosaveName = "PimpMyMacbook.\(m.id)"
            item.button?.imagePosition = .imageLeading
            item.menu = slot.ownMenu
            slot.statusItem = item
        } else if !wantsItem, let item = slot.statusItem {
            NSStatusBar.system.removeStatusItem(item)
            slot.statusItem = nil
        }

        slot.mainEntry.title = m.name + (ModulePrefs.enabled(m.id) ? "" : " (off)")
        slot.enabledItem.state = ModulePrefs.enabled(m.id) ? .on : .off
        slot.menuBarItem.state = ModulePrefs.inMenuBar(m.id) ? .on : .off
        slot.menuBarItem.isEnabled = ModulePrefs.enabled(m.id)
        moduleDidChange(m)
    }

    /// Modules call this (on the main thread) whenever what they show changed.
    func moduleDidChange(_ m: Module) {
        guard let slot = slots[m.id] else { return }
        let live = running.contains(m.id)
        if let button = slot.statusItem?.button, let custom = m.statusImage {
            button.image = custom
            button.title = ""
            button.toolTip = m.statusToolTip
        } else if let button = slot.statusItem?.button {
            let image = NSImage(systemSymbolName: m.statusSymbol, accessibilityDescription: m.name)
            image?.isTemplate = true
            button.image = image
            let title = m.statusTitle
            button.title = title.isEmpty ? "" : " " + title
            button.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            button.toolTip = m.statusToolTip
        }
        let rows = live ? m.rows() : []
        slot.ownLive.update(rows)
        slot.subLive.update(rows)
        refreshSettingStates(slot)
    }

    // MARK: - Menus

    private func buildMainMenu() {
        mainMenu.autoenablesItems = false
        mainMenu.delegate = self

        problemMenuItem = ActionItem("") { [weak self] in self?.showPendingProblem() }
        problemMenuItem.isHidden = true
        mainMenu.addItem(problemMenuItem)

        let header = NSMenuItem(title: "Modules", action: nil, keyEquivalent: "")
        header.isEnabled = false
        mainMenu.addItem(header)
        for m in modules {
            let slot = Slot()
            slots[m.id] = slot
            buildSlot(slot, for: m)
            mainMenu.addItem(slot.mainEntry)
        }
        mainMenu.addItem(.separator())

        loginMenuItem = ActionItem("Open at Login") { [weak self] in self?.toggleOpenAtLogin() }
        mainMenu.addItem(loginMenuItem)
        mainMenu.addItem(.separator())

        updateMenuItem = ActionItem("Check for Updates…") { [weak self] in self?.checkForUpdates() }
        mainMenu.addItem(updateMenuItem)
        mainMenu.addItem(ActionItem("Update Source…") { [weak self] in self?.editUpdateSource() })
        mainMenu.addItem(ActionItem("PimpMyMacbook on GitHub") {
            if let url = URL(string: "https://github.com/jonpikereally/PimpMyMacbook") { NSWorkspace.shared.open(url) }
        })
        let version = NSMenuItem(title: "Version \(AppVersion.version)", action: nil, keyEquivalent: "")
        version.isEnabled = false
        mainMenu.addItem(version)
        mainMenu.addItem(.separator())
        mainMenu.addItem(ActionItem("Quit PimpMyMacbook", key: "q") { NSApp.terminate(nil) })
    }

    private func buildSlot(_ slot: Slot, for m: Module) {
        // The module's submenu inside the main menu: switches, settings, live content.
        slot.mainEntry.title = m.name
        slot.mainEntry.image = NSImage(systemSymbolName: m.symbol, accessibilityDescription: nil)
        slot.mainEntry.submenu = slot.subMenu
        slot.subMenu.autoenablesItems = false
        slot.subMenu.delegate = self

        let id = m.id
        slot.enabledItem = ActionItem("On") { [weak self] in
            ModulePrefs.setEnabled(id, !ModulePrefs.enabled(id))
            if let self, let m = self.module(id) { self.applyState(m) }
        }
        slot.subMenu.addItem(slot.enabledItem)
        slot.menuBarItem = ActionItem("Show in Menu Bar") { [weak self] in
            ModulePrefs.setInMenuBar(id, !ModulePrefs.inMenuBar(id))
            if let self, let m = self.module(id) { self.applyState(m) }
        }
        slot.subMenu.addItem(slot.menuBarItem)
        let summary = NSMenuItem(title: m.summary, action: nil, keyEquivalent: "")
        summary.isEnabled = false
        slot.subMenu.addItem(summary)
        for setting in m.settings() {
            let item = ActionItem(setting.title) { setting.toggle() }
            slot.settingItems.append((item, setting))
            slot.subMenu.addItem(item)
        }
        slot.subMenu.addItem(.separator())
        slot.subMenu.addItem(slot.subEnd)
        slot.subLive = LiveSection(menu: slot.subMenu, end: slot.subEnd)

        // The module's own menu bar item menu: live content, then its settings.
        slot.ownMenu.autoenablesItems = false
        slot.ownMenu.delegate = self
        slot.ownMenu.addItem(slot.ownEnd)
        slot.ownLive = LiveSection(menu: slot.ownMenu, end: slot.ownEnd)
        for setting in m.settings() {
            let item = ActionItem(setting.title) { setting.toggle() }
            slot.ownSettingItems.append((item, setting))
            slot.ownMenu.addItem(item)
        }
        slot.ownMenu.addItem(ActionItem("Hide from Menu Bar") { [weak self] in
            ModulePrefs.setInMenuBar(id, false)
            if let self, let m = self.module(id) { self.applyState(m) }
        })
        slot.ownMenu.addItem(ActionItem("Turn Off \(m.name)") { [weak self] in
            ModulePrefs.setEnabled(id, false)
            if let self, let m = self.module(id) { self.applyState(m) }
        })
    }

    private func module(_ id: String) -> Module? { modules.first { $0.id == id } }

    private func refreshSettingStates(_ slot: Slot) {
        for (item, setting) in slot.settingItems + slot.ownSettingItems {
            item.state = setting.isOn() ? .on : .off
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        if menu === mainMenu {
            loginMenuItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
            refreshProblemItem()
            return
        }
        for (id, slot) in slots where menu === slot.ownMenu || menu === slot.subMenu {
            openMenus[ObjectIdentifier(menu)] = id
            if running.contains(id) { module(id)?.setWatched(true) }
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        guard let id = openMenus.removeValue(forKey: ObjectIdentifier(menu)) else { return }
        if running.contains(id) { module(id)?.setWatched(false) }
    }

    // MARK: - Safe mode

    private func refreshSafeModeItems() {
        for item in safeModeItems { mainMenu.removeItem(item) }
        safeModeItems = []
        guard safeMode else { refreshMainIcon(); return }
        let note = NSMenuItem(title: "Safe mode: all modules paused", action: nil, keyEquivalent: "")
        note.isEnabled = false
        note.image = NSImage(systemSymbolName: "exclamationmark.shield", accessibilityDescription: nil)
        note.toolTip = safeModeReason
        let why = NSMenuItem(title: safeModeReason, action: nil, keyEquivalent: "")
        why.isEnabled = false
        let resume = ActionItem("Resume Modules") { [weak self] in
            guard let self else { return }
            self.safeMode = false
            for m in self.modules { self.applyState(m) }
            self.refreshSafeModeItems()
        }
        safeModeItems = [note, why, resume, .separator()]
        for (i, item) in safeModeItems.enumerated() { mainMenu.insertItem(item, at: 1 + i) }
        refreshMainIcon()
    }

    private func refreshMainIcon() {
        let name: String
        if Updater.shared.available != nil { name = "arrow.up.circle.fill" }
        else if safeMode { name = "exclamationmark.shield" }
        else { name = "laptopcomputer" }
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "PimpMyMacbook")
        image?.isTemplate = true
        mainItem.button?.image = image
        mainItem.button?.toolTip = safeMode ? "PimpMyMacbook — safe mode, modules paused" : "PimpMyMacbook"
    }

    // MARK: - Login item

    private func toggleOpenAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            ErrorReporter.shared.report(AppError(.loginItemFailed, error.localizedDescription),
                                        surface: .alert, title: "Couldn't change Open at Login")
        }
        loginMenuItem.state = service.status == .enabled ? .on : .off
    }

    // MARK: - Problems

    private func refreshProblemItem() {
        if let p = ErrorReporter.shared.pending {
            problemMenuItem.title = "⚠️ Problem \(p.code.rawValue) — click for details"
            problemMenuItem.toolTip = ErrorReporter.tooltip
            problemMenuItem.isHidden = false
        } else {
            problemMenuItem.isHidden = true
        }
    }

    private func showPendingProblem() {
        guard let p = ErrorReporter.shared.pending else { return }
        ErrorReporter.shared.clearPending()
        ErrorReporter.shared.present(p, title: "PimpMyMacbook ran into a problem")
    }

    // MARK: - Updates

    private func refreshUpdateItem() {
        if let m = Updater.shared.available {
            updateMenuItem.title = "⬆︎ Install Update to v\(m.version)…"
        } else {
            updateMenuItem.title = "Check for Updates…"
        }
        refreshMainIcon()
    }

    private func checkForUpdates() {
        if let m = Updater.shared.available {
            offerInstall(m)
            return
        }
        updateMenuItem.title = "Checking for Updates…"
        Updater.shared.check { [weak self] result in
            guard let self else { return }
            self.refreshUpdateItem()
            switch result {
            case .success(let m?):
                self.offerInstall(m)
            case .success(nil):
                let alert = NSAlert()
                alert.messageText = "PimpMyMacbook is up to date"
                alert.informativeText = "You're running v\(AppVersion.version), the newest version available."
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            case .failure(let error):
                self.showUpdateError(error)
            }
        }
    }

    private func offerInstall(_ m: UpdateManifest) {
        let alert = NSAlert()
        alert.messageText = "Update to PimpMyMacbook v\(m.version)?"
        var info = "You have v\(AppVersion.version)."
        if let notes = m.notes, !notes.isEmpty { info += "\n\nWhat's new:\n\(notes)" }
        info += "\n\nPimpMyMacbook will quit, update itself and reopen. Your module switches and settings are kept."
            + " It uses no special permissions, so there's nothing to re-grant afterwards."
        alert.informativeText = info
        alert.addButton(withTitle: "Install and Relaunch")
        alert.addButton(withTitle: "Later")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        updateMenuItem.title = "Installing Update…"
        updateMenuItem.isEnabled = false
        Updater.shared.install(m) { [weak self] error in
            self?.updateMenuItem.isEnabled = true
            self?.refreshUpdateItem()
            self?.showUpdateError(error)
        }
    }

    private func showUpdateError(_ error: Error) {
        let e = AppError(wrapping: error)
        let sourceProblem = e.code == .noUpdateSource || e.code == .badUpdateSource
        let picked = ErrorReporter.shared.present(e, title: "Couldn't update PimpMyMacbook",
                                                  actions: sourceProblem ? ["Set Update Source…"] : [])
        if picked == 0 { editUpdateSource() }
    }

    private func reportFailedUpdateIfAny() {
        let marker = Updater.swapFailureMarker
        guard let text = try? String(contentsOf: marker, encoding: .utf8) else { return }
        try? FileManager.default.removeItem(at: marker)
        let parts = text.split(separator: "|", maxSplits: 1).map(String.init)
        let code = parts.first.flatMap { ErrorCode(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            ?? .updateSwapFailed
        ErrorReporter.shared.report(AppError(code, parts.count > 1 ? parts[1] : nil),
                                    surface: .alert, title: "Couldn't install the update")
    }

    private func editUpdateSource() {
        let alert = NSAlert()
        alert.messageText = "Update Source"
        alert.informativeText = "Where PimpMyMacbook looks for new versions: a web link or a file path to a latest.json feed. "
            + "Leave it empty to use the built-in source"
            + (AppVersion.updateFeed.isEmpty ? " (none in this build)." : ":\n\(AppVersion.updateFeed)")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 380, height: 24))
        field.stringValue = UserDefaults.standard.string(forKey: "updateFeed") ?? ""
        field.placeholderString = AppVersion.updateFeed.isEmpty ? "https://…/latest.json" : AppVersion.updateFeed
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty && Updater.url(from: value) == nil {
            showUpdateError(AppError(.badUpdateSource, value))
            return
        }
        Updater.shared.feed = value
        Updater.shared.check { _ in }
    }
}
