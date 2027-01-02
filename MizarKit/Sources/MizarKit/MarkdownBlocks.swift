//
//  MarkdownBlocks.swift
//  MizarKit
//
//  The Markdown block parser runs in `MizarCore` (`mizar-text`). The shell keeps
//  the public block model so the conversation view keeps its shapes.
//

import Foundation

/// How one table column lines up, from the separator row.
public enum MarkdownTableAlignment: Sendable, Equatable {
    case leading
    case center
    case trailing
}

/// A GFM table: a header row, body rows, and one alignment per column.
public struct MarkdownTable: Sendable, Equatable {
    public let header: [String]
    public let rows: [[String]]
    public let alignments: [MarkdownTableAlignment]

    public init(header: [String], rows: [[String]], alignments: [MarkdownTableAlignment]) {
        self.header = header
        self.rows = rows
        self.alignments = alignments
    }

    /// The alignment of one column, defaulting to leading when the separator
    /// named fewer columns than the header has.
    public func alignment(at column: Int) -> MarkdownTableAlignment {
        guard column >= 0, column < alignments.count else { return .leading }
        return alignments[column]
    }
}

/// One item of a list.
public struct MarkdownListItem: Sendable, Equatable {
    /// What to draw in front: `•` for a bullet, `1.` for an ordered item.
    public let marker: String
    /// Leading spaces in the source, for nesting.
    public let indent: Int
    /// The item's text, without its marker.
    public let text: String

    public init(marker: String, indent: Int, text: String) {
        self.marker = marker
        self.indent = indent
        self.text = text
    }
}

/// One block of a message.
public enum MarkdownBlock: Sendable, Equatable {
    /// Prose. Lines are joined with `\n`.
    case paragraph(String)
    /// A heading, with its level as written (`#` is 1).
    case heading(level: Int, text: String)
    /// Consecutive list items.
    case list([MarkdownListItem])
    /// A block quote, its lines joined with `\n`.
    case quote(String)
    /// A fenced code block. An unterminated fence runs to the end of the text.
    case code(language: String?, text: String)
    /// A GFM table.
    case table(MarkdownTable)
    /// A horizontal rule.
    case divider
    /// An image the model wrote on its own line.
    case image(alt: String?, path: String)
}

/// The block parser behind the conversation screen.
public enum MarkdownBlocks {
    private static let core = CoreHandle()

    private struct ListItemJSON: Decodable {
        let marker: String
        let indent: Int
        let text: String
    }

    private struct TableJSON: Decodable {
        let header: [String]
        let rows: [[String]]
        let alignments: [String]
    }

    private struct BlockJSON: Decodable {
        let kind: String
        let text: String?
        let level: Int?
        let items: [ListItemJSON]?
        let language: String?
        let table: TableJSON?
        let alt: String?
        let path: String?
    }

    private struct ImageReferenceJSON: Decodable {
        let alt: String?
        let destination: String
        let length: Int
    }

    /// Cut a message into the blocks it draws.
    public static func parse(_ source: String) -> [MarkdownBlock] {
        let json = core.markdownParseJson(source: source)
        return decodeBlocks(json) ?? []
    }

    static func decodeBlocks(_ json: String) -> [MarkdownBlock]? {
        guard let data = json.data(using: .utf8),
              let items = try? JSONDecoder().decode([BlockJSON].self, from: data) else {
            return nil
        }
        return items.compactMap { item in
            switch item.kind {
            case "paragraph":
                return .paragraph(item.text ?? "")
            case "heading":
                return .heading(level: item.level ?? 1, text: item.text ?? "")
            case "list":
                return .list((item.items ?? []).map {
                    MarkdownListItem(marker: $0.marker, indent: $0.indent, text: $0.text)
                })
            case "quote":
                return .quote(item.text ?? "")
            case "code":
                return .code(language: item.language, text: item.text ?? "")
            case "table":
                guard let table = item.table else { return nil }
                let alignments = table.alignments.map { raw -> MarkdownTableAlignment in
                    switch raw {
                    case "center": return .center
                    case "trailing": return .trailing
                    default: return .leading
                    }
                }
                return .table(MarkdownTable(
                    header: table.header,
                    rows: table.rows,
                    alignments: alignments,
                ))
            case "divider":
                return .divider
            case "image":
                return .image(alt: item.alt, path: item.path ?? "")
            default:
                return nil
            }
        }
    }
}

public extension MarkdownBlocks {
    /// One image reference, as written.
    struct ImageReference: Sendable, Equatable {
        public let alt: String?
        public let destination: String

        public init(alt: String?, destination: String) {
            self.alt = alt
            self.destination = destination
        }
    }

    /// Read one image reference off the front of a string.
    static func imageReference(at source: String) -> (reference: ImageReference, length: Int)? {
        let json = CoreHandle().markdownImageReferenceJson(source: source)
        guard json != "null", let data = json.data(using: .utf8),
              let parsed = try? JSONDecoder().decode(ImageReferenceJSON.self, from: data) else {
            return nil
        }
        return (
            reference: ImageReference(alt: parsed.alt, destination: parsed.destination),
            length: parsed.length,
        )
    }

    /// Every image reference a paragraph is made of, when it is made of nothing else.
    static func images(in lines: [String]) -> [MarkdownBlock]? {
        let json = CoreHandle().markdownImagesJson(lines: lines)
        guard json != "null" else { return nil }
        return decodeBlocks(json)
    }
}
