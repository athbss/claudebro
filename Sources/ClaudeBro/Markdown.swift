import AppKit
import Foundation

/// Minimal, dependency-free Markdown → NSAttributedString renderer.
///
/// Every paragraph gets `baseWritingDirection = .natural`, so Hebrew paragraphs
/// lay out right-to-left and English ones left-to-right inside the same message.
enum Markdown {
    static let bodyFont = NSFont.systemFont(ofSize: 13)
    static let monoFont = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)

    /// Unicode bidi isolates. Wrapping LTR runs (paths, code, URLs) in these
    /// stops them from being torn apart when they sit inside a Hebrew sentence.
    private static let isolateStart = "\u{2066}"  // LEFT-TO-RIGHT ISOLATE
    private static let isolateEnd = "\u{2069}"    // POP DIRECTIONAL ISOLATE

    static func render(_ source: String) -> NSAttributedString {
        let output = NSMutableAttributedString()
        var lines = source.components(separatedBy: .newlines)[...]

        while let line = lines.first {
            lines = lines.dropFirst()

            if let fence = fenceInfo(line) {
                var code: [String] = []
                while let next = lines.first, fenceInfo(next) == nil {
                    code.append(next)
                    lines = lines.dropFirst()
                }
                if lines.first != nil { lines = lines.dropFirst() }  // closing fence
                append(codeBlock: code.joined(separator: "\n"), language: fence, to: output)
                continue
            }

            append(line: line, to: output)
        }

        trimTrailingNewline(output)
        return output
    }

    // MARK: - Blocks

    private static func fenceInfo(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("```") else { return nil }
        return String(trimmed.dropFirst(3))
    }

    private static func append(line: String, to output: NSMutableAttributedString) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)

        if trimmed.isEmpty {
            output.append(NSAttributedString(string: "\n"))
            return
        }

        if let level = headingLevel(trimmed) {
            let text = String(trimmed.dropFirst(level)).trimmingCharacters(in: .whitespaces)
            let size: CGFloat = level == 1 ? 16 : (level == 2 ? 14.5 : 13.5)
            let font = NSFont.systemFont(ofSize: size, weight: .semibold)
            output.append(inline(text, font: font, paragraph: paragraphStyle(spacingBefore: 6)))
            output.append(NSAttributedString(string: "\n"))
            return
        }

        if trimmed.hasPrefix("> ") {
            let text = String(trimmed.dropFirst(2))
            let style = paragraphStyle(headIndent: 12, firstLineIndent: 12)
            let quoted = NSMutableAttributedString(
                attributedString: inline(text, font: bodyFont, paragraph: style))
            quoted.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor,
                                range: NSRange(location: 0, length: quoted.length))
            output.append(quoted)
            output.append(NSAttributedString(string: "\n"))
            return
        }

        if let (marker, rest) = listItem(trimmed) {
            let style = paragraphStyle(headIndent: 18, firstLineIndent: 4)
            output.append(inline("\(marker)\t\(rest)", font: bodyFont, paragraph: style))
            output.append(NSAttributedString(string: "\n"))
            return
        }

        output.append(inline(line, font: bodyFont, paragraph: paragraphStyle()))
        output.append(NSAttributedString(string: "\n"))
    }

    private static func headingLevel(_ trimmed: String) -> Int? {
        let hashes = trimmed.prefix(while: { $0 == "#" }).count
        guard (1...4).contains(hashes), trimmed.dropFirst(hashes).hasPrefix(" ") else { return nil }
        return hashes
    }

    private static func listItem(_ trimmed: String) -> (String, String)? {
        for bullet in ["- ", "* ", "• "] where trimmed.hasPrefix(bullet) {
            return ("•", String(trimmed.dropFirst(bullet.count)))
        }
        let digits = trimmed.prefix(while: \.isNumber)
        if !digits.isEmpty, trimmed.dropFirst(digits.count).hasPrefix(". ") {
            return ("\(digits).", String(trimmed.dropFirst(digits.count + 2)))
        }
        return nil
    }

    private static func append(codeBlock code: String, language: String,
                               to output: NSMutableAttributedString) {
        // No line/paragraph spacing inside the block, so the background reads as
        // one continuous slab instead of separate stripes per line.
        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = .leftToRight  // code is never RTL
        style.alignment = .left
        style.lineSpacing = 0
        style.paragraphSpacing = 0
        style.paragraphSpacingBefore = 0
        style.headIndent = 10
        style.firstLineHeadIndent = 10
        style.lineHeightMultiple = 1.25

        let block = NSMutableAttributedString(string: code + "\n", attributes: [
            .font: monoFont,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style,
            .backgroundColor: NSColor.textColor.withAlphaComponent(0.06),
        ])
        output.append(block)
    }

    // MARK: - Inline

    /// Applies bold / italic / inline-code / link styling via Foundation's
    /// Markdown parser, then converts presentation intents into real fonts.
    /// Isolates `@file/paths`, bare URLs and `~/…` so bidi reordering keeps them
    /// intact inside Hebrew text.
    private static func isolateLTRTokens(_ text: String) -> String {
        let pattern = #"(?<![\w])((?:@|~/|https?://)[^\s`]*[^\s`.,;:!?)\]])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }

        let ns = text as NSString
        return regex.stringByReplacingMatches(
            in: text,
            range: NSRange(location: 0, length: ns.length),
            withTemplate: isolateStart + "$1" + isolateEnd
        )
    }

    private static func inline(_ rawText: String, font: NSFont,
                               paragraph: NSParagraphStyle) -> NSAttributedString {
        let text = isolateLTRTokens(rawText)
        let parsed = (try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(text)

        let result = NSMutableAttributedString()
        for run in parsed.runs {
            var piece = String(parsed[run.range].characters)
            if run.inlinePresentationIntent?.contains(.code) == true {
                piece = isolateStart + piece + isolateEnd
            }
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: paragraph,
            ]

            if let intent = run.inlinePresentationIntent {
                var traits: NSFontTraitMask = []
                if intent.contains(.stronglyEmphasized) { traits.insert(.boldFontMask) }
                if intent.contains(.emphasized) { traits.insert(.italicFontMask) }
                if !traits.isEmpty {
                    attributes[.font] = NSFontManager.shared.convert(font, toHaveTrait: traits)
                }
                if intent.contains(.code) {
                    attributes[.font] = NSFont.monospacedSystemFont(ofSize: font.pointSize - 1,
                                                                    weight: .regular)
                    attributes[.backgroundColor] = NSColor.textColor.withAlphaComponent(0.08)
                }
            }

            if let link = run.link {
                attributes[.link] = link
                attributes[.foregroundColor] = NSColor.linkColor
                attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }

            result.append(NSAttributedString(string: piece, attributes: attributes))
        }
        return result
    }

    // MARK: - Helpers

    private static func paragraphStyle(headIndent: CGFloat = 0,
                                       firstLineIndent: CGFloat = 0,
                                       spacingBefore: CGFloat = 0,
                                       spacingAfter: CGFloat = 2) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = .natural
        style.alignment = .natural
        style.lineSpacing = 1.5
        style.headIndent = headIndent
        style.firstLineHeadIndent = firstLineIndent
        style.paragraphSpacingBefore = spacingBefore
        style.paragraphSpacing = spacingAfter
        style.tabStops = [NSTextTab(textAlignment: .natural, location: 18)]
        return style
    }

    private static func trimTrailingNewline(_ string: NSMutableAttributedString) {
        while string.string.hasSuffix("\n") {
            string.deleteCharacters(in: NSRange(location: string.length - 1, length: 1))
        }
    }
}
