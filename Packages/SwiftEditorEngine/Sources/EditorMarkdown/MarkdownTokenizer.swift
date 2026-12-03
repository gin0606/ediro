import EditorEngine
import Foundation

/// The Markdown constructs `MarkdownTokenizer` recognizes.
public enum MarkdownTokenKind: Hashable, Sendable {
    case heading(level: Int)
    case strong
    case emphasis
    case strikethrough
    case inlineCode
    case codeBlock
    case link
    case listMarker
    /// The `[ ]` or `[x]` of a task list item, after its list marker.
    case taskMarker
    case blockquote
    case thematicBreak
    /// An http or https URL that can be opened: a link destination, the inside of an
    /// autolink, or a URL written in plain text.
    case url

    /// Every kind, headings of each level included.
    public static let allCases: [MarkdownTokenKind] =
        (1...6).map { .heading(level: $0) } + [.strong, .emphasis, .strikethrough, .inlineCode, .codeBlock, .link, .listMarker, .taskMarker,
                                               .blockquote, .thematicBreak, .url]

    /// The kind string of a `HighlightToken` or `LineToken`.
    public var kind: String {
        switch self {
        case .heading: "heading"
        case .strong: "strong"
        case .emphasis: "emphasis"
        case .strikethrough: "strikethrough"
        case .inlineCode: "inlineCode"
        case .codeBlock: "codeBlock"
        case .link: "link"
        case .listMarker: "listMarker"
        case .taskMarker: "taskMarker"
        case .blockquote: "blockquote"
        case .thematicBreak: "thematicBreak"
        case .url: "url"
        }
    }
    /// A heading carries its level as the modifier `level1` to `level6`.
    public var modifiers: [String] {
        if case .heading(let level) = self { return ["level\(level)"] }
        return []
    }
    public init?(kind: String, modifiers: [String]) {
        switch kind {
        case "heading":
            guard modifiers.count == 1, modifiers[0].hasPrefix("level"),
                  let level = Int(modifiers[0].dropFirst(5)), (1...6).contains(level) else { return nil }
            self = .heading(level: level); return
        case "strong": self = .strong
        case "emphasis": self = .emphasis
        case "strikethrough": self = .strikethrough
        case "inlineCode": self = .inlineCode
        case "codeBlock": self = .codeBlock
        case "link": self = .link
        case "listMarker": self = .listMarker
        case "taskMarker": self = .taskMarker
        case "blockquote": self = .blockquote
        case "thematicBreak": self = .thematicBreak
        case "url": self = .url
        default: return nil
        }
        guard modifiers.isEmpty else { return nil }
    }
    public init?(_ token: HighlightToken) { self.init(kind: token.kind, modifiers: token.modifiers) }
}

