//
//  EditAppForm.swift
//  Browserino
//
//  Created by Aleksandr Strizhnev on 10.06.2024.
//

import SwiftUI

/// Adds or edits an App. It works on a copy, so Cancel leaves the stored App
/// exactly as it was.
struct AppForm: View {
    let original: App?
    let onCancel: () -> Void
    let onSave: (App) -> Void
    var onDelete: (() -> Void)? = nil

    @AppStorage("browsers") private var browsers: [BrowserTarget] = []
    @AppStorage("browserNames") private var storedNames: [String: String] = [:]

    @State private var host: String = ""
    @State private var target: BrowserTarget?
    @State private var schemeOverride: String = ""
    @State private var appChooserPresented = false
    @State private var confirmDelete = false
    @State private var isLoaded = false

    /// "" for every link, nil while the text is not a host.
    private var normalizedHost: String? {
        App.host(typed: host)
    }

    /// "zoommtg", also when typed as "zoommtg:" or "zoommtg://".
    private var typedScheme: String {
        var scheme = schemeOverride.trimmingCharacters(in: .whitespaces)

        if scheme.hasSuffix("://") {
            scheme.removeLast(3)
        } else if scheme.hasSuffix(":") {
            scheme.removeLast()
        }

        return scheme
    }

    /// Why the scheme can't be saved, or `nil` when it can or is empty.
    private var schemeError: String? {
        guard !typedScheme.isEmpty, !App.isValidScheme(typedScheme) else {
            return nil
        }

        return typedScheme.lowercased() == "file"
            ? "Browserino doesn't turn web links into files on this Mac."
            : "A scheme starts with a letter and holds only letters, digits, +, - and dots."
    }

    private var names: BrowserNames {
        BrowserNames(browsers: browsers, stored: storedNames)
    }

    /// Links go to a listed browser through a rule. Chrome counts as listed
    /// when the list has one of its profiles. Safari has several paths, because
    /// the one in Applications is a link.
    private var isListedBrowser: Bool {
        guard let path = target?.app.resolvingSymlinksInPath().path else {
            return false
        }

        return browsers.contains { $0.app.resolvingSymlinksInPath().path == path }
    }

    private var canSave: Bool {
        normalizedHost != nil && target != nil && !isListedBrowser && schemeError == nil
    }

    /// Names the App as it was before the sheet opened, because the fields can
    /// have other text by now.
    private var removalMessage: String {
        guard let original else {
            return ""
        }

        let host = original.host.isEmpty ? "any host" : original.host
        let message = "Links to \(host) will no longer offer \(names.name(of: original.target))."

        return original.target.isInstalled ? "\(message) The app itself stays on your Mac." : message
    }

    /// A caption over a field, the way the rest of the sheet labels things.
    private func label(_ text: String) -> some View {
        Text(text)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(original == nil ? "New App" : "Edit App")
                .font(.headline)

            VStack(alignment: .leading, spacing: 6) {
                label("Host")

                TextField("Host", text: $host, prompt: Text("example.com"))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .accessibilityLabel("Host")

                if normalizedHost == nil {
                    Label("Enter the host of a web link, e.g. zoom.us.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                } else {
                    Text("Includes subdomains, e.g. zoom.us also covers us02web.zoom.us. Leave it empty to offer the app for every link.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                label("Open in")

                HStack(spacing: 8) {
                    if let target {
                        if target.isInstalled {
                            BrowserTargetIcon(target: target, badgeSize: 10)
                                .frame(width: 24, height: 24)

                            Text(names.name(of: target))
                                .lineLimit(1)
                        } else {
                            Image(systemName: "questionmark.app.dashed")
                                .font(.system(size: 18))
                                .foregroundStyle(.secondary)
                                .frame(width: 24, height: 24)

                            Text("\(target.app.appDisplayName) (not installed)")
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    } else {
                        Text("No app chosen")
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    Button("Choose App…") {
                        appChooserPresented = true
                    }
                }
                .frame(minHeight: 24)

                if let target, isListedBrowser {
                    Label("\(names.name(of: target)) is in your Browsers list. Use a rule to send links to it.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                } else {
                    Text("To open a host in a browser, add a rule in the Rules tab.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                label("Replace scheme")

                TextField("Replace scheme", text: $schemeOverride, prompt: Text("zoommtg"))
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                    .labelsHidden()
                    .accessibilityLabel("Replace scheme")

                if let schemeError {
                    Label(schemeError, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                } else {
                    Text("For apps that register their own scheme: the link opens with it instead of http or https.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                if onDelete != nil {
                    Button("Remove from List…", role: .destructive) {
                        confirmDelete = true
                    }
                }

                Spacer()

                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)

                Button(original == nil ? "Add App" : "Save") {
                    guard let host = normalizedHost, let target, schemeError == nil else {
                        return
                    }

                    onSave(
                        App(
                            host: host,
                            schemeOverride: typedScheme,
                            app: target.app,
                            profile: target.profile,
                            container: target.container
                        )
                    )
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 500)
        .fileImporter(
            isPresented: $appChooserPresented,
            allowedContentTypes: [.application]
        ) {
            // Browserino would send the link to itself again and again.
            if case .success(let url) = $0, !BrowserTarget(app: url).isBrowserino {
                target = BrowserTarget(app: url)
            }
        }
        .fileDialogDefaultDirectory(URL(fileURLWithPath: "/Applications"))
        .fileDialogConfirmationLabel("Choose")
        .confirmationDialog(
            "Remove this App from the list?",
            isPresented: $confirmDelete
        ) {
            Button("Remove", role: .destructive) {
                onDelete?()
            }
        } message: {
            Text(removalMessage)
        }
        .onAppear {
            // Once: appear can fire again while the sheet is presented, and
            // must not throw away what the user typed.
            guard !isLoaded else {
                return
            }

            isLoaded = true
            host = original?.host ?? ""
            target = original?.target
            schemeOverride = original?.schemeOverride ?? ""
        }
    }
}

#Preview {
    AppForm(
        original: App(
            host: "mm.2gis.one",
            schemeOverride: "",
            app: URL(string: "file:///Applications/Mattermost.app")!
        ),
        onCancel: {},
        onSave: { _ in }
    )
}
