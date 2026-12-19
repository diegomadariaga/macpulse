import Foundation

/// Bloque estructurado resultante de analizar las notas de versión en Markdown.
public enum ReleaseNotesBlock: Sendable, Equatable {
    case heading(level: Int, text: String)
    case bulletItem(text: String, indentLevel: Int)
    case orderedItem(number: Int, text: String, indentLevel: Int)
    case paragraph(text: String)
}

/// Convierte las notas de un GitHub Release (Markdown, p. ej. release-please o manuales)
/// en bloques estructurados aptos para renderizarse de forma nativa en la UI.
public enum ReleaseNotesParser {
    public static func parse(_ rawNotes: String, releaseTag: String? = nil) -> [ReleaseNotesBlock] {
        let normalized =
            rawNotes
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let withoutComments = stripHTMLComments(from: normalized)
        let lines = withoutComments.components(separatedBy: "\n")
        let normalizedTag = normalizeVersionToken(releaseTag)

        var blocks: [ReleaseNotesBlock] = []
        var paragraphBuffer: [String] = []
        var hasSkippedVersionHeader = false

        func flushParagraph() {
            guard !paragraphBuffer.isEmpty else { return }
            let joined = paragraphBuffer.joined(separator: " ")
            blocks.append(.paragraph(text: cleanInlineMarkdown(joined)))
            paragraphBuffer.removeAll(keepingCapacity: true)
        }

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                flushParagraph()
                continue
            }

            if isHorizontalRule(trimmed) {
                flushParagraph()
                continue
            }

            if let (level, headingText) = parseHeading(trimmed) {
                flushParagraph()
                if !hasSkippedVersionHeader,
                    level <= 2,
                    isRedundantVersionHeading(headingText, normalizedTag: normalizedTag)
                {
                    hasSkippedVersionHeader = true
                    continue
                }
                let cleanedHeading = stripMarkdownLinks(in: headingText)
                if !cleanedHeading.isEmpty {
                    blocks.append(.heading(level: level, text: cleanedHeading))
                }
                continue
            }

            if let (indentLevel, itemText) = parseBulletItem(rawLine) {
                flushParagraph()
                let cleaned = cleanInlineMarkdown(itemText)
                if !cleaned.isEmpty {
                    blocks.append(.bulletItem(text: cleaned, indentLevel: indentLevel))
                }
                continue
            }

            if let (indentLevel, number, itemText) = parseOrderedItem(rawLine) {
                flushParagraph()
                let cleaned = cleanInlineMarkdown(itemText)
                if !cleaned.isEmpty {
                    blocks.append(.orderedItem(number: number, text: cleaned, indentLevel: indentLevel))
                }
                continue
            }

