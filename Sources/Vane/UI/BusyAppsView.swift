// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import AppKit
import VaneCore

/// The apps working hardest right now. Bars stay neutral, because colour means temperature.
struct BusyAppsView: View {
    let apps: [BusyApp]

    var body: some View {
        let shown = apps.prefix(8)
        let most = max(100, shown.first?.percent ?? 0)
        VStack(spacing: 0) {
            if shown.isEmpty {
                Text("No app is working hard right now.")
                    .font(.vane(14))
                    .foregroundStyle(Skin.inkSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            ForEach(shown) { app in
                HStack(spacing: 12) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.id))
                        .resizable()
                        .frame(width: 28, height: 28)
                    Text(app.name)
                        .font(.vane(15, .medium))
                        .foregroundStyle(Skin.ink)
                        .truncationMode(.middle)
                        .frame(width: 170, alignment: .leading)
                    GeometryReader { geo in
                        Capsule()
                            .fill(Skin.ink)
                            .frame(width: max(4, geo.size.width * app.percent / most), height: 6)
                            .frame(maxHeight: .infinity)
                    }
                    Text("\(Int(app.percent.rounded()))%")
                        .font(.vane(15, .medium))
                        .monospacedDigit()
                        .foregroundStyle(Skin.ink)
                        .frame(width: 52, alignment: .trailing)
                }
                .lineLimit(1)
                .frame(height: 46)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(app.name)
                .accessibilityValue("\(Int(app.percent.rounded())) percent")
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}