/// Tokenizes the Markdown constructs that help reading a draft, line by line. It does not
/// follow CommonMark beyond them.
///
/// Besides LF, the characters a regular expression treats as ending a line (VT, FF, CR,
/// NEL, U+2028 and U+2029) start a new line here too, as they do in the editor's display.
///
/// A line starting with a fence, a run of three or more backticks or tildes after any
/// number of spaces and tabs, opens a fenced code block. The next line starting with a
/// fence of the same character at least as long closes it, as in CommonMark. A fence right
/// after a list marker, as in `- ```js`, opens a block too: the marker keeps its
/// `listMarker` token and the block's token starts at the fence. A backtick fence with a
/// backtick after it on its line opens no block, as in CommonMark, and the line is text. An
/// unclosed block runs to the end of the document, as in CommonMark. Inside a block each
/// line is one `codeBlock` token including its line break, so the whole block, empty lines
/// included, shares one style; the closing line's token covers the line up to the end of
/// its fence only, and the rest of that line is tokenized as usual. Lines indented by four
/// spaces without a fence are not code.
///
/// Outside code blocks a line starts with at most one line-start construct: a heading, a
/// blockquote or a thematic break, whose token covers the whole line, or a list marker. A
/// blockquote holds more of them after its `>`, as below.
///
/// - A heading's `#`s start the line.
/// - A thematic break is a line of three or more of one of `-`, `*` and `_` and blanks
///   only, as `***` or `- - -`. It comes before a list marker, so `- - -` is no list item.
///   Right after a paragraph line, a single run of hyphens such as `---` is none, as
///   CommonMark makes it the underline of a heading, which is not recognized. A paragraph
///   line is a line that is not blank and is neither a fence's nor a code block's and holds
///   none of these constructs; whether the line before is one is part of the state.
/// - `[ ]` or `[x]` right after a list marker, followed by a blank, is a task list item's
///   `taskMarker`, unless the marker's number has digits other than ASCII ones.
/// - After a blockquote's `>` comes a heading, a list marker with a task marker after it,
///   or a nested blockquote holding the same, each token starting at its marker. A thematic
///   break or a fence is not recognized there.
///
/// The text after the markers, unless a fence opens a block there, or the whole line
/// without one, holds inline constructs, which never span lines.
/// They are recognized in CommonMark's order of precedence:
///
/// 1. A backslash before ASCII punctuation makes that character literal.
/// 2. Inline code, from a run of backticks to the next run of the same length, makes the
///    characters inside literal. A run without one is literal itself.
/// 3. An autolink `<scheme:…>` makes the characters inside literal. It has no token of its
///    own; one with an http or https scheme holds a `url` token.
/// 4. A link `[label](destination "title")`: the label may contain balanced brackets but no
///    link; the destination either has no spaces or controls and only balanced parentheses
///    or is enclosed in `<…>`; the title is optional.
/// 5. Strong `**text**` or `__text__`, emphasis `*text*` or `_text_` and strikethrough
///    `~~text~~`, whose text neither starts nor ends with whitespace and whose markers are
///    not part of a longer run of their character. A marker pairs with the nearest run of its
///    character before it that may still open, so `**a *b* c**` has only the emphasis. A
///    single `~` is text, and `~~` before whitespace opens none, so `~~a ~~ b~~` is one
///    strikethrough. `*` and `~` do not look at the letters around their markers, so
///    markers between Japanese characters count, but `_` is no opening marker right after
///    a Unicode letter or number, with any marks after it, nor a closing one right before a
///    letter, mark or number, as in `snake_case` or `日本語_強調_日本語`.
///    Underscores inside a URL of the text outside the constructs above, link labels
///    included, are no markers, except those among the `?`, `!`, `.`, `,`, `:`, `*`, `_`,
///    `~`, `'`, `"` and `)` closing no `(` ending the URL, which GitHub leaves out of an
///    autolink; they may close a construct around the URL but open none. Neither are those
///    of a link the detector finds at a scheme that is no URL, as one too long for it to
///    see whole or one starting before the scheme. Once a pair is made, the runs of other
///    characters between its markers no longer open, so `**a ~~b** c~~` has only the
///    strong, as in CommonMark. A pair never spans the boundary of inline code, an
///    autolink or a link.
///
/// A `url` token marks an http or https URL that can be opened, wherever it is:
///
/// - A link destination starting with `http://` or `https://`, in any case; inside the
///   brackets when enclosed in `<…>`. Never the label.
/// - The inside of an autolink with such a scheme, unless it is in a link label.
/// - A URL in plain text: the text of a span outside inline code, autolinks, links (labels
///   included), the markers of strong, emphasis and strikethrough, and line-start markers,
///   which includes the text inside strong, emphasis, strikethrough, headings and
///   blockquotes. `NSDataDetector` finds links in each such span, and only those written
///   starting with `http://` or `https://` count, so `www.example.com` or an email address
///   does not. A URL never extends beyond its span, and the detector's result is taken as
///   it is: in
///   `https://en.wikipedia.org/wiki/M*A*S*H` the URL ends at `M`, where the emphasis starts.
///
/// The detector sees a window around each `http` of a span rather than the whole span,
/// since distant text changes its results and a long line would take too long. The
/// package README's Line tokenization section describes the window. Results are cached by
/// window text. Each line also has the detector see the windows it would have in any other
/// state it could start in, without their tokens, so when a fence opens or closes and
/// the lines after it change state, their windows are cached already, even in a draft
/// opened inside an unclosed code block. Text in a code block thus costs as much to
/// tokenize as the same text outside one.
///
/// Tokens nest without crossing one another, and come in order of their start, an
/// enclosing token before the tokens inside it.
public struct MarkdownTokenizer: LineTokenizer {
    public enum State: Hashable, Sendable {
        /// Outside code blocks, after a line other than a paragraph line.
        case text
        /// Outside code blocks, right after a paragraph line, where `---` is no thematic
        /// break.
        case paragraph
        /// Inside a fenced code block, which a fence of the same marker at least `length`
        /// characters long closes.
        case codeBlock(marker: FenceMarker, length: Int)
    }

    /// The character a fence is a run of.
    public enum FenceMarker: Hashable, Sendable {
        case backtick
        case tilde
    }

    let detector = URLDetector()

    public init() {}

    public var initialState: State { .text }

    public func tokenize(_ line: String, startingIn state: State) -> LineTokenization<State> {
        let units = Array(line.utf16)
        var length = units.count
        if length > 0, units[length - 1] == newline {
            length -= 1
            if length > 0, units[length - 1] == carriageReturn { length -= 1 }
        }
        var scanner = Scanner(units: units, length: length, detector: detector)
        // Scans each line as it would be in the other state, for its URLs only. Whether the
        // line before is a paragraph line changes only lines of hyphens, which hold no URL.
        var other = Scanner(units: units, length: length, detector: detector)
        var state = state
        var start = 0
        while true {
            let end = scanner.lineEnd(from: start)
            let breakEnd = end < length ? end + 1 : units.count
            let fence = scanner.fence(in: start..<end)
            switch (state, fence) {
            case (.text, let fence?) where scanner.opens(fence, before: end),
                 (.paragraph, let fence?) where scanner.opens(fence, before: end):
                if breakEnd > start { scanner.add(start..<breakEnd, .codeBlock) }
                other.inline(fence.end..<end)
                state = .codeBlock(marker: fence.marker, length: fence.length)
            case (.text, let fence), (.paragraph, let fence):
                switch scanner.text(start..<end, afterParagraph: state == .paragraph) {
                case .paragraph: state = .paragraph
                case .other: state = .text
                case .fence(let codeStart, let fence):
                    scanner.add(codeStart..<breakEnd, .codeBlock)
                    state = .codeBlock(marker: fence.marker, length: fence.length)
                }
                // A fence that cannot open a block can still close one.
                if let fence { other.inline(fence.end..<end) }
            case (.codeBlock(let marker, let openLength), let fence?) where fence.marker == marker && fence.length >= openLength:
                scanner.add(start..<fence.end, .codeBlock)
                scanner.inline(fence.end..<end)
                state = .text
                // In text the line is text when its fence cannot open a block.
                if !scanner.opens(fence, before: end) { other.text(start..<end, afterParagraph: false) }
            case (.codeBlock, let fence):
                if breakEnd > start { scanner.add(start..<breakEnd, .codeBlock) }
                // In another code block a fence would close it; in text it opens one, or the
                // line is text when it cannot.
                if let fence { other.inline(fence.end..<end) }
                if fence.map({ !scanner.opens($0, before: end) }) ?? true { other.text(start..<end, afterParagraph: false) }
            }
            guard end < length else { break }
            start = end + 1
        }
        return LineTokenization(tokens: scanner.sortedTokens(), endState: state)
    }
}

