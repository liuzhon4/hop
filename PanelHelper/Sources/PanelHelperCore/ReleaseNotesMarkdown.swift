import Foundation

public enum ReleaseNotesBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case bullet(String)
    case numbered(index: Int, text: String)
    case quote(String)
    case codeBlock(String)
    case divider
}

public enum ReleaseNotesMarkdown {
    public static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text)) ?? AttributedString(text)
    }

    public static func blocks(from markdown: String) -> [ReleaseNotesBlock] {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var blocks: [ReleaseNotesBlock] = []
        var paragraphLines: [String] = []
        var codeLines: [String] = []
        var insideCodeBlock = false

        func flushParagraph() {
            guard !paragraphLines.isEmpty else { return }
            blocks.append(.paragraph(paragraphLines.joined(separator: " ")))
            paragraphLines.removeAll()
        }

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)

            if line.hasPrefix("```") {
                if insideCodeBlock {
                    blocks.append(.codeBlock(codeLines.joined(separator: "\n")))
                    codeLines.removeAll()
                    insideCodeBlock = false
                } else {
                    flushParagraph()
                    insideCodeBlock = true
                }
                continue
            }

            if insideCodeBlock {
                codeLines.append(rawLine)
                continue
            }

            if line.isEmpty {
                flushParagraph()
                continue
            }

            if let heading = parseHeading(line) {
                flushParagraph()
                blocks.append(heading)
                continue
            }

            if isDivider(line) {
                flushParagraph()
                blocks.append(.divider)
                continue
            }

            if let bullet = parseBullet(line) {
                flushParagraph()
                blocks.append(.bullet(bullet))
                continue
            }

            if let numbered = parseNumbered(line) {
                flushParagraph()
                blocks.append(.numbered(index: numbered.index, text: numbered.text))
                continue
            }

            if line.hasPrefix(">") {
                flushParagraph()
                let quote = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                if !quote.isEmpty {
                    blocks.append(.quote(quote))
                }
                continue
            }

            paragraphLines.append(line)
        }

        if insideCodeBlock {
            blocks.append(.codeBlock(codeLines.joined(separator: "\n")))
        } else {
            flushParagraph()
        }
        return blocks
    }

    public static func plainText(from markdown: String) -> String {
        blocks(from: markdown).compactMap { block in
            switch block {
            case .heading(_, let text), .paragraph(let text), .quote(let text):
                return String(inline(text).characters)
            case .bullet(let text):
                return "• " + String(inline(text).characters)
            case .numbered(let index, let text):
                return "\(index). " + String(inline(text).characters)
            case .codeBlock(let code):
                return code
            case .divider:
                return nil
            }
        }.joined(separator: "\n")
    }

    private static func parseHeading(_ line: String) -> ReleaseNotesBlock? {
        let level = line.prefix { $0 == "#" }.count
        guard (1...3).contains(level) else { return nil }
        let remainder = line.dropFirst(level)
        guard remainder.first == " " else { return nil }
        let text = remainder.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return .heading(level: level, text: text)
    }

    private static func parseBullet(_ line: String) -> String? {
        for prefix in ["- ", "* ", "+ "] where line.hasPrefix(prefix) {
            let text = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : text
        }
        return nil
    }

    private static func parseNumbered(_ line: String) -> (index: Int, text: String)? {
        let characters = Array(line)
        var position = 0
        while position < characters.count, characters[position].isNumber {
            position += 1
        }
        guard position > 0,
              position + 1 < characters.count,
              characters[position] == "." || characters[position] == ")",
              characters[position + 1].isWhitespace,
              let index = Int(String(characters[..<position])) else {
            return nil
        }
        let text = String(characters[(position + 2)...]).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : (index, text)
    }

    private static func isDivider(_ line: String) -> Bool {
        let compact = line.filter { !$0.isWhitespace }
        guard compact.count >= 3, Set(compact).count == 1, let marker = compact.first else {
            return false
        }
        return marker == "-" || marker == "*" || marker == "_"
    }
}

public enum ReleaseNotesLinkPolicy {
    public static func isAllowed(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "github.com",
              url.port == nil || url.port == 443 else {
            return false
        }
        let path = url.path
        return path == "/liuzhon4/hop" || path.hasPrefix("/liuzhon4/hop/")
    }
}
