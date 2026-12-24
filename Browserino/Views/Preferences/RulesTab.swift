//
//  RulesTab.swift
//  Browserino
//
//  Created by Aleksandr Strizhnev on 02.12.2024.
//

import SwiftUI

/// The sheet for a new rule. The menu opens it from every tab.
@MainActor
final class NewRuleSheet: ObservableObject {
    static let shared = NewRuleSheet()

    @Published var isPresented = false
}

/// The row whose browser list is open. One at a time: a list of twenty
/// profiles is tall, and two open turn the tab into a wall.
private enum RowKey: Hashable {
    case rule(UUID)
    case allOtherLinks
}

/// A rule's browsers as icons, each with its number from the Browsers tab
/// underneath. One hover box covers the group and names them all at once.
private struct TargetIcons: View {
    let targets: [BrowserTarget]
    /// How many slots fit; the last becomes "+N" when there are more.
    let cap: Int
    let number: (BrowserTarget) -> Int?
    let name: (BrowserTarget) -> String
    /// The same names as plain text, for VoiceOver.
    let bubble: String
    /// The rule, for VoiceOver.
    let title: String
    let pickerText: String
    let action: () -> Void

    static let slot: CGFloat = 34
    static let gap: CGFloat = 4

    private var shown: [BrowserTarget] {
        targets.count <= cap ? targets : Array(targets.prefix(max(cap - 1, 1)))
    }

    var body: some View {
        Button(action: action) {
            Group {
                if targets.isEmpty {
                    Text(pickerText)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                } else {
                    HStack(spacing: Self.gap) {
                        ForEach(Array(shown.enumerated()), id: \.offset) { _, target in
                            VStack(spacing: 1) {
                                if Bundle(url: target.app) != nil {
                                    BrowserTargetIcon(target: target, badgeSize: 12)
                                        .frame(width: 32, height: 32)
                                        .opacity(target.hasMissingProfile ? 0.4 : 1)
                                } else {
                                    Image(systemName: "questionmark.app.dashed")
                                        .font(.system(size: 22))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 32, height: 32)
                                }

                                Text(number(target).map(String.init) ?? "?")
                                    .font(.system(size: 10).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: Self.slot)
                        }

                        if shown.count < targets.count {
                            Text("+\(targets.count - shown.count)")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: Self.slot + 4, height: 26)
                                .background(Capsule().fill(Color.primary.opacity(0.08)))
                        }
                    }
                }
            }
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverBubble {
            if targets.isEmpty {
                Text(bubble)
            } else {
                // Numbers right-aligned in their own column, so the names line
                // up like the rows of the Browsers tab.
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                    ForEach(Array(targets.enumerated()), id: \.offset) { _, target in
                        GridRow {
                            Text(number(target).map(String.init) ?? "?")
                                .foregroundStyle(.secondary)
                                .gridColumnAlignment(.trailing)

                            Group {
                                if Bundle(url: target.app) != nil {
                                    BrowserTargetIcon(target: target, badgeSize: 8)
                                } else {
                                    Image(systemName: "questionmark.app.dashed")
                                        .resizable()
                                        .scaledToFit()
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(width: 21, height: 21)

                            Text(name(target))
                        }
                    }
                }
            }
        }
        .accessibilityLabel("Browsers for \(title): \(bubble)")
        .accessibilityHint("Shows the browser list")
    }
}

/// A checkbox drawn as a button. A Toggle's binding can be written by
/// SwiftUI itself while it updates the view; a button only acts on a click,
/// so a browser is only ever added or removed by the user.
private struct BrowserCheckbox: View {
    let target: BrowserTarget
    let number: Int?
    let name: String
    let isOn: Bool
    let isInstalled: Bool
    let isHidden: Bool
    let isEnabled: Bool
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14))
                    .foregroundStyle(isOn ? Color.accentColor : Color.secondary)

                Text(number.map(String.init) ?? "?")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 20, alignment: .trailing)

                if isInstalled {
                    BrowserTargetIcon(target: target, badgeSize: 10)
                        .frame(width: 24, height: 24)
                } else {
                    Image(systemName: "questionmark.app.dashed")
                        .font(.system(size: 18))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                }

                Text(name)
                    .lineLimit(1)
                    // Two names can differ only at the end.
                    .truncationMode(.middle)
                    .foregroundStyle(isHidden || !isInstalled ? .secondary : .primary)

                if isHidden {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled || isOn ? 1 : 0.5)
        .help(help)
        .accessibilityLabel(name)
        .accessibilityValue(isOn ? "Checked" : "Unchecked")
        .accessibilityAddTraits(.isToggle)
    }
}

