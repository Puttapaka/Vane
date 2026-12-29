// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import VaneCore

/// The saved curves: choose, rename the current one, add or remove.
struct SavedCurvesMenu: View {
    let controller: FanController
    let onClose: () -> Void
    @FocusState private var isNaming: Bool

    static func size(for controller: FanController) -> CGSize {
        CGSize(width: 214, height: CGFloat(controller.curves.count + 1) * 28 + 23)
    }

    var body: some View {
        let plate = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let size = Self.size(for: controller)
        VStack(spacing: 0) {
            ForEach(controller.curves) { curve in
                row(curve)
            }
            Skin.line.frame(height: 1).padding(.vertical, 5)
            Button {
                controller.addCurve()
                isNaming = true
            } label: {
                HStack { Text("New curve").padding(.leading, 12); Spacer() }
            }
            .buttonStyle(MenuRowStyle())
            .disabled(controller.curves.count >= SavedCurve.most)
            .opacity(controller.curves.count >= SavedCurve.most ? 0.45 : 1)
            .help("Starts as a copy of this curve")
        }
        .padding(6)
        .frame(width: size.width, height: size.height)
        .background(Skin.surface, in: plate)
        .overlay(plate.strokeBorder(Skin.line, lineWidth: 1))
        .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
        .background {
            Button("Close", action: onClose)
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Saved curves")
    }

    private func row(_ curve: SavedCurve) -> some View {
        let isActive = curve.id == controller.activeCurveID
        return HStack(spacing: 0) {
            if isActive {
                HStack(spacing: 9) {
                    Capsule().fill(Skin.ink).frame(width: 3, height: 13)
                    TextField("Name", text: Binding(
                        get: { curve.name },
                        set: { controller.renameCurve(curve.id, to: $0) }
                    ))
                    .textFieldStyle(.plain)
                    .font(.vane(13, .bold))
                    .foregroundStyle(Skin.ink)
                    .focused($isNaming)
                    .onSubmit(onClose)
                    .help("Click to rename")
                }
                .padding(.horizontal, 8)
                .frame(height: 28)
            } else {
                Button {
                    controller.chooseCurve(curve.id)
                    onClose()
                } label: {
                    HStack { Text(curve.name).padding(.leading, 12); Spacer() }
                }
                .buttonStyle(MenuRowStyle())
            }
            if controller.curves.count > 1 {
                Button { controller.removeCurve(curve.id) } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).frame(width: 24, height: 24)
                }
                .buttonStyle(QuietButtonStyle())
                .accessibilityLabel("Remove \(curve.name)")
                .help("Remove this curve")
            }
        }
        .lineLimit(1)
        .frame(height: 28)
    }
}
