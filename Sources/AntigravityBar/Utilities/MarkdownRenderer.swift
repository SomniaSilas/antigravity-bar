import AppKit
import SwiftUI

/// Renders full block-level Markdown: headings, bullet/numbered lists, blockquotes,
/// horizontal rules, fenced code blocks with copy button, and inline styling.
struct MarkdownContentView: View {
    let markdown: String

    private enum Block: Identifiable {
        case heading(id: Int, level: Int, text: String)
        case paragraph(id: Int, text: String)
        case bulletItem(id: Int, indent: Int, text: String)
        case orderedItem(id: Int, indent: Int, number: String, text: String)
        case blockquote(id: Int, text: String)
        case divider(id: Int)
        case code(id: Int, language: String, code: String)

        var id: Int {
            switch self {
            case .heading(let id, _, _),
                 .paragraph(let id, _),
                 .bulletItem(let id, _, _),
                 .orderedItem(let id, _, _, _),
                 .blockquote(let id, _),
                 .divider(let id),
                 .code(let id, _, _):
                return id
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(parseBlocks(markdown)) { block in
                switch block {
                case .heading(_, let level, let text):
                    inlineText(text)
                        .font(.system(size: headingSize(level), weight: .semibold))
                        .padding(.top, level <= 2 ? 6 : 3)
                        .fixedSize(horizontal: false, vertical: true)

                case .paragraph(_, let text):
                    inlineText(text)
                        .font(.system(size: 13))
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)

                case .bulletItem(_, let indent, let text):
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.secondary)
                        inlineText(text)
                            .font(.system(size: 13))
                            .lineSpacing(2.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, CGFloat(indent) * 14 + 4)

                case .orderedItem(_, let indent, let number, let text):
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(number).")
                            .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                        inlineText(text)
                            .font(.system(size: 13))
                            .lineSpacing(2.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, CGFloat(indent) * 14 + 4)

                case .blockquote(_, let text):
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Color.accentColor.opacity(0.6))
                            .frame(width: 3)
                        inlineText(text)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .lineSpacing(2.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 2)

                case .divider:
                    Divider()
                        .opacity(0.45)
                        .padding(.vertical, 4)

                case .code(_, let lang, let code):
                    CodeBlockView(language: lang, code: code)
                }
            }
        }
        .textSelection(.enabled)
    }

    private func headingSize(_ level: Int) -> CGFloat {
        switch level {
        case 1: return 17
        case 2: return 15.5
        case 3: return 14
        default: return 13
        }
    }

    @ViewBuilder
    private func inlineText(_ text: String) -> some View {
        if let attr = try? AttributedString(
            markdown: text,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        ) {
            Text(attr)
        } else {
            Text(text)
        }
    }

    private func parseBlocks(_ input: String) -> [Block] {
        var blocks: [Block] = []
        let lines = input.components(separatedBy: "\n")
        var nextId = 0

        var inCode = false
        var codeLang = ""
        var codeLines: [String] = []
        var paraLines: [String] = []
        var quoteLines: [String] = []

        func flushParagraph() {
            let joined = paraLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                blocks.append(.paragraph(id: nextId, text: joined))
                nextId += 1
            }
            paraLines.removeAll()
        }

        func flushQuote() {
            let joined = quoteLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                blocks.append(.blockquote(id: nextId, text: joined))
                nextId += 1
            }
            quoteLines.removeAll()
        }

        func flushCode() {
            blocks.append(.code(id: nextId, language: codeLang, code: codeLines.joined(separator: "\n")))
            nextId += 1
            codeLines.removeAll()
            codeLang = ""
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Fenced code block
            if trimmed.hasPrefix("```") {
                flushParagraph()
                flushQuote()
                if inCode {
                    flushCode()
                    inCode = false
                } else {
                    inCode = true
                    codeLang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                }
                continue
            }

            if inCode {
                codeLines.append(line)
                continue
            }

            // Empty line breaks paragraph / quote
            if trimmed.isEmpty {
                flushParagraph()
                flushQuote()
                continue
            }

            // Horizontal rule (---, ***, ___)
            if trimmed.count >= 3,
               (trimmed.allSatisfy({ $0 == "-" || $0 == " " }) && trimmed.filter({ $0 == "-" }).count >= 3) ||
               (trimmed.allSatisfy({ $0 == "*" || $0 == " " }) && trimmed.filter({ $0 == "*" }).count >= 3) ||
               (trimmed.allSatisfy({ $0 == "_" || $0 == " " }) && trimmed.filter({ $0 == "_" }).count >= 3) {
                flushParagraph()
                flushQuote()
                blocks.append(.divider(id: nextId))
                nextId += 1
                continue
            }

            // Heading (# to ######)
            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix(while: { $0 == "#" })
                if hashes.count <= 6 {
                    let rest = trimmed.dropFirst(hashes.count)
                    if rest.first == " " {
                        flushParagraph()
                        flushQuote()
                        blocks.append(.heading(id: nextId, level: hashes.count, text: String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)))
                        nextId += 1
                        continue
                    }
                }
            }

            // Blockquote (> ...)
            if trimmed.hasPrefix(">") {
                flushParagraph()
                let content = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                quoteLines.append(content)
                continue
            } else {
                flushQuote()
            }

            // Leading indentation for lists
            let leadingSpaces = line.prefix(while: { $0 == " " || $0 == "\t" }).count
            let indent = leadingSpaces / 2

            // Unordered list (- , * , + )
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                flushParagraph()
                let itemText = String(trimmed.dropFirst(2))
                blocks.append(.bulletItem(id: nextId, indent: indent, text: itemText))
                nextId += 1
                continue
            }

            // Ordered list (1. , 2. , ...)
            if let dotIdx = trimmed.firstIndex(of: "."),
               dotIdx > trimmed.startIndex,
               trimmed[..<dotIdx].allSatisfy({ $0.isNumber }) {
                let afterDot = trimmed.index(after: dotIdx)
                if afterDot < trimmed.endIndex, trimmed[afterDot] == " " {
                    flushParagraph()
                    let numStr = String(trimmed[..<dotIdx])
                    let itemText = String(trimmed[trimmed.index(after: afterDot)...])
                    blocks.append(.orderedItem(id: nextId, indent: indent, number: numStr, text: itemText))
                    nextId += 1
                    continue
                }
            }

            paraLines.append(line)
        }

        if inCode {
            flushCode()
        } else {
            flushParagraph()
            flushQuote()
        }

        return blocks
    }
}

private struct CodeBlockView: View {
    let language: String
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        copied = false
                    }
                } label: {
                    Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.06))

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 12, design: .monospaced))
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.primary.opacity(0.1), lineWidth: 0.75)
        )
    }
}
