//
//  BrowserinoApp.swift
//  Browserino
//
//  Created by Aleksandr Strizhnev on 06.06.2024.
//

import SwiftUI
import Foundation

/// Toolbar-style Settings, the macOS convention for a multi-pane settings
/// window. It reopens on the pane last used.
final class SettingsTabViewController: NSTabViewController {
    private var lastPane: Int {
        get { UserDefaults.standard.integer(forKey: "settingsTab") }
        set { UserDefaults.standard.set(newValue, forKey: "settingsTab") }
    }

    init() {
        super.init(nibName: nil, bundle: nil)

        tabStyle = .toolbar
        // The window keeps the size the user gave it instead of jumping to
        // each pane's own size.
        transitionOptions = []

        for pane in SettingsPane.allCases {
            let controller = NSHostingController(
                rootView: pane.content.frame(minWidth: 700, minHeight: 500)
            )
            controller.sizingOptions = []
            controller.title = pane.title

            let item = NSTabViewItem(viewController: controller)
            item.label = pane.title
            item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.title)
            addTabViewItem(item)
        }

        if tabViewItems.indices.contains(lastPane) {
            selectedTabViewItemIndex = lastPane
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)

        HoverBubble.shared.hideAll()

        lastPane = selectedTabViewItemIndex
        view.window?.makeFirstResponder(nil)
    }
}

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSWindowDelegate {
    private var selectorWindow: BrowserinoWindow?
    /// The picker on screen, and when it came up.
    private var openPicker: PickerRequest?
    private var pickerShownAt = Date.distantPast
    /// Links that need a different picker than the open one.
    private var waitingPickers: [PickerRequest] = []
    /// The picker that a click elsewhere closed, and when.
    private var pickerClosedByClick: (request: PickerRequest, date: Date)?

    /// How many alerts macOS shows about browsers that it couldn't open. The
    /// user closes them first and still needs the picker.
    private var openAlerts = 0
    private var preferencesWindow: NSWindow?
    /// A minimized or hidden window isn't visible, but it is still open.
    private var isPreferencesOpen = false
    /// In place only while Settings is open. The menu bar on screen belongs to
    /// another app when only the picker is open, and Command-Q is meant for
    /// that app.
    private lazy var menuBar = NSMenu.browserinoMenuBar()
    
    // Read on every use: a rule saved in Settings has to apply to the very
    // next link, without relaunching.
    @StoredDefault("rules") private var rules: [Rule] = []
    @StoredDefault("browsers") private var browsers: [BrowserTarget] = []
    @StoredDefault("hiddenBrowsers") private var hiddenBrowsers: [BrowserTarget] = []
    @StoredDefault("apps") private var apps: [App] = []
    @StoredFlag("apps_autoOpen") private var autoOpenApps: Bool = false
    @StoredDefault("catchallTargets") private var catchallTargets: [BrowserTarget] = []
    @StoredFlag("catchallIncognito") private var catchallIncognito: Bool = false
    @StoredFlag("showInMenuBar") private var showInMenuBar: Bool = true
    @StoredDefault("shortcuts") private var shortcuts: [String: String] = [:]
    
    var statusMenu: NSMenu!
    var statusBarItem: NSStatusItem!

    override init() {
        super.init()

        BrowserUtil.askAgain = { [weak self] links, isIncognito, hasAlert in
            self?.askAgain(links, isIncognito: isIncognito, hasAlert: hasAlert)
        }
    }
    
    func applicationDidFinishLaunching(_ aNotification: Notification) {
        setupStatusBar()
        
        UserDefaults.standard.addObserver(self, forKeyPath: "showInMenuBar", options: [.new], context: nil)

        // Rules stored before they had ids get one now, in the stored JSON
        // itself, so a rule this build can't read survives untouched.
        if let raw = UserDefaults.standard.string(forKey: "rules"),
           let migrated = Rule.addingMissingIDs(toStored: raw) {
            UserDefaults.standard.set(migrated, forKey: "rules")
        }

        // Earlier builds recorded Escape, Return and other keys the picker needs
        // for itself. Such a row showed a blank shortcut and could steal the key.
        let validShortcuts = shortcuts.filter { PickerShortcut.isValid($0.value) }
        if validShortcuts.count != shortcuts.count {
            shortcuts = validShortcuts
        }
        
        let isFirstStart = UserDefaults.standard.object(forKey: "browsers") == nil

        // Splits browsers into their profile rows, and carries their shortcuts
        // over, before the first pop-up rather than on the first Preferences visit.
        BrowserUtil.updateBrowsers()

        if isFirstStart {
            openPreferences()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        self.openPreferences()
        return true
    }
    
    func setupStatusBar() {
        if showInMenuBar {
            if statusBarItem == nil {
                statusBarItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                let statusButton = statusBarItem!.button
                statusButton!.image = NSImage.menuIcon
                
                let preferences = NSMenuItem(title: "Settings…", action: #selector(openPreferences), keyEquivalent: ",")
                let quit = NSMenuItem(title: "Quit Browserino", action: #selector(quitApp), keyEquivalent: "q")
                
                statusMenu = NSMenu()
                
                statusMenu!.addItem(preferences)
                statusMenu!.addItem(.separator())
                statusMenu!.addItem(quit)
                
                statusBarItem!.menu = statusMenu!
            }
        } else {
            if statusBarItem != nil {
                NSStatusBar.system.removeStatusItem(statusBarItem!)
                statusBarItem = nil
            }
        }
    }
    
    override nonisolated func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey : Any]?, context: UnsafeMutableRawPointer?) {
        if keyPath == "showInMenuBar" {
            // Another process writing our defaults delivers this off the main
            // thread, so hop rather than assuming isolation.
            Task { @MainActor in
                setupStatusBar()

                // While Settings is open the app stays regular, so the window
                // keeps its Dock icon and Cmd-Tab entry.
                if !isPreferencesOpen {
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        }
    }
    
    deinit {
        UserDefaults.standard.removeObserver(self, forKeyPath: "showInMenuBar")
    }
    
    func application(_ application: NSApplication, willContinueUserActivityWithType userActivityType: String) -> Bool {
        if userActivityType == NSUserActivityTypeBrowsingWeb {
            return true
        }
        
        return false
    }
    
    func application(_ application: NSApplication, continue userActivity: NSUserActivity, restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        if let url = userActivity.webpageURL {
            self.application(application, open: [url])
            return true
        }
        
        return false
    }
    
    @objc func quitApp() {
        NSApplication.shared.terminate(nil)
    }
    
    @objc func openPreferences() {
        // Already open: bring it forward without throwing away what the user
        // is in the middle of.
        if isPreferencesOpen {
            NSApplication.shared.activate(ignoringOtherApps: true)
            preferencesWindow!.makeKeyAndOrderFront(nil)
            return
        }

        if preferencesWindow == nil {
            preferencesWindow = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 760, height: 560),
                styleMask: [.closable, .miniaturizable, .resizable, .titled],
                backing: .buffered,
                defer: false
            )

            NotificationCenter.default.addObserver(
                self,
                selector: #selector(preferencesWindowWillClose),
                name: NSWindow.willCloseNotification,
                object: preferencesWindow
            )
        }

        // Fresh panes on every open, so folded rows, sheets and half-typed
        // fields from last time are gone. Installing them resizes the window,
        // so the size and place the user left it at are put back afterwards.
        let savedFrame = UserDefaults.standard.string(forKey: "settingsWindowFrame")
        preferencesWindow!.contentViewController = SettingsTabViewController()
        preferencesWindow!.toolbarStyle = .preference

        if let savedFrame {
            preferencesWindow!.setFrame(from: savedFrame)
        } else {
            preferencesWindow!.setContentSize(NSSize(width: 760, height: 560))
            preferencesWindow!.center()
        }

        preferencesWindow!.isReleasedWhenClosed = false

        preferencesWindow!.contentMinSize = NSSize(width: 700, height: 500)

        preferencesWindow!.collectionBehavior = [.moveToActiveSpace, .fullScreenNone, .managed, .participatesInCycle]

        // A regular app shows in Cmd-Tab and has a menu bar; switch back once
        // Preferences closes.
        NSApp.mainMenu = menuBar
        NSApp.setActivationPolicy(.regular)

        NSApplication.shared.activate(ignoringOtherApps: true)

        preferencesWindow!.makeKeyAndOrderFront(nil)
        preferencesWindow!.orderFrontRegardless()

        // AppKit gives the focus to the first control. In Browsers that is a
        // name with all of its text selected, which the next key would replace.
        preferencesWindow!.makeFirstResponder(nil)
        isPreferencesOpen = true
    }

    func show(_ pane: SettingsPane) {
        openPreferences()
        (preferencesWindow!.contentViewController as! SettingsTabViewController)
            .selectedTabViewItemIndex = pane.rawValue
    }

    @objc func openAbout() {
        show(.about)
    }

    @objc func newRule() {
        show(.rules)
        NewRuleSheet.shared.isPresented = true
    }

    /// A sheet belongs to its tab, so the tab doesn't change below a sheet.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let changesTab = menuItem.action == #selector(openAbout) || menuItem.action == #selector(newRule)

        return !changesTab || preferencesWindow?.attachedSheet == nil
    }

    @objc func preferencesWindowWillClose(_ notification: Notification) {
        if let frame = preferencesWindow?.frameDescriptor {
            UserDefaults.standard.set(frame, forKey: "settingsWindowFrame")
        }

        // A bubble shown when the window closed would otherwise stay on screen.
        HoverBubble.shared.hideAll()

        // The next window starts without a history.
        preferencesWindow?.undoManager?.removeAllActions()

        preferencesWindow?.collectionBehavior.remove(.managed)
        preferencesWindow?.collectionBehavior.remove(.participatesInCycle)

        isPreferencesOpen = false
        NSApp.mainMenu = nil
        NSApp.setActivationPolicy(.accessory)
    }
    
    func application(_ application: NSApplication, open urls: [URL]) {
        // Links for the same place open together, so three links for a private
        // rule get one private window.
        let router = self.router
        let links = urls.compactMap(AppDelegate.decoded)
        var groups: [(destination: LinkDestination, links: [URL])] = []

        if let last = links.last {
            LastLink.shared.url = last
        }

        for link in links {
            let destination = router.route(for: link).destination

            if let index = groups.firstIndex(where: { $0.destination == destination }) {
                groups[index].links.append(link)
            } else {
                groups.append((destination, [link]))
            }
        }

        for (destination, links) in groups {
            switch destination {
            case .browser(let target, let isIncognito):
                BrowserUtil.openURL(links, target: target, isIncognito: isIncognito)
            case .app(let app):
                BrowserUtil.openURL(app.urlsToOpen(links), target: app.target, isIncognito: false, links: links)
            case .picker(let offer):
                askWhereToOpen(links, offer: offer)
            }
        }
    }

    /// The link inside a `browserino://open?url=<base64>` link, `nil` when it
    /// isn't a web link. Other links stay as they are.
    static func decoded(_ url: URL) -> URL? {
        guard url.scheme?.lowercased() == "browserino" else {
            return url
        }

        // Any web page can offer such a link, and a browser doesn't let a web
        // page open a local file.
        guard url.host()?.lowercased() == "open",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let encodedUrl = components.queryItems?.first(where: { $0.name == "url" })?.value,
              let decodedData = Data(base64Encoded: AppDelegate.normalizedBase64(encodedUrl)),
              let decodedUrlString = String(data: decodedData, encoding: .utf8),
              let link = URL(string: decodedUrlString.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = link.scheme?.lowercased(), ["http", "https"].contains(scheme)
        else {
            return nil
        }

        return link
    }

    /// Scripts use the letters for URLs, leave out the `=` at the end or break
    /// the text into lines. `Data` takes only the standard form.
    private static func normalizedBase64(_ text: String) -> String {
        let digits = text
            .replacing("-", with: "+")
            .replacing("_", with: "/")
            .filter { $0 != "=" && !$0.isWhitespace }

        return digits + String(repeating: "=", count: (4 - digits.count % 4) % 4)
    }

    private var router: LinkRouter {
        LinkRouter(
            rules: rules,
            browsers: browsers,
            apps: apps,
            autoOpenApps: autoOpenApps,
            catchallTargets: catchallTargets,
            catchallIncognito: catchallIncognito
        )
    }

    private var secondsSinceClick: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown)
    }

    /// Adds the links to a picker that offers the same. Without such a picker
    /// they get a new one after the open picker is closed.
    private func askWhereToOpen(_ links: [URL], offer: PickerOffer) {
        if let picker = ([openPicker].compactMap { $0 } + waitingPickers).first(where: { $0.offer == offer }) {
            picker.links += links
            return
        }

        // The click that closed the last picker was on this link, because there
        // was no other click since. The user still wants the first link.
        var links = links
        if let last = pickerClosedByClick, last.request.offer == offer,
           Date().timeIntervalSince(last.date) < min(2, secondsSinceClick) {
            links = last.request.links + links
        }
        pickerClosedByClick = nil

        waitingPickers.append(PickerRequest(links: links, offer: offer))
        showNextPicker()
    }

    /// Offers all browsers for links that couldn't be opened.
    private func askAgain(_ links: [URL], isIncognito: Bool, hasAlert: Bool) {
        let router = self.router
        openAlerts += hasAlert ? 1 : 0

        for link in links {
            // An App never opens a private window, but a browser from the picker
            // does when the rule asks for it.
            let isPrivate = isIncognito || (router.route(for: link).rule?.isIncognito ?? catchallIncognito)
            let offer = PickerOffer(apps: router.matchingApps(for: link), isIncognito: isPrivate)

            askWhereToOpen([link], offer: offer)
        }
    }

    private func showNextPicker() {
        guard openPicker == nil, !waitingPickers.isEmpty else {
            return
        }

        let request = waitingPickers.removeFirst()
        let offer = request.offer

        // A picker needs rows, and the browsers in the list can be gone.
        if !browsers.contains(where: \.isInstalled) {
            BrowserUtil.updateBrowsers()
        }

        let hidden = hiddenBrowsers
        let installed = browsers.filter(\.isInstalled)
        let visible = installed.filter { !hidden.contains($0) }

        // With all browsers hidden, the picker shows them, because the link
        // would be lost without a picker.
        let offeredBrowsers = offer.targets ?? (visible.isEmpty && offer.apps.isEmpty ? installed : visible)

        // A picker with no rows can only be dismissed, so with nothing to
        // offer the user goes to Settings.
        if offeredBrowsers.isEmpty && offer.apps.isEmpty {
            openPreferences()
            showNextPicker()
            return
        }

        if selectorWindow == nil {
            selectorWindow = BrowserinoWindow()
        }
        
        // The pointer can sit in the gap between two screens.
        guard let screen = (getScreenWithMouse() ?? NSScreen.main)?.visibleFrame else {
            return
        }
        
        let size = BrowserinoWindow.userSize ?? NSSize(
            width: BrowserinoWindow.selectorWidth,
            height: PromptView.height(
                browsers: offeredBrowsers.count,
                apps: offer.apps.count,
                limit: screen.height - 40
            )
        )

        selectorWindow!.setFrame(
            NSRect(
                x: clamp(
                    min: screen.minX + 20,
                    max: screen.maxX - size.width - 20,
                    value: NSEvent.mouseLocation.x - size.width / 2
                ),
                y: clamp(
                    min: screen.minY + 20,
                    max: screen.maxY - size.height - 20,
                    value: NSEvent.mouseLocation.y - (size.height - 30)
                ),
                width: size.width,
                height: size.height
            ),
            display: false
        )
        
        NSApplication.shared.activate(ignoringOtherApps: true)
        selectorWindow!.deactivateDelay()
        
        selectorWindow!.contentView = NSHostingView(
            rootView: PromptView(request: request, browsers: offeredBrowsers) { [weak self] in
                self?.closePicker()
            }
        )
        
        selectorWindow!.makeKeyAndOrderFront(nil)
        selectorWindow!.isReleasedWhenClosed = false
        selectorWindow!.delegate = self

        openPicker = request
        pickerShownAt = Date()
    }

    private func closePicker() {
        openPicker = nil
        selectorWindow!.contentView = nil
        selectorWindow!.close()

        if waitingPickers.isEmpty {
            openAlerts = 0
        }

        // Later, so that the key or click that closed this picker can't answer
        // the next picker as well.
        DispatchQueue.main.async {
            self.showNextPicker()
        }
    }
    
    func clamp(min: CGFloat, max: CGFloat, value: CGFloat) -> CGFloat {
        CGFloat.minimum(CGFloat.maximum(min, value), max)
    }
    
    func windowDidEndLiveResize(_ notification: Notification) {
        BrowserinoWindow.userSize = selectorWindow!.frame.size
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let picker = openPicker, selectorWindow!.hidesOnDeactivate else {
            return
        }

        if secondsSinceClick < min(0.5, Date().timeIntervalSince(pickerShownAt)) {
            // The first clicks are on the buttons of the alerts.
            if openAlerts > 0 {
                openAlerts -= 1
                selectorWindow!.deactivateDelay()
                return
            }

            pickerClosedByClick = (picker, Date())
            closePicker()
            return
        }

        // Without a click another app took the focus. A browser that just got a
        // link does so when its window comes up, which can take seconds, and
        // the picker for the next link has to stay. Which app it is, is only
        // certain a moment later.
        selectorWindow!.hidesOnDeactivate = false

        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(50)) { [self] in
            guard openPicker === picker else {
                return
            }

            if BrowserUtil.justGotLink(NSWorkspace.shared.frontmostApplication) {
                selectorWindow!.deactivateDelay()
            } else {
                closePicker()
            }
        }
    }
    
    func getScreenWithMouse() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        let screens = NSScreen.screens
        let screenWithMouse = (screens.first { NSMouseInRect(mouseLocation, $0.frame, false) })
        
        return screenWithMouse
    }
}
