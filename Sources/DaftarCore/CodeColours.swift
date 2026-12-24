import Foundation
import JavaScriptCore

/// The colours of a whole code block, by the reader's own highlighter
/// (`web/src/code.js`: highlight.js) in JavaScriptCore, so a block looks the
/// same being written and being read. Not for two threads: a context is one.
public final class CodeColours {
    /// What a piece of code is; `reader.css` has a colour for each.
    public enum Role: String, CaseIterable, Sendable {
        case keyword, string, literal, comment, key, punctuation, deletion
    }

    public struct Span: Equatable, Sendable {
        public let role: Role
        /// UTF-16 offsets in the block.
        public let range: NSRange
    }

    /// The longest block coloured whole, in UTF-16 units: each key in it is
    /// a new run of the highlighter. A longer one is coloured a line at a
    /// time (`CodeTokens`).
    public static let longest = 8_000

    private struct Block: Hashable {
        let language: String
        let code: String
    }

    private let function: JSValue
    private var made: [Block: [Span]?] = [:]

    /// [script] is the bundle `editor-code.js`; nil when it does not run.
    public init?(script: String) {
        guard let context = JSContext() else { return nil }
        context.evaluateScript(script)
        guard let function = context.objectForKeyedSubscript("daftarCode"), !function.isUndefined else { return nil }
        self.function = function
    }

    /// The coloured pieces of [code] in order, or nil when no grammar knows [language].
    public func spans(in code: String, language: String) -> [Span]? {
        let block = Block(language: language.lowercased(), code: code)
        if let known = made[block] { return known }
        let found = read(block)
        if made.count >= 200 { made.removeAll() }
        made[block] = .some(found)
        return found
    }

    private func read(_ block: Block) -> [Span]? {
        guard let flat = function.call(withArguments: [block.code, block.language])?.toArray() else { return nil }
        let length = block.code.utf16.count
        return stride(from: 0, to: flat.count - flat.count % 3, by: 3).compactMap { at in
            guard let start = flat[at] as? Int, let count = flat[at + 1] as? Int, let role = (flat[at + 2] as? String).flatMap(Role.init),
                start >= 0, count > 0, start + count <= length
            else { return nil }
            return Span(role: role, range: NSRange(location: start, length: count))
        }
    }
}
