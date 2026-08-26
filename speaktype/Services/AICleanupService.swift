import Foundation

#if canImport(FoundationModels)
    import FoundationModels
#endif

/// Cleans up a finished transcript with Apple's on-device model, then enforces
/// in code the style rules a language model can't be trusted to hit every
/// single time: lowercase sentence openers, a lowercase pronoun "i", the "?"
/// and "!" it likes to swallow, and no line breaks it invented.
///
/// The model is only ever allowed to *remove* — fillers, stutters, false
/// starts — and `removesOnly` enforces that: any output containing a word the
/// transcript didn't have is discarded, so the pass can never put words in the
/// user's mouth. The instruction is a plain string in
/// `UserDefaults`, so it is fully customizable and persists across sessions;
/// `defaultPrompt` is what every new install (and the Reset button) starts from.
///
/// Everything here is best-effort. No Apple Intelligence, a model refusal, a
/// timeout, or a response that looks like commentary rather than a rewrite all
/// fall back to the original transcript — dictation never loses text to this.
enum AICleanup {
    static let enabledKey = "aiCleanupEnabled"
    static let promptKey = "aiCleanupPrompt"
    static let lowercaseFirstKey = "aiCleanupLowercaseFirst"

    /// The style instruction shipped by default. Editable in Settings.
    static let defaultPrompt = """
        You are cleaning up dictated speech so it reads like a message typed in \
        a group chat, not a memo. You may only DELETE words and change \
        punctuation or capitalization. You may never add, replace, reorder, \
        reword, answer, explain, or summarize anything.

        Delete:
        - Filler sounds: um, uh, erm, hmm, like, you know, I mean, sort of, \
        kind of, basically, actually, literally, right, so (when it is filler).
        - Stutters and repeated words: "the the meeting" becomes "the meeting".
        - False starts and abandoned phrases: "I was gonna, I wanted to ask" \
        becomes "I wanted to ask".
        - Stiff scaffolding that adds nothing: "please be advised that", \
        "I would like to say that", "just wanted to reach out and".

        Keep every other word exactly as it was spoken. Do not turn "I am" into \
        "I'm", do not swap words for synonyms, do not fix grammar, and never \
        make it sound more formal.

        Style of the result, this is what a text message looks like:
        - lowercase the first letter of every sentence, including "i".
        - no em dashes, no semicolons, no colons.
        - no trailing period at the very end of the message.
        - keep every other sentence boundary exactly where it was. A sentence \
        that ended in "?" still ends in "?". A sentence that ended in "." still \
        ends in "." unless it is the last one. Never run two sentences together.
        - keep commas and line breaks.

        Never change names, emails, URLs, numbers, code, or quoted text, and \
        leave acronyms in caps.

        Reply with the cleaned-up text and nothing else. No quotes, no preamble.
        """

    /// Default-on: an absent key counts as enabled.
    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    /// Default-on, and deliberately independent of `isEnabled`: the lowercase
    /// opening is a deterministic edit, so it still applies on Macs with no
    /// Apple Intelligence.
    static var lowercaseFirstEnabled: Bool {
        UserDefaults.standard.object(forKey: lowercaseFirstKey) as? Bool ?? true
    }

    /// The user's instruction, falling back to `defaultPrompt` when unset or
    /// blanked out in the editor.
    static var prompt: String {
        let saved = UserDefaults.standard.string(forKey: promptKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return saved.isEmpty ? defaultPrompt : saved
    }

    /// Whether the on-device model can actually run right now (macOS 26+,
    /// Apple Intelligence on, model downloaded, device supported).
    static var isAvailable: Bool {
        #if canImport(FoundationModels)
            if #available(macOS 26.0, *) {
                if case .available = SystemLanguageModel.default.availability { return true }
            }
        #endif
        return false
    }

