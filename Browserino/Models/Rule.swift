//
//  Rule.swift
//  Browserino
//
//  Created by Aleksandr Strizhnev on 02.12.2024.
//

import Foundation

struct Rule: Hashable, Codable, Identifiable {
    /// Rows follow their rule through a drag, so an open browser list stays
    /// with its rule instead of with its position.
    var id = UUID()
    var regex: String
    /// One installed browser opens the link directly; several show the picker
    /// with only these. Empty shows the full picker, as if no rule matched,
    /// but still stops All Other Links from taking the link.
    var targets: [BrowserTarget]
    /// When set, the link's port must match as well as the regex.
    var port: Int? = nil
    /// When set, port is the first of a range and this the last, both
    /// included. Older builds ignore it and match only the first port.
    var portEnd: Int? = nil
    /// Opens the link with the browser's private argument.
    var isIncognito: Bool = false

    var showsPicker: Bool {
        targets.isEmpty
    }

    /// The pattern with its ports, e.g. "localhost on ports 3000 to 3010".
    var title: String {
        guard let port else {
            return regex
        }

        guard let portEnd else {
            return "\(regex) on port \(port)"
        }

        return "\(regex) on ports \(port) to \(portEnd)"
    }

    /// Rules with the same key take the same links, so only the first of
    /// them ever runs.
    var matchKey: String {
        "\(port.map(String.init) ?? "")-\(portEnd.map(String.init) ?? "") \(regex)"
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case regex
        case targets
        case port
        case portEnd
        case isIncognito
    }

    /// The link's port, with the scheme's default when it has none.
    static func effectivePort(of url: URL) -> Int? {
        if let port = url.port {
            return port
        }

        switch url.scheme?.lowercased() {
        case "http": return 80
        case "https": return 443
        default: return nil
        }
    }

    func matchesPort(of url: URL) -> Bool {
        guard let port else {
            return true
        }

        guard let linkPort = Rule.effectivePort(of: url) else {
            return false
        }

        // Compared, not built as a range: a bad range would crash.
        return port <= linkPort && linkPort <= (portEnd ?? port)
    }

    /// Compiling a pattern costs far more than matching it, and the Rules tab
    /// asks for every rule on each redraw.
    @MainActor private static var compiled: [String: NSRegularExpression] = [:]
    @MainActor private static var invalid: Set<String> = []
    /// The answers of `matchesEveryLink`, by pattern.
    @MainActor private static var takingEveryLink: [String: Bool] = [:]
    /// The answers of `textInEveryMatch`, by pattern.
    @MainActor private static var textsInEveryMatch: [String: String] = [:]

    /// Compiled the way links are matched, so the Rules tab and the router agree.
    @MainActor static func compile(_ pattern: String) -> NSRegularExpression? {
        if let cached = compiled[pattern] {
            return cached
        }

        if invalid.contains(pattern) {
            return nil
        }

        // The rule sheet compiles every pattern typed on the way to the real
        // one; a bound keeps those from piling up.
        if compiled.count + invalid.count > 256 {
            compiled.removeAll()
            invalid.removeAll()
            takingEveryLink.removeAll()
            textsInEveryMatch.removeAll()
        }

        guard let regex = try? NSRegularExpression(
            pattern: withoutLeadingWildcard(pattern),
            options: .caseInsensitive
        ) else {
            invalid.insert(pattern)
            return nil
        }

        compiled[pattern] = regex

        return regex
    }

