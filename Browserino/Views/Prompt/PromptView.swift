//
//  PromptView.swift
//  Browserino
//
//  Created by Aleksandr Strizhnev on 06.06.2024.
//

import AppKit
import SwiftUI

/// The links a picker asks about. A link that comes in while the picker is open
/// can join them.
@MainActor
final class PickerRequest: ObservableObject {
    @Published var links: [URL]
    let offer: PickerOffer

    init(links: [URL], offer: PickerOffer) {
        self.links = links
        self.offer = offer
    }
}

struct PromptView: View {
    @AppStorage("browserNames") private var storedNames: [String: String] = [:]
    @AppStorage("browsers") private var allBrowsers: [BrowserTarget] = []
    @AppStorage("shortcuts") private var shortcuts: [String: String] = [:]

    @AppStorage("copy_closeAfterCopy") private var closeAfterCopy: Bool = false
    @AppStorage("copy_alternativeShortcut") private var alternativeShortcut: Bool = false
    @AppStorage("apps_atTop") private var appsAtTop: Bool = true

    @ObservedObject var request: PickerRequest
    let browsers: [BrowserTarget]
    /// Closes the picker, answered or not.
    let close: () -> Void

    @State private var opacityAnimation = 0.0
    @State private var selected = 0
    @State private var isShiftDown = false
    @State private var modifierMonitor: Any?
    /// Set for a moment after the links were copied.
    @State private var copiedAt: Date?
    @FocusState private var focused: Bool

    private var offer: PickerOffer {
        request.offer
    }

    /// Whether a choice opens a private window right now. Shift switches it.
    private var opensPrivately: Bool {
        offer.isIncognito != isShiftDown
    }

    /// The height that shows all rows, up to ten. With more rows it ends in the
    /// middle of one, so that the list visibly goes on.
    static func height(browsers: Int, apps: Int, limit: CGFloat) -> CGFloat {
        let row: CGFloat = 36
        // The padding and the footer, and the line between Apps and browsers.
        let rest: CGFloat = 54 + (apps > 0 ? 5 : 0)
        let rows = browsers + apps
        let visible = min(10, Int((limit - rest - row / 2) / row))

        guard rows > visible else {
            return max(BrowserinoWindow.selectorHeight, CGFloat(rows) * row + rest)
        }

        return (CGFloat(visible) + 0.5) * row + rest
    }

    func shortcut(for target: BrowserTarget) -> String? {
        Bundle(url: target.app)?.bundleIdentifier.flatMap {
            shortcuts[target.shortcutKey(bundleIdentifier: $0)]
        }
    }

    /// "example.com", or "example.com and 2 more links".
    private var linksLabel: String? {
        guard let host = request.links.lazy.compactMap(\.hostWithPort).first else {
            return nil
        }

        switch request.links.count {
        case 1: return host
        case 2: return "\(host) and 1 more link"
        default: return "\(host) and \(request.links.count - 1) more links"
        }
    }

    private var copiedLabel: String {
        request.links.count == 1 ? "Link copied" : "Links copied"
    }

    private var linksText: String {
        request.links.map(\.absoluteString).joined(separator: "\n")
    }

    // A choice closes the picker right away. The browser can take seconds to
    // come up, and a link that comes in by then needs a new picker.

    private func openUrls(in app: App) {
        BrowserUtil.openURL(
            app.urlsToOpen(request.links),
            target: app.target,
            isIncognito: false,
            links: request.links
        )
        close()
    }

    private func openUrls(in browser: BrowserTarget, isIncognito: Bool) {
        BrowserUtil.openURL(request.links, target: browser, isIncognito: isIncognito)
        close()
    }

    /// Return and Shift-Return act on the highlighted row. An empty list has no
    /// such row, so they do nothing rather than index past the end.
    private func openSelected(isIncognito: Bool) {
        let apps = offer.apps
        let appIndex = selected - (appsAtTop ? 0 : browsers.count)
        let browserIndex = selected - (appsAtTop ? apps.count : 0)

        if apps.indices.contains(appIndex) {
            openUrls(in: apps[appIndex])
        } else if browsers.indices.contains(browserIndex) {
            openUrls(in: browsers[browserIndex], isIncognito: isIncognito)
        }
    }

