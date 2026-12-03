import Testing
import EditorEngine
import EditorMarkdown
import Foundation

/// A token in UTF-16 offsets of the whole text.
struct FlatToken: Equatable, CustomStringConvertible {
    var kind: MarkdownTokenKind
    var range: Range<Int>
    var description: String { "\(kind)@\(range)" }
}

@MainActor func tokens(_ text: String) throws -> [FlatToken] {
    let d = Document(id: "markdown", text: text, lineTokenizer: MarkdownTokenizer())
    let snapshot = d.snapshot
    return try d.lineTokens(in: 0..<snapshot.lineCount).map { token in
        FlatToken(kind: try #require(MarkdownTokenKind(token)), range: try snapshot.offsets(in: token.range))
    }
}
/// Joins tokens of one kind that touch, so a code block split into lines reads as one.
@MainActor func merged(_ text: String) throws -> [FlatToken] { merge(try tokens(text)) }
func merge(_ tokens: [FlatToken]) -> [FlatToken] {
    var result: [FlatToken] = []
    for token in tokens {
        if let last = result.last, last.kind == token.kind, last.range.upperBound == token.range.lowerBound {
            result[result.count - 1].range = last.range.lowerBound..<token.range.upperBound
        } else { result.append(token) }
    }
    return result
}
@MainActor func kinds(_ text: String) throws -> [MarkdownTokenKind] { try merged(text).map(\.kind) }
/// The token of `kind` covering the first occurrence of `substring` in `text`.
func token(_ kind: MarkdownTokenKind, _ substring: String, in text: String) -> FlatToken {
    let range = (text as NSString).range(of: substring)
    return FlatToken(kind: kind, range: range.location..<(range.location + range.length))
}

@Suite @MainActor struct MarkdownTokenizerTests {
    @Test func headingsCarryTheirLevel() throws {
        #expect(try merged("# Title\n### Small") == [FlatToken(kind: .heading(level: 1), range: 0..<7),
                                                      FlatToken(kind: .heading(level: 3), range: 8..<17)])
        #expect(try kinds("####### seven") == [])
        #expect(try kinds("#nospace") == [])
    }

    @Test func aHashOutsideTheLineStartIsNotAHeading() throws {
        #expect(try kinds("a hashtag #tag is not a heading").isEmpty)
    }

    @Test func strongAndEmphasisAreDistinguished() throws {
        #expect(try merged("**bold** and *italic*") == [FlatToken(kind: .strong, range: 0..<8),
                                                         FlatToken(kind: .emphasis, range: 13..<21)])
    }

    @Test func aCodeBlockSwallowsTheSyntaxInside() throws {
        let text = "```swift\n// # not a heading\nlet x = **1**\n```"
        #expect(try merged(text) == [FlatToken(kind: .codeBlock, range: 0..<(text as NSString).length)])
    }

    @Test func listMarkersAndBlockquotes() throws {
        #expect(try merged("- one\n1. two") == [FlatToken(kind: .listMarker, range: 0..<2), FlatToken(kind: .listMarker, range: 6..<9)])
        #expect(try merged("> quote") == [FlatToken(kind: .blockquote, range: 0..<7)])
    }

    @Test func emptyTextHasNoTokens() throws {
        #expect(try tokens("").isEmpty)
    }

    @Test func markersNeedTextNextToThemAndARunOfTheirLength() throws {
        for text in ["x ** a**", "x **a **", "x * a*", "x *a *", "x ***a***", "x **a*", "x *a**", "x ****"] {
            #expect(try tokens(text) == [], "\(text)")
        }
        // A run of `*` before whitespace still takes the place of the one opening before it,
        // unlike `~~`.
        for text in ["*a * b*", "**a ** b**"] {
            #expect(try tokens(text) == [], "\(text)")
        }
    }

    @Test func inlineCodeRunsFromARunOfBackticksToOneOfTheSameLength() throws {
        #expect(try tokens("``a``") == [FlatToken(kind: .inlineCode, range: 0..<5)])
        #expect(try tokens("`` `**a**` ``") == [FlatToken(kind: .inlineCode, range: 0..<13)])
        #expect(try tokens("x `` y") == [])
        #expect(try tokens("``a`") == [])
        // Inside code a backslash is literal, outside it escapes a backtick.
        #expect(try tokens("`a\\`b") == [FlatToken(kind: .inlineCode, range: 0..<4)])
        #expect(try tokens("\\``a`") == [FlatToken(kind: .inlineCode, range: 2..<5)])
        // A closing run does not open more code that hides what follows.
        #expect(try tokens("``x`` **bold** `y`") == [FlatToken(kind: .inlineCode, range: 0..<5), FlatToken(kind: .strong, range: 6..<14),
                                                     FlatToken(kind: .inlineCode, range: 15..<18)])
    }

    @Test func lineStartMarkersAndWhitespaceNextToMarkers() throws {
        #expect(try tokens("+ x") == [FlatToken(kind: .listMarker, range: 0..<2)])
        #expect(try tokens("１. x") == [FlatToken(kind: .listMarker, range: 0..<3)])
        #expect(try tokens("  > q") == [FlatToken(kind: .blockquote, range: 0..<5)])
        #expect(try tokens("#\tx") == [FlatToken(kind: .heading(level: 1), range: 0..<3)])
        #expect(try tokens("x **\u{3000}a**") == [])
        #expect(try tokens("x *a\u{3000}*") == [])
    }

    // An unclosed code block runs to the end of the document, as in CommonMark.

    @Test func anUnclosedCodeBlockRunsToTheEndOfTheDocument() throws {
        let text = "intro\n```\n# not a heading\n\n**not bold**"
        #expect(try merged(text) == [FlatToken(kind: .codeBlock, range: 6..<(text as NSString).length)])
        // Closing it restores the text after the fence.
        #expect(try kinds(text + "\n```\n# heading") == [.codeBlock, .heading(level: 1)])
    }

    @Test func codeBlockLinesIncludeTheirLineBreakExceptTheClosingLine() throws {
        let text = "```\na\n\nb\n```\nafter"
        #expect(try tokens(text) == [FlatToken(kind: .codeBlock, range: 0..<4), FlatToken(kind: .codeBlock, range: 4..<6),
                                     FlatToken(kind: .codeBlock, range: 6..<7), FlatToken(kind: .codeBlock, range: 7..<9),
                                     FlatToken(kind: .codeBlock, range: 9..<12)])
        // An empty last line inside an unclosed block has nothing to style.
        #expect(try tokens("```\n") == [FlatToken(kind: .codeBlock, range: 0..<4)])
        // The rest of the closing line is tokenized as text.
        #expect(try kinds("```\nx\n``` **bold**") == [.codeBlock, .strong])
    }

    // A fence is a run of three or more backticks or tildes after any blanks, and only a
    // fence of the same character at least as long closes the block it opens.

    @Test func tildesAndIndentedFencesOpenCodeBlocks() throws {
        for text in ["~~~\n- x\n~~~", "~~~~ swift\n# x\n~~~~", "  ```\n- x\n  ```", "\t~~~\n- x\n      ~~~", "     ```\n- x\n```"] {
            #expect(try merged(text) == [FlatToken(kind: .codeBlock, range: 0..<(text as NSString).length)], "\(text)")
        }
        #expect(try kinds("- a\n  ~~~\n  - x\n  ~~~\n# h") == [.listMarker, .codeBlock, .heading(level: 1)])
    }

    @Test func onlyAFenceOfTheSameCharacterAtLeastAsLongClosesABlock() throws {
        for text in ["~~~\n```\n# x", "```\n~~~\n# x", "````\n```\n# x", "~~~~\n  ~~~\n# x", "```\n``\n# x", "~~~\n~~ x\n# x",
                     // A fence that does not close the block leaves it as it was opened.
                     "~~~\n```\nx\n```\n# h\n~~~", "````\n```\nx\n```\n# h\n````",
                     // A fence after a list marker opens a block but never closes one.
                     "```\n- ```\n# h", "~~~\n1. ~~~\n# h"] {
            #expect(try merged(text) == [FlatToken(kind: .codeBlock, range: 0..<(text as NSString).length)], "\(text)")
        }
        // The closing token covers the blanks and the whole fence, longer than the opening one.
        #expect(try tokens("```\nx\n`````") == [FlatToken(kind: .codeBlock, range: 0..<4), FlatToken(kind: .codeBlock, range: 4..<6),
                                                FlatToken(kind: .codeBlock, range: 6..<11)])
        #expect(try tokens("~~~\nx\n  ~~~~ **b**") == [FlatToken(kind: .codeBlock, range: 0..<4), FlatToken(kind: .codeBlock, range: 4..<6),
                                                       FlatToken(kind: .codeBlock, range: 6..<12), FlatToken(kind: .strong, range: 13..<18)])
    }

    @Test func aFenceRightAfterAListMarkerOpensABlock() throws {
        // The item's indented closing fence closes it rather than opening another block.
        #expect(try tokens("- ```js\n  - x\n  ```\n- next") == [
            FlatToken(kind: .listMarker, range: 0..<2), FlatToken(kind: .codeBlock, range: 2..<8),
            FlatToken(kind: .codeBlock, range: 8..<14), FlatToken(kind: .codeBlock, range: 14..<19),
            FlatToken(kind: .listMarker, range: 20..<22)])
        #expect(try kinds("1. ~~~\n   # x\n   ~~~\n# h") == [.listMarker, .codeBlock, .heading(level: 1)])
        // Only a fence at least as long as the item's closes its block.
        #expect(try kinds("- ````\n  ```\n  - x\n  ```\n  ````\n# h") == [.listMarker, .codeBlock, .heading(level: 1)])
    }

    @Test func aBacktickFenceOpensABlockOnlyWithoutABacktickAfterIt() throws {
        // As in CommonMark, such a line is text, at any indentation and after a list marker.
        #expect(try kinds("```a``` b\n# h") == [.inlineCode, .heading(level: 1)])
        #expect(try kinds("  ```js `x`\n# h") == [.inlineCode, .heading(level: 1)])
        #expect(try kinds("- ```a``` b\n# h") == [.listMarker, .inlineCode, .heading(level: 1)])
        #expect(try kinds("```js\n# h\n```") == [.codeBlock])
        // A tilde fence may have backticks after it.
        #expect(try kinds("~~~ a`b`\n# h\n~~~\n# h") == [.codeBlock, .heading(level: 1)])
        #expect(try kinds("1. ~~~ `a`\n   # h\n   ~~~\n# h") == [.listMarker, .codeBlock, .heading(level: 1)])
        // The rest of a closing line is text either way, so a backtick there does not matter.
        #expect(try kinds("```\nx\n```a``` b\n# h") == [.codeBlock, .heading(level: 1)])
    }

    @Test func linesIndentedWithoutAFenceAreNotCode() throws {
        #expect(try tokens("para\n\n    code **b**") == [FlatToken(kind: .strong, range: 15..<20)])
        #expect(try tokens("para\n\n\tcode") == [])
    }

    @Test func typingTheFenceRestylesTheLinesAfterIt() throws {
        let d = Document(id: "typing", text: "``\n# heading\ntext", lineTokenizer: MarkdownTokenizer())
        var reported: IndexSet?
        let s = try d.observe { reported = $0.retokenizedLines }
        try d.apply([TextEdit(TextRange(Position(0, 2), Position(0, 2)), "`")])
        #expect(reported == IndexSet(integersIn: 0..<3))
        #expect(try d.lineTokens(in: 0..<3).allSatisfy { MarkdownTokenKind($0) == .codeBlock })
        try d.apply([TextEdit(TextRange(Position(1, 2), Position(1, 2)), "x")])
        #expect(reported == IndexSet(integer: 1))
        s.cancel()
    }

    // A task list item's `[ ]` or `[x]` follows its list marker, as the app's list keys read it.

    @Test func taskMarkersFollowAListMarkerAndABlank() throws {
        #expect(try tokens("- [ ] a") == [FlatToken(kind: .listMarker, range: 0..<2), FlatToken(kind: .taskMarker, range: 2..<5)])
        #expect(try tokens("  1. [x]\t**a**") == [FlatToken(kind: .listMarker, range: 0..<5), FlatToken(kind: .taskMarker, range: 5..<8),
                                                  FlatToken(kind: .strong, range: 9..<14)])
        #expect(try tokens("* [x] ") == [FlatToken(kind: .listMarker, range: 0..<2), FlatToken(kind: .taskMarker, range: 2..<5)])
        // A box at the line's end, an uppercase X, no blank after the box, or no list marker.
        for text in ["- [ ]", "- [X] a", "- [x]a", "- [  ] a", "- [\t] a"] {
            #expect(try kinds(text) == [.listMarker], "\(text)")
        }
        #expect(try kinds("[ ] a") == [])
        // Only after a marker the app's list keys read: its number is ASCII digits.
        #expect(try kinds("+ [ ] a") == [.listMarker, .taskMarker])
        #expect(try kinds("１. [x] a") == [.listMarker])
        #expect(try kinds("1１. [x] a") == [.listMarker])
        #expect(try kinds("10. [x] a") == [.listMarker, .taskMarker])
    }

    // A thematic break is a line of three or more of one of `-`, `*` and `_` and blanks only.

    @Test func thematicBreaksComeBeforeListMarkers() throws {
        for text in ["---", "***", "___", "- - -", "* * *", "_ _ _", "  -- -\t", "*****", "\t- ---"] {
            #expect(try tokens(text) == [FlatToken(kind: .thematicBreak, range: 0..<(text as NSString).length)], "\(text)")
        }
        #expect(try kinds("--") == [])
        #expect(try kinds("-*-") == [])
        #expect(try kinds("***a") == [])
        #expect(try kinds("* * * a") == [.listMarker])
        #expect(try kinds("- - - a") == [.listMarker])
    }

    @Test func isThematicBreakFollowsTheTokens() throws {
        for line in ["---", "- - -", "  * * *\t", "___", "\t- ---", "--", "-*-", "- - - a", "* [ ] x", "- a", "", "  ", "x"] {
            let whole = [FlatToken(kind: .thematicBreak, range: 0..<(line as NSString).length)]
            #expect(MarkdownTokenizer.isThematicBreak(line) == (try tokens(line) == whole), "\(line)")
        }
    }

    @Test func aRunOfHyphensRightAfterAParagraphLineIsNoThematicBreak() throws {
        #expect(try tokens("para\n---") == [])
        #expect(try tokens("para\n  --- ") == [])
        // That line is a paragraph line itself.
        #expect(try tokens("para\n---\n---") == [])
        // After any other line, or as the first, it is one.
        for text in ["---", "# h\n---", "- item\n---", "> q\n---", "\n---", "  \n---", "***\n---", "```\nx\n```\n---",
                     "- ```\n---\n```\n---"] {
            let length = (text as NSString).length
            #expect(try merged(text).last == FlatToken(kind: .thematicBreak, range: (length - 3)..<length), "\(text)")
        }
        // Breaks other than a single run of hyphens are ones after a paragraph line too.
        for text in ["para\n***", "para\n___", "para\n- - -", "para\n-- -"] {
            #expect(try kinds(text) == [.thematicBreak], "\(text)")
        }
        // The state carries across lines that other line breaks than LF end.
        #expect(try kinds("para\u{2028}---") == [])
        #expect(try kinds("para\u{2028}\u{2028}---") == [.thematicBreak])
        #expect(try kinds("para\u{2028}\n---") == [.thematicBreak])
    }

    @Test func emptyingTheParagraphLineMakesTheNextLineAThematicBreak() throws {
        let d = Document(id: "typing", text: "para\n---\nafter", lineTokenizer: MarkdownTokenizer())
        var reported: IndexSet?
        let s = try d.observe { reported = $0.retokenizedLines }
        #expect(try d.lineTokens(in: 0..<3).isEmpty)
        // The line after `---` too, which was after a paragraph line, `---` being one.
        try d.apply([TextEdit(TextRange(Position(0, 0), Position(0, 4)), "")])
        #expect(reported == IndexSet(integersIn: 0..<3))
        #expect(try d.lineTokens(in: 1..<2).map { MarkdownTokenKind($0) } == [.thematicBreak])
        try d.apply([TextEdit(TextRange(Position(0, 0), Position(0, 0)), "x")])
        #expect(reported == IndexSet(integersIn: 0..<3))
        #expect(try d.lineTokens(in: 0..<3).isEmpty)
        // Typing within a paragraph line leaves the next line as it was.
        try d.apply([TextEdit(TextRange(Position(0, 1), Position(0, 1)), "y")])
        #expect(reported == IndexSet(integer: 0))
        s.cancel()
    }

    // After a blockquote's `>` come headings, list markers with task markers, and nested
    // blockquotes, but no thematic breaks or fences.

    @Test func blockquotesHoldHeadingsListsAndBlockquotes() throws {
        #expect(try tokens("> # h") == [FlatToken(kind: .blockquote, range: 0..<5), FlatToken(kind: .heading(level: 1), range: 2..<5)])
        #expect(try tokens(">## *h*") == [FlatToken(kind: .blockquote, range: 0..<7), FlatToken(kind: .heading(level: 2), range: 1..<7),
                                          FlatToken(kind: .emphasis, range: 4..<7)])
        #expect(try tokens("> - a") == [FlatToken(kind: .blockquote, range: 0..<5), FlatToken(kind: .listMarker, range: 2..<4)])
        #expect(try tokens(">  1. [x] a") == [FlatToken(kind: .blockquote, range: 0..<11), FlatToken(kind: .listMarker, range: 3..<6),
                                              FlatToken(kind: .taskMarker, range: 6..<9)])
        #expect(try tokens(">> a") == [FlatToken(kind: .blockquote, range: 0..<4), FlatToken(kind: .blockquote, range: 1..<4)])
        #expect(try tokens("  > > - [ ] **a**") == [
            FlatToken(kind: .blockquote, range: 0..<17), FlatToken(kind: .blockquote, range: 4..<17),
            FlatToken(kind: .listMarker, range: 6..<8), FlatToken(kind: .taskMarker, range: 8..<11), FlatToken(kind: .strong, range: 12..<17)])
        #expect(try kinds("> > > # h") == [.blockquote, .blockquote, .blockquote, .heading(level: 1)])
        let deep = String(repeating: ">", count: 25000) + " # h"
        #expect(try kinds(deep) == Array(repeating: .blockquote, count: 25000) + [.heading(level: 1)])
        #expect(try kinds("> #h") == [.blockquote])
    }

    @Test func blockquotesHoldNoThematicBreaksOrFences() throws {
        for text in ["> ---", "> - - -", "> * * *", ">> ___"] {
            #expect(try kinds(text).allSatisfy { $0 == .blockquote }, "\(text)")
        }
        #expect(try kinds("> ```\n# h") == [.blockquote, .heading(level: 1)])
        #expect(try kinds("> - ```js\n# h") == [.blockquote, .listMarker, .heading(level: 1)])
    }

    // Constructs not recognized keep the tokens they had.

    @Test func setextHeadingsTablesAndReferenceLinksAreNotRecognized() throws {
        #expect(try tokens("Title\n===") == [])
        #expect(try tokens("Title\n---") == [])
        #expect(try tokens("| a | b |\n| --- | --- |\n|---|:-:|") == [])
        let reference = "[a][b] と [b]\n\n[b]: https://example.com"
        #expect(try tokens(reference) == [token(.url, "https://example.com", in: reference)])
    }

    @Test func lineSeparatorsOtherThanLineFeedStartLines() throws {
        #expect(try merged("a\u{2028}# h\u{2029}> q\u{0C}- x") == [
            FlatToken(kind: .heading(level: 1), range: 2..<5), FlatToken(kind: .blockquote, range: 6..<9),
            FlatToken(kind: .listMarker, range: 10..<12)])
        #expect(try merged("```\u{2028}**x**\u{2028}```\u{85}# h") == [
            FlatToken(kind: .codeBlock, range: 0..<13), FlatToken(kind: .heading(level: 1), range: 14..<17)])
    }

    @Test func kindsRoundTripThroughStrings() {
        for kind in MarkdownTokenKind.allCases { #expect(MarkdownTokenKind(kind: kind.kind, modifiers: kind.modifiers) == kind) }
        #expect(MarkdownTokenKind(kind: "heading", modifiers: ["level7"]) == nil)
        #expect(MarkdownTokenKind(kind: "heading", modifiers: []) == nil)
        #expect(MarkdownTokenKind(kind: "strong", modifiers: ["level1"]) == nil)
        #expect(MarkdownTokenKind(kind: "taskMarker", modifiers: []) == .taskMarker)
        #expect(MarkdownTokenKind(kind: "thematicBreak", modifiers: []) == .thematicBreak)
        #expect(MarkdownTokenKind(kind: "thematicBreak", modifiers: ["level1"]) == nil)
        #expect(MarkdownTokenKind(kind: "strikethrough", modifiers: []) == .strikethrough)
        #expect(MarkdownTokenKind(kind: "strikethrough", modifiers: ["level1"]) == nil)
        #expect(MarkdownTokenKind(kind: "keyword", modifiers: []) == nil)
    }

    // Inline constructs nest, follow CommonMark's precedence and stay within one line.

    @Test func headingsAndBlockquotesHoldInlineConstructs() throws {
        let heading = "# 見出しの**太字**と`code`と[リンク](https://example.com)"
        #expect(try tokens(heading) == [
            FlatToken(kind: .heading(level: 1), range: 0..<(heading as NSString).length),
            token(.strong, "**太字**", in: heading), token(.inlineCode, "`code`", in: heading),
            token(.link, "[リンク](https://example.com)", in: heading), token(.url, "https://example.com", in: heading)])
        let quote = "> 引用の*斜体*と**太字**"
        #expect(try tokens(quote) == [
            FlatToken(kind: .blockquote, range: 0..<(quote as NSString).length),
            token(.emphasis, "*斜体*", in: quote), token(.strong, "**太字**", in: quote)])
        #expect(try tokens("- **a**") == [FlatToken(kind: .listMarker, range: 0..<2), FlatToken(kind: .strong, range: 2..<7)])
    }

    @Test func anEnclosingTokenComesBeforeTheTokensInside() throws {
        #expect(try tokens("**[a](b)**") == [FlatToken(kind: .strong, range: 0..<10), FlatToken(kind: .link, range: 2..<8)])
        #expect(try tokens("[**a**](b)") == [FlatToken(kind: .link, range: 0..<10), FlatToken(kind: .strong, range: 1..<6)])
        #expect(try tokens("*a `b` c*") == [FlatToken(kind: .emphasis, range: 0..<9), FlatToken(kind: .inlineCode, range: 3..<6)])
        #expect(try tokens("# *a*") == [FlatToken(kind: .heading(level: 1), range: 0..<5), FlatToken(kind: .emphasis, range: 2..<5)])
    }

    @Test func inlineCodeKeepsTheSyntaxInsideLiteral() throws {
        #expect(try tokens("`[a](https://example.com)`") == [FlatToken(kind: .inlineCode, range: 0..<26)])
        #expect(try tokens("`**a**`") == [FlatToken(kind: .inlineCode, range: 0..<7)])
        // An asterisk inside code neither pairs nor stops a pair around the code.
        #expect(try tokens("**a `*` b**") == [FlatToken(kind: .strong, range: 0..<11), FlatToken(kind: .inlineCode, range: 4..<7)])
        // Code starting inside a link label and ending after it leaves no link.
        #expect(try tokens("[a `b](c)`") == [FlatToken(kind: .inlineCode, range: 3..<10)])
    }

    @Test func linkDestinationsAndTitles() throws {
        // URLs in destinations or in the text are tested with the other URLs.
        func tokens(_ text: String) throws -> [FlatToken] { try EditorMarkdownTests.tokens(text).filter { $0.kind != .url } }
        for text in ["[a](https://example.com/Foo_(bar))", "[a](https://example.com/?ids[]=1)", "[a](<https://example.com/a b>)",
                     "[a](f(x))", "[a](b \"t\")", "[a](b 't')", "[a](b (t))", "[a]( b )", "[a]()", "[a](b\\))",
                     "[a](*b*)", "[a](b \"*t*\")", "[a](\\(b)", "[a](b \"t\\\"u\")", "[a](<b\\>c>)", "[a](b \"t\" )"] {
            #expect(try tokens(text) == [FlatToken(kind: .link, range: 0..<(text as NSString).length)], "\(text)")
        }
        for text in ["[a](https://example.com/a b)", "[a](b c)", "[a](b\tc)", "[a](<b)", "[a](b(c)", "[a](b \"t)", "\\[a](b)",
                     "[a](b(c \"t\")", "[a](<b<c>)", "[a](<b>\"t\")", "[a](b (t(u)))", "[a](b\u{01}c)", "[a](b\u{7F}c)"] {
            #expect(try tokens(text) == [], "\(text)")
        }
    }

    @Test func linkLabels() throws {
        #expect(try tokens("[a [b] c](d)") == [FlatToken(kind: .link, range: 0..<12)])
        #expect(try tokens("[a[b](c)") == [FlatToken(kind: .link, range: 2..<8)])
        #expect(try tokens("[a `]` b](c)") == [FlatToken(kind: .link, range: 0..<12), FlatToken(kind: .inlineCode, range: 3..<6)])
        // A link contains no link, so only the inner one is.
        #expect(try tokens("[a [b](c)](d)") == [FlatToken(kind: .link, range: 3..<9)])
        // Strong and emphasis do not pair across a link's boundary.
        #expect(try tokens("**a [b** c](d)") == [FlatToken(kind: .link, range: 4..<14)])
        #expect(try tokens("*[a*](b)") == [FlatToken(kind: .link, range: 1..<8)])
        #expect(try tokens("[*a](b) [c*](d)") == [FlatToken(kind: .link, range: 0..<7), FlatToken(kind: .link, range: 8..<15)])
        #expect(try tokens("[**a](b) and [c**](d)") == [FlatToken(kind: .link, range: 0..<8), FlatToken(kind: .link, range: 13..<21)])
    }

    @Test func escapesAndAutolinksKeepMarkersLiteral() throws {
        #expect(try tokens("\\*a\\*") == [])
        #expect(try tokens("\\**a*") == [FlatToken(kind: .emphasis, range: 2..<5)])
        #expect(try tokens("\\`a`") == [])
        #expect(try tokens("<https://example.com/*a*>") == [FlatToken(kind: .url, range: 1..<24)])
        #expect(try tokens("<https://example.com/`a> and `b`") == [FlatToken(kind: .url, range: 1..<23),
                                                                   FlatToken(kind: .inlineCode, range: 29..<32)])
        // Not an autolink: a one-letter scheme, or a space inside.
        #expect(try tokens("<a:*b*>") == [FlatToken(kind: .emphasis, range: 3..<6)])
        #expect(try tokens("<https://x *b*>") == [FlatToken(kind: .url, range: 1..<10), FlatToken(kind: .emphasis, range: 11..<14)])
        #expect(try tokens("<a+b.c-d:*x*>") == [])
        let scheme = String(repeating: "a", count: 32)
        #expect(try tokens("<\(scheme):*x*>") == [])
        #expect(try tokens("<a\(scheme):*x*>") == [FlatToken(kind: .emphasis, range: 35..<38)])
        #expect(try tokens("<ab:c\u{01}*x*>") == [FlatToken(kind: .emphasis, range: 6..<9)])
        #expect(try tokens("<ab:c\u{7F}*x*>") == [FlatToken(kind: .emphasis, range: 6..<9)])
    }

    /// Japanese has no spaces between words, so markers count with a letter or punctuation
    /// right outside them, on either side.
    @Test func markersBetweenJapaneseCharacters() throws {
        let cases: [(text: String, expected: [(MarkdownTokenKind, String)])] = [
            ("エディ太郎の**次男**。", [(.strong, "**次男**")]),
            ("**太字**と*斜体*が同じ行", [(.strong, "**太字**"), (.emphasis, "*斜体*")]),
            ("本文と**太字**と*斜体*", [(.strong, "**太字**"), (.emphasis, "*斜体*")])
        ]
        for (text, expected) in cases {
            #expect(try tokens(text) == expected.map { token($0.0, $0.1, in: text) }, "\(text)")
        }
        let quote = "> 引用と**太字**。"
        #expect(try tokens(quote).dropFirst() == [token(.strong, "**太字**", in: quote)])
    }

    /// An underscore run is no marker with a letter or number right before an opening run or
    /// right after a closing one, as in `snake_case`, Japanese included.
    @Test func underscoresPairUnlessALetterOrNumberIsOutside() throws {
        #expect(try tokens("_a_ と __b__") == [FlatToken(kind: .emphasis, range: 0..<3), FlatToken(kind: .strong, range: 6..<11)])
        let cases: [(text: String, expected: [(MarkdownTokenKind, String)])] = [
            ("「_強調_」", [(.emphasis, "_強調_")]),
            ("文。_強調_ と", [(.emphasis, "_強調_")]),
            ("（__太字__）を", [(.strong, "__太字__")]),
            ("😀_a_😀", [(.emphasis, "_a_")]),
            // A mark after a symbol, as in an emoji presentation sequence, makes no letter.
            ("❤\u{FE0F}_love_ と", [(.emphasis, "_love_")]),
            // A run with letters on both sides neither opens nor closes, so the pair around it
            // stays.
            ("_see snake_case here_", [(.emphasis, "_see snake_case here_")]),
            ("_a_b_", [(.emphasis, "_a_b_")]),
            ("_a _b_", [(.emphasis, "_b_")]),
            ("_a _ b_", [(.emphasis, "_a _ b_")]),
            // Nor does a longer run.
            ("_a ___b_", [(.emphasis, "_a ___b_")]),
        ]
        for (text, expected) in cases {
            #expect(try tokens(text) == expected.map { token($0.0, $0.1, in: text) }, "\(text)")
        }
        for text in ["snake_case_name", "日本語_強調_日本語", "日本語__太字__日本語", "a_b_ c", "_a_b", "1_000_000", "𠮷_a_", "_a_𠮷",
                     "x _ a_", "x _a _", "x ___a___", "x __a_", "x _a__", "\\_a_", "_\u{3000}a_",
                     // A letter followed by marks, as in decomposed text or a variation sequence.
                     "cafe\u{301}_au_.", "テ\u{3099}_強調_。", "辻\u{E0100}_a_.", "कमा_a_ ", "1\u{20E3}_a_ ",
                     "_a_\u{301}"] {
            #expect(try tokens(text) == [], "\(text)")
        }
    }

    /// Only a pair of `~~` is a strikethrough, whatever is around it.
    @Test func doubleTildesAreStrikethroughs() throws {
        #expect(try tokens("~~a~~") == [FlatToken(kind: .strikethrough, range: 0..<5)])
        let text = "日本語~~取消~~日本語"
        #expect(try tokens(text) == [token(.strikethrough, "~~取消~~", in: text)])
        // A single `~` is text, even inside a strikethrough.
        #expect(try tokens("~~10~20~~") == [FlatToken(kind: .strikethrough, range: 0..<9)])
        // Nor does a longer run, which leaves the opening `~~` as it is.
        #expect(try tokens("~~a ~~~ b~~") == [FlatToken(kind: .strikethrough, range: 0..<11)])
        // Nor does one before whitespace, which closes nothing either.
        #expect(try tokens("~~a ~~ b~~") == [FlatToken(kind: .strikethrough, range: 0..<10)])
        for text in ["10~20 と 30~40", "~a~", "x ~~~a~~~", "x ~~ a~~", "x ~~a ~~", "~~a~", "\\~~a~~", "~~a\\~~"] {
            #expect(try tokens(text) == [], "\(text)")
        }
    }

    @Test func underscoresAndTildesFollowThePrecedenceOfOtherConstructs() throws {
        // Within a link label, and around a link.
        #expect(try tokens("[_a_ ~~b~~](c)") == [FlatToken(kind: .link, range: 0..<14), FlatToken(kind: .emphasis, range: 1..<4),
                                                 FlatToken(kind: .strikethrough, range: 5..<10)])
        #expect(try tokens("__[a](b)__") == [FlatToken(kind: .strong, range: 0..<10), FlatToken(kind: .link, range: 2..<8)])
        #expect(try tokens("~~a [b~~ c](d)") == [FlatToken(kind: .link, range: 4..<14)])
        #expect(try tokens("[_a](b) [c_](d)") == [FlatToken(kind: .link, range: 0..<7), FlatToken(kind: .link, range: 8..<15)])
        // Inline code and autolinks keep their insides literal.
        #expect(try tokens("`_a_ ~~b~~`") == [FlatToken(kind: .inlineCode, range: 0..<11)])
        #expect(try tokens("~~a `~~` b~~") == [FlatToken(kind: .strikethrough, range: 0..<12), FlatToken(kind: .inlineCode, range: 4..<8)])
        #expect(try tokens("_a `_` b_") == [FlatToken(kind: .emphasis, range: 0..<9), FlatToken(kind: .inlineCode, range: 3..<6)])
        #expect(try tokens("<ab:_c_~~d~~>") == [])
        #expect(try tokens("_<ab:c>_") == [FlatToken(kind: .emphasis, range: 0..<8)])
        // In headings, blockquotes and list items.
        #expect(try tokens("# _a_ ~~b~~") == [FlatToken(kind: .heading(level: 1), range: 0..<11), FlatToken(kind: .emphasis, range: 2..<5),
                                              FlatToken(kind: .strikethrough, range: 6..<11)])
        #expect(try tokens("> __a__") == [FlatToken(kind: .blockquote, range: 0..<7), FlatToken(kind: .strong, range: 2..<7)])
        #expect(try tokens("> # ~~h~~") == [FlatToken(kind: .blockquote, range: 0..<9), FlatToken(kind: .heading(level: 1), range: 2..<9),
                                            FlatToken(kind: .strikethrough, range: 4..<9)])
        #expect(try tokens("> - [x] ~~done~~") == [
            FlatToken(kind: .blockquote, range: 0..<16), FlatToken(kind: .listMarker, range: 2..<4),
            FlatToken(kind: .taskMarker, range: 4..<7), FlatToken(kind: .strikethrough, range: 8..<16)])
        #expect(try tokens("- [ ] _a_") == [FlatToken(kind: .listMarker, range: 0..<2), FlatToken(kind: .taskMarker, range: 2..<5),
                                            FlatToken(kind: .emphasis, range: 6..<9)])
        // Right after a marker, an underscore run opens.
        #expect(try tokens(">_a_") == [FlatToken(kind: .blockquote, range: 0..<4), FlatToken(kind: .emphasis, range: 1..<4)])
        // A heading's or a list item's closing underscores at the line's end close.
        #expect(try kinds("## __a__\n- _b_") == [.heading(level: 2), .strong, .listMarker, .emphasis])
    }

    /// Markers of different characters nest, and once a pair is made, the runs of other
    /// characters between its markers are text, so tokens never cross.
    @Test func markersOfDifferentCharactersDoNotCross() throws {
        #expect(try tokens("**a ~~b** c~~") == [FlatToken(kind: .strong, range: 0..<9)])
        #expect(try tokens("~~a **b~~ c**") == [FlatToken(kind: .strikethrough, range: 0..<9)])
        #expect(try tokens("_*a_*") == [FlatToken(kind: .emphasis, range: 0..<4)])
        #expect(try tokens("*_a*_") == [FlatToken(kind: .emphasis, range: 0..<4)])
        #expect(try tokens("__a *b__ c* d*") == [FlatToken(kind: .strong, range: 0..<8)])
        #expect(try tokens("~~a **b** c~~") == [FlatToken(kind: .strikethrough, range: 0..<13), FlatToken(kind: .strong, range: 4..<9)])
        #expect(try tokens("**_a_**") == [FlatToken(kind: .strong, range: 0..<7), FlatToken(kind: .emphasis, range: 2..<5)])
        #expect(try tokens("_**a**_") == [FlatToken(kind: .emphasis, range: 0..<7), FlatToken(kind: .strong, range: 1..<6)])
        #expect(try tokens("__~~a~~__") == [FlatToken(kind: .strong, range: 0..<9), FlatToken(kind: .strikethrough, range: 2..<7)])
        #expect(try tokens("~~_a_~~") == [FlatToken(kind: .strikethrough, range: 0..<7), FlatToken(kind: .emphasis, range: 2..<5)])
        // A run of another character left before the pair still opens.
        #expect(try tokens("~~a *b* c~~ *d*") == [FlatToken(kind: .strikethrough, range: 0..<11), FlatToken(kind: .emphasis, range: 4..<7),
                                                  FlatToken(kind: .emphasis, range: 12..<15)])
    }

    @Test func inlineConstructsDoNotSpanLines() throws {
        #expect(try tokens("**a\u{2028}b**") == [])
        #expect(try tokens("`a\u{2029}b`") == [])
        #expect(try tokens("[a\u{0B}b](c)") == [])
        #expect(try tokens("[a](b\u{2028}c)") == [])
        #expect(try tokens("# a\u{2028}**b**") == [FlatToken(kind: .heading(level: 1), range: 0..<3), FlatToken(kind: .strong, range: 4..<9)])
        // After a closing fence, the rest of its line holds inline constructs.
        #expect(try tokens("```\nx\n``` `y`") == [FlatToken(kind: .codeBlock, range: 0..<4), FlatToken(kind: .codeBlock, range: 4..<6),
                                                FlatToken(kind: .codeBlock, range: 6..<9), FlatToken(kind: .inlineCode, range: 10..<13)])
    }

    /// On random texts, every token lies within its line, and tokens nest without crossing,
    /// an enclosing token first.
    @Test func tokensNestWithinLines() {
        let pieces = ["# ", "## ", "#", "> ", " >", "- ", "* ", "1. ", " ", "\t", "*", "**", "***", "`", "``", "```",
                      "[", "]", "(", ")", "](", "<", ">", "<a:", "<https:", "\\", "\"", "'", "a", "あ", "😀", "\n", "\n",
                      "\r\n", "\r", "\u{2028}", "\u{2029}", "\u{0B}", "\u{0C}", "\u{85}", "\u{3000}", "_", "~", "~~", "~~~", "````",
                      "*a*", "**b**", "`c`", "[d](e)", "](f)", "<g:h>", "[*", "*](f)", "``",
                      "https://", "http://a.b/", "https://c.d/(e)", "(https://f.g", "<https://h.i>", "x.y", "@",
                      "-", "---", "___", "- - -", "[ ] ", "[x] ", "[X] ", "- [ ] ", ">>", "> # ", "> - [x] ",
                      "__", "_a_", "__b__", "~~c~~", "b_", "_c", "日_", "_本", "~~d", "e~~", "https://j.k/l_m_", "https://n.o/__p__",
                      "_https://q.r/s_?", "x=_https://t.u/v_", "**https://e.f/a**", "~~https://g.h/a~~", "i.j/", "(_n_)",
                      "https://k.l/*x*/", "/_y_", ":"]
        let breaks: Set<UInt16> = [0x0A, 0x0B, 0x0C, 0x0D, 0x85, 0x2028, 0x2029]
        let tokenizer = MarkdownTokenizer()
        var generator = SplitMix(seed: 0x5EED)
        var nested = 0
        var urls = 0
        for _ in 0..<20000 {
            let count = Int(generator.next() % 16) + 1
            let text = (0..<count).map { _ in pieces[Int(generator.next() % UInt64(pieces.count))] }.joined()
            var state = tokenizer.initialState
            // The document's lines, each with its LF.
            var lines: [String] = []
            var current = ""
            for character in text.unicodeScalars {
                current.unicodeScalars.append(character)
                if character == "\n" { lines.append(current); current = "" }
            }
            lines.append(current)
            for line in lines {
                let units = Array(line.utf16)
                let result = tokenizer.tokenize(line, startingIn: state)
                state = result.endState
                let ranges = result.tokens.map(\.range)
                for (index, token) in result.tokens.enumerated() {
                    let range = token.range
                    #expect(!range.isEmpty && range.lowerBound >= 0 && range.upperBound <= units.count, "\(text.debugDescription)")
                    guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= units.count else { continue }
                    #expect(!UTF16.isTrailSurrogate(units[range.lowerBound]), "\(text.debugDescription)")
                    #expect(range.upperBound == units.count || !UTF16.isTrailSurrogate(units[range.upperBound]), "\(text.debugDescription)")
                    #expect(range.lowerBound == 0 || !(units[range.lowerBound - 1] == 0x0D && units[range.lowerBound] == 0x0A),
                            "\(text.debugDescription)")
                    // Only a code block line covers a line break: its own, at its end.
                    var upper = range.upperBound
                    if token.kind == "codeBlock", breaks.contains(units[upper - 1]) {
                        upper -= 1
                        if units[upper] == 0x0A, upper > range.lowerBound, units[upper - 1] == 0x0D { upper -= 1 }
                    }
                    #expect(!(range.lowerBound..<upper).contains { breaks.contains(units[$0]) }, "\(text.debugDescription) \(token)")
                    if token.kind == "url" {
                        let url = String(decoding: units[range], as: UTF16.self).lowercased()
                        #expect(url.hasPrefix("http://") || url.hasPrefix("https://"), "\(text.debugDescription) \(token)")
                        urls += 1
                    }
                    for later in ranges[(index + 1)...] {
                        let ordered = later.lowerBound > range.lowerBound
                            || (later.lowerBound == range.lowerBound && later.upperBound < range.upperBound)
                        #expect(ordered, "\(text.debugDescription)")
                        #expect(later.lowerBound >= range.upperBound || later.upperBound <= range.upperBound, "\(text.debugDescription)")
                        if later.lowerBound < range.upperBound { nested += 1 }
                    }
                }
            }
        }
        #expect(nested > 1000, "\(nested)")
        #expect(urls > 1000, "\(urls)")
    }
}

struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