    /// `.*` at the start doesn't change the answer, because a pattern can match
    /// anywhere in a link. It makes a long link slow, because the search looks
    /// through the rest of the link from each position.
    private static func withoutLeadingWildcard(_ pattern: String) -> String {
        let rest = pattern.replacing(/^(\.\*\??)+(?![?+*{])/, with: "")

        // Nothing left takes every link, but isn't a valid pattern.
        return rest.isEmpty ? "^" : rest
    }

    @MainActor var compiledRegex: NSRegularExpression? {
        Rule.compile(regex)
    }

    enum Match {
        case yes
        case no
        /// The time ran out before the answer.
        case undecided
    }

    /// The time that all rules together have for one link. Some patterns need
    /// minutes for a long link, and nothing else can open in the meantime.
    struct TimeLimit {
        private let end: UInt64

        /// The time of the CPU, so that a rule isn't stopped because the Mac is
        /// busy with other things.
        private static var now: UInt64 {
            clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        }

        init(milliseconds: Int = 200) {
            end = TimeLimit.now + UInt64(milliseconds) * 1_000_000
        }

        var isReached: Bool {
            TimeLimit.now > end
        }
    }

    @MainActor func match(_ url: URL, within limit: TimeLimit) -> Match {
        guard matchesPort(of: url), let compiledRegex else {
            return .no
        }

        let answer = compiledRegex.search(url.absoluteString, within: limit)

        // Browsers open https://example.com as https://example.com/, so a
        // pattern that ends the host with a slash takes both.
        guard answer == .no, url.host() != nil, url.path().isEmpty,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else {
            return answer
        }

        components.path = "/"

        return components.string.map { compiledRegex.search($0, within: limit) } ?? answer
    }

    /// Unrelated links: different schemes, hosts, ports, paths, queries and
    /// case. A pattern for any port that takes all of them, such as ".*",
    /// catches every link, so nothing below it is ever reached.
    private static let unrelatedLinks = [
        "https://browserino.invalid/",
        "http://example.org/x?y=1",
        "https://203.0.113.7:8443/a/b#c",
        "http://localhost/",
        "https://Login.Example.COM/login?next=%2F",
        "http://a.b.c.d.example.net/account/settings/",
        "https://example.com",
        // Finder opens HTML files with the default browser.
        "file:///Users/me/page.html",
    ].compactMap(URL.init(string:))

    @MainActor var matchesEveryLink: Bool {
        // Samples can't prove a pattern takes everything, so this only flags
        // patterns without lookarounds. "(?!login)" can exclude exactly the
        // links a later rule exists for, and no sample would show it.
        guard port == nil,
              !regex.contains("(?!"), !regex.contains("(?="), !regex.contains("(?<"),
              compiledRegex != nil
        else {
            return false
        }

        if let known = Rule.takingEveryLink[regex] {
            return known
        }

        let limit = TimeLimit()
        let answer = Rule.unrelatedLinks.allSatisfy { match($0, within: limit) == .yes }
        Rule.takingEveryLink[regex] = answer

        return answer
    }
}

private extension NSRegularExpression {
    // Outside the main actor, because Swift would check the actor on each call
    // of the closure, and there is one call for each character of the link.
    func search(_ link: String, within limit: Rule.TimeLimit) -> Rule.Match {
        var answer = Rule.Match.no
        var calls = 0

        enumerateMatches(
            in: link,
            options: [.reportProgress, .reportCompletion],
            range: NSRange(location: 0, length: link.utf16.count)
        ) { match, flags, stop in
            calls += 1

            if match != nil {
                answer = .yes
                stop.pointee = true
            } else if flags.contains(.internalError) || (calls.isMultiple(of: 16) && limit.isReached) {
                // An internal error means that the search ran out of memory.
                answer = .undecided
                stop.pointee = true
            }
        }

        return answer
    }
}

extension [Rule] {
    /// The first rule that takes the link. When the time runs out, it is the
    /// rule that was being checked, and the match is `.undecided`.
    @MainActor func firstMatch(for link: URL, within limit: Rule.TimeLimit) -> (rule: Rule, match: Rule.Match)? {
        for rule in self {
            let match = rule.match(link, within: limit)

            if match != .no {
                return (rule, match)
            }
        }

        return nil
    }
}

extension Rule {
    /// Whether this rule gets each link that the other rule matches. `true`
    /// only when that is certain: both have the same pattern, or this pattern is
    /// plain text and the other pattern contains it.
    @MainActor func takesEveryLink(of other: Rule) -> Bool {
        guard includesPorts(of: other) else {
            return false
        }

        return hasSamePattern(as: other)
            || (isPlainText && compiledRegex?.search(other.textInEveryMatch, within: TimeLimit()) == .yes)
    }