    /// Human-readable reason the AI rewrite can't run, or `nil` when it can.
    static var unavailableReason: String? {
        #if canImport(FoundationModels)
            if #available(macOS 26.0, *) {
                switch SystemLanguageModel.default.availability {
                case .available:
                    return nil
                case .unavailable(.appleIntelligenceNotEnabled):
                    return "Turn on Apple Intelligence in System Settings to use AI cleanup."
                case .unavailable(.modelNotReady):
                    return "Apple Intelligence is still downloading its model."
                case .unavailable:
                    return "This Mac doesn't support Apple Intelligence."
                }
            }
        #endif
        return "AI cleanup needs macOS 26 or later."
    }

    /// Seconds to wait on the model before giving up and pasting the raw
    /// transcript. Dictation is a typing replacement: a hang is worse than a
    /// stiff sentence.
    private static let timeout: Duration = .seconds(12)

    /// Full pass: on-device rewrite (when enabled and available), then the
    /// deterministic repairs — put back any "?" or "!" the model dropped, undo
    /// any line break it invented, and lowercase the sentence openers and "i".
    static func apply(to text: String) async -> String {
        var result = text
        if isEnabled {
            result = restoreSentenceEnders(in: await rewrite(text), from: text)
            result = matchLineBreaks(in: result, from: text)
        }
        return lowercaseFirstEnabled ? lowercaseFirst(lowercasePronounI(result)) : result
    }

    /// Lowercase the pronoun "I" wherever it appears — "i'll be there in ten"
    /// rather than "I'll". A capital I mid-sentence is the last thing that
    /// still reads as typed-not-texted, and the word boundaries make it safe:
    /// the I inside a name or an acronym is never on its own.
    static func lowercasePronounI(_ text: String) -> String {
        guard
            let pattern = try? NSRegularExpression(pattern: "\\bI\\b")
        else { return text }
        return pattern.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "i")
    }

    /// The model rewrite on its own. Returns `text` unchanged on any failure.
    static func rewrite(_ text: String) async -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return text }

        #if canImport(FoundationModels)
            if #available(macOS 26.0, *), isAvailable {
                let request = """
                    \(prompt)

                    Text to rewrite:
                    \(trimmed)
                    """
                do {
                    let output = try await withTimeout(timeout) {
                        let session = LanguageModelSession()
                        return try await session.respond(to: request).content
                    }
                    return removesOnly(output, from: trimmed) ? output : text
                } catch {
                    print("⚠️ AI cleanup skipped: \(error.localizedDescription)")
                }
            }
        #endif
        return text
    }

    // MARK: - Deterministic edits

    /// Flatten line breaks the model invented.
    ///
    /// Asked for a chat-style message it sometimes splits sentences onto their
    /// own lines. In a chat box a newline is the send key, so an invented one
    /// fires off half a message. A dictation that already had line breaks keeps
    /// them; one that didn't never gains any.
    static func matchLineBreaks(in output: String, from input: String) -> String {
        guard !input.contains("\n"), output.contains("\n") else { return output }
        return
            output
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Put back any "?" or "!" the model deleted.
    ///
    /// The model strips terminal punctuation unpredictably — roughly one
    /// question in three comes back as a run-on ("can you send the deck i need
    /// it by 3"), which loses the tone *and* erases the sentence boundary
    /// `lowercaseFirst` keys off. No amount of prompt wording fixes it, so the
    /// rule lives here.
    ///
    /// This is only sound because `rewrite` is delete-only: the output words
    /// are a subsequence of the input words, so walking the two in step finds
    /// each surviving word's original neighbour. A period is deliberately not
    /// restored — the model's own handling of it is what you want here.
    static func restoreSentenceEnders(in output: String, from input: String) -> String {
        let sourceEnders = enders(in: input)
        guard !sourceEnders.isEmpty else { return output }

        var result = ""
        var sourceIndex = 0
        // A "?" or "!" owed to the word just emitted, held back so the
        // punctuation the model wrote there can be swallowed instead.
        var pending: Character?

        for piece in tokens(in: output) {
            switch piece.kind {
            case .word(let text):
                if let ender = pending {
                    result.append(ender)
                    pending = nil
                }
                result += piece.raw

                // Advance through the input until this same word turns up; the
                // gap is whatever the model deleted.
                let key = text.lowercased()
                while sourceIndex < sourceEnders.count, sourceEnders[sourceIndex].word != key {
                    sourceIndex += 1
                }
                guard sourceIndex < sourceEnders.count else { continue }
                pending = sourceEnders[sourceIndex].ender
                sourceIndex += 1

            case .other(let character):
                if let ender = pending {
                    result.append(ender)
                    pending = nil
                    // The model's own sentence punctuation is replaced, not
                    // stacked, so "deck." never becomes "deck?.".
                    if ".?!,;:".contains(character) { continue }
                }
                result += piece.raw
            }
        }
        if let ender = pending { result.append(ender) }
        return result
    }

    /// Every word in `text` paired with the "?" or "!" that immediately
    /// followed it, if any.
    private static func enders(in text: String) -> [(word: String, ender: Character?)] {
        var pairs: [(String, Character?)] = []
        var lastWasWord = false

        for piece in tokens(in: text) {
            switch piece.kind {
            case .word(let word):
                pairs.append((word.lowercased(), nil))
                lastWasWord = true
            case .other(let character):
                if lastWasWord, character == "?" || character == "!" {
                    pairs[pairs.count - 1].1 = character
                }
                if !character.isWhitespace, character != "\"", character != "'", character != ")" {
                    lastWasWord = false
                }
            }
        }
        return pairs.map { (word: $0.0, ender: $0.1) }
    }

    private enum TokenKind {
        case word(String)
        case other(Character)
    }

    private struct Token {
        let kind: TokenKind
        let raw: String
    }

    /// Split into words and the single characters between them, losing nothing,
    /// so the pieces can be concatenated back into the original string.
    private static func tokens(in text: String) -> [Token] {
        var pieces: [Token] = []
        var current = ""

        func flush() {
            if !current.isEmpty {
                pieces.append(Token(kind: .word(current), raw: current))
                current = ""
            }
        }

        for character in text {
            if character.isLetter || character.isNumber || character == "'" {
                current.append(character)
            } else {
                flush()
                pieces.append(Token(kind: .other(character), raw: String(character)))
            }
        }
        flush()
        return pieces
    }

    /// Lowercase the opening letter of *every* sentence, not just the first —
    /// a two-sentence dictation reads as formal the moment the second one
    /// starts with a capital. This is the guarantee behind the style: the model
    /// forgets the instruction sometimes, and on a Mac with no Apple
    /// Intelligence it never sees it at all, so the rule lives in code.
    ///
    /// A word is left alone when lowercasing would damage it: acronyms ("NASA
    /// is down"), emails, URLs, and identifiers. A lone "I" is not an acronym
    /// and does get lowercased — that's the point.
    static func lowercaseFirst(_ text: String) -> String {
        var result = ""
        var atSentenceStart = true

        for character in text {
            if atSentenceStart, character.isLetter {
                // The guard needs the whole word, and `result` already holds
                // everything before it, so measure forward from here.
                let word = text[text.index(text.startIndex, offsetBy: result.count)...]
                    .prefix(while: { !$0.isWhitespace })
                result.append(
                    shouldLowercase(word) ? Character(character.lowercased()) : character)
                atSentenceStart = false
            } else {
                result.append(character)
                if character.isLetter || character.isNumber {
                    atSentenceStart = false
                } else if ".!?\n".contains(character) {
                    atSentenceStart = true
                }
            }
        }
        return result
    }

    /// Whether a sentence-opening word is safe to lowercase. Edge punctuation
    /// is trimmed first so a sentence-final period ("Friday.") doesn't read as
    /// the dot in a domain name.
    private static func shouldLowercase(_ word: Substring) -> Bool {
        guard let first = word.first, first.isUppercase else { return false }
        let core = word.trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:\"'()"))
        if core.count > 1, core.allSatisfy({ !$0.isLowercase }) { return false }
        return !core.contains(where: { $0 == "@" || $0 == "." || $0 == "/" || $0.isNumber })
    }

    // MARK: - Guards

    /// The hard guarantee behind "only remove words": every word in the model's
    /// output must already appear in the input. A rewrite, a synonym, a
    /// contraction, or a chatty answer introduces a word that isn't there and
    /// gets thrown away in favour of the raw transcript.
    ///
    /// Comparison is case- and punctuation-insensitive, so the model stays free
    /// to fix capitalization and punctuation, which is not adding words.
    static func removesOnly(_ output: String, from input: String) -> Bool {
        let source = words(in: input)
        let result = words(in: output)
        // Removal only, so the output can never be longer than what was said.
        guard !result.isEmpty, result.count <= source.count else { return false }
        let vocabulary = Set(source)
        return result.allSatisfy(vocabulary.contains)
    }

    /// Tokens for comparison: lowercased, with edge punctuation trimmed. `@`
    /// and interior `.` survive so an email or URL stays a single token instead
    /// of fragmenting into pieces that look like new words.
    private static func words(in text: String) -> [String] {
        text.lowercased()
            .split { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "@" && $0 != "." }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".'")) }
            .filter { !$0.isEmpty }
    }

    /// Run `work`, throwing `CancellationError` if it outlasts `limit`.
    private static func withTimeout<T: Sendable>(
        _ limit: Duration,
        _ work: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: limit)
                throw CancellationError()
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else { throw CancellationError() }
            return result
        }
    }
}
