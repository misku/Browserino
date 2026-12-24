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

        guard let urlHost = self.host()?.lowercased() else { return false }
        let appHost = configuredHost.lowercased()
        return urlHost == appHost || urlHost.hasSuffix("." + appHost)
    }
}