            paragraphBuffer.append(trimmed)
        }

        flushParagraph()
        return blocks
    }

    // MARK: - Helpers de parseo

    private static func stripHTMLComments(from text: String) -> String {
        guard text.contains("<!--") else { return text }
        var result = ""
        var searchStart = text.startIndex
        while let openRange = text.range(of: "<!--", range: searchStart..<text.endIndex) {
            result.append(contentsOf: text[searchStart..<openRange.lowerBound])
            if let closeRange = text.range(of: "-->", range: openRange.upperBound..<text.endIndex) {
                searchStart = closeRange.upperBound
            } else {
                searchStart = text.endIndex
                break
            }
        }
        if searchStart < text.endIndex {
            result.append(contentsOf: text[searchStart..<text.endIndex])
        }
        return result
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        let compact = trimmed.replacingOccurrences(of: " ", with: "")
        guard compact.count >= 3 else { return false }
        return compact.allSatisfy { $0 == "-" }
            || compact.allSatisfy { $0 == "*" }
            || compact.allSatisfy { $0 == "_" }
    }

    private static func parseHeading(_ trimmed: String) -> (Int, String)? {
        var hashes = 0
        for ch in trimmed {
            if ch == "#" {
                hashes += 1
            } else {
                break
            }
        }
        guard (1...6).contains(hashes) else { return nil }
        let afterHashes = trimmed.dropFirst(hashes)
        guard afterHashes.first == " " || afterHashes.first == "\t" else { return nil }
        var title = afterHashes.trimmingCharacters(in: .whitespaces)
        while title.hasSuffix("#") {
            title.removeLast()
        }
        title = title.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        return (hashes, title)
    }

    private static func parseBulletItem(_ rawLine: String) -> (Int, String)? {
        let (indentLevel, rest) = extractIndent(rawLine)
        guard let first = rest.first,
            first == "*" || first == "-" || first == "+" || first == "•"
        else {
            return nil
        }
        let afterMarker = rest.dropFirst()
        guard afterMarker.first == " " || afterMarker.first == "\t" else {
            return nil
        }
        let content = afterMarker.trimmingCharacters(in: .whitespaces)
        return (indentLevel, content)
    }

    private static func parseOrderedItem(_ rawLine: String) -> (Int, Int, String)? {
        let (indentLevel, rest) = extractIndent(rawLine)
        var digits = ""
        var idx = rest.startIndex
        while idx < rest.endIndex, rest[idx].isASCII, rest[idx].isNumber {
            digits.append(rest[idx])
            idx = rest.index(after: idx)
        }
        guard !digits.isEmpty,
            let number = Int(digits),
            idx < rest.endIndex,
            rest[idx] == "." || rest[idx] == ")"
        else {
            return nil
        }
        let afterPunct = rest.index(after: idx)
        guard afterPunct < rest.endIndex,
            rest[afterPunct] == " " || rest[afterPunct] == "\t"
        else {
            return nil
        }
        let content = rest[afterPunct...].trimmingCharacters(in: .whitespaces)
        return (indentLevel, number, content)
    }

    private static func extractIndent(_ rawLine: String) -> (Int, Substring) {
        var spaces = 0
        var idx = rawLine.startIndex
        while idx < rawLine.endIndex {
            let ch = rawLine[idx]
            if ch == " " {
                spaces += 1
            } else if ch == "\t" {
                spaces += 2
            } else {
                break
            }
            idx = rawLine.index(after: idx)
        }
        let indentLevel = min(spaces / 2, 3)
        return (indentLevel, rawLine[idx...])
    }

    private static func normalizeVersionToken(_ tag: String?) -> String? {
        guard var tag = tag?.trimmingCharacters(in: .whitespacesAndNewlines), !tag.isEmpty else {
            return nil
        }
        if tag.hasPrefix("v") || tag.hasPrefix("V") {
            tag.removeFirst()
        }
        return tag.lowercased()
    }

    private static func isRedundantVersionHeading(_ headingText: String, normalizedTag: String?) -> Bool {
        let plain = stripMarkdownLinks(in: headingText)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        if plain == "changelog" || plain == "novedades" || plain == "release notes" {
            return true
        }

        if let normalizedTag, !normalizedTag.isEmpty {
            // Ejemplos: "1.4.1 (2026-12-18)", "v1.4.1", "release v1.4.1", "macpulse v1.4.1"
            let strippedPrefix =
                plain
                .replacingOccurrences(of: "macpulse", with: "")
                .replacingOccurrences(of: "release", with: "")
                .replacingOccurrences(of: "versión", with: "")
                .replacingOccurrences(of: "version", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            if strippedPrefix == normalizedTag || strippedPrefix == "v\(normalizedTag)" {
                return true
            }
            if strippedPrefix.hasPrefix("\(normalizedTag) ") || strippedPrefix.hasPrefix("v\(normalizedTag) ") {
                return true
            }
            if strippedPrefix.hasPrefix("\(normalizedTag)(") || strippedPrefix.hasPrefix("v\(normalizedTag)(") {
                return true
            }
        }

        return false
    }

    /// Reemplaza enlaces Markdown `[texto](url)` por `texto`.
    private static func stripMarkdownLinks(in text: String) -> String {
        guard text.contains("[") && text.contains("](") else { return text }
        var output = ""
        var idx = text.startIndex

        while idx < text.endIndex {
            if text[idx] == "[",
                let closeBracket = text[idx...].firstIndex(of: "]")
            {
                let afterBracket = text.index(after: closeBracket)
                if afterBracket < text.endIndex,
                    text[afterBracket] == "(",
                    let closeParen = text[afterBracket...].firstIndex(of: ")")
                {
                    let labelStart = text.index(after: idx)
                    output.append(contentsOf: text[labelStart..<closeBracket])
                    idx = text.index(after: closeParen)
                    continue
                }
            }
            output.append(text[idx])
            idx = text.index(after: idx)
        }
        return output
    }

    /// Normaliza enlaces desnudos de comparación de GitHub para que se muestren compactos y clicables.
    private static func cleanInlineMarkdown(_ text: String) -> String {
        // Convertir URLs desnudas tipo `https://github.com/owner/repo/compare/v1.4.0...v1.4.1`
        // (que no estén ya dentro de un enlace Markdown `](url)`) en `[v1.4.0...v1.4.1](url)`.
        guard text.contains("https://github.com/") else { return text }
        let tokens = text.split(separator: " ", omittingEmptySubsequences: false)
        let mapped = tokens.map { token -> String in
            let s = String(token)
            guard s.hasPrefix("https://github.com/"), !s.contains("](") else {
                return s
            }
            let trimmedURL = s.trimmingCharacters(in: CharacterSet(charactersIn: ".,;)"))
            let trailing = String(s.dropFirst(trimmedURL.count))
            if let compareRange = trimmedURL.range(of: "/compare/") {
                let rangeLabel = String(trimmedURL[compareRange.upperBound...])
                if !rangeLabel.isEmpty {
                    return "[\(rangeLabel)](\(trimmedURL))\(trailing)"
                }
            }
            return "[\(trimmedURL)](\(trimmedURL))\(trailing)"
        }
        return mapped.joined(separator: " ")
    }
}