/// One checkbox of the browser list: a target and its number in the
/// Browsers tab, nil when it isn't there.
private struct ChooserEntry {
    let target: BrowserTarget
    let number: Int?
}

/// The checkbox grid under a row. It lists the whole Browsers tab in its
/// order, hidden browsers included (a rule may route to a browser kept out of
/// the picker), then anything the rule holds that the list doesn't.
private struct BrowserChooser: View {
    let heading: String
    let browsers: [BrowserTarget]
    let hidden: [BrowserTarget]
    let names: BrowserNames
    let targets: [BrowserTarget]
    let setTargets: ([BrowserTarget]) -> Void
    let chooseOtherApp: () -> Void

    private var offList: [BrowserTarget] {
        targets.filter { !browsers.contains($0) }
    }

    private func toggle(_ target: BrowserTarget) {
        if targets.contains(target) {
            setTargets(targets.filter { $0 != target })
        } else {
            setTargets((targets + [target]).ordered(like: browsers))
        }
    }

    private func checkbox(_ target: BrowserTarget, number: Int?) -> some View {
        let isOn = targets.contains(target)
        let isInstalled = Bundle(url: target.app) != nil
        let isHidden = hidden.contains(target)
        let name = isInstalled
            ? names.name(of: target)
            : "\(target.app.appDisplayName) (not installed)"

        return BrowserCheckbox(
            target: target,
            number: number,
            name: name,
            isOn: isOn,
            isInstalled: isInstalled,
            isHidden: isHidden,
            // Something that isn't there can only be unchecked.
            isEnabled: isOn || (isInstalled && number != nil),
            help: "\(number.map(String.init) ?? "?") · \(name)\(isHidden ? ", hidden from the picker" : "")",
            action: { toggle(target) }
        )
    }

    /// Numbers run down the first column, then down the second, so the list
    /// reads in Browsers order like the Browsers tab instead of across rows.
    private func twoColumns(_ entries: [ChooserEntry]) -> some View {
        let split = (entries.count + 1) / 2

        return HStack(alignment: .top, spacing: 16) {
            column(Array(entries.prefix(split)))
            column(Array(entries.dropFirst(split)))
        }
    }

    private func column(_ entries: [ChooserEntry]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(entries, id: \.target) { entry in
                checkbox(entry.target, number: entry.number)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(heading)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            twoColumns(browsers.enumerated().map { ChooserEntry(target: $0.element, number: $0.offset + 1) })

            if !offList.isEmpty {
                Text("Not in Browsers list")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)

                twoColumns(offList.map { ChooserEntry(target: $0, number: nil) })
            }

            HStack(alignment: .firstTextBaseline) {
                Button("Choose Other App…", action: chooseOtherApp)
                    .help("Send these links to an app that isn't in the Browsers list")

                Spacer(minLength: 12)

                Text(
                    (targets.isEmpty
                        ? "Shows the picker with all browsers. Check browsers to choose them instead."
                        : "One browser opens links directly; two or more show the picker with only those.")
                    + (targets.contains { $0.container != nil }
                        ? " Firefox containers need the extension \"Open external links in a container\"."
                        : "")
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
            }
            .padding(.top, 4)
        }
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.04))
                .allowsHitTesting(false)
        }
    }
}

/// The line above the rules that says which of them takes a link.
private struct LinkCheck: View {
    @Binding var link: String
    let answer: String?

    @ObservedObject private var lastLink = LastLink.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Check a link")
                    .accessibilityHidden(true)

