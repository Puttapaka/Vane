// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import AppKit

/// The author credit shown to users. NOTICE.md requires every version to keep it visible.
enum Credit {
    static let author = "Puttapaka"
    static let url = URL(string: "https://github.com/Puttapaka")!
    static let summary = "Free and open source, by \(author)"
    static let detail = "If you paid for it, you can get the original for free."

    @MainActor
    static func showAboutPanel() {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.paragraphSpacing = 6
        let base: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style
        ]
        let text = NSMutableAttributedString(string: "\(summary).\n\(detail)\n", attributes: base)
        var link = base
        link[.link] = url
        text.append(NSAttributedString(string: "github.com/\(author)", attributes: link))
        text.append(NSAttributedString(string: "\nLicensed under the GNU GPL, version 3 or later. No warranty.", attributes: base))
        NSApp.orderFrontStandardAboutPanel(options: [.credits: text])
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// The credit at the bottom of Settings.
struct CreditFooter: View {
    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Credit.summary)
                    .foregroundStyle(Skin.ink)
                Text(Credit.detail)
                    .foregroundStyle(Skin.inkSecondary)
            }
            Spacer()
            Button("GitHub") { NSWorkspace.shared.open(Credit.url) }
                .buttonStyle(QuietButtonStyle(prominent: true))
                .accessibilityLabel("Open \(Credit.author) on GitHub")
                .help(Credit.url.absoluteString)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }
}