    /// Letter case doesn't matter in a match, but it can matter in the syntax,
    /// e.g. `\S` and `\s`, `[A-z]` and `[a-z]`, or a flag. Patterns with such
    /// syntax have to be equal.
    private func hasSamePattern(as other: Rule) -> Bool {
        regex == other.regex
            || (regex.lowercased() == other.regex.lowercased() && !regex.contains(/\[|(\\|\(\?[<\-]?)[A-Za-z]/))
    }

    private func includesPorts(of other: Rule) -> Bool {
        guard let port else {
            return true
        }

        guard let otherPort = other.port else {
            return false
        }

        return port <= otherPort && (other.portEnd ?? otherPort) <= (portEnd ?? port)
    }

    /// A dot is fine, with or without a backslash.
    private var isPlainText: Bool {
        !regex.isEmpty && !regex.replacing("\\.", with: "").contains { #"\^$*+?()[]{}|"#.contains($0) }
    }

    /// The text that no match of this pattern can do without. "•" stands for any
    /// character, and a line break for a part that can be missing or different.
    @MainActor private var textInEveryMatch: String {
        if let known = Rule.textsInEveryMatch[regex] {
            return known
        }

        let text = Rule.textInEveryMatch(of: regex)
        Rule.textsInEveryMatch[regex] = text

        return text
    }

    /// A text in a group, a class or an alternative doesn't count, and neither
    /// does a pattern with rare syntax, e.g. `\Q` or `(?x)`.
    private static func textInEveryMatch(of pattern: String) -> String {
        guard !pattern.contains(/\\[^dDwWsSbB\W_]|\(\?[^:=!<>]/) else {
            return ""
        }

        // "^" replaces what doesn't count.
        var rest = pattern
            .replacing(/\\[^.]/, with: "^")
            .replacing(/\\?\./) { $0.output == "." ? "•" : "." }
            .replacing(/\[[^\[\]]*\]/, with: "^")

        while let group = rest.firstRange(of: /\([^()]*\)/) {
            rest.replaceSubrange(group, with: "^")
        }

        // The character before "?", "*" or "{2}" is optional.
        rest = rest.replacing(/.(\?|\*|\{[^{}]*\})/, with: "^")

        // The dot of another pattern matches each character except a line break.
        return rest.contains(/[()\[\]{}|]/) ? "" : rest.replacing(/[\^$*+?]/, with: "\n")
    }
}

extension Rule {
    /// Gives every stored rule that lacks one a permanent id, working on the
    /// JSON itself so a rule this build can't read is kept as it was. Without
    /// a stored id each read invents a new one, and edits find no rule to
    /// change. A copy that somebody made in a settings file has the id of the
    /// first rule, and a delete would remove both rules, so the copy gets a new
    /// id. Returns `nil` when all ids are fine.
    static func addingMissingIDs(toStored json: String) -> String? {
        guard var rules = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [Any] else {
            return nil
        }

        var changed = false
        var used: Set<UUID> = []

        for index in rules.indices {
            guard var rule = rules[index] as? [String: Any] else {
                continue
            }

            if let id = (rule["id"] as? String).flatMap(UUID.init(uuidString:)), used.insert(id).inserted {
                continue
            }

            rule["id"] = UUID().uuidString
            rules[index] = rule
            changed = true
        }

        guard changed,
              let data = try? JSONSerialization.data(withJSONObject: rules),
              let migrated = String(data: data, encoding: .utf8)
        else {
            return nil
        }

        return migrated
    }

    /// The keys rules were stored under before they held several browsers.
    private enum LegacyCodingKeys: String, CodingKey {
        case app
        case profile
    }

    // Rules saved before port and isIncognito existed lack both keys, and
    // rules saved before targets existed hold a single app and profile instead.
    // A rule that fails here is dropped by Array+RawRepresentable.
    // Declared in an extension so the memberwise init stays.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        regex = try container.decode(String.self, forKey: .regex)

        if let targets = try container.decodeIfPresent([BrowserTarget].self, forKey: .targets) {
            self.targets = targets
        } else {
            // The single app and profile have the same keys as a target.
            targets = [try BrowserTarget(from: decoder)]
        }

        port = try container.decodeIfPresent(Int.self, forKey: .port)

        // A range that doesn't run upwards from port, say from a hand-edited
        // import, keeps the rule on its single port instead.
        if let port, let end = try container.decodeIfPresent(Int.self, forKey: .portEnd),
           port < end, end <= 65535 {
            portEnd = end
        }

        isIncognito = try container.decodeIfPresent(Bool.self, forKey: .isIncognito) ?? false
    }

    /// Also writes the single app and profile older builds require. Without
    /// them, one launch of an older Browserino fails to read any rule, starts
    /// with none, and saves that over the user's list.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(regex, forKey: .regex)
        try container.encode(targets, forKey: .targets)
        try container.encodeIfPresent(port, forKey: .port)
        try container.encodeIfPresent(portEnd, forKey: .portEnd)
        try container.encode(isIncognito, forKey: .isIncognito)

        // An older build drops the link when the app isn't installed. Safari as
        // the last resort, because a rule without an app is one an older build
        // can't read at all.
        let legacyTarget = targets.first(where: \.isInstalled)
            ?? targets.first
            ?? Rule.firstVisibleBrowser()
            ?? BrowserTarget(app: URL(fileURLWithPath: "/Applications/Safari.app"))
        var legacy = encoder.container(keyedBy: LegacyCodingKeys.self)
        try legacy.encode(legacyTarget.app, forKey: .app)
        try legacy.encodeIfPresent(legacyTarget.profile, forKey: .profile)
    }

    /// An older build has no picker state; the closest it can do is the first
    /// browser the picker would list.
    private static func firstVisibleBrowser() -> BrowserTarget? {
        let defaults = UserDefaults.standard
        let browsers = [BrowserTarget](rawValue: defaults.string(forKey: "browsers") ?? "") ?? []
        let hidden = [BrowserTarget](rawValue: defaults.string(forKey: "hiddenBrowsers") ?? "") ?? []

        return browsers.first { !hidden.contains($0) }
    }
}
