// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import AppKit
import VaneCore

/// The apps working hardest right now. Bars stay neutral, because colour only ever means temperature.
struct BusyAppsView: View {
    let apps: [BusyApp]

    var body: some View {
        let shown = apps.prefix(4)
        let most = max(100, shown.first?.percent ?? 0)
        VStack(spacing: 0) {
            if shown.isEmpty {
                Text("No app is working hard right now.")
                    .font(.vane(13))
                    .foregroundStyle(Skin.inkSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            ForEach(shown) { app in
                HStack(spacing: 10) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.id))
                        .resizable()
                        .frame(width: 18, height: 18)
                    Text(app.name)
                        .font(.vane(13, .semibold))
                        .foregroundStyle(Skin.ink)
                        .truncationMode(.middle)
                        .frame(width: 170, alignment: .leading)
                    GeometryReader { geo in
                        Capsule()
                            .fill(Skin.fin)
                            .frame(width: max(4, geo.size.width * app.percent / most), height: 7)
                            .frame(maxHeight: .infinity)
                    }
                    Text("\(Int(app.percent.rounded()))%")
                        .font(.vane(13, .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Skin.ink)
                        .frame(width: 52, alignment: .trailing)
                }
                .lineLimit(1)
                .frame(height: 23)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(app.name)
                .accessibilityValue("\(Int(app.percent.rounded())) percent")
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}
