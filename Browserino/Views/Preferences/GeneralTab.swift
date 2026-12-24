//
//  GeneralTab.swift
//  Browserino
//
//  Created by Aleksandr Strizhnev on 10.06.2024.
//

import SwiftUI
import UniformTypeIdentifiers
import ServiceManagement

struct SettingsDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]

    // Serialized on the way in: [String: Any] cannot cross a Sendable boundary.
    private var data: Data

    init(settings: [String: Any] = [:]) {
        data = (try? JSONSerialization.data(withJSONObject: settings, options: .prettyPrinted)) ?? Data()
    }

    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents,
              let object = try? JSONSerialization.jsonObject(with: contents),
              object is [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        data = contents
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        .init(regularFileWithContents: data)
    }
}

/// The settings a backup carries, and how each is stored. Window places, the
/// last pane and folder grants belong to this Mac and stay out of it. So do the
/// test links of the rule sheet, because people share these files and a link
/// can have a token.
enum SettingsBackup {
    enum Kind {
        /// A list or table stored as JSON text. The first closure says whether
        /// this build can read all of it, and the second closure returns the
        /// part that this build can read.
        case json(@Sendable (String) -> Bool, readablePart: @Sendable (String) -> String?)
        case flag
    }

    struct Setting {
        let key: String
        /// What Settings calls it, because nobody has seen the key.
        let name: String
        let kind: Kind
    }

    private static func json<T>(_ type: T.Type) -> Kind
    where T: Decodable & RawRepresentable & Sendable, T.RawValue == String {
        .json({ (try? JSONDecoder().decode(T.self, from: Data($0.utf8))) != nil }) {
            T(rawValue: $0)?.rawValue
        }
    }

    static var settings: [Setting] {
        [
            Setting(key: "rules", name: "Rules", kind: json([Rule].self)),
            Setting(key: "browsers", name: "Browsers", kind: json([BrowserTarget].self)),
            Setting(key: "hiddenBrowsers", name: "Hidden browsers", kind: json([BrowserTarget].self)),
            Setting(key: "catchallTargets", name: "All Other Links", kind: json([BrowserTarget].self)),
            Setting(key: "catchallIncognito", name: "Private window for All Other Links", kind: .flag),
            Setting(key: "apps", name: "Apps", kind: json([App].self)),
            Setting(key: "directories", name: "Search Locations", kind: json([Directory].self)),
            Setting(key: "shortcuts", name: "Shortcut keys", kind: json([String: String].self)),
            Setting(key: "browserNames", name: "Browser names", kind: json([String: String].self)),
            Setting(key: "privateArgs", name: "Private flags", kind: json([String: String].self)),
            Setting(key: "apps_autoOpen", name: "Open app links without asking", kind: .flag),
            Setting(key: "apps_atTop", name: "Show apps above browsers", kind: .flag),
            Setting(key: "showInMenuBar", name: "Show in menu bar", kind: .flag),
            Setting(key: "copy_closeAfterCopy", name: "Close the picker after copying the link", kind: .flag),
            Setting(key: "copy_alternativeShortcut", name: "Copy link shortcut", kind: .flag),
        ]
    }

    /// The settings for a file. An entry that this build can't read stays out,
    /// e.g. a rule from a newer build, because `read(_:)` rejects a file with
    /// such an entry.
    static func exported() -> [String: Any] {
        var values: [String: Any] = [:]

        for setting in settings {
            let value = UserDefaults.standard.object(forKey: setting.key)

            switch setting.kind {
            case .json(let isReadable, let readablePart):
                values[setting.key] = (value as? String).flatMap { isReadable($0) ? $0 : readablePart($0) }
            case .flag:
                values[setting.key] = value as? Bool
            }
        }

        return values
    }