                TextField("Check a link", text: $link, prompt: Text("Paste a link to see where it opens"))
                    .labelsHidden()
                    .accessibilityLabel("Check a link")
                    .textFieldStyle(.roundedBorder)

                Button("Last Link") {
                    link = lastLink.url?.absoluteString ?? ""
                }
                .disabled(lastLink.url == nil)
                .help("Fill in the last link that Browserino got")
            }

            if let answer {
                Label(answer, systemImage: "arrow.turn.down.right")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// One line of the Rules tab: a rule, or All Other Links, which has no handle,
/// no pattern to edit and no port.
private struct RuleRow: View {
    let handle: ReorderHandle?
    let onEdit: (() -> Void)?
    var onDuplicate: (() -> Void)? = nil
    let title: String
    /// The title with its ports in words, for the tooltip and VoiceOver.
    let titleHelp: String
    let isPattern: Bool
    let port: Int?
    var portEnd: Int? = nil
    let targets: [BrowserTarget]
    let iconCap: Int
    let number: (BrowserTarget) -> Int?
    let name: (BrowserTarget) -> String
    let bubble: String
    let isIncognito: Bool
    let privateHelp: String
    let toggleIncognito: () -> Void
    let isExpanded: Bool
    let toggleExpanded: () -> Void
    let reset: () -> Void
    let warning: String?
    let chooser: BrowserChooser
    var moveUp: (() -> Void)? = nil
    var moveDown: (() -> Void)? = nil

    private var titleText: some View {
        HStack(spacing: 4) {
            Text(title)
                .font(isPattern ? .body.monospaced() : .body.weight(.semibold))
                .lineLimit(2)
                .truncationMode(.tail)

            if let port {
                Text(":\(String(port))" + (portEnd.map { "-\(String($0))" } ?? ""))
                    .font(.body.monospaced())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
        .frame(minWidth: 80, maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if let handle {
                    handle
                } else {
                    Color.clear.frame(width: 16, height: 28)
                }

                if let onEdit {
                    IconButton(
                        systemImage: "pencil",
                        help: "Edit pattern, port and test links",
                        label: "Edit rule \(titleHelp)",
                        action: onEdit
                    )

                    if let onDuplicate {
                        IconButton(
                            systemImage: "plus.square.on.square",
                            help: "Duplicate this rule below it",
                            label: "Duplicate rule \(titleHelp)",
                            action: onDuplicate
                        )
                    }

                    Button(action: onEdit) {
                        titleText
                    }
                    .buttonStyle(.plain)
                    .help(titleHelp)
                    .accessibilityLabel(titleHelp)
                    .accessibilityAction(named: "Move Up") { moveUp?() }
                    .accessibilityAction(named: "Move Down") { moveDown?() }
                } else {
                    // Where a rule has its edit and duplicate buttons, so the
                    // titles line up.
                    Color.clear.frame(width: 24 + 8 + 24, height: 24)

                    titleText
                        .help("Links that no rule above matches")
                }

                TargetIcons(
                    targets: targets,
                    cap: iconCap,
                    number: number,
                    name: name,
                    bubble: bubble,
                    title: titleHelp,
                    pickerText: "All browsers (picker)",
                    action: toggleExpanded
                )

                IconButton(
                    systemImage: "hand.raised",
                    help: privateHelp,
                    label: "Private window for \(titleHelp)",
                    isOn: isIncognito,
                    action: toggleIncognito
                )

                IconButton(
                    systemImage: "arrow.counterclockwise",
                    help: targets.isEmpty
                        ? "No browsers chosen. The picker shows all browsers."
                        : "Clear the chosen browsers, so that the picker shows all browsers",
                    label: "Clear browsers for \(titleHelp)",
                    action: reset
                )
                .disabled(targets.isEmpty)

                IconButton(
                    systemImage: "chevron.down",
                    help: isExpanded ? "Hide the browser list" : "Choose browsers",
                    label: "\(isExpanded ? "Hide" : "Choose") browsers for \(titleHelp)",
                    action: toggleExpanded
                )
                .rotationEffect(.degrees(isExpanded ? 180 : 0))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            if let warning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 12 + 16 + 8 + 24 + 8 + 24 + 8)
                    .padding(.trailing, 12)
                    .padding(.bottom, 8)
            }

            if isExpanded {
                chooser
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                    .transition(.opacity)
            }
        }
        .clipped()
        .rowMenu(of: handle)
    }
}

private extension View {
    /// Outlines the row that takes the link in "Check a link".
    func checkedOutline(_ isOn: Bool) -> some View {
        overlay {
            if isOn {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// What the rows read from the Browsers tab, decoded once per redraw:
/// @AppStorage decodes its JSON on every read, and each row asks for every
/// target's number and name several times.
private struct BrowserLookup {
    let browsers: [BrowserTarget]
    let hidden: [BrowserTarget]
    let names: BrowserNames
    private let positions: [BrowserTarget: Int]

    @MainActor
    init(browsers: [BrowserTarget], hidden: [BrowserTarget], names: [String: String]) {
        self.browsers = browsers
        self.hidden = hidden
        self.names = BrowserNames(browsers: browsers, stored: names)
        positions = Dictionary(
            browsers.enumerated().map { ($0.element, $0.offset + 1) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    func number(of target: BrowserTarget) -> Int? {
        positions[target]
    }

    @MainActor
    func name(of target: BrowserTarget) -> String {
        guard Bundle(url: target.app) != nil else {
            return "\(target.app.appDisplayName) (not installed)"
        }

        let name = names.name(of: target)

        return positions[target] != nil ? name : "\(name) (not in Browsers list)"
    }

    @MainActor
    func bubble(for targets: [BrowserTarget], pickerText: String) -> String {
        guard !targets.isEmpty else {
            return pickerText
        }

        return targets
            .map { "\(number(of: $0).map(String.init) ?? "?")  \(name(of: $0))" }
            .joined(separator: "\n")
    }

    @MainActor
    func privateHelp(for targets: [BrowserTarget], isOn: Bool, subject: String) -> String {
        let summary = isOn
            ? "\(subject) open in a private window. Click to turn it off."
            : "Click to open \(subject.lowercased()) in a private window."

        guard isOn, let warning = privateWarning(for: targets) else {
            return summary
        }

        return "\(summary)\n\(warning)"
    }

    /// Says that none of the chosen browsers is installed.
    @MainActor
    func missingWarning(for targets: [BrowserTarget], subject: String) -> String? {
        guard !targets.isEmpty, targets.allSatisfy({ Bundle(url: $0.app) == nil }) else {
            return nil
        }

        return "None of its browsers is installed, so \(subject) show the picker with all browsers."
    }

    /// Names the browsers that open links in a normal window although the hand
    /// is on, `nil` when all of them can open a private window.
    @MainActor
    func privateWarning(for targets: [BrowserTarget]) -> String? {
        let unsupported = targets
            .filter { Bundle(url: $0.app) != nil && BrowserUtil.privateArgument(for: $0) == nil }
            .map { names.name(of: $0) }

        guard !unsupported.isEmpty else {
            return nil
        }

        return "\(unsupported.formatted(.list(type: .and))) can't open a private window, so links open in a normal window there."
    }
}

struct RulesTab: View {
    @AppStorage("rules") private var rules: [Rule] = []
    @AppStorage("browsers") private var browsers: [BrowserTarget] = []
    @AppStorage("hiddenBrowsers") private var hiddenBrowsers: [BrowserTarget] = []
    @AppStorage("browserNames") private var names: [String: String] = [:]
    @AppStorage("catchallTargets") private var catchallTargets: [BrowserTarget] = []
    @AppStorage("catchallIncognito") private var catchallIncognito: Bool = false
    @AppStorage("apps") private var apps: [App] = []
    @AppStorage("apps_autoOpen") private var autoOpenApps: Bool = false

    @Environment(\.undoManager) private var undoManager

    @State private var checkedLink = ""
    @State private var expanded: RowKey?
    @ObservedObject private var newRule = NewRuleSheet.shared
    @State private var editing: Rule?
    @State private var duplicating: Rule?
    @State private var pendingReset: RowKey?
    @State private var pendingDelete: Rule?
    /// The row Choose Other App adds to. Kept apart from the dialog's own
    /// flag: SwiftUI clears that before it reports the choice.
    @State private var otherAppDestination: RowKey?
    @State private var otherAppPresented = false
    /// The row the list scrolls to, for a rule that was just added.
    @State private var scrollTarget: RowKey?
    @State private var width: CGFloat = 660

    /// Six icons fit next to a readable pattern at the narrowest window; every
    /// extra 38pt of width shows one more.
    private var iconCap: Int {
        6 + max(0, Int((width - 660) / (TargetIcons.slot + TargetIcons.gap)))
    }

    /// Lets Command-Z take back the change that comes next.
    private func registerUndo(_ name: String) {
        undoManager?.registerChange(name, of: ["rules", "catchallTargets", "catchallIncognito"])
    }

    private func update(_ id: UUID, undoName: String, _ change: (inout Rule) -> Void) {
        guard let index = rules.firstIndex(where: { $0.id == id }) else {
            return
        }

        var rule = rules[index]
        change(&rule)

        // Save in the sheet also works without a change.
        guard rule != rules[index] else {
            return
        }

        registerUndo(undoName)
        rules[index] = rule
    }

    private func delete(_ rule: Rule) {
        registerUndo("Delete Rule")
        rules.removeAll { $0.id == rule.id }
    }

    private func rulesAbove(_ rule: Rule) -> [Rule] {
        Array(rules.prefix { $0.id != rule.id })
    }

    private func setTargets(_ targets: [BrowserTarget], for key: RowKey) {
        switch key {
        case .rule(let id):
            update(id, undoName: "Choose Browsers") { $0.targets = targets }
        case .allOtherLinks:
            registerUndo("Choose Browsers")
            catchallTargets = targets
        }
    }

    /// What happens to the link in "Check a link", and the row that takes it.
    private func checkLink(in rules: [Rule], lookup: BrowserLookup) -> (answer: String, row: RowKey?)? {
        let text = checkedLink.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !text.isEmpty else {
            return nil
        }

        guard let link = URL(string: text), link.scheme != nil, link.isFileURL || link.host()?.isEmpty == false else {
            return ("Enter a full link, e.g. https://example.com/page.", nil)
        }

        let route = LinkRouter(
            rules: rules,
            browsers: lookup.browsers,
            apps: apps,
            autoOpenApps: autoOpenApps,
            catchallTargets: catchallTargets,
            catchallIncognito: catchallIncognito
        ).route(for: link)
        let answer = route.summary(names: lookup.names)

        if let rule = route.rule {
            return (answer, .rule(rule.id))
        }

        if case .app = route.destination {
            return (answer, nil)
        }

        return (answer, .allOtherLinks)
    }

    /// Why some rules never get a link, by rule.
    private func reasonsNeverUsed(in rules: [Rule], firstMatchingEveryLink: Int?) -> [UUID: String] {
        var reasons: [UUID: String] = [:]
        var seen: Set<String> = []

        for (index, rule) in rules.enumerated() {
            // A duplicate starts as a repeated rule until it is changed.
            let isRepeated = !seen.insert(rule.matchKey).inserted

            if rule.compiledRegex == nil {
                reasons[rule.id] = "Never used: the pattern isn't a valid regular expression. Click the pencil to fix it."
            } else if let firstMatchingEveryLink, index > firstMatchingEveryLink {
                reasons[rule.id] = "Never used: a rule above matches every link. Use All Other Links instead."
            } else if isRepeated {
                reasons[rule.id] = "Never used: a rule above has the same pattern and port."
            } else if let taker = rules[..<index].first(where: { $0.takesEveryLink(of: rule) }) {
                reasons[rule.id] = "Never used: the rule \(taker.title) above takes these links. Drag this rule above it."
            }
        }

        return reasons
    }

    private func toggle(_ key: RowKey) {
        withAnimation(.snappy(duration: 0.25)) {
            expanded = expanded == key ? nil : key
        }
    }

    private func move(from: Int, to: Int) {
        registerUndo("Move Rule")
        withAnimation(.snappy(duration: 0.2)) {
            rules.move(from: from, to: to)
        }
    }

    private func ruleRow(
        _ rule: Rule,
        index: Int,
        count: Int,
        handle: ReorderHandle,
        neverUsed: String?,
        lookup: BrowserLookup
    ) -> some View {
        // In the order of the picker.
        let targets = rule.targets.ordered(like: lookup.browsers)

        return RuleRow(
            handle: handle.named("Reorder rule \(rule.title)").addingMenu([
                .action("Edit Rule…") { editing = rule },
                .action("Duplicate Rule…") { duplicating = rule },
                .action("Clear Browsers…", isEnabled: !rule.showsPicker) { pendingReset = .rule(rule.id) },
                .action("Delete Rule…") { pendingDelete = rule },
            ]),
            onEdit: { editing = rule },
            onDuplicate: { duplicating = rule },
            title: rule.regex,
            titleHelp: rule.title,
            isPattern: true,
            port: rule.port,
            portEnd: rule.portEnd,
            targets: targets,
            iconCap: iconCap,
            number: lookup.number(of:),
            name: lookup.name(of:),
            bubble: lookup.bubble(for: targets, pickerText: "Shows the picker with all browsers."),
            isIncognito: rule.isIncognito,
            privateHelp: lookup.privateHelp(for: targets, isOn: rule.isIncognito, subject: "Matching links"),
            toggleIncognito: { update(rule.id, undoName: "Private Window") { $0.isIncognito.toggle() } },
            isExpanded: expanded == .rule(rule.id),
            toggleExpanded: { toggle(.rule(rule.id)) },
            reset: { pendingReset = .rule(rule.id) },
            warning: neverUsed
                ?? lookup.missingWarning(for: targets, subject: "matching links")
                ?? (rule.isIncognito ? lookup.privateWarning(for: targets) : nil),
            chooser: BrowserChooser(
                heading: "Open matching links in",
                browsers: lookup.browsers,
                hidden: lookup.hidden,
                names: lookup.names,
                targets: targets,
                setTargets: { setTargets($0, for: .rule(rule.id)) },
                chooseOtherApp: {
                    otherAppDestination = .rule(rule.id)
                    otherAppPresented = true
                }
            ),
            moveUp: index > 0 ? { move(from: index, to: index - 1) } : nil,
            moveDown: index < count - 1 ? { move(from: index, to: index + 1) } : nil
        )
    }

    private func allOtherLinksRow(lookup: BrowserLookup, isUnreachable: Bool) -> some View {
        let targets = catchallTargets.ordered(like: lookup.browsers)

        return RuleRow(
            handle: nil,
            onEdit: nil,
            title: "All Other Links",
            titleHelp: "All Other Links",
            isPattern: false,
            port: nil,
            targets: targets,
            iconCap: iconCap,
            number: lookup.number(of:),
            name: lookup.name(of:),
            bubble: lookup.bubble(for: targets, pickerText: "Shows the picker with all browsers."),
            isIncognito: catchallIncognito,
            privateHelp: lookup.privateHelp(for: targets, isOn: catchallIncognito, subject: "Other links"),
            toggleIncognito: {
                registerUndo("Private Window")
                catchallIncognito.toggle()
            },
            isExpanded: expanded == .allOtherLinks,
            toggleExpanded: { toggle(.allOtherLinks) },
            reset: { pendingReset = .allOtherLinks },
            warning: (isUnreachable ? "Never used: a rule above matches every link." : nil)
                ?? lookup.missingWarning(for: targets, subject: "other links")
                ?? (catchallIncognito ? lookup.privateWarning(for: targets) : nil),
            chooser: BrowserChooser(
                heading: "Open other links in",
                browsers: lookup.browsers,
                hidden: lookup.hidden,
                names: lookup.names,
                targets: targets,
                setTargets: { setTargets($0, for: .allOtherLinks) },
                chooseOtherApp: {
                    otherAppDestination = .allOtherLinks
                    otherAppPresented = true
                }
            )
        )
    }

    private func browserCount(_ count: Int) -> String {
        count == 1 ? "1 browser" : "\(count) browsers"
    }

    private var resetTitle: String {
        pendingReset == .allOtherLinks
            ? "Clear the browsers for All Other Links?"
            : "Clear this rule's browsers?"
    }

    private var resetMessage: String {
        switch pendingReset {
        case .allOtherLinks:
            return "Links that no rule matches will show the picker with all browsers. Your choice of \(browserCount(catchallTargets.count)) will be cleared."
        case .rule(let id):
            let rule = rules.first { $0.id == id }
            return "Links matching \(rule?.regex ?? "this rule") will show the picker with all browsers. Your choice of \(browserCount(rule?.targets.count ?? 0)) will be cleared."
        case nil:
            return ""
        }
    }

    private func performReset() {
        switch pendingReset {
        case .allOtherLinks:
            registerUndo("Clear Browsers")
            catchallTargets = []
        case .rule(let id):
            update(id, undoName: "Clear Browsers") { $0.targets = [] }
        case nil:
            break
        }

        pendingReset = nil
    }

    var body: some View {
        let allRules = rules
        let lookup = BrowserLookup(browsers: browsers, hidden: hiddenBrowsers, names: names)
        // Rules after the first one that takes every link never run.
        let firstMatchingEveryLink = allRules.firstIndex { $0.matchesEveryLink }
        let neverUsed = reasonsNeverUsed(in: allRules, firstMatchingEveryLink: firstMatchingEveryLink)
        let check = checkLink(in: allRules, lookup: lookup)

        VStack(alignment: .leading, spacing: 12) {
            LinkCheck(link: $checkedLink, answer: check?.answer)

            ScrollViewReader { scrollViewProxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        SettingsCard {
                            if allRules.isEmpty {
                                Text("No rules yet. Click + to send matching links to chosen browsers.")
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(16)
                            } else {
                                ReorderableStack(
                                    items: allRules,
                                    id: { $0.id },
                                    onDragStarted: { index in
                                        // Closing an open list above the dragged row
                                        // would pull the row out from under the
                                        // pointer, so only a list at or below it
                                        // closes.
                                        if case .rule(let id) = expanded,
                                           let open = allRules.firstIndex(where: { $0.id == id }),
                                           open < index {
                                            return
                                        }
                                        expanded = nil
                                    },
                                    move: { from, to in move(from: from, to: to) }
                                ) { rule, index, handle in
                                    VStack(spacing: 0) {
                                        if index > 0 {
                                            RowDivider()
                                        }

                                        ruleRow(
                                            rule,
                                            index: index,
                                            count: allRules.count,
                                            handle: handle,
                                            neverUsed: neverUsed[rule.id],
                                            lookup: lookup
                                        )
                                        .checkedOutline(check?.row == .rule(rule.id))
                                        .id(RowKey.rule(rule.id))
                                    }
                                }
                            }
                        }

                        SettingsCard {
                            allOtherLinksRow(lookup: lookup, isUnreachable: firstMatchingEveryLink != nil)
                                .checkedOutline(check?.row == .allOtherLinks)
                        }
                        .id(RowKey.allOtherLinks)
                    }
                }
                .scrollEdgeEffectDisabledCompat()
                .onChange(of: check?.row) { _, row in
                    if let row {
                        withAnimation(.snappy(duration: 0.25)) {
                            scrollViewProxy.scrollTo(row)
                        }
                    }
                }
                .onChange(of: scrollTarget) { _, row in
                    if let row {
                        withAnimation(.snappy(duration: 0.25)) {
                            scrollViewProxy.scrollTo(row, anchor: .top)
                        }
                        scrollTarget = nil
                    }
                }
            }

            ListBottomBar(hint: "Drag a rule by its handle to reorder. The first matching rule wins, and All Other Links takes the rest.") {
                IconButton(systemImage: "plus", help: "Add a rule (Command-N)") {
                    newRule.isPresented = true
                }
            }
        }
        .padding(20)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { width = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, newWidth in
                        width = newWidth
                    }
            }
        }
        // One importer for every row's Choose Other App, so a result can only
        // ever reach the row that asked for it.
        .fileImporter(
            isPresented: $otherAppPresented,
            allowedContentTypes: [.application]
        ) { result in
            defer {
                otherAppDestination = nil
            }

            guard let key = otherAppDestination, case .success(let url) = result else {
                return
            }

            let current: [BrowserTarget]
            switch key {
            case .rule(let id):
                current = rules.first { $0.id == id }?.targets ?? []
            case .allOtherLinks:
                current = catchallTargets
            }

            // Browserino would send the link to itself again and again.
            let target = BrowserTarget(app: url)
            if !current.contains(target), !target.isBrowserino {
                setTargets((current + [target]).ordered(like: browsers), for: key)
            }
        }
        .fileDialogDefaultDirectory(URL(fileURLWithPath: "/Applications"))
        .fileDialogConfirmationLabel("Choose")
        .sheet(isPresented: $newRule.isPresented) {
            RuleForm(
                original: nil,
                onCancel: { newRule.isPresented = false },
                onSave: { regex, port, portEnd in
                    let rule = Rule(regex: regex, targets: [], port: port, portEnd: portEnd)
                    registerUndo("Add Rule")
                    rules.insert(rule, at: 0)
                    newRule.isPresented = false

                    // New rules start on the picker; open the list so choosing
                    // browsers is the obvious next step.
                    withAnimation(.snappy(duration: 0.25)) {
                        expanded = .rule(rule.id)
                    }
                    scrollTarget = .rule(rule.id)
                }
            )
        }
        .sheet(item: $duplicating) { rule in
            RuleForm(
                original: rule,
                rulesAbove: rulesAbove(rule) + [rule],
                onCancel: { duplicating = nil },
                onSave: { regex, port, portEnd in
                    // Browsers and private setting come along; the copy
                    // needs its own id to be a row of its own.
                    var copy = rule
                    copy.id = UUID()
                    copy.regex = regex
                    copy.port = port
                    copy.portEnd = portEnd
                    let index = rules.firstIndex { $0.id == rule.id }.map { $0 + 1 } ?? rules.count
                    registerUndo("Duplicate Rule")
                    // The open list belongs to the copy, or the next click on
                    // a browser would change the original.
                    withAnimation(.snappy(duration: 0.25)) {
                        rules.insert(copy, at: index)
                        expanded = .rule(copy.id)
                    }
                    scrollTarget = .rule(copy.id)
                    duplicating = nil
                },
                isDuplicate: true
            )
        }
        .sheet(item: $editing) { rule in
            RuleForm(
                original: rule,
                rulesAbove: rulesAbove(rule),
                onCancel: { editing = nil },
                onSave: { regex, port, portEnd in
                    update(rule.id, undoName: "Edit Rule") {
                        $0.regex = regex
                        $0.port = port
                        $0.portEnd = portEnd
                    }
                    editing = nil
                },
                onDelete: {
                    delete(rule)
                    editing = nil
                }
            )
        }
        .alert(
            resetTitle,
            isPresented: Binding(
                get: { pendingReset != nil },
                set: { if !$0 { pendingReset = nil } }
            )
        ) {
            Button("Cancel", role: .cancel) {}
                .keyboardShortcut(.defaultAction)
            Button("Clear Browsers", role: .destructive) {
                performReset()
            }
        } message: {
            Text(resetMessage)
        }
        .alert(
            "Delete this rule?",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            )
        ) {
            Button("Cancel", role: .cancel) {}
                .keyboardShortcut(.defaultAction)
            Button("Delete Rule", role: .destructive) {
                if let rule = pendingDelete {
                    delete(rule)
                }
                pendingDelete = nil
            }
        } message: {
            Text("Links matching \(pendingDelete?.regex ?? "it") go to the next matching rule, or to All Other Links.")
        }
    }
}

#Preview {
    RulesTab()
}