private let newline: UInt16 = 0x0A
private let carriageReturn: UInt16 = 0x0D
private let backtick: UInt16 = 0x60
private let tilde: UInt16 = 0x7E
private let asterisk: UInt16 = 0x2A
private let hyphen: UInt16 = 0x2D
private let underscore: UInt16 = 0x5F
private let greaterThan: UInt16 = 0x3E
private let backslash: UInt16 = 0x5C
private let space: UInt16 = 0x20
private let tab: UInt16 = 0x09
/// `?`, `!`, `.`, `,`, `:`, `*`, `_`, `~`, `'` and `"`, which GitHub leaves out of the end of an
/// autolink.
private let trailingPunctuation: Set<UInt16> = [0x3F, 0x21, 0x2E, 0x2C, 0x3A, asterisk, underscore, tilde, 0x27, 0x22]

/// Whether a backslash before `unit` escapes it.
private func isASCIIPunctuation(_ unit: UInt16) -> Bool {
    (0x21...0x2F).contains(unit) || (0x3A...0x40).contains(unit) || (0x5B...0x60).contains(unit)
        || (0x7B...0x7E).contains(unit)
}

/// The end of an autolink `<scheme:…>` starting at `start`: a scheme of 2 to 32 ASCII
/// letters, digits, `+`, `.` or `-` starting with a letter, then characters other than
/// spaces, controls, `<` and `>`.
private func autolinkEnd(in units: [UInt16], from start: Int, before end: Int) -> Int? {
    func isLetter(_ unit: UInt16) -> Bool { (0x41...0x5A).contains(unit) || (0x61...0x7A).contains(unit) }
    var index = start + 1
    guard index < end, isLetter(units[index]) else { return nil }
    index += 1
    while index < end, isLetter(units[index]) || (0x30...0x39).contains(units[index]) || [0x2B, 0x2E, 0x2D].contains(units[index]) {
        index += 1
    }
    guard (2...32).contains(index - start - 1), index < end, units[index] == 0x3A else { return nil }
    index += 1
    while index < end {
        switch units[index] {
        case 0x3E: return index + 1
        case 0...0x20, 0x7F, 0x3C: return nil
        default: index += 1
        }
    }
    return nil
}

/// Whether `line` of `units` is a thematic break: three or more of one of `-`, `*` and `_`,
/// with blanks allowed before, between and after them. Right after a paragraph line, a
/// single run of hyphens is none, as CommonMark makes it the underline of a heading.
private func isThematicBreak(_ units: [UInt16], _ line: Range<Int>, afterParagraph: Bool) -> Bool {
    let blanks = units[line].prefix { $0 == space || $0 == tab }.count
    let first = line.lowerBound + blanks
    guard first < line.upperBound else { return false }
    let mark = units[first]
    guard mark == hyphen || mark == asterisk || mark == underscore,
          units[first..<line.upperBound].allSatisfy({ $0 == mark || $0 == space || $0 == tab }) else { return false }
    var last = line.upperBound - 1
    while units[last] != mark { last -= 1 }
    let marks = units[first...last]
    guard marks.count(where: { $0 == mark }) >= 3 else { return false }
    return !(afterParagraph && mark == hyphen && marks.allSatisfy { $0 == mark })
}

extension MarkdownTokenizer {
    /// Whether `line`, a line without its line break, is a thematic break outside code
    /// blocks and blockquotes, by the rule its tokens follow. The line before is taken to be
    /// no paragraph line, which matters only for a single run of hyphens such as `---`.
    public static func isThematicBreak(_ line: some StringProtocol) -> Bool {
        let units = Array(line.utf16)
        return EditorMarkdown.isThematicBreak(units, 0..<units.count, afterParagraph: false)
    }

    /// The address a `url` token stands for, from the token at `range` of `line`, a line
    /// without its line break. `inLinkDestination` tells whether a `link` token encloses
    /// the token.
    ///
    /// A token covers the text as written, so its backslash escapes are resolved, as
    /// CommonMark does in link destinations and in plain text: `\_` stands for `_`. A
    /// backslash ending the token that escapes the character after it is dropped too; the
    /// detector ends a URL in plain text before an escaped `.` or `)` but not before the
    /// backslash. Inside an autolink backslashes are literal, as in CommonMark. Entity
    /// references such as `&amp;` stay as written, since the tokenizer recognizes none.
    public static func address(ofURLTokenAt range: Range<Int>, in line: String, inLinkDestination: Bool) -> String {
        let units = Array(line.utf16)
        let token = Array(units[range])
        func escaped(_ index: Int) -> Bool {
            var start = index
            while start > 0, units[start - 1] == backslash { start -= 1 }
            return (index - start) % 2 == 1
        }
        let autolink = !inLinkDestination && range.lowerBound > 0 && units[range.lowerBound - 1] == 0x3C
            && autolinkEnd(in: units, from: range.lowerBound - 1, before: units.count) == range.upperBound + 1
            && !escaped(range.lowerBound - 1)
        if autolink { return String(decoding: token, as: UTF16.self) }
        var address: [UInt16] = []
        var index = 0
        while index < token.count {
            if token[index] == backslash {
                let next = index + 1 < token.count ? token[index + 1]
                    : range.upperBound < units.count ? units[range.upperBound] : nil
                if let next, isASCIIPunctuation(next) {
                    if index + 1 < token.count { address.append(next) }
                    index += 2
                    continue
                }
            }
            address.append(token[index])
            index += 1
        }
        return String(decoding: address, as: UTF16.self)
    }
}

