// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI

/// The Tabler icons in Assets.xcassets/Icons (outline, template images with vector data). Names are the Tabler names.
enum IconName: String, Sendable {
    case layoutGrid = "layout-grid"
    case trash
    case chartTreemap = "chart-treemap"
    case fileDescription = "file-description"
    case history
    case refresh
    case settings
    case zoomScan = "zoom-scan"
    case shieldCheck = "shield-check"
    case lock
    case externalLink = "external-link"
    case arrowLeft = "arrow-left"
    case alertCircle = "alert-circle"
    case alertTriangle = "alert-triangle"
    case chevronDown = "chevron-down"
    case chevronRight = "chevron-right"
    // Categories (stroke 1.5, as in Overview.html)
    case code
    case download
    case appWindow = "app-window"
    case sparkles
    case package
    case brush
    case world
    case deviceDesktop = "device-desktop"
    // Large files types (stroke 1.5, as in Large.html)
    case movie
    case music
    case photo
    case disc
    case fileZip = "file-zip"
    case file
    // Settings (tabs and folders 1.6, x and plus 1.75, as in Settings.html)
    case listCheck = "list-check"
    case infoCircle = "info-circle"
    case folder
    case x
    case plus
    // The tidy state (Overview.html): the white check in the 56 pt circle (stroke 2.4) and in the 20 pt row circle
    // (stroke 3). Both are Tabler's check.
    case check
    case checkSmall = "check-small"
}

/// A Tabler icon at `size` points, colored by `foregroundStyle`.
///
/// Each asset keeps the stroke width the design draws it with on its 24 unit grid (1.6; refresh, external-link, arrow-left, alert-circle, alert-triangle, chevron-down and chevron-right 1.75; category and Large files type icons 1.5; Settings list-check, info-circle and folder 1.6, x and plus 1.75; check 2.4 and check-small 3). The vector
/// scales as a whole, so at any size the stroke weighs the same relative to the icon as in design/source.
struct Icon: View {
    let name: IconName
    var size: CGFloat = 20

    var body: some View {
        Image(name.rawValue, bundle: .main)
            .renderingMode(.template)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
