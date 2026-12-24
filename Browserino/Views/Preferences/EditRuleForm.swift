//
//  EditRuleForm.swift
//  Browserino
//
//  Created by Aleksandr Strizhnev on 02.12.2024.
//

import SwiftUI

/// Adds or edits a rule's pattern and port. Its browsers and private setting
/// live in the rule's row, where they can be changed without opening a sheet.
struct RuleForm: View {
    let original: Rule?
    /// The rules that get a link before this one.
    var rulesAbove: [Rule] = []
    let onCancel: () -> Void
    let onSave: (_ regex: String, _ port: Int?, _ portEnd: Int?) -> Void
    var onDelete: (() -> Void)? = nil
    /// Starts from original's pattern and port, and saves a new rule.
    var isDuplicate = false

    @State private var regex: String = ""
    @AppStorage("ruleTestUrls") private var testUrls: String = "https://github.com/AlexStrNik/Browserino\nhttps://x.com/alexstrnik"
    @State private var portText: String = ""
    @State private var isRange = false
    /// Kept while the range is off, so turning it back on restores it.
    @State private var portEndText: String = ""
    @State private var confirmDelete = false
    @State private var isLoaded = false
    @FocusState private var isLastPortFocused: Bool

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespaces)
    }

    /// nil while the field is empty or not a valid port.
    private static func parse(_ text: String) -> Int? {
        guard let value = Int(trimmed(text)), (1...65535).contains(value) else {
            return nil
        }
        return value
    }

    private var parsedPort: Int? {
        RuleForm.parse(portText)
    }

    /// The last port as saved: nil without a range, or when both ends are
    /// the same port.
    private var parsedPortEnd: Int? {
        guard isRange, let port = parsedPort, let end = RuleForm.parse(portEndText), end > port else {
            return nil
        }
        return end
    }

    /// Why the port line can't be saved, or nil when it can.
    private var portError: String? {
        let start = RuleForm.trimmed(portText)
        let end = RuleForm.trimmed(portEndText)

        if start.contains("-") || (isRange && end.contains("-")) {
            return isRange
                ? "Enter one port in each field."
                : "For a range, tick \"to\" and enter the last port there."
        }

        if (!start.isEmpty && parsedPort == nil) || (isRange && !end.isEmpty && RuleForm.parse(end) == nil) {
            return "A port is a number from 1 to 65535."
        }

        guard isRange else {
            return nil
        }

        guard let port = parsedPort, let last = RuleForm.parse(end) else {
            return "Enter both ports for a range."
        }

        return port > last ? "The first port must not be larger than the last." : nil
    }

    private var portIsValid: Bool {
        portError == nil
    }

    /// A space before or after a pattern is invisible in the field and would
    /// make the rule miss every link, so it never reaches the rule.
    private var pattern: String {
        regex.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var patternIsEmpty: Bool {
        pattern.isEmpty
    }

    /// Why the pattern can't be saved, or `nil` when it can or is empty.
    private var patternError: String? {
        guard !patternIsEmpty, Rule.compile(pattern) == nil else {
            return nil
        }

        return pattern.hasPrefix("*")
            ? "A pattern can't start with *. Leave out \"*.\", because example.com also matches its subdomains."
            : "Not a valid regular expression. Check for an open ( or [, or type plain text, e.g. example.com."
    }

    private var canSave: Bool {
        !patternIsEmpty && patternError == nil && portIsValid
    }

    /// The checkbox of the port range. After a tick the cursor goes to the last
    /// port with its text selected, so that typing replaces the copied port.
    private var rangeCheckbox: Binding<Bool> {
        Binding {
            isRange
        } set: { isOn in
            isRange = isOn

            guard isOn else {
                return
            }

            if RuleForm.trimmed(portEndText).isEmpty {
                portEndText = portText
            }

            // Later, because the field is still disabled here.
            DispatchQueue.main.async {
                isLastPortFocused = true
            }
        }
    }

    private enum TestResult: Equatable {
        case taken
        case takenAbove(by: Rule)
        case tooSlow
        case tooSlowAbove(in: Rule)
        case noMatch
    }

    /// What this rule, port included, would do with each test link.
    private var testResults: [(link: String, result: TestResult)] {
        let links = testUrls
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        return links.map { link in
            guard !patternIsEmpty, let url = URL(string: link) else {
                return (link, .noMatch)
            }

            // The links share the time, because each typed character checks all
            // of them again.
            let limit = Rule.TimeLimit(milliseconds: max(1, 200 / links.count))

            return (link, testResult(for: url, within: limit))
        }
    }

    private func testResult(for link: URL, within limit: Rule.TimeLimit) -> TestResult {
        let rule = Rule(regex: pattern, targets: [], port: parsedPort, portEnd: parsedPortEnd)

        switch rule.match(link, within: limit) {
        case .no: return .noMatch
        case .undecided: return .tooSlow
        case .yes: break
        }

        guard let (above, match) = rulesAbove.firstMatch(for: link, within: limit) else {
            return .taken
        }

        return match == .yes ? .takenAbove(by: above) : .tooSlowAbove(in: above)
    }

    private func testRow(_ link: String, _ result: TestResult) -> some View {
        let (symbol, value) = switch result {
        case .taken: ("checkmark.circle.fill", "Matches")
        case .takenAbove: ("arrow.up.circle", "Taken by a rule above")
        case .tooSlow, .tooSlowAbove: ("clock", "Takes too long to check")
        case .noMatch: ("minus.circle", "No match")
        }
        let explanation: String? = switch result {
        case .takenAbove(let rule): "Matches, but the rule \(rule.title) above takes it first."
        case .tooSlow: "Takes too long to check, so the picker opens."
        case .tooSlowAbove(let rule): "The rule \(rule.title) above takes too long to check, so the picker opens."
        case .taken, .noMatch: nil
        }

        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
                .foregroundStyle(result == .taken ? Color.green : Color.secondary)

            VStack(alignment: .leading, spacing: 2) {
                Text(link)
                    .font(.callout.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(result == .noMatch ? .secondary : .primary)

                if let explanation {
                    Text(explanation)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(value)
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Regex Pattern", text: $regex, prompt: Text(verbatim: "github\\.com/myorg"))
                        .font(.body.monospaced())
                        .accessibilityLabel("Regex Pattern")

                    if let patternError {
                        Label(patternError, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .foregroundStyle(.red)
                    } else if pattern.contains(where: { !$0.isASCII }) {
                        Text("Links use encoded letters, e.g. %C3%BC for ü. Copy this part from the browser's address bar.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }

                    LabeledContent(isRange ? "Port range" : "Port") {
                        HStack(spacing: 8) {
                            if isRange {
                                Text("from")
                                    .accessibilityHidden(true)
                            }

                            TextField("First port", text: $portText, prompt: Text(isRange ? "From" : "Any"))
                                .labelsHidden()
                                .font(.body.monospaced())
                                .multilineTextAlignment(.trailing)
                                .frame(width: 80)

                            Toggle(isOn: rangeCheckbox) {
                                Text("to")
                                    .foregroundStyle(isRange ? .primary : .secondary)
                            }
                            .toggleStyle(.checkbox)
                            .accessibilityLabel("Port range")

                            TextField("Last port", text: $portEndText, prompt: Text("To"))
                                .labelsHidden()
                                .font(.body.monospaced())
                                .multilineTextAlignment(.trailing)
                                .frame(width: 80)
                                .disabled(!isRange)
                                .focused($isLastPortFocused)
                        }
                    }

                    if let portError {
                        Label(portError, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text(isDuplicate ? "Duplicate Rule" : original == nil ? "New Rule" : "Edit Rule")
                        .font(.headline)
                } footer: {
                    Text("A regular expression matched anywhere in the full link, ignoring case. Leave the port empty for any port; links without one count as 80 for http and 443 for https. Tick \"to\" to match every port from the first to the last, both included.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Section {
                    TextEditor(text: $testUrls)
                        .font(.callout.monospaced())
                        .scrollContentBackground(.hidden)
                        .frame(height: 64)
                        .accessibilityLabel("Test Links")

                    if patternIsEmpty || canSave {
                        ForEach(Array(testResults.enumerated()), id: \.offset) { _, test in
                            testRow(test.link, test.result)
                        }
                    } else {
                        Text("Fix the pattern or the port to see results.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Test Links")
                } footer: {
                    Text("One link per line. A check means this rule takes the link. An arrow means a rule above takes it first.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)

            HStack {
                if onDelete != nil {
                    Button("Delete Rule…", role: .destructive) {
                        confirmDelete = true
                    }
                }

                Spacer()

                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)

                Button(original == nil || isDuplicate ? "Add Rule" : "Save") {
                    guard canSave else {
                        return
                    }

                    onSave(pattern, parsedPort, parsedPortEnd)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
            .padding(20)
        }
        .frame(width: 520, height: 540)
        .confirmationDialog("Delete this rule?", isPresented: $confirmDelete) {
            Button("Delete Rule", role: .destructive) {
                onDelete?()
            }
        } message: {
            Text("Links it matches go to the next matching rule, or to All Other Links.")
        }
        .onAppear {
            // Once: appear can fire again while the sheet is presented, and
            // must not throw away what the user typed.
            guard !isLoaded else {
                return
            }

            isLoaded = true
            regex = original?.regex ?? ""
            portText = original?.port.map(String.init) ?? ""

            if let end = original?.portEnd {
                portEndText = String(end)
                isRange = true
            }
        }
    }
}