/// Finds the constructs of the lines within one line of the document.
private struct Scanner {
    let units: [UInt16]
    /// The end of the content, before its line break.
    let length: Int
    let detector: URLDetector
    private var tokens: [LineToken] = []

    init(units: [UInt16], length: Int, detector: URLDetector) {
        self.units = units; self.length = length; self.detector = detector
    }

    mutating func add(_ range: Range<Int>, _ kind: MarkdownTokenKind) {
        tokens.append(LineToken(range: range, kind: kind.kind, modifiers: kind.modifiers))
    }

    /// The tokens by their start, a token before the tokens it encloses.
    func sortedTokens() -> [LineToken] {
        tokens.sorted {
            $0.range.lowerBound != $1.range.lowerBound
                ? $0.range.lowerBound < $1.range.lowerBound : $0.range.upperBound > $1.range.upperBound
        }
    }

    /// The end of the line starting at `start`: the first character other than LF that ends
    /// a line, or the end of the content.
    func lineEnd(from start: Int) -> Int {
        units[start..<length].firstIndex { unit in
            switch unit {
            case 0x0B, 0x0C, 0x0D, 0x85, 0x2028, 0x2029: true
            default: false
            }
        } ?? length
    }

    private func isBlank(_ index: Int, before end: Int) -> Bool {
        index < end && (units[index] == space || units[index] == tab)
    }
    private func skipBlanks(from index: Int, before end: Int) -> Int {
        var index = index
        while isBlank(index, before: end) { index += 1 }
        return index
    }
    /// Whether a backslash at `index` escapes the next character.
    func isEscape(_ index: Int, before end: Int) -> Bool {
        units[index] == backslash && index + 1 < end && isASCIIPunctuation(units[index + 1])
    }

    typealias Fence = (marker: MarkdownTokenizer.FenceMarker, length: Int, end: Int)

    /// The fence at the start of `line`: blanks, then a run of three or more backticks or
    /// tildes. `end` is where the run ends.
    func fence(in line: Range<Int>) -> Fence? {
        let start = skipBlanks(from: line.lowerBound, before: line.upperBound)
        guard start < line.upperBound else { return nil }
        let unit = units[start]
        let marker: MarkdownTokenizer.FenceMarker
        switch unit {
        case backtick: marker = .backtick
        case tilde: marker = .tilde
        default: return nil
        }
        var end = start
        while end < line.upperBound, units[end] == unit { end += 1 }
        return end - start >= 3 ? (marker, end - start, end) : nil
    }

    /// Whether `fence`, which a line ending at `end` starts with, can open a block: as in
    /// CommonMark, a backtick fence cannot when a backtick follows it on the line.
    func opens(_ fence: Fence, before end: Int) -> Bool {
        fence.marker == .tilde || !units[fence.end..<end].contains(backtick)
    }

    /// What a line of text is, as the line after it sees it.
    enum TextLine {
        /// A line that is none of the others: not blank, and without a heading, a
        /// blockquote, a thematic break or a list marker.
        case paragraph
        case other
        /// A list item whose marker a fence follows, which opens a block starting at `start`.
        case fence(start: Int, Fence)
    }

    /// One line of text, `line` excluding its line break. `afterParagraph` tells whether the
    /// line before is a paragraph line. When a fence follows the line's list marker, leaves
    /// the code block's token to the caller.
    @discardableResult
    mutating func text(_ line: Range<Int>, afterParagraph: Bool) -> TextLine {
        let start = line.lowerBound, end = line.upperBound
        if let hashes = headingMarkerEnd(at: start, before: end) {
            add(line, .heading(level: hashes - start))
            inline(hashes..<end)
            return .other
        }
        let first = skipBlanks(from: start, before: end)
        guard first < end else { return .other }
        if units[first] == greaterThan {
            add(line, .blockquote)
            quoted((first + 1)..<end)
            return .other
        }
        if isThematicBreak(units, line, afterParagraph: afterParagraph) {
            add(line, .thematicBreak)
            return .other
        }
        if let marker = listMarkerEnd(in: line) {
            add(start..<marker, .listMarker)
            if let fence = fence(in: marker..<end), opens(fence, before: end) { return .fence(start: marker, fence) }
            inline(taskMarkerEnd(at: marker, after: first, before: end)..<end)
            return .other
        }
        inline(line)
        return .paragraph
    }

