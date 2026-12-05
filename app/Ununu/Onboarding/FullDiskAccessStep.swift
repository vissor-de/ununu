// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI
import UnunuScan

struct FullDiskAccessStep: View {
    let model: AppModel
    @State private var watcher = FullDiskAccessWatcher()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                OnboardingHeadline(lines: ["Allow Full", "Disk Access."])
                OnboardingParagraph(
                    text: "Without it, macOS hides some folders from Ununu and the numbers would be wrong. You can turn it off any time.",
                    maxWidth: 470)
            }

            Spacer(minLength: 0)

            stepsCard

            Spacer(minLength: 0)

            HStack(spacing: 16) {
                if watcher.reopenFailed {
                    HStack(spacing: 12) {
                        Text(FullDiskAccessWatcher.reopenFailedText)
                            .font(.geist(size: 14))
                            .foregroundStyle(Palette.secondary(on: .gradientWindow))
                            .fixedSize(horizontal: false, vertical: true)
                        SecondaryButton(title: "Quit") { watcher.quitAfterFailedReopen() }
                    }
                } else if watcher.showsReopenHint {
                    HStack(spacing: 12) {
                        Text("macOS may need Ununu to reopen to see the change")
                            .font(.geist(size: 14))
                            .foregroundStyle(Palette.secondary(on: .gradientWindow))
                        SecondaryButton(title: "Reopen Ununu") { Task { await watcher.reopen() } }
                    }
                } else {
                    HStack(spacing: 10) {
                        WaitingRing()
                        Text("Waiting for access. Ununu continues by itself.")
                            .font(.geist(size: 14))
                            .foregroundStyle(Palette.secondary(on: .gradientWindow))
                    }
                    .accessibilityElement(children: .combine)
                }
                Spacer(minLength: 0)
                TextButton(title: "Scan without it", backdrop: .gradientWindow) {
                    model.finishOnboarding(scanWithoutFullDiskAccess: true)
                }
            }
        }
        .task {
            // Live detection while this screen is visible; the stream ends when the view goes away.
            for await status in FullDiskAccess.updates() where status == .granted {
                model.finishOnboarding()
                break
            }
        }
        .onAppear { watcher.start() }
        .onDisappear { watcher.stop() }
    }

    /// Radius 18, 8 inset, two 64 high rows with a 1 pt line between them inset 12.
    private var stepsCard: some View {
        VStack(spacing: 0) {
            StepRow(number: 1, text: "Open Privacy and Security in System Settings") {
                SecondaryButton(title: "Open", icon: .externalLink,
                                accessibilityLabel: "Open Privacy and Security in System Settings") {
                    watcher.openSettings()
                }
            }
            Rectangle()
                .fill(Palette.separator)
                .frame(height: 1)
                .padding(.horizontal, 12)
            StepRow(number: 2, text: "Turn on Ununu in Full Disk Access") {
                AccessSwitchIllustration()
            }
        }
        .padding(8)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.separator, lineWidth: 1))
    }
}

private struct StepRow<Accessory: View>: View {
    let number: Int
    let text: String
    @ViewBuilder let accessory: Accessory

    var body: some View {
        HStack(spacing: 14) {
            Text("\(number)")
                .font(.geist(size: 15))
                .foregroundStyle(Palette.secondary(on: .gradientWindow))
                .frame(width: 16, alignment: .leading)
                .accessibilityHidden(true)
            Text(text)
                .font(.geist(size: 15))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel("Step \(number): \(text)")
            accessory
        }
        .padding(.horizontal, 12)
        .frame(height: 64)
    }
}

/// A picture of the System Settings row: symbol tile, "Ununu", switch shown on. Not a control.
private struct AccessSwitchIllustration: View {
    var body: some View {
        HStack(spacing: 10) {
            Image("UnunuSymbol", bundle: .main)
                .renderingMode(.template)
                .resizable()
                .frame(width: 14, height: 10)
                .foregroundStyle(Palette.window)
                .frame(width: 24, height: 24)
                .background(Palette.text, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text("Ununu")
                .font(.geist(size: 13, weight: .medium))
            Capsule()
                .fill(Palette.cleanable)
                .frame(width: 34, height: 20)
                .overlay(alignment: .trailing) {
                    Circle().fill(Color.white).frame(width: 16, height: 16).padding(2)
                }
        }
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .frame(height: 40)
        .background(Palette.selected, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Illustration: Ununu switched on in Full Disk Access")
    }
}
