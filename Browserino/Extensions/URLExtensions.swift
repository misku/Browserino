//
//  URLExtensions.swift
//  Browserino
//
//  Created by Claude Code on 05.01.2026.
//

import Foundation

extension URL {
    /// The host, with the port when the link has one, e.g. "localhost:3000".
    var hostWithPort: String? {
        guard let host = host() else {
            return nil
        }

        return port.map { "\(host):\($0)" } ?? host
    }

    func matchesHost(_ configuredHost: String) -> Bool {
        if configuredHost.isEmpty {
            return true
        }

        guard let urlHost = self.host(percentEncoded: false)?.comparableHost else { return false }
        let appHost = configuredHost.comparableHost
        return urlHost == appHost || urlHost.hasSuffix("." + appHost)
    }
}

private extension String {
    /// Browsers open the same site for github.com, GitHub.com and github.com.
    /// with a dot at the end.
    var comparableHost: String {
        let host = lowercased()
        return host.hasSuffix(".") ? String(host.dropLast()) : host
    }
}
