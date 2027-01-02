//
//  CodeSyntaxHighlighter.swift
//  MizarKit
//
//  Source highlighting runs in `MizarCore` (`mizar-text`). The shell keeps the
//  public language and span types so views do not change shape.
//

import Foundation

/// A language the highlighter knows how to colour.
public enum CodeSyntaxLanguage: String, Sendable, Equatable, CaseIterable {
    case swift
    case rust
    case typescript
    case javascript
    case python
    case go
    case cFamily
    case java
    case kotlin
    case json
    case yaml
    case toml
    case shell
    case sql
    case html
    case css
    case markdown
    case diff
    case dockerfile
    case makefile
    case plain

    private static let core = CoreHandle()

    /// The name drawn in the preview subtitle and on a code block.
    public var displayName: String {
        Self.core.codeSyntaxLanguageDisplayName(language: rawValue)
    }

    /// The language of a file name, including extension-less names a cache must
    /// not lose (`Makefile`, `Dockerfile`) and dotfiles whose "extension" is
    /// the whole name (`.zshrc`).
    public static func detect(fileName: String) -> CodeSyntaxLanguage {
        CodeSyntaxLanguage(rawValue: core.codeSyntaxLanguageDetectFileName(fileName: fileName)) ?? .plain
    }

    /// The language of a Markdown fence info string (`swift`, `rs`, `c++`).
    public static func detect(languageHint: String?) -> CodeSyntaxLanguage {
        CodeSyntaxLanguage(rawValue: core.codeSyntaxLanguageDetectHint(languageHint: languageHint)) ?? .plain
    }
}

/// What a coloured span is.
public enum CodeTokenKind: String, Sendable, Equatable {
    case keyword
    case type
    case string
    case comment
    case number
    case attribute
    case function
    case property
    case tag
    case diffAddition
    case diffDeletion
    case diffHunk
}

/// One coloured range, in UTF-16 code units from the start of the source.
public struct CodeTokenSpan: Sendable, Equatable {
    public let kind: CodeTokenKind
    /// The first UTF-16 code unit of the span.
    public let utf16Location: Int
    /// How many UTF-16 code units the span covers.
    public let utf16Length: Int

    public init(kind: CodeTokenKind, utf16Location: Int, utf16Length: Int) {
        self.kind = kind
        self.utf16Location = utf16Location
        self.utf16Length = utf16Length
    }
}

/// A hand-written scanner executed in `MizarCore`.
public enum CodeSyntaxHighlighter {
    /// How many UTF-8 bytes of a file are coloured.
    public static let defaultHighlightByteLimit = 262_144

    private static let core = CoreHandle()

    private struct SpanJSON: Decodable {
        let kind: String
        let location: Int
        let length: Int
    }

    /// Colour `source` as `language`.
    public static func tokenize(
        _ source: String,
        language: CodeSyntaxLanguage,
        byteLimit: Int = defaultHighlightByteLimit,
    ) -> [CodeTokenSpan] {
        guard language != .plain, byteLimit > 0, !source.isEmpty else { return [] }
        let json = core.codeHighlightTokenizeJson(
            source: source,
            language: language.rawValue,
            byteLimit: UInt64(max(0, byteLimit)),
        )
        guard let data = json.data(using: .utf8),
              let spans = try? JSONDecoder().decode([SpanJSON].self, from: data) else {
            return []
        }
        return spans.compactMap { span in
            guard let kind = CodeTokenKind(rawValue: span.kind) else { return nil }
            return CodeTokenSpan(
                kind: kind,
                utf16Location: span.location,
                utf16Length: span.length,
            )
        }
    }
}