    /// The text of a blockquote after its `>`: a heading, a list marker with a task marker
    /// after it, or a nested blockquote holding the same, then inline constructs. A thematic
    /// break or a fence is not recognized there, so a line of one is text. The token of each
    /// construct starts at its marker.
    private mutating func quoted(_ span: Range<Int>) {
        let end = span.upperBound
        var content = span.lowerBound
        var first = skipBlanks(from: content, before: end)
        // A loop rather than recursion, as a line may hold thousands of `>`.
        while first < end, units[first] == greaterThan {
            add(first..<end, .blockquote)
            content = first + 1
            first = skipBlanks(from: content, before: end)
        }
        if let hashes = headingMarkerEnd(at: first, before: end) {
            add(first..<end, .heading(level: hashes - first))
            inline(hashes..<end)
        } else if !isThematicBreak(units, content..<end, afterParagraph: false), let marker = listMarkerEnd(in: content..<end) {
            add(first..<marker, .listMarker)
            inline(taskMarkerEnd(at: marker, after: first, before: end)..<end)
        } else {
            inline(content..<end)
        }
    }

    /// The end of the `#`s of a heading's marker at `start`: one to six of them, then a blank.
    private func headingMarkerEnd(at start: Int, before end: Int) -> Int? {
        var hashes = start
        while hashes < end, units[hashes] == 0x23 { hashes += 1 }
        return (1...6).contains(hashes - start) && isBlank(hashes, before: end) ? hashes : nil
    }

    /// Where the text of a list item starts when its marker, starting at `marker`, ends with
    /// its blanks at `start`: after the `[ ]` or `[x]` of a task list item, which a blank must
    /// follow, or at `start` without one. Adds the `taskMarker` token.
    ///
    /// The item is read as the app's list keys read it, so that outside blockquotes Enter
    /// continues every task list item styled as one: an ordered marker's number must be ASCII
    /// digits, although other decimal digits make a `listMarker`.
    private mutating func taskMarkerEnd(at start: Int, after marker: Int, before end: Int) -> Int {
        guard start + 3 < end, units[start] == 0x5B, units[start + 1] == space || units[start + 1] == 0x78,
              units[start + 2] == 0x5D, isBlank(start + 3, before: end) else { return start }
        if !(units[marker] == hyphen || units[marker] == asterisk || units[marker] == 0x2B) {
            let digits = units[marker...].prefix { (0x30...0x39).contains($0) }.count
            guard units[marker + digits] == 0x2E else { return start }
        }
        add(start..<(start + 3), .taskMarker)
        return start + 3
    }

    /// The end of a list marker with the blanks after it at the start of `line`.
    private func listMarkerEnd(in line: Range<Int>) -> Int? {
        let end = line.upperBound
        let start = skipBlanks(from: line.lowerBound, before: end)
        guard start < end else { return nil }
        var marker: Int
        if [0x2D, 0x2A, 0x2B].contains(units[start]) { marker = start + 1 } else {
            marker = start
            while let (scalar, size) = scalar(at: marker, before: end), scalar.properties.generalCategory == .decimalNumber {
                marker += size
            }
            guard marker > start, marker < end, units[marker] == 0x2E else { return nil }
            marker += 1
        }
        let blanks = skipBlanks(from: marker, before: end)
        return blanks > marker ? blanks : nil
    }

    private func scalar(at index: Int, before end: Int) -> (Unicode.Scalar, Int)? {
        guard index < end else { return nil }
        let unit = units[index]
        if UTF16.isLeadSurrogate(unit), index + 1 < end, UTF16.isTrailSurrogate(units[index + 1]) {
            return (UTF16.decode(UTF16.EncodedScalar([unit, units[index + 1]])), 2)
        }
        return Unicode.Scalar(unit).map { ($0, 1) }
    }

