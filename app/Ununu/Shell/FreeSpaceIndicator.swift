// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI

/// 24 segments for the data volume, used then free, and "83.2 GB free of 494.4 GB" below.
struct FreeSpaceIndicator: View {
    static let segments = 24
    let freeSpace: FreeSpace?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 2) {
                ForEach(0..<Self.segments, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(freeSpace?.isUsed(segment: index, of: Self.segments) == true ? Palette.used : Palette.free)
                }
            }
            .frame(height: 12)

            Text(freeSpace?.summary ?? " ")
                .font(.geist(size: 12))
                .foregroundStyle(Palette.secondary(on: .sidebar))
                .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(freeSpace.map { "\($0.freeText) free of \($0.totalText)" } ?? "Free space not read yet")
    }
}