    /// The settings in a file, when all of them can be used. UserDefaults
    /// aborts the app on a value that it can't store, e.g. null, so only
    /// checked values reach it.
    static func read(_ url: URL) throws(FileProblem) -> PendingImport {
        var contents = (try? Data(contentsOf: url))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        var values: [String: Any] = [:]

        // Rules from an older backup get their ids now, or edits to them would
        // find no rule to change. This goes first, because an id that isn't a
        // UUID would fail the check.
        if let rules = contents["rules"] as? String, let migrated = Rule.addingMissingIDs(toStored: rules) {
            contents["rules"] = migrated
        }

        for setting in settings {
            guard let value = contents[setting.key] else {
                continue
            }

            let readable: Any? = switch setting.kind {
            case .json(let isReadable, _): (value as? String).flatMap { isReadable($0) ? $0 : nil }
            case .flag: value as? Bool
            }

            guard let readable else {
                throw FileProblem(
                    title: "\(url.lastPathComponent) can't be imported",
                    message: "The setting \"\(setting.name)\" has a value that Browserino can't read. Nothing was changed."
                )
            }

            values[setting.key] = readable
        }

        guard !values.isEmpty else {
            throw FileProblem(
                title: "\(url.lastPathComponent) can't be imported",
                message: "It isn't a Browserino settings file. Nothing was changed. Choose a file made with Export…."
            )
        }

        // The file can come from anybody, and the app of a rule gets the flag
        // as an argument. Some arguments start a program, e.g. -c in Python.
        let flags = (values["privateArgs"] as? String).flatMap([String: String].init(rawValue:)) ?? [:]
        let unknownFlags = flags.filter { !BrowserUtil.isKnownPrivateArgument($0.value) }

        if !unknownFlags.isEmpty {
            values["privateArgs"] = flags.filter { unknownFlags[$0.key] == nil }.rawValue
        }

        return PendingImport(
            fileName: url.lastPathComponent,
            values: values,
            appsWithUnknownFlag: unknownFlags.keys.sorted()
        )
    }