    /// The inline constructs of `span`, which lies within one line. One pass from the left
    /// finds escapes, inline code, autolinks and links, as CommonMark does, and collects the
    /// `*`, `_` and `~` outside them. The rest pair within the label of each link and within
    /// the rest of the span, but the underscores inside a URL of the text left between those
    /// constructs, except those ending one. The text left between all of these holds
    /// URLs.
    mutating func inline(_ span: Range<Int>) {
        let end = span.upperBound
        var ticks: BacktickRuns?
        var destinations: Destinations?
        /// The `*`, `_` and `~` that can be markers.
        var delimiters: [Int] = []
        /// Each link, its label, and the indices in `constructs` of the inline code and
        /// autolinks in its label.
        var links: [(range: Range<Int>, label: Range<Int>, inner: Range<Int>)] = []
        /// The `[` that may still open a link, innermost last, with the count of
        /// `constructs` there.
        var openers: [(index: Int, constructs: Int)] = []
        /// Inline code, autolinks, links and the markers of strong, emphasis and
        /// strikethrough. Those in a link label lie inside the link.
        var constructs: [Range<Int>] = []
        /// The insides of autolinks, which hold URLs unless they are in a link label.
        var autolinks: [Range<Int>] = []
        var index = span.lowerBound
        while index < end {
            switch units[index] {
            case backslash where isEscape(index, before: end):
                index += 2
            case backtick:
                var run = index
                while run < end, units[run] == backtick { run += 1 }
                if ticks == nil { ticks = BacktickRuns(units: units, span: span) }
                if let close = ticks!.first(length: run - index, from: run) {
                    add(index..<(close + run - index), .inlineCode)
                    constructs.append(index..<(close + run - index))
                    index = close + run - index
                } else { index = run }
            case 0x3C:
                if let autolink = autolinkEnd(in: units, from: index, before: end) {
                    autolinks.append(index + 1..<autolink - 1)
                    constructs.append(index..<autolink)
                    index = autolink
                } else { index += 1 }
            case asterisk, underscore, tilde:
                delimiters.append(index)
                index += 1
            case 0x5B:
                openers.append((index, constructs.count))
                index += 1
            case 0x5D:
                if let (opener, inner) = openers.popLast(),
                   let tail = linkTailEnd(from: index + 1, before: end, destinations: &destinations) {
                    links.append((opener..<tail.end, (opener + 1)..<index, inner..<constructs.count))
                    add(opener..<tail.end, .link)
                    addURL(tail.destination)
                    constructs.append(opener..<tail.end)
                    // A link contains no link, so no earlier bracket opens one any more.
                    openers.removeAll()
                    index = tail.end
                } else { index += 1 }
            default:
                index += 1
            }
        }

        // Links do not overlap and come in order, as do the delimiters.
        var outside: [Int] = []
        var inside: [Int] = []
        var link = 0
        for delimiter in delimiters {
            while link < links.count, links[link].range.upperBound <= delimiter {
                pair(inside, inLabel: links[link].label, among: constructs[links[link].inner]); inside = []
                link += 1
            }
            if link < links.count, links[link].label.contains(delimiter) { inside.append(delimiter) } else { outside.append(delimiter) }
        }
        if link < links.count { pair(inside, inLabel: links[link].label, among: constructs[links[link].inner]) }
        // URLs found before the markers pair, by the span of text they were found in.
        var found: [Range<Int>: [Range<Int>]] = [:]
        let (kept, closing) = droppingUnderscoresInURLs(outside, in: span, outside: constructs[...], found: &found)
        constructs += pair(kept, in: span, closingOnly: closing)

        link = 0
        for autolink in autolinks {
            while link < links.count, links[link].range.upperBound <= autolink.lowerBound { link += 1 }
            if link == links.count || !links[link].range.contains(autolink.lowerBound) { addURL(autolink) }
        }
        for text in textSpans(span, between: constructs[...]) {
            for url in found[text] ?? detector.urls(in: units, text) { add(url, .url) }
        }
    }

    /// The nonempty spans of `span` outside `constructs`, in order.
    private func textSpans(_ span: Range<Int>, between constructs: ArraySlice<Range<Int>>) -> [Range<Int>] {
        var spans: [Range<Int>] = []
        var text = span.lowerBound
        for construct in constructs.sorted(by: { $0.lowerBound < $1.lowerBound }) + [span.upperBound..<span.upperBound] {
            if construct.lowerBound > text { spans.append(text..<construct.lowerBound) }
            text = max(text, construct.upperBound)
        }
        return spans
    }

    /// `delimiters` without the underscores inside a URL, or another link the detector finds
    /// at a scheme, of the text of `span` outside `constructs`, and the underscores among the
    /// trailing punctuation or unmatched `)` ending such a link, which are kept but may only
    /// close. Keeps the URLs of each span of text holding an underscore in `found`.
    private func droppingUnderscoresInURLs(_ delimiters: [Int], in span: Range<Int>, outside constructs: ArraySlice<Range<Int>>,
                                           found: inout [Range<Int>: [Range<Int>]]) -> (kept: [Int], closing: Set<Int>) {
        let underscores = delimiters.filter { units[$0] == underscore }
        guard !underscores.isEmpty else { return (delimiters, []) }
        var dropped = Set<Int>()
        var closing = Set<Int>()
        var next = 0
        for text in textSpans(span, between: constructs) {
            while next < underscores.count, underscores[next] < text.lowerBound { next += 1 }
            guard next < underscores.count, underscores[next] < text.upperBound else { continue }
            let (intact, others) = detector.links(in: units, text)
            found[text] = intact
            // Links that are no URL, as one too long to see whole, hold no markers either.
            let links = (intact + others).sorted { $0.lowerBound < $1.lowerBound }
            var holders = links
            // The detector may find no URL right after underscores, as after `__`, which may
            // open a construct around the URL, so the URL is looked for from such a scheme too,
            // unless a link found holds the underscores or starts there.
            var holding = 0
            var added = text.lowerBound
            var last = next
            while last < underscores.count, underscores[last] < text.upperBound {
                var end = last + 1
                while end < underscores.count, underscores[end] == underscores[end - 1] + 1 { end += 1 }
                let run = underscores[last]..<(underscores[end - 1] + 1)
                last = end
                let index = run.upperBound
                guard index > added, httpSchemeLength(units, at: index, before: text.upperBound) != nil else { continue }
                while holding < links.count, links[holding].upperBound < index { holding += 1 }
                if holding < links.count, links[holding].lowerBound <= index { continue }
                guard mayOpen(run, in: span),
                      let link = detector.link(startingAt: index, in: units, before: text.upperBound) else { continue }
                holders.append(link)
                added = link.upperBound
            }
            for url in holders {
                var end = url.upperBound
                // As GitHub does, a `)` closing no `(` of the URL ends it too.
                var unclosed = units[url].reduce(0) { $0 + ($1 == 0x29 ? 1 : $1 == 0x28 ? -1 : 0) }
                while end > url.lowerBound {
                    if trailingPunctuation.contains(units[end - 1]) {
                        end -= 1
                    } else if units[end - 1] == 0x29, unclosed > 0 {
                        unclosed -= 1
                        end -= 1
                    } else { break }
                }
                dropped.formUnion((url.lowerBound..<end).filter { units[$0] == underscore })
                closing.formUnion((end..<url.upperBound).filter { units[$0] == underscore })
            }
        }
        return (dropped.isEmpty ? delimiters : delimiters.filter { !dropped.contains($0) }, closing)
    }

