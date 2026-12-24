//
//  AboutTab.swift
//  Browserino
//
//  Created by Aleksandr Strizhnev on 10.06.2024.
//

import SwiftUI

struct AboutTab: View {
    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
    }

    var body: some View {
        VStack(spacing: 12) {
            Spacer()

            Image(nsImage: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))
                .resizable()
                .frame(width: 96, height: 96)

            Text("Browserino")
                .font(.title2.weight(.semibold))

            Text("Version \(version)")
                .foregroundStyle(.secondary)

            Link("Updates and help on GitHub", destination: URL(string: "https://github.com/misku/Browserino")!)
                .help("Open this version's project page")

            // Markdown links, so that each part opens a different page.
            Text("A fork by [@misku](https://github.com/misku) of the [original Browserino](https://github.com/AlexStrNik/Browserino) by @AlexStrNik")
                .fixedSize()
                .help("@misku opens a GitHub profile, and original Browserino opens the original project page")

            Text("Thanks to @AlexStrNik, who created Browserino, and to @matijazezelj, @xplorick, @byt3m4st3r, @mihado, @ventz, @sayre4ux, @mihai97ionita, @webcoyote, @simonswine and others for contributions!")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 8)

            Spacer()
        }
        .frame(maxWidth: 360)
        .frame(maxWidth: .infinity)
        .padding(20)
    }
}

#Preview {
    AboutTab()
}
