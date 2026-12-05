// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing

/// Buttons never wrap: every Text in a Button's label, anywhere in the app's source, keeps to one line with
/// `.oneLineLabel()` (one line at full width) or `.lineLimit(1)` (rows that may shorten a long name). The shared
/// buttons (PrimaryButton, SecondaryButton and its menu label, TextButton) are checked the same way. Buttons with a
/// string title, `Button("Cancel") { }`, are drawn by the system in menus, dialogs and accessibility actions, where
/// titles are always one line.
@Suite struct ButtonLabelTests {
    static let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Ununu")

    static func swiftFiles() throws -> [URL] {
        let all = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        return all.filter { $0.pathExtension == "swift" }.sorted { $0.path < $1.path }
    }

    @Test func everyButtonLabelStaysOnOneLine() throws {
        var labels = 0
        var failures: [String] = []
        for file in try Self.swiftFiles() {
            let source = try String(contentsOf: file, encoding: .utf8)
            for label in ButtonLabels.labels(in: source) {
                labels += 1
                for text in ButtonLabels.unguardedTexts(in: label) {
                    failures.append("\(file.lastPathComponent): \(text)")
                }
            }
        }
        #expect(labels >= 15, "the scan found too few Button labels; is the parser still right?")
        #expect(failures.isEmpty, "Button labels that can wrap:\n\(failures.joined(separator: "\n"))")
    }

    @Test func theScanCatchesAWrappingLabel() {
        let bad = """
        Button(action: go) {
            Text("Review and clean")
                .font(.geist(size: 14))
        }
        """
        let good = """
        Button { go() } label: {
            HStack {
                Text("Review and clean")
                    .oneLineLabel()
                    .font(.geist(size: 14))
                Text(name).lineLimit(1)
            }
        }
        Button("Cancel", role: .cancel) {}
        """
        #expect(ButtonLabels.labels(in: bad).flatMap(ButtonLabels.unguardedTexts).count == 1)
        #expect(ButtonLabels.labels(in: good).count == 1)
        #expect(ButtonLabels.labels(in: good).flatMap(ButtonLabels.unguardedTexts).isEmpty)
        // Not Buttons: other types that end in Button, and the generic parameter.
        #expect(ButtonLabels.labels(in: "PrimaryButton(title: \"x\") { Text(\"y\") }\nlet b: Button").isEmpty)
    }
}

/// A small reader for Button labels in Swift source: enough for the app's own code, not a Swift parser.
enum ButtonLabels {
    /// The label of every `Button(action:) { … }`, `Button(…) { … }` and `Button { … } label: { … }`, without its
    /// braces. String-title buttons are left out.
    static func labels(in source: String) -> [String] {
        let chars = Array(source)
        var result: [String] = []
        var index = 0
        while let start = find("Button", in: chars, from: index) {
            index = start + 6
            // A whole word: not PrimaryButton, AddFolderButton or `Button.self`.
            if start > 0, chars[start - 1].isLetter || chars[start - 1].isNumber || chars[start - 1] == "_" { continue }
            var i = skipSpaces(chars, index)
            guard i < chars.count else { break }
            if chars[i] == "(" {
                let after = skipSpaces(chars, i + 1)
                if after < chars.count, chars[after] == "\"" { continue }  // Button("Title")
                guard let close = matching(chars, i, open: "(", close: ")") else { continue }
                i = skipSpaces(chars, close + 1)
                guard i < chars.count, chars[i] == "{", let end = matching(chars, i, open: "{", close: "}") else { continue }
                result.append(String(chars[(i + 1)..<end]))
                index = end
            } else if chars[i] == "{" {
                guard let actionEnd = matching(chars, i, open: "{", close: "}") else { continue }
                i = skipSpaces(chars, actionEnd + 1)
                guard String(chars[i..<min(chars.count, i + 6)]) == "label:" else { continue }
                i = skipSpaces(chars, i + 6)
                guard i < chars.count, chars[i] == "{", let end = matching(chars, i, open: "{", close: "}") else { continue }
                result.append(String(chars[(i + 1)..<end]))
                index = end
            }
        }
        return result
    }

    /// Each `Text(…)` in the label whose modifier chain has neither `.oneLineLabel()` nor `.lineLimit(1)`.
    static func unguardedTexts(in label: String) -> [String] {
        let chars = Array(label)
        var result: [String] = []
        var index = 0
        while let start = find("Text(", in: chars, from: index) {
            index = start + 5
            if start > 0, chars[start - 1].isLetter || chars[start - 1] == "." { continue }
            guard let close = matching(chars, start + 4, open: "(", close: ")") else { continue }
            // The chain: `.modifier(…)` calls straight after, across lines.
            var i = close + 1
            var chain = ""
            while true {
                let next = skipSpaces(chars, i, newlines: true)
                guard next < chars.count, chars[next] == "." else { break }
                var j = next + 1
                while j < chars.count, chars[j].isLetter || chars[j].isNumber { j += 1 }
                if j < chars.count, chars[j] == "(", let end = matching(chars, j, open: "(", close: ")") { j = end + 1 }
                chain += String(chars[next..<j])
                i = j
            }
            if !chain.contains(".oneLineLabel()") && !chain.contains(".lineLimit(1)") {
                result.append(String(chars[start...close]))
            }
        }
        return result
    }

    private static func find(_ word: String, in chars: [Character], from: Int) -> Int? {
        let target = Array(word)
        guard chars.count >= target.count, from <= chars.count - target.count else { return nil }
        for i in from...(chars.count - target.count) where chars[i] == target[0] {
            if Array(chars[i..<(i + target.count)]) == target { return i }
        }
        return nil
    }

    private static func skipSpaces(_ chars: [Character], _ from: Int, newlines: Bool = true) -> Int {
        var i = from
        while i < chars.count, chars[i] == " " || (newlines && chars[i].isNewline) { i += 1 }
        return i
    }

    /// The index of the bracket that closes the one at `start`, skipping string literals.
    private static func matching(_ chars: [Character], _ start: Int, open: Character, close: Character) -> Int? {
        var depth = 0
        var i = start
        var inString = false
        while i < chars.count {
            let c = chars[i]
            if inString {
                if c == "\\" { i += 2; continue }
                if c == "\"" { inString = false }
            } else if c == "\"" {
                inString = true
            } else if c == open {
                depth += 1
            } else if c == close {
                depth -= 1
                if depth == 0 { return i }
            }
            i += 1
        }
        return nil
    }
}
