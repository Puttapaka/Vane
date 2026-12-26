// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import AppKit
import UniformTypeIdentifiers
import VaneCore

/// Modes to use while certain apps are open.
struct AppRulesSection: View {
    @Bindable var controller: FanController
    let margin: CGFloat
    @State private var isAdding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(controller.appRules) { rule in
                row(rule)
                Divider().overlay(Skin.line).padding(.horizontal, margin)
            }
            if controller.appRules.isEmpty && !isAdding {
                Text("Choose a mode for an app, such as Boost for a video editor. Vane goes back to your mode when the app closes.")
                    .font(.vane(12))
                    .foregroundStyle(Skin.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, margin)
                    .padding(.bottom, 10)
            }
            if isAdding { picker } else { addButton }
        }
    }

    private var addButton: some View {
        Button { isAdding = true } label: {
            Text("Add an app").font(.vane(12, .semibold)).padding(.horizontal, 12).frame(height: 28)
        }
        .buttonStyle(ChipStyle(selected: false))
        .padding(.horizontal, margin)
        .padding(.vertical, 8)
    }

    private func row(_ rule: AppRule) -> some View {
        HStack(spacing: 5) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: rule.path))
                .resizable()
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
            Text(rule.name)
                .font(.vane(14, .semibold))
                .foregroundStyle(Skin.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.leading, 4)
            Spacer(minLength: 6)
            ForEach(FanMode.allCases) { mode in
                let selected = rule.mode == mode
                Button { change(rule, to: mode) } label: {
                    Text(mode.title).font(.vane(12, .semibold)).frame(width: 54, height: 26)
                }
                .buttonStyle(ChipStyle(selected: selected))
                .accessibilityLabel("\(mode.title) for \(rule.name)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Button { controller.appRules.removeAll { $0.id == rule.id } } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).frame(width: 22, height: 26)
            }
            .buttonStyle(QuietButtonStyle())
            .accessibilityLabel("Remove \(rule.name)")
            .help("Remove")
        }
        .padding(.leading, margin)
        .padding(.trailing, margin - 6)
        .frame(height: 44)
    }

    /// Open apps first, since the one wanted is usually among them.
    private var picker: some View {
        let known = Set(controller.appRules.map(\.id))
        let open = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .filter { $0.bundleURL != nil && !known.contains($0.bundleIdentifier ?? "") }
            .sorted { ($0.localizedName ?? "").localizedCompare($1.localizedName ?? "") == .orderedAscending }
        return VStack(alignment: .leading, spacing: 8) {
            Text("Choose an open app")
                .font(.vane(12))
                .foregroundStyle(Skin.inkSecondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 6), spacing: 6) {
                ForEach(open, id: \.processIdentifier) { app in
                    Button { add(app.bundleURL) } label: {
                        VStack(spacing: 3) {
                            Image(nsImage: app.icon ?? NSImage()).resizable().frame(width: 30, height: 30)
                            Text(app.localizedName ?? "").font(.vane(11)).foregroundStyle(Skin.ink).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 6) {
                Button(action: browse) {
                    Text("Another app").font(.vane(12, .semibold)).padding(.horizontal, 12).frame(height: 28)
                }
                .buttonStyle(ChipStyle(selected: false))
                Button { isAdding = false } label: {
                    Text("Cancel").font(.vane(12, .semibold)).padding(.horizontal, 12).frame(height: 28)
                }
                .buttonStyle(ChipStyle(selected: false))
            }
        }
        .padding(.horizontal, margin)
        .padding(.vertical, 8)
    }

    private func change(_ rule: AppRule, to mode: FanMode) {
        guard let index = controller.appRules.firstIndex(where: { $0.id == rule.id }) else { return }
        controller.appRules[index].mode = mode
    }

    private func browse() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.prompt = "Add"
        if panel.runModal() == .OK { add(panel.url) }
    }

    private func add(_ url: URL?) {
        isAdding = false
        guard let url, let id = Bundle(url: url)?.bundleIdentifier, id != Bundle.main.bundleIdentifier,
              !controller.appRules.contains(where: { $0.id == id }) else { return }
        let name = (FileManager.default.displayName(atPath: url.path) as NSString)
        controller.appRules.append(AppRule(
            id: id,
            name: name.pathExtension == "app" ? name.deletingPathExtension : name as String,
            path: url.path,
            mode: .boost
        ))
    }
}

/// A time of day, changed in steps of 30 minutes.
struct TimeStepper: View {
    let label: String
    @Binding var minute: Int

    var body: some View {
        HStack(spacing: 0) {
            step(-30, "minus")
            Text(QuietHours.text(minute))
                .font(.vane(13, .semibold))
                .monospacedDigit()
                .foregroundStyle(Skin.ink)
                .frame(width: 70)
            step(30, "plus")
        }
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Skin.line, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(QuietHours.text(minute))
        .accessibilityAdjustableAction { change($0 == .increment ? 30 : -30) }
    }

    private func step(_ amount: Int, _ symbol: String) -> some View {
        Button { change(amount) } label: {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).frame(width: 28, height: 28)
        }
        .buttonStyle(QuietButtonStyle())
        .buttonRepeatBehavior(.enabled)
    }

    private func change(_ amount: Int) {
        minute = (minute + amount + 1440) % 1440
    }
}
