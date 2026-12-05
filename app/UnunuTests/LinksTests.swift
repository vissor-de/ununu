// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing

// Links is the one source of every URL the app opens or reads.

@Suite struct LinksTests {
    @Test func sourceCodeIsTheRepository() {
        #expect(Links.sourceCode.absoluteString == "https://github.com/vissor-de/ununu")
        #expect(Links.website.absoluteString == "https://ununu.app")
    }

    @Test func everyWebLinkIsAValidHTTPSURL() {
        for url in Links.shown + [Links.rulesBase] {
            #expect(url.scheme == "https", "\(url)")
            #expect(url.host?.isEmpty == false, "\(url)")
            #expect(URL(string: url.absoluteString) == url)
        }
        #expect(Links.shown.contains(Links.sourceCode), "About shows the source code link")
        // The one link that is not a web page: System Settings, Full Disk Access.
        #expect(Links.fullDiskAccessSettings.scheme == "x-apple.systempreferences")
    }
}