    /// Pairs the delimiters of a link label, `constructs` being the inline code and autolinks
    /// in it, but the underscores inside a URL of its text.
    private mutating func pair(_ delimiters: [Int], inLabel label: Range<Int>, among constructs: ArraySlice<Range<Int>>) {
        var found: [Range<Int>: [Range<Int>]] = [:]
        let (kept, closing) = droppingUnderscoresInURLs(delimiters, in: label, outside: constructs, found: &found)
        pair(kept, in: label, closingOnly: closing)
    }

    /// Adds a `url` token for `range` when it holds an http or https URL.
    private mutating func addURL(_ range: Range<Int>) {
        if let scheme = httpSchemeLength(units, at: range.lowerBound, before: range.upperBound),
           range.count > scheme {
            add(range, .url)
        }
    }

    /// The general category of the character within `span` ending right before `index`, and
    /// where it starts.
    private func character(before index: Int, in span: Range<Int>) -> (category: Unicode.GeneralCategory, start: Int)? {
        guard index > span.lowerBound, index <= span.upperBound else { return nil }
        let start = index - 1 > span.lowerBound && UTF16.isTrailSurrogate(units[index - 1]) && UTF16.isLeadSurrogate(units[index - 2])
            ? index - 2 : index - 1
        return scalar(at: start, before: span.upperBound).map { ($0.0.properties.generalCategory, start) }
    }

    /// Whether a letter or number, with any marks after it, ends right before `index` within
    /// `span`, which keeps an underscore run starting there from opening.
    private func followsAlphanumeric(_ index: Int, in span: Range<Int>) -> Bool {
        var index = index
        while let character = character(before: index, in: span) {
            switch character.category {
            case .nonspacingMark, .spacingMark, .enclosingMark: index = character.start
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
                 .decimalNumber, .letterNumber, .otherNumber: return true
            default: return false
            }
        }
        return false
    }

