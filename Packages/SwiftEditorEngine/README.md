# SwiftEditorEngine

A UI-independent Swift editor engine inspired by a fixed revision of Monaco / VS Code.
The `EditorEngine` library uses Swift and Foundation only. It has no JavaScript,
Monaco, WebView, SwiftUI, AppKit or UIKit runtime dependency. The separate
`EditorMarkdown` library, which depends on `EditorEngine` and Foundation only, adds a
Markdown line tokenizer.

## Build and use

Requires Swift 6 or newer and macOS 13 or later. Tests run on macOS; other platforms
are not supported or verified.
The package has no third-party dependencies. macOS CLI verification is recorded in
[the documentation index](Documentation/README.md#verification-boundary).

From this directory:

```sh
swift build -j 2
swift test -j 2
swift run -j 2 editor-example
swift run -c release -j 2 editor-benchmark
```

Add the directory as a local Swift package in Xcode, or from another package:

```swift
.package(path: "../SwiftEditorEngine")
// In the target dependencies:
.product(name: "EditorEngine", package: "SwiftEditorEngine")
// Optionally, for the Markdown line tokenizer:
.product(name: "EditorMarkdown", package: "SwiftEditorEngine")
```

The runnable [example](Sources/EditorExample/main.swift) uses only public APIs. It
creates a document and session, requests and accepts completion, types text, receives
provider diagnostics, collapses a fold and executes undo/redo, then disposes resources.

```swift
import EditorEngine

@MainActor func editExample() throws {
    let workspace = EditorWorkspace()
    let document = try workspace.createDocument(id: "notes", text: "Hello 😀\n")
    let editor = try EditorSession(document: document)
    let observation = try document.observe { event in
        // Snapshot, selections and semantic ranges are consistent here.
        if event.changes.contains(.text) { print(event.version, document.snapshot.text) }
    }
    try editor.move(.lineEnd)
    try editor.type("!")
    try document.undo()
    observation.cancel()
    try workspace.dispose()
}
```

If imported platform frameworks also define `TextRange`, qualify it as
`EditorEngine.TextRange` (or use a local typealias).

## Responsibilities and supported features

The application owns rendering, font measurement, wrapping, input events, OS IME
connection, clipboard, windows, parsing, type analysis, language servers and transport.
The engine owns text, editing, history, sessions, tracked ranges and provider requests.
It neither measures glyphs nor assumes monospaced text.

| Area | Public API and behavior |
| --- | --- |
| Text | `Document`, immutable `TextSnapshot`, lines, ranges, normalized EOL, version, UTF-16 offsets |
| Editing | Simultaneous `TextEdit` transactions, preflight validation, grouped undo/redo, literal/regex search and replacement |
| Sessions | Directed multiple selections with a primary selection, grapheme movement and deletion, typing the same or per-selection text, independently shared sessions, selections restored by undo/redo |
| Input and layout | Begin/update/commit/cancel composition; `LayoutAdapter` for visual rows, preferred advances and display-position resolution |
| Semantics | Lexical and semantic tokens, diagnostics, decorations, generic tracked ranges, nested folds and per-session collapse state, inlay hints |
| Line tokenization | A `LineTokenizer` the document runs incrementally and synchronously on every edit, as Monaco's tokenization support does; per-line tokens and the lines each notification retokenized |
| Language features | Completion, hover, signature help, definition, references, document symbols, rename, code actions, formatting; also providers for tokens, diagnostics, folds and hints |
| Lifecycle | Request status/results and notifications, explicit cancellation, version/provenance validation, provider registration/unregistration, disposal |
| Workspace editing | Resolve open documents by ID, mandatory target versions, preflight all targets before any change, route provider edits into normal history |

## Positions, strings and boundaries

`Position(line, column)` is **zero-based**. Columns and document offsets count UTF-16
code units, not bytes, Unicode scalars, Swift `Character`s or visual advances.
`TextRange` is ordered and half-open; a collapsed range is an insertion point.
Selections preserve anchor/head direction. The first selection is the leftmost after
canonicalization; overlapping selections, duplicate carets and carets touching a selection
merge, retaining the direction of the first range in sorted order. Touching non-empty
selections stay apart, so adjacent occurrences can be selected separately.
`primaryIndex` names the primary selection, which `setSelections(_:primary:)` chooses and
which follows its selection through sorting, merging, edits and undo/redo. Input methods
and scrolling should follow `primarySelection`.

`type(_:)` inserts the same text at every selection; `type(_ texts:)` inserts `texts[i]`
at `selections[i]`, for input that differs per caret such as a newline with each line's
indentation or one line of a pasted block per caret. Each caret ends after its own text.
`replace(_:selecting:historyGroup:)` applies arbitrary edits as one undo step and places
each selection at offsets the caller computes for the edited text, for commands such as
swapping the characters around each caret.
For movements the application's layout defines, such as by word or to a visual line
boundary, `move(extendingSelection:to:)` moves each selection's head to the position a
closure returns for it, and `delete(to:historyGroup:)` deletes from each caret to such a
position, deleting non-empty selections as they are. The closures run with the document
locked, as layout callbacks do.

`TextSnapshot.offset(at:)` and `position(at:)` are exact conversions. Bounds errors,
reversed ranges, surrogate-pair interiors and CRLF interiors throw; they are never
silently clamped. Scalar boundaries inside a combining sequence or emoji grapheme are
legal programmatic positions. Movement chooses extended grapheme boundaries. Deletion
from a boundary deletes the adjacent grapheme or a complete line separator; deletion
from an interior scalar boundary expands to the containing grapheme;
`deletionRange(ofCaretAt:forward:)` returns that range for one caret, for commands that
delete some carets differently. `characterRange(containing:)` returns the grapheme or line
separator that contains a code unit, for commands that act on the characters around a caret
themselves. Selected ranges are explicit programmatic ranges and can
intentionally edit individual scalars.

There is no implicit conversion to Swift `String.Index`. To work with returned line
strings, use their `utf16` view and convert to `String.Index` only when that conversion
is valid for the operation. The snapshot functions avoid dependence on Swift string
index identity. Visual positions are separate: `DisplayPosition` and its `advance`
unit are defined by the application. A `LayoutAdapter` receives the current immutable
snapshot; it must compute positions for that version and return valid logical positions.
During engine calls to the adapter, mutations to that document and its sessions throw
`reentrantMutation`. Adapter errors propagate; the mutation guard is released on failure.
Install it with `session.setLayout(adapter)`. The engine preserves the adapter's
preferred horizontal advance across vertical moves. Without extending, a non-empty
selection moves up from its start and down from its end, as backward and forward
movement collapse to those edges. Operations an adapter defers, such as unregistering
a provider, run after the new selection is installed and announced.
Without an adapter, vertical movement and display selection throw.

`EndOfLine` is explicit and immutable per document. Loading and inserted text normalize
CRLF and lone CR to LF or CRLF as selected. Empty documents have one empty line;
trailing newlines add an empty final line. Exact UTF-16 equality determines no-op edits,
so canonically equivalent but differently encoded Unicode text can be replaced.
Normalization matches CR and LF code units exactly and preserves all other units,
including combining marks immediately after a newline.

Regex search follows the fixed reference's line-local/multiline distinction. Patterns
containing a newline or a regex escape `\n`, `\r` or `\W` search across lines; other
patterns search each logical line separately, including empty lines. Cross-line searches
run on a view whose line breaks are LF, as the reference does: `\n` matches every line
break in CRLF documents too, `\r` never matches one, and captures contain LF line breaks.
`^` and `$` match
line boundaries, and `^` also matches at the end of a document that ends with a line
break, as in the reference. A search scope only limits where matches may lie: `^`, `$`, whole-word
boundaries, `\b` and lookaround still see the text around the scope, so a scope that
starts or ends inside a line or word does not create a line start, line end or word
boundary there. This intentionally differs from the reference, which searches the
scoped text alone.
Capture groups and replacements use Foundation regex syntax, with `$$` retained as an
additional spelling for a literal dollar. Backslash escaping and capture-number parsing
are handled by Foundation; for example, `\$1` is literal `$1`, and `$12` means capture 1
followed by `2` when the expression has only one capture group. Search and replacement
reject matches whose boundaries fall inside a surrogate pair or CRLF. When the regex
engine gives up, for example by exhausting its backtracking stack on a long subject,
search and `replaceAll` throw `searchFailed` instead of returning the matches found so
far; `replaceAll` then leaves the document unchanged. A query that is not a valid regular
expression throws `invalidPattern`. The scope is checked even for an empty query.

## Transactions, history and notifications

`Document.apply(_:expectedVersion:historyGroup:)` interprets every range against the
same pre-edit snapshot. Unordered inputs are sorted. Out-of-bounds ranges, overlapping
edits and edits with identical starting offsets are rejected as a whole. Touching edits
with distinct starts are coalesced into one replacement, including for marker tracking.
An optional expected version rejects stale edits. No-op batches do not advance version
or history; typing unchanged text still collapses selections.

One effective batch is one history entry. Consecutive entries with the same non-nil
group string form one undo step, unless any session's selections changed between them,
as when a caret moves elsewhere; `endHistoryGroup()` sets an explicit boundary.
`beginHistoryGroup(_:)` sets a boundary and holds the group open, as `heldGroup`, until
`endHistoryGroup()`:
its entries form one undo step even when selections change between them, which suits one
operation that edits and selects in several steps. Undo or redo still ends the step, and a
composition records its own step without releasing the group. While a group is held,
`endHistoryGroup()` closes only that group's step, so a step of another group, such as
typing after the last held edit, can still continue. A new
edit after undo clears redo. Versions are monotonically increasing, including undo,
redo and provisional input. Undo/redo restores session selections saved in the entry
for sessions still attached; later-created sessions track the inverse/forward edits.
Semantic data follows range tracking and invalidation, rather than restoring an old
provider result on undo.

Notifications are synchronous on the main actor, after all affected text, selections,
ranges and request statuses have changed. Undo/redo and workspace transactions emit
only after the final consistent state is installed. `DocumentEvent.batches` contains
sequential edit batches; offsets within each batch refer to that batch's pre-edit text.
`DocumentEvent.kind` names the operation that caused the notification, while
`DocumentEvent.changes` lists every kind of state it changed, because one operation can
change several: an edit can move selections, track or stale semantic data and invalidate
request statuses, and a provider result changes both a request status and semantic data.
React to `changes` rather than `kind`. `text` covers the text and version, `selection`
the selections of any session or a session's disposal, `composition` provisional input,
`semantics` semantic data, its freshness or any session's collapse state, `requests`
the document's request statuses, and `lineTokens` that lines were tokenized again,
even to the same tokens, or lost their tokens, as `DocumentEvent.retokenizedLines`
names. Other flags are set only when that state changed during the
operation, so a notification can carry an empty set. Operations that replay several
steps, such as undoing a grouped entry or cancelling a composition, report a state that
changed along the way even if it ends where it started.
Callbacks can read state and cancel subscriptions. Reentrant document edits, session
changes, disposal and provider registration (for any language, while any document's
notification runs, including standalone documents' and other workspaces') throw
`reentrantMutation`; schedule a later
main-actor task to edit in response to an event. Unregistering a provider and
`cancelRequest` cannot throw, so when called from a notification or a layout-adapter
call they take effect after every document's callbacks have finished, including those
of standalone documents outside the workspace, and after any operation that notifies
before finishing its work (committing a composition with text, or disposing or closing a
document, session or workspace), with their own
notifications; listeners of the current notification never observe their effects.
Cancelling an observation takes effect immediately.

Workspace transactions require **already-open** targets. Missing documents, duplicate
target IDs, stale versions, active compositions or invalid edits fail before any target
changes. During notifications all targets have their final state, and writes to all
targets are blocked, including targets with empty or no-op edit arrays. Only documents
with effective changes advance version, receive a history entry and emit an edit event.
Workspace-wide undo coordination is the application's responsibility; no file creation or filesystem edit
is implied by a document ID. Use `DocumentEdits(snapshot:edits:)` for edits retained
across asynchronous work: it binds the target to the snapshot's document instance as
well as its version. Closing and reopening the same ID therefore rejects old edits
even if the version number repeats. The ID/version initializer addresses whichever
document currently owns that ID and is suitable for immediate application-directed
edits; it does not identify a particular document lifetime.

A composition is a provisional document transaction: begin it on the session's
selections, update the marked text and UTF-16 marked selection, then commit one undo
step or cancel without adding history. Every selection receives the same marked text,
as an input method drives the primary one; `markedRanges` holds one range per selection
and `markedRange` the primary's. When an input method also replaces text beside its marked
text, pass `replacingBefore`/`replacingAfter` UTF-16 counts measured against the primary
marked range; every marked range widens by them. Widened ranges that would overlap are
rejected. Emptied marked ranges that meet merge into one, together with their selections. Other text edits and undo/redo are blocked while it
is active. Beginning and every update/end emit composition events. The document
retains rollback information independently of the originating session; use
`document.cancelActiveComposition()` if that session has been released. Document
shutdown always cancels provisional input before releasing resources.

## Semantic data and range tracking

`semantics(in:)` returns a versioned `SemanticView` containing only items intersecting
the requested logical range (boundary-touching items are included). Setters validate
complete result arrays before replacing them. Provide the source version for tokens,
diagnostics, folds and hints. Register arbitrary markers with `trackRange`, look them
up by ID with `trackedRange`, and explicitly remove them when no longer needed.

For insertion at a range's start/end, `RangeStickiness` controls inclusion:

| Stickiness | Start affinity | End affinity |
| --- | --- | --- |
| growBoth | before | after |
| growNeither | after | before |
| growBefore | before | before |
| growAfter | after | after |

Endpoints inside replaced text collapse to the replacement's start or end according
to affinity. An endpoint at the start of replaced text is a boundary rather than part
of it and stays before the new text, so a range that contained the replaced text keeps
the replacement and a range that ended there does not grow. Endpoints at the old
replacement end follow its new end; positions after
an edit shift by the UTF-16 delta. Inverted ranges collapse. Endpoints that become
surrogate or CRLF interiors through newly joined text snap in their affinity direction.
This intentionally differs from VS Code's legacy common-prefix marker rules.
Session endpoints use after affinity. Tracking is not an exact semantic undo mechanism:
a collapsed diagnostic or marker need not regain its former span when text is restored.

`SemanticView` reports a `SemanticFreshness` for tokens, semantic tokens, diagnostics,
folds and inlay hints: `unavailable` when the document has no data of that kind,
`current` when it was computed for the view's version, and `stale(version:)` when it
was computed for an earlier version and its ranges have been tracked since. Documents
start with every kind unavailable. Setting a result, including an empty one, makes it
current. Text edits, undo and redo track tokens, semantic tokens, diagnostics and folds
(`growNeither` for tokens and diagnostics), making them stale, so highlighting stays in
place until the next result arrives; tokens that collapse are dropped. Inlay hints are
removed and become unavailable, because their edits are bound to the version they were
computed for. Whether a newer result is coming is a request status, not a freshness.
Folds are line-based: a fold covers the lines from its start line to its end line, or
to the line before when it ends at column 0, so a heading fold that ends where the next
heading starts does not cover that heading. Collapsing a fold hides every covered line
after its first. Folds must cover several lines and nest by line: a fold that shares a
line with a fold it is not inside is rejected, because collapsing either would hide
part of the other. Folds track their ranges, and tracked folds that stop meeting these
rules disappear. Folds track with `growNeither`, so text inserted at a fold's start or
end stays outside it: pressing Enter at the start of a heading moves the heading's fold
with it, and typing at the start of the next heading does not extend the fold before it.
Folds are ordered by start line, outermost first.
Collapse state is per session. Providers usually rebuild folds with fresh IDs, so when
new folds are set, each collapsed fold passes its state to the new fold with the same ID,
else to the one covering the same lines, else to the outermost one starting on the same
line, comparing the collapsed fold's tracked position. A collapsed fold without a new
counterpart opens. A caret is never hidden: before every notification, a collapsed fold
that hides a caret of its session opens, whether an edit, a move, undo or new folds put
the caret there. Collapsing a fold moves that session's carets inside it to the end of
the fold's first line; during that session's composition, a collapse that would hide its
caret throws `compositionActive`. Provider registry changes
invalidate affected retained responses and remove semantic data produced by providers,
leaving those kinds unavailable, from every affected document before notifying any document;
all affected documents reject edits and disposal until these notifications finish.
Explicitly supplied application data has independent ownership.

To accept an inlay hint's edits, use the view's version:

```swift
let view = try document.semantics()
if let hint = view.inlayHints.first {
    try document.apply(hint.edits, expectedVersion: view.version)
}
```

## Line tokenization

A `LineTokenizer` turns one line and the state the previous line ended in into the
line's tokens and the state it ends in, like Monaco's tokenization support. Pass one to
`Document(id:text:language:endOfLine:lineTokenizer:)` or `setLineTokenizer(_:)`, which
tokenize the whole text at once; `setLineTokenizer(nil)` removes the tokens. The line
text includes its line break (the last line has none) and `LineToken.range` counts its
UTF-16 units, so a token can cover the break, as a code block does to style empty lines.
Ranges must stay within the line and off surrogate-pair and CRLF interiors.

Every text change, whether an edit, undo, redo, a workspace transaction or provisional
input and its cancellation, retokenizes synchronously before the notification: from the
first changed line onward, stopping after the changed lines at the first line that ends
in the state it ended in before. Each line keeps its state and tokens as lines are
inserted or removed before it. `lineTokens(in:)` returns the tokens of a line range in
document positions; a token covering a line break ends at the start of the next line.
`DocumentEvent.retokenizedLines` lists the lines tokenized since the previous
notification, or every line when the tokenizer is removed or the document disposed, numbered in the text the notification describes, so it includes every
edited line and spans all batches of an undo or redo. An app restyles those lines only.
Line tokens are independent of `tokens`: they are not tracked through edits, and
neither `setTokens` nor provider registry changes replace or remove them.

`EditorEngine` contains this mechanism only; language rules live elsewhere, such as
`MarkdownTokenizer` in `EditorMarkdown`, so the engine itself still includes no parser.
Unlike provider parsing, line tokenization runs on the main actor. Each run covers only
the changed lines and those their states reach. A keystroke should take at most 16 ms
(one 60 Hz frame) even when a state change reaches the end of a draft of about 25,000
UTF-16 units, the size the application benchmarks; keep tokenizers to simple per-line
scanning. The cost grows with the lines a state change reaches.

`MarkdownTokenizer` recognizes headings with their level, strong, emphasis,
strikethrough, inline code, fenced code blocks, links, list markers, task list items'
`[ ]` and `[x]`, blockquotes, thematic breaks and URLs, exposed as
`MarkdownTokenKind` with conversions to and from
token kind and modifier strings. A fence is a run of three or more backticks or tildes
after any spaces and tabs. A line starting with a fence opens a block, and so does one
with a fence right after a list marker, whose marker keeps its token and whose code token
starts at the fence. A backtick fence with a backtick after it on its line opens none, and
the line is text, as in CommonMark. Only the next line starting with a fence of the same
character at least as long closes the block, as in CommonMark, and the rest of the closing
line is text; lines indented without a fence are not code. A fence left unclosed runs to
the end of the document, as in CommonMark; the block's lines but the closing one are
tokens including their line breaks. A line starts with at most one heading, blockquote,
thematic break or list marker. A thematic break is a line of three or more of one of `-`,
`*` and `_` and blanks only, so `- - -` is no list item, except that right after a
paragraph line a single run of hyphens such as `---` is none, as CommonMark makes it the
underline of a heading, which is not recognized. `MarkdownTokenizer.isThematicBreak(_:)`
applies the same rule to a line's text, taking the line before as no paragraph line. A
paragraph line holds none of these constructs and is neither blank nor a fence's or a code
block's; whether the line before is one is part of the state, so a line turning into or
out of one retokenizes the line after it too. A list marker may be followed by a task list
item's `[ ]` or `[x]` and a blank, unless its number has digits other than ASCII ones,
which the marker itself allows. After a blockquote's `>` comes a heading, a list marker or
a nested blockquote holding the same, each token starting at its marker, but no thematic
break or fence. The text after the markers, unless a fence opens a block there, and
headings and blockquotes, hold inline constructs, which stay within the line, which LF,
VT, FF, CR, NEL, U+2028 and U+2029 all end, and follow CommonMark's precedence: backslash
escapes, then inline code and autolinks, whose contents stay literal, then links, whose
labels may contain balanced brackets and whose destinations balanced parentheses or `<…>`,
then strong (`**` or `__`), emphasis (`*` or `_`) and strikethrough (`~~`; a single `~` is
text). A marker pairs with the nearest run of its character before it that may still open,
which `~~` before whitespace does not. `*` and `~` ignore the letters around their
markers, so markers between Japanese characters count, while `_` is no opening marker
right after a Unicode letter or number, with any marks after it, nor a closing one right
before a letter, mark or number, as in `snake_case`. Underscores inside a URL of the text
outside code and autolinks, in link labels too, are no markers, except those among the
`?`, `!`, `.`, `,`, `:`, `*`, `_`, `~`, `'`, `"` and `)` closing no `(` ending the URL,
which GitHub leaves out of an autolink; they may close a construct around the URL but open
none. Neither are those of a link the detector finds at a scheme that is no URL, as one
too long for it to see whole or one starting before the scheme. Once a pair is made, the
runs of other characters between its markers no longer open, so markers of different
characters never cross, and no pair spans the boundary of inline code, an autolink or a
link. Escapes and autolinks have no token of their own. Tokens nest without crossing, an
enclosing token before the tokens inside it, so an application can style the inner ones on
top of the outer.

A `url` token marks an http or https URL that can be opened: a link destination starting
with `http://` or `https://` in any case (inside the brackets of `<…>`, never the label),
the inside of an autolink with such a scheme outside link labels, or a URL in plain text.
Plain text is what lies outside inline code, autolinks, links, the markers of strong,
emphasis and strikethrough and line-start markers, so it includes the text inside strong,
emphasis, strikethrough, headings and blockquotes, but never code blocks. `NSDataDetector`
finds the URLs there, and only those written starting with `http://` or `https://` count;
a URL never extends beyond its span of plain text, and the detector's result is not
adjusted. A token covers the text as written, backslash escapes included;
`MarkdownTokenizer.address(ofURLTokenAt:in:inLinkDestination:)` gives the address it
stands for, with the escapes resolved except inside an autolink, as CommonMark does.

The detector's results depend on text far from them, and a long line takes it longer than
a keystroke may, so it sees a window around each `http://` or `https://` instead of the
whole span. The window starts before the scheme by the printable ASCII characters other
than a space that run up to it (at most 64) and then up to 8 more characters, so that
`xhttps://…` and `1https://…` have no URL while `あ1https://…` does. It ends 128 UTF-16
units after the scheme's start, a distance that doubles while the URL may go on past the
window: while the link the detector found at the scheme ends within 16 units of the
window's end with no whitespace between, while the text from that link's end, or the
scheme's when there is none, to the window's end is printable ASCII a URL may hold (no
space, `"`, `<` or `>`), and, up to 1,024 units after the scheme, while the text from the
scheme to the window's end has no whitespace and leaves a `(`, `[` or `{` open that a
bracket beyond the window closes. The window stops growing at 2,048 units or once it holds
two more `http://` or `https://` after that link, so few growing windows overlap, and it
never leaves the span. A link starting at the scheme in the last window is a URL unless it
starts inside a link found at an earlier scheme or the window still cuts it: it ends
within 16 units of the window's end with no whitespace between, or the window has reached
2,048 units and ends in printable ASCII a URL may hold that runs from the link's end. A
cut link also covers the printable ASCII a URL may hold right after it, so a URL longer
than the largest window, as URLs joined without spaces may be to the detector, gives no
token rather than part of it. Where the detector ends a URL well before the window's end
and text other than ASCII follows, as in `…/abc.日本語/…` past the first window, the token
holds only that part. A link starting before the scheme is no URL, and its window does not
grow. Every scheme has its own window, which depends only on the text around it, so an
edit changes only the windows that hold it. Results are cached by window text in each
tokenizer, in two generations of up to 1 MB of window text each, so a keystroke runs the
detector only for the windows around it, a fraction of a millisecond for a 128-unit
window. The detector slows on text other than ASCII after an open bracket, where one
2,048-unit window takes about 15 ms. Detecting every URL of text the tokenizer has not
seen costs more: a line of 22,000 UTF-16 units with 100 to 650 URLs takes 20 to 45 ms the
first time, and one made only of URLs joined by `&` without spaces several hundred.
So the tokenizer also has the detector see the windows each line would have in any other
state it could start in, outside a code block or inside one of another fence, and drops
their tokens. When a fence opens or closes, the lines whose state changes find their
windows cached, even in a draft opened inside an unclosed code block: closing that fence
in a draft of 25,000 UTF-16 units with about 150 URLs takes about 6 ms rather than 16. In
exchange, text in a code block costs what the same text costs outside one, though it has
no `url` token: opening that draft takes about 12 ms rather than 1, opening or pasting
the long lines above inside a code block the times given for them, and a keystroke in
such a line up to about 3 ms; its windows fill the same cache. To leave out the
underscores inside URLs, a span of plain text holding an underscore is searched for URLs
before the markers pair too, and the parts markers then split it into are searched again.
The detector finds no URL right after `__`, so the window of a scheme right after
underscores that may open is searched on its own as well.

## Providers, async results and concurrency

Mutable workspaces, documents, sessions, registrations and subscriptions are
`@MainActor` isolated. Immutable snapshots and result models are `Sendable`. A provider
receives a snapshot, feature, optional position/range and optional rename text. It can
send the snapshot to a detached analysis task; CPU-heavy parsing should not run on the
main actor. The engine does not include any parser or LSP client; line tokenizers, such
as the Markdown one, are the incremental exception described in
[Line tokenization](#line-tokenization).

Register a `LanguageProvider` or `ClosureProvider` with a language and feature set;
`"*"` matches every language. The last matching registration is selected. The app can
aggregate providers inside that boundary. Keep the returned `Subscription` and call
`cancel()` to unregister. The [integration tests](Tests/EditorEngineTests/LanguageTests.swift)
show deterministic providers for every feature, including result-edit application.

`request` retains `pending`, then `ready`, `failed`, `cancelled` or `invalidated` status
for each document/feature; query it with `status(documentID:feature:)`. Different
features can be requested independently. A new request for the same key supersedes
and cancels its predecessor. The package checks document object identity, version,
request identity and registration when a result returns. Editing, closing/replacing
the document, unregistering/replacing providers or disposal prevents obsolete results
from being published. Even providers that ignore cancellation cannot publish old data.
Every registry change for a matching feature invalidates its request cache.

Provider failures are thrown and retained as `failed(Error)`, never converted to empty
results. Invalid result kinds, ranges, symbol containment and target edits also fail,
with `invalidProviderResult`, so they cannot be mistaken for errors in the request's
own arguments. This covers fold sets that do not nest or repeat IDs, and edit targets
that were open neither when the request started nor now. A result that only the
intervening changes broke fails with `staleResult` instead, because requesting again
can succeed: an edit target opened, closed or reopened during the request, or edited
since the version it had when the request started, and likewise a navigation location
in such a document, whose range would point at changed text.
An empty successful result remains `ready`. `cancelRequest` cancels a particular
document/feature.

A request that ends before publishing records why at that moment, and both its status
and what `request` throws follow from that reason alone, whether or not the provider
honors cancellation:

| Reason | Status | `request` throws |
| --- | --- | --- |
| The caller's task is cancelled | `cancelled` | `CancellationError` |
| `cancelRequest` | `cancelled` | `EditorError.cancelled` |
| A newer request for the same document/feature | the newer request's status | `EditorError.staleResult` |
| Edit, undo/redo, provider registry change, close or disposal | `invalidated` (close removes it) | `EditorError.staleResult` |
| The provider throws, with none of the above | `failed(error)` | the provider's error, unchanged |

The first recorded reason wins. A caller whose task is cancelled always receives
`CancellationError`. `request` returns as soon as the reason is recorded; it does not
wait for the provider. Each ending cancels the provider task, but cancellation is
cooperative: a provider that ignores it may keep computing, and its result is discarded.
A `CancellationError` thrown by the provider itself, without any of these reasons, is a
provider failure.

Use `workspace.apply(response, item:)` to accept completion, code-action, rename or
formatting results; other responses throw `notApplicable`. This validates retained
request provenance, including that no newer request replaced it, as well as source and
target versions, then routes edits through workspace transactions and normal history.
Provider result edits are bound to target instances open when the request started.
Reopening a target during a request rejects the result; reopening it after the result
arrives rejects its application before any document changes. This target binding also
survives extracting a `WorkspaceEdit` from the returned result. Targets must already
be open when the request starts.
Navigation locations may name unopened documents; the app resolves/opens those before
moving a session. Actual workspace-edit targets must be open. Formatting is represented
by versioned workspace edits, allowing document or range formatting through request
arguments. Completion items supply their complete edits; snippets and arbitrary
provider commands are not interpreted by this package. As the Language Server Protocol
allows, signature help may name an active signature or parameter outside its lists; the
engine resets such an `activeSignature` to 0 and such an `activeParameter` to `nil`, so
apps can index with them whenever `signatures` is not empty.

## Ownership and shutdown

A workspace strongly owns open documents and registered providers. A session strongly
owns its document; the document references sessions weakly, so multiple sessions share
text without a retain cycle. A standalone `Document` can be used without a workspace;
provider requests and cross-document edits require a workspace.

A document retains observation closures; cancel observations explicitly, especially
when a closure captures an application owner. Registration tokens and observation
tokens are explicitly cancelled, rather than relying on deinitialization timing.
`Subscription.cancel()` is idempotent. Dispose sessions to detach them and release
layout adapters. `closeDocument` disposes a document and attached sessions, cancels
requests and removes it from the workspace; its request statuses are already gone
during its disposal notification. Closing a document or disposing its
workspace from that document's notification throws `reentrantMutation`, including
within its disposal event. `hiddenLineRanges()` is a read operation and can be called
from notifications while the session and document remain alive.
`Document.dispose` releases histories,
semantic data and subscribers. `workspace.dispose` disposes all owned documents in ID
order, providers and requests; while one document's disposal notification runs, the
others still reject writes. Registry changes also notify documents in ID order. Previously obtained snapshots remain readable across shutdown.
Disposed mutable objects reject subsequent operations; reading the last text snapshot
is allowed. The app must cancel/finish its provider-side analysis resources too.

## Storage, verification and limits

A persistent balanced UTF-16 rope uses leaves of at most 1,024 code units, augmented
with subtree UTF-16 length and newline counts. Local edits copy bounded leaves and
paths, not the entire document. Snapshots share immutable nodes. Position lookup is
logarithmic in tree size plus a bounded leaf scan. Tracking cost also depends on attached
sessions and semantic-range count. Whole-word search treats letters, combining marks, numbers and underscore as word
characters. As in the reference, a match edge is a word boundary when the character
beyond it or the match's own character at that edge is not a word character, so `#`
matches in `#heading`. Regex matches that end inside a surrogate pair or CRLF are omitted because
they cannot be safely edited. Public text export and Foundation regex search
materialize the document; search cost includes line traversal and regex matching. Regex complexity
also depends on the pattern. Grapheme operations materialize the current logical line.
Semantic queries currently filter arrays; there is no interval index or viewport cache.
History and explicitly retained snapshots can grow memory until released/disposed.

[Benchmarks](Documentation/Performance.md) record load, local edit, position conversion
and search for explicit document sizes, plus a matched flat-buffer snapshot comparison.
They support the persistent-tree choice; they are not a real-time latency guarantee.
The [documentation index](Documentation/README.md) links the reference provenance,
fixture correspondence, licenses and verification boundary.

Diff editors, minimaps, VS Code extensions, Monaco API compatibility, syntax/type
analysis, LSP transport, OS input integration, snippet expansion and pixel rendering
are outside the scope. The engine includes the feature models and behavior above;
concrete language intelligence is supplied by application providers.

## License

MIT. See [LICENSE.txt](LICENSE.txt) and
[third-party notices](THIRD_PARTY_NOTICES.md) for copyright notices and upstream licenses.
