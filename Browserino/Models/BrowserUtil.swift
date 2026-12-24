//  BrowserUtil.swift
//  Browserino
//
//  Created by byt3m4st3r.
//

import AppKit
import Foundation
import SwiftUI

@MainActor
class BrowserUtil {
    // Read on every use, so a private flag or search folder set in Settings
    // applies at once.
    @StoredDefault("directories") private static var directories: [Directory] = []
    @StoredDefault("privateArgs") private static var privateArgs: [String: String] = [:]
    @StoredDefault("shortcuts") private static var shortcuts: [String: String] = [:]
    @StoredDefault("browserNames") private static var names: [String: String] = [:]
    @StoredDefault("hiddenBrowsers") private static var hiddenBrowsers: [BrowserTarget] = []
    @StoredDefault("browsers") private static var browsers: [BrowserTarget] = []

    /// The browsers that macOS knows, without Browserino and its copies.
    private static func knownBrowsers() -> [URL] {
        guard let url = URL(string: "https:") else {
            return []
        }

        return NSWorkspace.shared.urlsForApplications(toOpen: url).filter { !BrowserTarget(app: $0).isBrowserino }
    }

    private static var safari: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari")
    }

    /// Compares whole names, because `/Applications` is also the start of
    /// `/Applications (old)`.
    private static func isApp(_ app: URL, in directory: Directory) -> Bool {
        app.pathComponents.starts(with: URL(fileURLWithPath: directory.directoryPath).pathComponents)
    }

    /// The number of browsers in the folder. Safari counts for Applications,
    /// because Finder shows it there, although it is elsewhere.
    static func browserCount(in directory: Directory) -> Int {
        let safari = safari

        return knownBrowsers().filter {
            isApp($0, in: directory) || ($0 == safari && directory.directoryPath == "/Applications")
        }.count
    }

    /// Looks for browsers and updates the list in the settings.
    static func updateBrowsers() {
        browsers = loadBrowsers(oldBrowsers: browsers)
    }

    static func loadBrowsers(
        oldBrowsers: [BrowserTarget]
    ) -> [BrowserTarget] {
        BrowserIcons.shared.reload()

        // An imported list can be without it.
        let applications = Directory(directoryPath: "/Applications")
        if !directories.contains(applications) {
            directories.insert(applications, at: 0)
        }
        
        let validDirectories = directories

        var filteredUrlsForApplications = knownBrowsers().filter { app in
            validDirectories.contains { isApp(app, in: $0) }
        }

        if let safari {
            if !filteredUrlsForApplications.contains(safari) {
                filteredUrlsForApplications.append(safari)
            }
        }
        
        let discovered = filteredUrlsForApplications.flatMap { app in
            targets(forAppAt: app, oldBrowsers: oldBrowsers)
        }

        let merged = merge(discovered: discovered, into: oldBrowsers)

        carryOverSettings(from: oldBrowsers, to: merged)

        return merged
    }

    /// When a browser's plain row is replaced by its profile rows, the plain row's
    /// shortcut moves to the first profile and a hidden browser stays hidden.
    /// Otherwise the upgrade silently drops the user's keys and unhides browsers.
    /// When only one profile is left, the plain row gets the settings back.
    private static func carryOverSettings(
        from oldBrowsers: [BrowserTarget],
        to merged: [BrowserTarget]
    ) {
        for old in oldBrowsers where old.profile == nil && !merged.contains(old) {
            let replacements = merged.filter { $0.app == old.app && $0.profile != nil }

            guard let first = replacements.first else {
                continue
            }

            moveShortcutAndName(from: old, to: first)

            if let index = hiddenBrowsers.firstIndex(of: old) {
                hiddenBrowsers.remove(at: index)
                hiddenBrowsers.append(
                    contentsOf: replacements.filter { !hiddenBrowsers.contains($0) }
                )
            }
        }

        for plain in merged where plain.profile == nil && plain.container == nil && !oldBrowsers.contains(plain) {
            let rows = oldBrowsers.filter { $0.app == plain.app && $0.profile != nil }

            guard let old = rows.first(where: { !$0.hasMissingProfile }) ?? rows.first else {
                continue
            }

            moveShortcutAndName(from: old, to: plain)

            if let index = hiddenBrowsers.firstIndex(of: old) {
                hiddenBrowsers[index] = plain
            }
        }
    }

    private static func moveShortcutAndName(from old: BrowserTarget, to new: BrowserTarget) {
        guard let bundleIdentifier = Bundle(url: old.app)?.bundleIdentifier else {
            return
        }

        let oldKey = old.shortcutKey(bundleIdentifier: bundleIdentifier)
        let newKey = new.shortcutKey(bundleIdentifier: bundleIdentifier)

        if let shortcut = shortcuts[oldKey], shortcuts[newKey] == nil {
            shortcuts[newKey] = shortcut
            shortcuts[oldKey] = nil
        }

        if let name = names[oldKey], names[newKey] == nil {
            names[newKey] = name
            names[oldKey] = nil
        }
    }

    /// A browser with several profiles is represented by its profiles rather than
    /// by itself — opening "Chrome" when every link could go to a specific profile
    /// is just an extra row that does nothing distinct.
    private static func targets(
        forAppAt app: URL,
        oldBrowsers: [BrowserTarget]
    ) -> [BrowserTarget] {
        // Firefox keeps its own row, for a normal tab, and gets one more row
        // per container of the profile it opens by default.
        if FirefoxContainerService.dataDirectory(forAppAt: app) != nil {
            guard let containers = FirefoxContainerService.containers(forAppAt: app) else {
                // Unreadable this time. Keep the container rows the user
                // already has rather than deleting them on one bad read.
                return [BrowserTarget(app: app)]
                    + oldBrowsers.filter { $0.app == app && $0.container != nil }
            }

            return [BrowserTarget(app: app)]
                + containers.map { BrowserTarget(app: app, container: $0.name) }
        }

        guard let profiles = ChromiumProfileService.profiles(forAppAt: app) else {
            // Local State unreadable. If this is a Chromium browser we already knew
            // profiles for, keep them: dropping to a bare entry here would discard
            // the user's ordering, hidden flags and shortcuts on one bad rescan.
            guard ChromiumProfileService.userDataDirectory(forAppAt: app) != nil else {
                return [BrowserTarget(app: app)]
            }

            let known = oldBrowsers.filter { $0.app == app }

            return known.isEmpty ? [BrowserTarget(app: app)] : known
        }

        guard profiles.count > 1 else {
            return [BrowserTarget(app: app)]
        }

        return profiles.map { BrowserTarget(app: app, profile: $0.directory) }
    }

    /// Keeps the order the user arranged, and drops anything newly discovered next
    /// to its own browser rather than at the end.
    private static func merge(
        discovered: [BrowserTarget],
        into oldBrowsers: [BrowserTarget]
    ) -> [BrowserTarget] {
        let discoveredTargets = Set(discovered)

        var merged: [BrowserTarget] = []
        var placed: Set<BrowserTarget> = []

        for old in oldBrowsers {
            // An app that isn't on the disk can be in the middle of an update, or
            // its disk isn't connected. The row stays until the user removes it.
            if discoveredTargets.contains(old) || !FileManager.default.fileExists(atPath: old.app.path) {
                if placed.insert(old).inserted {
                    merged.append(old)
                }
            } else {
                // This exact entry is gone, but the same browser may now be
                // represented differently — profiles replacing the plain row on
                // first run. Those belong where the user had put the browser, not
                // at the bottom of the list.
                for target in discovered
                where target.app == old.app && placed.insert(target).inserted {
                    merged.append(target)
                }
            }
        }

        for target in discovered where !placed.contains(target) {
            if let last = merged.lastIndex(where: { $0.app == target.app }) {
                merged.insert(target, at: last + 1)
            } else {
                merged.append(target)
            }

            placed.insert(target)
        }

        return merged
    }
    
    /// When each browser got its last link, by bundle identifier.
    private static var lastOpened: [String: Date] = [:]

    /// Whether Browserino opened a link in this app in the last few seconds, so
    /// that the app may still be starting.
    static func justGotLink(_ app: NSRunningApplication?) -> Bool {
        guard let identifier = app?.bundleIdentifier, let date = lastOpened[identifier] else {
            return false
        }

        return Date().timeIntervalSince(date) < 10
    }

    /// Asks where to open links when their browser couldn't be opened.
    /// `hasAlert` says whether macOS shows an alert about that. `AppDelegate`
    /// sets it.
    static var askAgain: (_ links: [URL], _ isIncognito: Bool, _ hasAlert: Bool) -> Void = { _, _, _ in }

    /// `links` are the links as the user clicked them. An App can open them with
    /// another scheme, but the picker needs the clicked ones.
    static func openURL(_ urls: [URL], target: BrowserTarget, isIncognito: Bool, links: [URL]? = nil) {
        let links = links ?? urls

        guard target.isInstalled, let bundle = Bundle(url: target.app) else {
            // Later, because an open picker closes right after this call.
            Task {
                askAgain(links, isIncognito, false)
            }
            return
        }

        /// macOS shows what is wrong with the app, and the links go to the picker.
        func askAgainOnError(_ links: [URL]) -> @Sendable (NSRunningApplication?, (any Error)?) -> Void {
            { _, error in
                if error != nil {
                    Task { @MainActor in
                        askAgain(links, isIncognito, true)
                    }
                }
            }
        }

        let identifier = bundle.bundleIdentifier ?? target.app.path
        lastOpened[identifier] = Date()

        let configuration = NSWorkspace.OpenConfiguration()

        // A container tab is opened by the Firefox extension behind
        // ext+container: links. Private windows have no containers, so a
        // private open goes to a normal private window instead. Firefox only
        // lets extensions open web links, so file: and other links go to
        // Firefox as they are, in a normal tab, rather than to an error page.
        if let container = target.container, !isIncognito, isKnownContainer(container, forAppAt: target.app) {
            let isWebLink = { (url: URL) in ["http", "https"].contains(url.scheme?.lowercased() ?? "") }
            let webLinks = zip(urls, links).filter { isWebLink($0.0) }
            let otherLinks = zip(urls, links).filter { !isWebLink($0.0) }

            if !webLinks.isEmpty {
                NSWorkspace.shared.open(
                    webLinks.compactMap { FirefoxContainerService.containerLink(for: $0.0, container: container) },
                    withApplicationAt: target.app,
                    configuration: configuration,
                    completionHandler: askAgainOnError(webLinks.map(\.1))
                )
            }

            if !otherLinks.isEmpty {
                NSWorkspace.shared.open(
                    otherLinks.map(\.0),
                    withApplicationAt: target.app,
                    configuration: configuration,
                    completionHandler: askAgainOnError(otherLinks.map(\.1))
                )
            }
            return
        }

        var arguments: [String] = []

        if let profile = target.profile, isKnownProfile(profile, forAppAt: target.app) {
            arguments.append("--profile-directory=\(profile)")
        }

        if isIncognito, let privateArg = privateArgument(for: target, bundle: bundle) {
            // Firefox takes the argument after its flag as the link, so this flag
            // goes last.
            let flags = separateArguments(privateArg)
            arguments += flags.filter { !firefoxPrivateFlags.contains($0) } + flags.filter(firefoxPrivateFlags.contains)
        }

        // Arguments only reach an already-running browser as a forwarded command
        // line, which needs a second instance. Without any, the plain Apple Event
        // open is both faster and the long-standing behaviour.
        guard !arguments.isEmpty else {
            NSWorkspace.shared.open(
                urls,
                withApplicationAt: target.app,
                configuration: configuration,
                completionHandler: askAgainOnError(links)
            )
            return
        }

        // Only absolute URLs reach the command line. One with a scheme starts with a
        // letter, so a crafted link can never be read as a browser switch.
        let linkArguments = urls.filter { $0.scheme != nil }.map(\.absoluteString)

        guard arguments.contains(where: firefoxPrivateFlags.contains) else {
            configuration.createsNewApplicationInstance = true
            configuration.arguments = arguments + linkArguments

            NSWorkspace.shared.open(
                [],
                withApplicationAt: target.app,
                configuration: configuration,
                completionHandler: askAgainOnError(links)
            )
            return
        }

        // Firefox takes only one link with this switch and opens the other links
        // in a normal window, so each link gets a separate start.
        let previousStart = privateStarts[identifier]

        privateStarts[identifier] = Task {
            await previousStart?.value

            for (index, link) in linkArguments.enumerated() {
                await waitWhileStarting(identifier)
                lastOpened[identifier] = Date()

                let configuration = NSWorkspace.OpenConfiguration()
                configuration.createsNewApplicationInstance = true
                configuration.arguments = arguments + [link]

                do {
                    _ = try await NSWorkspace.shared.open(
                        [],
                        withApplicationAt: target.app,
                        configuration: configuration
                    )
                } catch {
                    askAgain(links.suffix(linkArguments.count - index), isIncognito, true)
                    return
                }
            }
        }
    }

    /// The last private start of each Firefox, by bundle identifier.
    private static var privateStarts: [String: Task<Void, Never>] = [:]

    /// While Firefox is still starting, another start can fail with an error. A
    /// start that only hands a link to an open Firefox ends right after that.
    /// Some apps never say that they are ready, so the wait ends 30 seconds
    /// after the launch.
    private static func waitWhileStarting(_ identifier: String) async {
        while NSRunningApplication.runningApplications(withBundleIdentifier: identifier).contains(where: {
            !$0.isFinishedLaunching && ($0.launchDate ?? .distantPast).timeIntervalSinceNow > -30
        }) {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private static let firefoxPrivateFlags = ["--private-window", "-private-window"]

    /// The flags as a browser takes them, e.g. "--a --b=two words -P name" as
    /// "--a", "--b=two words", "-P" and "name". A value can have spaces, so only
    /// a "-" after a space starts the next flag.
    static func separateArguments(_ flags: String) -> [String] {
        flags.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: /\s+(?=-)/).flatMap { flag in
            let parts = flag.split(maxSplits: 1, whereSeparator: \.isWhitespace)

            return parts[0].contains("=")
                ? [String(flag)]
                : parts.map { $0.trimmingCharacters(in: .whitespaces) }
        }
    }

    /// The private-window switch of browsers that document one. It applies while
    /// the user has typed nothing, so "Private window" works without a trip to
    /// the Browsers tab. Safari has no such switch.
    static func defaultPrivateArgument(forAppAt app: URL) -> String? {
        guard let identifier = Bundle(url: app)?.bundleIdentifier?.lowercased() else {
            return nil
        }

        if identifier.hasPrefix("com.apple.safari") {
            return nil
        }

        if identifier.hasPrefix("com.microsoft.edgemac") {
            return "--inprivate"
        }

        if FirefoxContainerService.dataDirectoryName(for: identifier) != nil {
            return "--private-window"
        }

        if identifier.hasPrefix("com.operasoftware.") {
            return "--private"
        }

        if identifier.hasPrefix("company.thebrowser.") {
            return nil
        }

        // Chrome, Brave, Vivaldi, Chromium and their forks all take Chromium's
        // switch, and all keep a Chromium profile store.
        if ChromiumProfileService.userDataDirectory(forAppAt: app) != nil
            || identifier.hasPrefix("com.google.chrome")
            || identifier.hasPrefix("com.brave.browser")
            || identifier.hasPrefix("com.vivaldi.vivaldi")
            || identifier.hasPrefix("org.chromium.") {
            return "--incognito"
        }

        return nil
    }

    /// Whether a flag is one that browsers document for a private window. An
    /// empty flag stands for the default.
    nonisolated static func isKnownPrivateArgument(_ flag: String) -> Bool {
        flag.wholeMatch(of: /\s*(--?(incognito|inprivate|private|private-window))?\s*/) != nil
    }

    /// What a private open passes: the user's own switch, or the known one.
    static func privateArgument(for target: BrowserTarget, bundle: Bundle? = nil) -> String? {
        guard let identifier = (bundle ?? Bundle(url: target.app))?.bundleIdentifier else {
            return nil
        }

        if let typed = privateArgs[identifier]?.trimmingCharacters(in: .whitespaces), !typed.isEmpty {
            return typed
        }

        return defaultPrivateArgument(forAppAt: target.app)
    }

    /// Chromium silently creates a fresh empty profile when handed a directory it
    /// doesn't recognise, so a stale rule must fall back to a normal launch rather
    /// than litter the browser. An unreadable profile list is not evidence of
    /// absence, so it is treated as known.
    private static func isKnownProfile(_ profile: String, forAppAt app: URL) -> Bool {
        guard let profiles = ChromiumProfileService.profiles(forAppAt: app) else {
            return true
        }

        return profiles.contains { $0.directory == profile }
    }

    /// The Firefox extension does the same with containers: it creates a container
    /// it doesn't find, and the user isn't logged in there. A link for a renamed or
    /// deleted container opens in a normal tab instead.
    private static func isKnownContainer(_ name: String, forAppAt app: URL) -> Bool {
        guard let containers = FirefoxContainerService.containers(forAppAt: app) else {
            return true
        }

        return containers.contains { $0.name == name }
    }
}