    /// Says when a choice doesn't open a normal window, and when Shift changes
    /// the private window of a rule to a normal window.
    @ViewBuilder private var windowKind: some View {
        if opensPrivately || offer.isIncognito {
            HStack(spacing: 6) {
                if opensPrivately {
                    Image(systemName: "hand.raised.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                }

                Text(opensPrivately ? "Private window" : "Normal window")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            .help(offer.isIncognito
                ? "This rule opens a private window. Hold Shift for a normal one."
                : "Holding Shift opens a private window.")
        }
    }

    /// The links the picker asks about. A click copies them.
    @ViewBuilder private var linksButton: some View {
        if let linksLabel {
            Button(action: {
                let pasteboard = NSPasteboard.general
                pasteboard.declareTypes([.string], owner: nil)
                pasteboard.setString(linksText, forType: .string)

                AccessibilityNotification.Announcement(copiedLabel).post()

                if closeAfterCopy {
                    close()
                } else {
                    copiedAt = .now
                }
            }) {
                ZStack {
                    // Keeps its place below "Link copied", so that the footer
                    // doesn't jump.
                    Text(linksLabel)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .opacity(copiedAt == nil ? 1 : 0)

                    if copiedAt != nil {
                        Label(copiedLabel, systemImage: "checkmark")
                            .fixedSize()
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(
                KeyEquivalent("c"),
                modifiers: alternativeShortcut ? [.command] : [.command, .option]
            )
            .help("\(linksText)\nClick or press \(alternativeShortcut ? "⌘C" : "⌥⌘C") to copy the \(request.links.count == 1 ? "link" : "links").")
        }
    }

    var body: some View {
        let appList = offer.apps
        let browserList = browsers
        let rowCount = appList.count + browserList.count
        // Decoded once per redraw, which keeps a long list responsive while
        // arrowing through it.
        let names = BrowserNames(browsers: allBrowsers, stored: storedNames)

        VStack(spacing: 8) {
            ScrollViewReader { scrollViewProxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if !appList.isEmpty && appsAtTop {
                            ForEach(Array(appList.enumerated()), id: \.offset) { index, app in
                                PromptItem(
                                    target: app.target,
                                    title: names.name(of: app.target),
                                    shortcut: shortcut(for: app.target)
                                ) { _ in
                                    openUrls(in: app)
                                }
                                .id(index)
                                .buttonStyle(
                                    SelectButtonStyle(
                                        selected: selected == index
                                    )
                                )
                            }

                            Divider()
                        }
                        
                        ForEach(Array(browserList.enumerated()), id: \.offset) {
                            index, browser in
                            PromptItem(
                                target: browser,
                                title: names.name(of: browser),
                                note: opensPrivately && BrowserUtil.privateArgument(for: browser) == nil
                                    ? "normal window" : nil,
                                shortcut: shortcut(for: browser)
                            ) { withShift in
                                openUrls(in: browser, isIncognito: offer.isIncognito != withShift)
                            }
                            .id(index + (appsAtTop ? appList.count : 0))
                            .buttonStyle(
                                SelectButtonStyle(
                                    selected: selected == index + (appsAtTop ? appList.count : 0)
                                )
                            )
                        }

                        if !appList.isEmpty && !appsAtTop {
                            Divider()

                            ForEach(Array(appList.enumerated()), id: \.offset) { index, app in
                                PromptItem(
                                    target: app.target,
                                    title: names.name(of: app.target),
                                    shortcut: shortcut(for: app.target)
                                ) { _ in
                                    openUrls(in: app)
                                }
                                .id(browserList.count + index)
                                .buttonStyle(
                                    SelectButtonStyle(
                                        selected: selected == browserList.count + index
                                    )
                                )
                            }
                        }
                    }
                }
                .focusable()
                .focusEffectDisabled()
                .focused($focused)
                .onMoveCommand { command in
                    guard rowCount > 0 else {
                        return
                    }

                    // The list wraps around at both ends.
                    if command == .up {
                        selected = (selected + rowCount - 1) % rowCount
                        scrollViewProxy.scrollTo(selected, anchor: .center)
                    } else if command == .down {
                        selected = (selected + 1) % rowCount
                        scrollViewProxy.scrollTo(selected, anchor: .center)
                    }
                }
                // Shortcut letters and digits, handled by the focused list
                // like the arrows. Key equivalents on hidden buttons don't
                // reliably reach a picker opened from some apps; whichever
                // path sees the key first consumes it.
                .onKeyPress(phases: .down) { press in
                    guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else {
                        return .ignored
                    }

                    var key = String(press.key.character).uppercased()

                    // Shift turns a digit into another character, e.g. "&" for 7.
                    if !PickerShortcut.isValid(key), press.modifiers.contains(.shift),
                       let event = NSApp.currentEvent, event.type == .keyDown,
                       let digit = event.characters(byApplyingModifiers: []) {
                        key = digit
                    }

                    guard PickerShortcut.isValid(key) else {
                        return .ignored
                    }

                    if let app = appList.first(where: { shortcut(for: $0.target) == key }) {
                        openUrls(in: app)
                        return .handled
                    }

                    if let browser = browserList.first(where: { shortcut(for: $0) == key }) {
                        openUrls(in: browser, isIncognito: offer.isIncognito != press.modifiers.contains(.shift))
                        return .handled
                    }

                    return .ignored
                }
                .background {
                    Button(action: {
                        openSelected(isIncognito: offer.isIncognito)
                    }) {}
                    .opacity(0)
                    .keyboardShortcut(.defaultAction)

                    Button(action: {
                        openSelected(isIncognito: !offer.isIncognito)
                    }) {}
                    .opacity(0)
                    .keyboardShortcut(.return, modifiers: [.shift])

                    Button(action: close) {}
                    .opacity(0)
                    .keyboardShortcut(.cancelAction)
                }
                .onAppear {
                    isShiftDown = NSEvent.modifierFlags.contains(.shift)
                    modifierMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
                        isShiftDown = event.modifierFlags.contains(.shift)
                        return event
                    }

                    focused.toggle()
                    withAnimation(.interactiveSpring(duration: 0.3)) {
                        opacityAnimation = 1
                    }
                }
                .onDisappear {
                    modifierMonitor.map(NSEvent.removeMonitor)
                    modifierMonitor = nil
                }
                .scrollEdgeEffectDisabledCompat()
            }

            Divider()

            // The window kind goes above the links when both don't fit in a line.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    windowKind
                    linksButton
                }

                VStack(spacing: 4) {
                    windowKind
                    linksButton
                }
            }
            .frame(maxWidth: .infinity)
            .task(id: copiedAt) {
                if copiedAt != nil, (try? await Task.sleep(for: .seconds(1.5))) != nil {
                    copiedAt = nil
                }
            }
        }
        .padding(12)
        .frame(
            maxWidth: .infinity,
            maxHeight: .infinity
        )
        .background(BlurredView())
        .opacity(opacityAnimation)
        .edgesIgnoringSafeArea(.all)
    }
}

#Preview {
    PromptView(request: PickerRequest(links: [], offer: PickerOffer()), browsers: []) {}
}