    /// Replaces, not merges: a setting that the backup doesn't have goes back
    /// to its default, so nothing from before keeps routing links.
    @MainActor static func replaceSettings(with file: PendingImport) {
        let defaults = UserDefaults.standard

        for key in settings.map(\.key) {
            if let value = file.values[key] {
                defaults.set(value, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }

        // The file can be from another Mac, which has other browsers.
        BrowserUtil.updateBrowsers()
    }
}

/// The settings of a file that passed every check.
struct PendingImport {
    let fileName: String
    let values: [String: Any]
    /// Bundle IDs whose private flag was left out.
    let appsWithUnknownFlag: [String]
}

/// What went wrong with a file, for the alert.
struct FileProblem: Error {
    let title: String
    let message: String
}

/// The rows whose result stays on screen.
private enum ResultRow {
    case backUp
    case reset
}

struct GeneralTab: View {
    @State private var isDefault = false
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var showingExportPicker = false
    @State private var showingImportPicker = false
    @State private var exportDocument = SettingsDocument()
    @State private var pendingImport: PendingImport?
    @State private var problem: FileProblem?
    @State private var confirmReset = false
    @Environment(\.undoManager) private var undoManager
    /// What the last export, import or reset did.
    @State private var result: (row: ResultRow, text: String)?
    @AppStorage("copy_closeAfterCopy") private var closeAfterCopy: Bool = false
    @AppStorage("copy_alternativeShortcut") private var alternativeShortcut: Bool = false
    @AppStorage("showInMenuBar") private var showInMenuBar: Bool = true
    @AppStorage("apps_atTop") private var appsAtTop: Bool = true
    @AppStorage("apps_autoOpen") private var autoOpenApps: Bool = false
    
    func defaultBrowser() -> String? {
        guard let browserUrl = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https:")!) else {
            return nil
        }
        
        return Bundle(url: browserUrl)?.bundleIdentifier
    }

    private func fail(_ title: String, _ message: String) {
        result = nil
        problem = FileProblem(title: title, message: message)
    }

    /// The label of a row, with the result below it.
    @ViewBuilder private func label(_ title: String, for row: ResultRow) -> some View {
        Text(title)

        if let result, result.row == row {
            Text(result.text)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    func exportSettings() {
        exportDocument = SettingsDocument(settings: SettingsBackup.exported())
        showingExportPicker = true
    }

    /// Asks whether to replace the settings only when all settings in the file
    /// can be used.
    private func checkImport(from url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }

        do {
            pendingImport = try SettingsBackup.read(url)
        } catch {
            fail(error.title, error.message)
        }
    }

    private func replaceSettings(with file: PendingImport) {
        // Undo would bring back rules from before.
        undoManager?.removeAllActions()

        SettingsBackup.replaceSettings(with: file)
        result = (.backUp, "Imported from \(file.fileName)")

        if !file.appsWithUnknownFlag.isEmpty {
            let names = file.appsWithUnknownFlag.map { id in
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.appDisplayName ?? id
            }

            problem = FileProblem(
                title: "Some private flags were left out",
                message: "The file has a private flag for \(names.formatted(.list(type: .and))) that Browserino doesn't know. If you need the flag, type it in the Browsers tab."
            )
        }
    }

    func resetSettings() {
        undoManager?.removeAllActions()

        let defaults = UserDefaults.standard
        let dictionary = defaults.dictionaryRepresentation()
        dictionary.keys.forEach { key in
            defaults.removeObject(forKey: key)
        }

        // The Rules tab offers the browsers of the list.
        BrowserUtil.updateBrowsers()

        result = (.reset, "All settings were reset")
    }
    
    var body: some View {
        Form {
            Section {
                if isDefault {
                    Label("Browserino is your default browser", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    LabeledContent("Browserino is not your default browser") {
                        Button("Make Default") {
                            NSWorkspace.shared.setDefaultApplication(
                                at: Bundle.main.bundleURL,
                                toOpenURLsWithScheme: "http"
                            ) { _ in
                                Task { @MainActor in
                                    isDefault = defaultBrowser() == Bundle.main.bundleIdentifier
                                }
                            }
                        }
                        .help("Make Browserino your default web browser")
                    }
                }
            } header: {
                Text("Default Browser")
            } footer: {
                if !isDefault {
                    Text("Browserino has to be the default browser to choose where links open.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Picker") {
                Toggle("Show apps above browsers", isOn: $appsAtTop)

                Toggle(isOn: $autoOpenApps) {
                    Text("Open app links without asking")
                    Text("When an app in the Apps tab matches the link's host, it opens directly. Rules with browsers go first.")
                }

                Toggle("Close the picker after copying the link", isOn: $closeAfterCopy)

                Picker("Copy link shortcut", selection: $alternativeShortcut) {
                    Text("⌥⌘C").tag(false)
                    Text("⌘C").tag(true)
                }

                LabeledContent("Private window", value: "Hold Shift while choosing")
            }

            Section("Startup") {
                Toggle(isOn: $showInMenuBar) {
                    Text("Show in menu bar")
                    Text("When hidden, open Browserino from Applications to get back here.")
                }

                Toggle("Open at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, newValue in
                        do {
                            if newValue {
                                try SMAppService.mainApp.register()
                            } else {
                                try SMAppService.mainApp.unregister()
                            }
                        } catch {
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
            }

            Section("Settings") {
                LabeledContent {
                    HStack {
                        Button("Export…") {
                            exportSettings()
                        }
                        .help("Save all settings to a file")

                        Button("Import…") {
                            showingImportPicker = true
                        }
                        .help("Replace your settings with ones from a file")
                    }
                } label: {
                    label("Back up", for: .backUp)
                }

                LabeledContent {
                    Button("Reset…", role: .destructive) {
                        confirmReset = true
                    }
                    .help("Erase every Browserino setting")
                } label: {
                    label("Reset all settings", for: .reset)
                }
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .onAppear {
            isDefault = defaultBrowser() == Bundle.main.bundleIdentifier
        }
        .onDisappear {
            result = nil
        }
        .fileExporter(
            isPresented: $showingExportPicker,
            document: exportDocument,
            contentType: .json,
            defaultFilename: "browserino-settings"
        ) {
            switch $0 {
            case .success(let url):
                result = (.backUp, "Saved to \(url.lastPathComponent)")
            case .failure(let error):
                fail("Export failed", error.localizedDescription)
            }
        }
        .fileImporter(
            isPresented: $showingImportPicker,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) {
            switch $0 {
            case .success(let urls):
                if let url = urls.first {
                    checkImport(from: url)
                }
            case .failure(let error):
                fail("Import failed", error.localizedDescription)
            }
        }
        .confirmationDialog(
            "Replace your settings with \(pendingImport?.fileName ?? "this file")?",
            isPresented: Binding(
                get: { pendingImport != nil },
                set: { if !$0 { pendingImport = nil } }
            )
        ) {
            Button("Replace Settings", role: .destructive) {
                if let pendingImport {
                    replaceSettings(with: pendingImport)
                }
                pendingImport = nil
            }
        } message: {
            Text("Rules, apps, browser order, names, shortcuts and private flags are replaced by the file's. Settings the file doesn't have go back to their defaults.")
        }
        .alert(
            problem?.title ?? "",
            isPresented: Binding(
                get: { problem != nil },
                set: { if !$0 { problem = nil } }
            )
        ) {
            Button("OK") {}
        } message: {
            Text(problem?.message ?? "")
        }
        .alert("Reset all Browserino settings?", isPresented: $confirmReset) {
            Button("Cancel", role: .cancel) {}
            Button("Reset All Settings", role: .destructive) {
                resetSettings()
            }
        } message: {
            Text("Rules, apps, browser order, names, shortcuts and private flags are erased. This can't be undone.")
        }
    }
}

#Preview {
    PreferencesView()
}