    /// Whether a letter, mark or number starts at `index` within `span`, which keeps an
    /// underscore run ending there from closing.
    private func precedesAlphanumeric(_ index: Int, in span: Range<Int>) -> Bool {
        switch scalar(at: index, before: span.upperBound)?.0.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .nonspacingMark, .spacingMark, .enclosingMark, .decimalNumber, .letterNumber, .otherNumber: return true
        default: return false
        }
    }

    /// Pairs the runs of `*`, `_` and `~` of `delimiters`, which lie in `span`, those of one
    /// link label or those outside every link of a span, by the rules of the type's
    /// documentation, and returns the runs that became markers. A run starting at one of
    /// `closingOnly` opens none.
    ///
    /// Each character keeps the last run that may open. A run that does not close it takes
    /// its place if it may open, and else leaves it. Making a pair
    /// clears the runs of other characters kept inside it, so tokens do not cross.
    @discardableResult
    private mutating func pair(_ delimiters: [Int], in span: Range<Int>, closingOnly: Set<Int> = []) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        for delimiter in delimiters {
            if let last = runs.last, last.upperBound == delimiter, units[last.lowerBound] == units[delimiter] {
                runs[runs.count - 1] = last.lowerBound..<(delimiter + 1)
            } else { runs.append(delimiter..<(delimiter + 1)) }
        }
        var markers: [Range<Int>] = []
        /// The run that may open for `*`, `_` and `~`, in that order.
        var opening: [Range<Int>?] = [nil, nil, nil]
        // A single `~` or a longer run is text.
        for run in runs where units[run.lowerBound] != tilde || run.count == 2 {
            let mark = units[run.lowerBound]
            let kind = mark == asterisk ? 0 : mark == underscore ? 1 : 2
            if let open = opening[kind], closes(open, with: run, in: span) {
                add(open.lowerBound..<run.upperBound,
                    mark == tilde ? .strikethrough : open.count == 2 ? .strong : .emphasis)
                markers += [open, run]
                opening[kind] = nil
                for other in opening.indices where (opening[other]?.lowerBound ?? 0) > open.lowerBound {
                    opening[other] = nil
                }
            } else if !closingOnly.contains(run.lowerBound), mayOpen(run, in: span) {
                opening[kind] = run
            }
        }
        return markers
    }

    /// Whether `run` may open a pair: any run of `*`, a run of `~` before text other than
    /// whitespace, and an underscore run that also is one or two long and follows no letter
    /// or number.
    private func mayOpen(_ run: Range<Int>, in span: Range<Int>) -> Bool {
        if units[run.lowerBound] == asterisk { return true }
        return (units[run.lowerBound] == tilde || run.count <= 2 && !followsAlphanumeric(run.lowerBound, in: span))
            && run.upperBound < span.upperBound && !isWhitespace(units[run.upperBound])
    }

    /// Whether `run` closes the pair `open`, a run of the same character, opens: both are
    /// one or two long and as long as each other, the text between neither starts nor ends
    /// with whitespace, and an underscore run precedes no letter or number.
    private func closes(_ open: Range<Int>, with run: Range<Int>, in span: Range<Int>) -> Bool {
        open.count == run.count && open.count <= 2
            && !isWhitespace(units[open.upperBound]) && !isWhitespace(units[run.lowerBound - 1])
            && (units[run.lowerBound] != underscore || !precedesAlphanumeric(run.upperBound, in: span))
    }

    /// The end of a link's `(destination "title")` starting at `start`, and the
    /// destination, inside the brackets when enclosed in `<…>`. `destinations` serves every
    /// later link before `end`.
    private func linkTailEnd(from start: Int, before end: Int, destinations: inout Destinations?)
        -> (end: Int, destination: Range<Int>)? {
        guard start < end, units[start] == 0x28 else { return nil }
        var index = skipBlanks(from: start + 1, before: end)
        guard index < end else { return nil }
        let destination: Range<Int>
        if units[index] == 0x3C {
            // `<destination>`, which may contain spaces.
            index += 1
            let inside = index
            while index < end, units[index] != 0x3E {
                if units[index] == 0x3C { return nil }
                index += isEscape(index, before: end) ? 2 : 1
            }
            guard index < end else { return nil }
            destination = inside..<index
            index += 1
        } else {
            if destinations == nil { destinations = Destinations(self, span: index..<end) }
            guard let destinationEnd = destinations!.end(from: index) else { return nil }
            destination = index..<destinationEnd
            index = destinationEnd
        }
        let destinationEnd = index
        index = skipBlanks(from: index, before: end)
        if index > destinationEnd, let title = linkTitleEnd(from: index, before: end) {
            index = skipBlanks(from: title, before: end)
        }
        guard index < end, units[index] == 0x29 else { return nil }
        return (index + 1, destination)
    }

    /// The end of a link title `"…"`, `'…'` or `(…)` starting at `start`.
    private func linkTitleEnd(from start: Int, before end: Int) -> Int? {
        guard start < end else { return nil }
        let close: UInt16
        switch units[start] {
        case 0x22: close = 0x22
        case 0x27: close = 0x27
        case 0x28: close = 0x29
        default: return nil
        }
        var index = start + 1
        while index < end {
            if isEscape(index, before: end) { index += 2; continue }
            if units[index] == close { return index + 1 }
            if close == 0x29, units[index] == 0x28 { return nil }
            index += 1
        }
        return nil
    }

    /// Where destinations not enclosed in `<…>` end, for every start in a range. A
    /// destination ends at a space, a control or a `)` closing more than it opened; it is
    /// valid when its parentheses balance. Computing this once keeps trying every `](` of a
    /// line linear in its length.
    struct Destinations {
        private let lower: Int
        /// The `(` minus the `)` before each index, escaped ones excluded.
        private var depth: [Int]
        /// The first space or control at or after each index, or the range's end.
        private var stop: [Int]
        /// The first `)` at or after each index that closes more than opened since it.
        private var close: [Int]

        /// Escapes are taken from the range's start. `span` and every destination start
        /// after `(` or a blank, never after a backslash, so their escapes agree.
        init(_ scanner: Scanner, span: Range<Int>) {
            let units = scanner.units, count = span.count
            lower = span.lowerBound
            depth = Array(repeating: 0, count: count + 1)
            var index = span.lowerBound
            while index < span.upperBound {
                let offset = index - lower
                if scanner.isEscape(index, before: span.upperBound) {
                    depth[offset + 1] = depth[offset]; depth[offset + 2] = depth[offset]
                    index += 2
                    continue
                }
                depth[offset + 1] = depth[offset] + (units[index] == 0x28 ? 1 : units[index] == 0x29 ? -1 : 0)
                index += 1
            }
            stop = Array(repeating: span.upperBound, count: count + 1)
            close = Array(repeating: Int.max, count: count + 1)
            // The first index from which the depth after it is each level, offset by `count`.
            var reached = Array(repeating: Int.max, count: 2 * count + 2)
            for offset in stride(from: count - 1, through: 0, by: -1) {
                let unit = units[lower + offset]
                stop[offset] = unit <= 0x20 || unit == 0x7F ? lower + offset : stop[offset + 1]
                reached[depth[offset + 1] + count] = lower + offset
                // Depth changes by one at a time, so the first index after which it is one
                // below is the `)` that first closes more than it opened.
                close[offset] = depth[offset] + count - 1 >= 0 ? reached[depth[offset] + count - 1] : Int.max
            }
        }

        /// The end of the destination starting at `start`, or nil when its parentheses do
        /// not balance.
        func end(from start: Int) -> Int? {
            let offset = start - lower
            if close[offset] < stop[offset] { return close[offset] }
            return depth[stop[offset] - lower] == depth[offset] ? stop[offset] : nil
        }
    }

    /// The runs of backticks in a span by their length, to find where inline code closes in
    /// time linear in the span over all its openers.
    struct BacktickRuns {
        private var starts: [Int: [Int]] = [:]
        private var next: [Int: Int] = [:]

        init(units: [UInt16], span: Range<Int>) {
            var index = span.lowerBound
            while index < span.upperBound {
                guard units[index] == backtick else { index += 1; continue }
                let start = index
                while index < span.upperBound, units[index] == backtick { index += 1 }
                starts[index - start, default: []].append(start)
            }
        }

        /// The start of the first run of exactly `length` backticks at or after `position`.
        /// Calls for one length must not move backwards.
        mutating func first(length: Int, from position: Int) -> Int? {
            guard let list = starts[length] else { return nil }
            var cursor = next[length] ?? 0
            while cursor < list.count, list[cursor] < position { cursor += 1 }
            next[length] = cursor
            return cursor < list.count ? list[cursor] : nil
        }
    }
}
