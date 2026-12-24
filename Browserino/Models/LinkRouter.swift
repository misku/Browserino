//
//  LinkRouter.swift
//  Browserino
//

import Foundation

/// What the picker offers for a link.
struct PickerOffer: Equatable {
    /// Only these browsers, in this order. `nil` offers all browsers.
    var targets: [BrowserTarget]? = nil
    /// The Apps for the link, listed next to the browsers.
    var apps: [App] = []
    /// Return and a click open a private window. Shift does the opposite.
    var isIncognito = false
}

enum LinkDestination: Equatable {
    case browser(BrowserTarget, isIncognito: Bool)
    case app(App)
    case picker(PickerOffer)
}

/// The last link Browserino got, for "Check a link" in the Rules tab. A link can
/// be private, so it is only in memory and gone after a quit.
@MainActor
final class LastLink: ObservableObject {
    static let shared = LastLink()

    @Published var url: URL?
}

/// Decides where a link goes, from the settings it is given. Links are opened by
/// it, and "Check a link" shows its answer, so both always agree.
@MainActor
struct LinkRouter {
    let rules: [Rule]
    let browsers: [BrowserTarget]
    let apps: [App]
    let autoOpenApps: Bool
    let catchallTargets: [BrowserTarget]
    let catchallIncognito: Bool

    struct Route {
        /// The rule that takes the link, `nil` when no rule matches.
        let rule: Rule?
        let destination: LinkDestination
    }

    func route(for link: URL) -> Route {
        let rule = rules.first { $0.matches(link) }

        return Route(rule: rule, destination: destination(of: link, takenBy: rule))
    }

    private func destination(of link: URL, takenBy rule: Rule?) -> LinkDestination {
        let matchingApps = matchingApps(for: link)

        // The Apps auto-open step: an App bound to a host opens without the
        // picker when General allows it. An App with an empty host matches
        // every link and stays a picker entry. A rule with browsers goes first.
        if autoOpenApps, rule?.showsPicker ?? true,
           let app = matchingApps.first(where: { !$0.host.isEmpty }) {
            return .app(app)
        }

        let isIncognito = rule?.isIncognito ?? catchallIncognito
        let targets = installedInOrder(rule?.targets ?? catchallTargets)

        // With no browser chosen, or none of the chosen ones installed, the
        // picker offers everything. The link would otherwise go nowhere.
        if targets.isEmpty {
            return .picker(PickerOffer(apps: matchingApps, isIncognito: isIncognito))
        }

        // A rule's picker shows only its browsers. All Other Links adds the
        // Apps for the link, which would otherwise be unreachable.
        let offeredApps = rule == nil ? matchingApps : []

        if targets.count == 1 && offeredApps.isEmpty {
            return .browser(targets[0], isIncognito: isIncognito)
        }

        return .picker(PickerOffer(targets: targets, apps: offeredApps, isIncognito: isIncognito))
    }

    /// The Apps the picker lists for this link: installed, and not also a
    /// browser row.
    func matchingApps(for link: URL) -> [App] {
        apps.filter {
            link.matchesHost($0.host) && !browsers.contains($0.target) && Bundle(url: $0.app) != nil
        }
    }

    /// Installed targets, once each, in the Browsers tab order the picker uses.
    private func installedInOrder(_ targets: [BrowserTarget]) -> [BrowserTarget] {
        targets
            .withoutDuplicates
            .filter { Bundle(url: $0.app) != nil }
            .ordered(like: browsers)
    }
}

extension LinkRouter.Route {
    /// The answer of "Check a link", e.g. "The rule example.com takes it. Opens
    /// in Safari."
    @MainActor
    func summary(names: [String: String]) -> String {
        let taker = rule.map { "The rule \($0.title) takes it." } ?? "No rule matches."

        switch destination {
        case .app(let app):
            return "\(taker) The App \(app.target.displayName(using: names)) opens it."

        case .browser(let target, let isIncognito):
            let opens = rule == nil ? "All Other Links opens it in" : "Opens in"
            let isPrivate = isIncognito && BrowserUtil.privateArgument(for: target) != nil

            return "\(taker) \(opens) \(target.displayName(using: names))\(isPrivate ? " in a private window" : "")."

        case .picker(let offer):
            let shows = rule == nil ? "All Other Links shows" : "Shows"
            let browsers = switch offer.targets?.count {
            case nil: "all browsers"
            case 1: "1 browser"
            case let count?: "\(count) browsers"
            }
            let apps = switch offer.apps.count {
            case 0: ""
            case 1: " and the App \(offer.apps[0].target.displayName(using: names))"
            case let count: " and \(count) Apps"
            }

            return "\(taker) \(shows) the picker with \(browsers)\(apps)\(offer.isIncognito ? ", then opens in a private window" : "")."
        }
    }
}
