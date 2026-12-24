//
//  AppsTab.swift
//  Browserino
//
//  Created by Aleksandr Strizhnev on 10.06.2024.
//

import SwiftUI

struct App: Codable, Hashable {
    var host: String
    var schemeOverride: String
    var app: URL
    var profile: String?
    /// A Firefox container, when the App is one of Firefox's container rows.
    var container: String?

    var target: BrowserTarget {
        BrowserTarget(app: app, profile: profile, container: container)
    }

    /// RFC 3986: a letter, then letters, digits, "+", "-" or ".". Anything
    /// else makes URLComponents raise an exception and take the app down.
    /// `file` isn't allowed, because a web page could then open a file on this
    /// Mac, e.g. a script in Downloads.
    static func isValidScheme(_ scheme: String) -> Bool {
        scheme.range(of: "^[A-Za-z][A-Za-z0-9+.-]*$", options: .regularExpression) != nil
            && scheme.lowercased() != "file"
    }

    /// The host in the typed text, "" for every link, or `nil` when no web link
    /// can have it.
    static func host(typed text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespaces)

        if text.isEmpty {
            return ""
        }

        // "://" can also be later in a pasted link, e.g. in "?next=https://".
        let scheme = text.prefixMatch(of: /([A-Za-z][A-Za-z0-9+.\-]*)?:\/\//)

        if let scheme, !["http", "https"].contains(scheme.1?.lowercased()) {
            return nil
        }

        guard var host = URL(string: "http://" + text[(scheme?.range.upperBound ?? text.startIndex)...])?.host() else {
            return nil
        }

        // An App takes subdomains anyway.
        if host.hasPrefix("*.") {
            host.removeFirst(2)
        }

        host = host.trimmingCharacters(in: ["."])

        // With a typo, e.g. "https//zoom.us", the host is "https".
        guard !["http", "https"].contains(host.lowercased()), host.wholeMatch(of: /[A-Za-z0-9._:\-]+/) != nil else {
            return nil
        }

        return host
    }

    /// The links with this app's scheme override applied. An override that
    /// isn't a valid scheme, from an older build or an import, is ignored.
    func urlsToOpen(_ urls: [URL]) -> [URL] {
        guard !schemeOverride.isEmpty, App.isValidScheme(schemeOverride) else {
            return urls
        }

        return urls.map { url in
            guard var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
                return url
            }

            components.scheme = schemeOverride

            return components.url ?? url
        }
    }
}

extension App {
    // Declared in an extension so the memberwise init stays.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // The app, profile and container have the same keys as a target.
        let target = try BrowserTarget(from: decoder)

        self.init(
            host: try container.decode(String.self, forKey: .host),
            schemeOverride: try container.decode(String.self, forKey: .schemeOverride),
            app: target.app,
            profile: target.profile,
            container: target.container
        )
    }
}

private struct AppRow: View {
    let app: App
    let name: String
    let isListedBrowser: Bool
    @Binding var movedShortcut: MovedShortcut?
    let edit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row

            if isListedBrowser {
                Label(
                    "Never used: \(name) is in your Browsers list. Use a rule instead.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.leading, 46)
                .padding(.trailing, 12)
                .padding(.bottom, 8)
            }
        }
    }

    @ViewBuilder private var row: some View {
        let bundle = Bundle(url: app.app)

        HStack(spacing: 10) {
            IconButton(
                systemImage: "pencil",
                help: "Edit host, app and scheme",
                label: "Edit \(app.host.isEmpty ? "All links" : app.host)",
                action: edit
            )

            Button(action: edit) {
                Text(app.host.isEmpty ? "All links" : app.host)
                    .foregroundStyle(app.host.isEmpty ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Image(systemName: "arrow.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)

            if bundle != nil {
                BrowserTargetIcon(target: app.target, badgeSize: 8)
                    .frame(width: 20, height: 20)
            } else {
                Image(systemName: "questionmark.app.dashed")
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
            }

            Text(bundle == nil
                 ? "\(app.app.appDisplayName) (not installed)"
                 : name)
                .foregroundStyle(
                    bundle == nil || app.target.hasMissingProfile ? .secondary : .primary
                )
                .lineLimit(1)

            // An App from an imported file can have a scheme that isn't used.
            if App.isValidScheme(app.schemeOverride) {
                Text("\(app.schemeOverride):")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                    .help("Opens links with the \(app.schemeOverride): scheme")
            }

            if let browserId = bundle?.bundleIdentifier {
                ShortcutButton(
                    shortcutKey: app.target.shortcutKey(bundleIdentifier: browserId),
                    name: name,
                    moved: $movedShortcut
                )
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// The App being edited, with its place in the list.
private struct EditingApp: Identifiable {
    let id: Int
    let app: App
}

struct AppsTab: View {
    @AppStorage("apps") private var apps: [App] = []
    @AppStorage("browsers") private var browsers: [BrowserTarget] = []
    @AppStorage("browserNames") private var storedNames: [String: String] = [:]

    @State private var addPresented = false
    @State private var editing: EditingApp?
    @State private var movedShortcut: MovedShortcut?

    var body: some View {
        let names = BrowserNames(browsers: browsers, stored: storedNames)

        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                if apps.isEmpty {
                    Text("No apps yet. Click + to open a host's links in an app, such as zoom.us in Zoom.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(24)
                } else {
                    SettingsCard {
                        ForEach(Array(apps.enumerated()), id: \.offset) { index, app in
                            if index > 0 {
                                RowDivider(leadingInset: 46)
                            }

                            AppRow(
                                app: app,
                                name: names.name(of: app.target),
                                isListedBrowser: browsers.contains(app.target),
                                movedShortcut: $movedShortcut
                            ) {
                                editing = EditingApp(id: index, app: app)
                            }
                        }
                    }
                }
            }
            .scrollEdgeEffectDisabledCompat()

            ShortcutBottomBar(
                hint: "A matching app joins the picker, or opens directly if set in General. Rules with browsers go first and leave apps out.",
                moved: $movedShortcut
            ) {
                IconButton(systemImage: "plus", help: "Add an app for a host") {
                    addPresented = true
                }
            }
        }
        .padding(20)
        .onChange(of: apps) { movedShortcut = nil }
        .sheet(isPresented: $addPresented) {
            AppForm(
                original: nil,
                onCancel: { addPresented = false },
                onSave: {
                    apps.append($0)
                    addPresented = false
                }
            )
        }
        // Driven by the item itself, so the sheet keeps its content while it
        // animates away instead of going blank.
        .sheet(item: $editing) { item in
            AppForm(
                original: item.app,
                onCancel: { editing = nil },
                onSave: { app in
                    if apps.indices.contains(item.id) {
                        apps[item.id] = app
                    }
                    editing = nil
                },
                onDelete: {
                    if apps.indices.contains(item.id) {
                        apps.remove(at: item.id)
                    }
                    editing = nil
                }
            )
        }
    }
}

#Preview {
    AppsTab()
}
