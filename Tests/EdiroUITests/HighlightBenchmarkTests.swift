import AppKit
import EdiroCore
import EditorEngine
import EditorMarkdown
import Testing

@testable import EdiroUI

extension AppKitTests {
  struct HighlightBenchmarkTests {
    // EDIRO_BENCHMARK=1 swift test -c release --filter HighlightBenchmarkTests
    // 打鍵 1 回の同期処理 (エンジンの編集、行の再トークン化、本文の写しへの反映、属性の反映) を
    // 測る。レイアウトと描画は含めない。CI の合否を実時間の閾値に依存させない。
    @Test(.enabled(if: ProcessInfo.processInfo.environment["EDIRO_BENCHMARK"] == "1"))
    func measureKeystroke() throws {
      let state = makeState()
      let attributer = MarkdownAttributer(theme: state.theme, preferences: state.preferences)
      for (name, unit) in [("links", Self.links), ("bareURLs", Self.bareURLs)] {
        for size in [2500, 25000] {
          let body = Self.body(of: unit, size: size)
          let opened = ContinuousClock.now
          _ = Document(id: "open", text: body, lineTokenizer: MarkdownTokenizer())
          let openMs = opened.duration(to: .now) / .milliseconds(1)
          // 本文全体が閉じていないフェンスの中にある文書を開く時間。
          let openedFenced = ContinuousClock.now
          _ = Document(id: "openFenced", text: "```\n``\n" + body, lineTokenizer: MarkdownTokenizer())
          let openFencedMs = openedFenced.duration(to: .now) / .milliseconds(1)
          // 先頭は、もう 1 文字でフェンスになる行にしておく。開く向きは本文の前に置き、閉じる
          // 向きは開いたフェンスの次に置く。
          let opening = try Editing(text: "``\n" + body, attributer: attributer)
          defer { opening.observation?.cancel() }
          let closing = try Editing(text: "```\n``\n" + body, attributer: attributer)
          defer { closing.observation?.cancel() }
          let snapshot = opening.document.snapshot
          let middleLine = try #require(
            (snapshot.lineCount / 2..<snapshot.lineCount).first {
              (try? snapshot.line($0).hasPrefix("本文")) == true
            })
          let middle = try opening.measure(at: Position(middleLine, 3), "a")
          // 素の URL の中への打鍵。毎回違う文字を打ち、検出結果を使い回せないようにする。
          let urlColumn = try (snapshot.line(middleLine) as NSString).range(of: "docs").location
          let inURL =
            urlColumn == NSNotFound
            ? nil : try opening.measure(at: Position(middleLine, urlColumn), distinct: true)
          let open = try opening.measure(at: Position(0, 2), "`")
          let close = try closing.measure(at: Position(1, 2), "`")
          // 本文をまだ一度も本文としてトークン化していない状態で、フェンスを閉じる 1 打鍵。
          var coldCloses: [Double] = []
          for _ in 0..<5 {
            let cold = try Editing(text: "```\n``\n" + body, attributer: attributer)
            defer { cold.observation?.cancel() }
            coldCloses.append(try cold.time(at: Position(1, 2), "`"))
          }
          #expect(middle.lines == 1)
          #expect(open.lines == opening.document.snapshot.lineCount)
          #expect(close.lines == closing.document.snapshot.lineCount - 1)
          print(
            "BENCH \(name) utf16=\(opening.document.snapshot.utf16Count) lines=\(opening.document.snapshot.lineCount) openDocumentMs=\(openMs) openFencedMs=\(openFencedMs) middleMedianMs=\(median(middle.times)) inURLMedianMs=\(inURL.map { median($0.times) } ?? .nan) inURLMaxMs=\(inURL.map { $0.times.max()! } ?? .nan) fenceMedianMs=\(median(open.times)) fenceMaxMs=\(open.times.max()!) closeMedianMs=\(median(close.times)) closeMaxMs=\(close.times.max()!) coldCloseMedianMs=\(median(coldCloses)) coldCloseMaxMs=\(coldCloses.max()!)"
          )
        }
      }
    }

    /// 素の URL を多く含む 1 行。longLine は和文と URL が空白なしで混ざる 2.2 万字ほどの行。
    /// dense は空白で区切った URL が並ぶ行、notes は URL の直後に `(注n）` が続く行。
    @Test(.enabled(if: ProcessInfo.processInfo.environment["EDIRO_BENCHMARK"] == "1"))
    func measureLongLine() throws {
      let prose = String(repeating: "日本語の文章がここに続きますが途中に句読点を含めない長い文になっています", count: 5)
      try measureLines([
        ("longLine", { prose + "https://example.com/docs/page-\($0)を参照し、" }, 22000),
        ("dense", { "https://example.com/docs/page-\($0) " }, 22000),
        ("notes", { "本文の続きhttps://example.com/docs/page-\($0)を参照(注\($0)）し、" }, 22000),
        // 空白なしで URL が並ぶ行 (JSON の配列や、カンマでつないだ URL)。
        ("quoted", { "\"https://example.com/docs/page-\($0)\"," }, 22000),
        ("joined", { "https://example.com/docs/page-\($0)," }, 22000),
      ])
    }

    /// `_` を含む URL が並ぶ 1 行。`_` のある本文は、記法の対応付けの前にも URL を検出する。
    /// underscored は記法のない行、emphasized は URL を `_` の斜体で囲み、閉じの `_` が URL の
    /// 末尾に付く行、strong は URL を `__` の太字で囲む行。記法で区切った区間は、検出し直す窓が増える。
    @Test(.enabled(if: ProcessInfo.processInfo.environment["EDIRO_BENCHMARK"] == "1"))
    func measureUnderscoredURLs() throws {
      try measureLines(
        [
          ("underscored", { "https://example.com/docs/page_\($0)_v2 " }, 22000),
          ("emphasized", { "_see https://example.com/docs/page_\($0)_ " }, 22000),
          ("strong", { "本文、__https://example.com/docs/page_\($0)__ と" }, 22000),
          // __ で囲んだ URL が空白を挟まずに並ぶ行。検出器は __ の直後に URL を見つけないので、
          // スキームから探し直す。その範囲は空白で区切られない。
          ("quotedStrong", { "\"__https://example.com/docs/page_\($0)__\"," }, 22000),
        ], urlPrefix: "https://example.com/docs/page_")
    }

    /// `piece` を繋いで `size` 字ほどにした行ごとに、開く時間と、URL の中・手前への打鍵を測る。
    /// 打鍵する URL は、行の中ほどの `urlPrefix` に番号が続く所。
    private func measureLines(
      _ lines: [(String, (Int) -> String, Int)], urlPrefix: String = "https://example.com/docs/page-"
    ) throws {
      let state = makeState()
      let attributer = MarkdownAttributer(theme: state.theme, preferences: state.preferences)
      for (name, piece, size) in lines {
        var line = ""
        var count = 0
        while (line as NSString).length < size {
          line += piece(count)
          count += 1
        }
        // 検出結果の使い回しが空の状態で、行全体をトークン化する (ファイルを開いたときに相当)。
        var opens: [Double] = []
        for _ in 0..<5 {
          let opened = ContinuousClock.now
          _ = Document(id: "open", text: line, lineTokenizer: MarkdownTokenizer())
          opens.append(opened.duration(to: .now) / .milliseconds(1))
        }
        // 同じ行がフェンスの中にある文書を開く時間。
        var fencedOpens: [Double] = []
        for _ in 0..<5 {
          let opened = ContinuousClock.now
          _ = Document(id: "openFenced", text: "```\n" + line, lineTokenizer: MarkdownTokenizer())
          fencedOpens.append(opened.duration(to: .now) / .milliseconds(1))
        }
        let editing = try Editing(text: line, attributer: attributer)
        defer { editing.observation?.cancel() }
        let fenced = try Editing(text: "```\n" + line, attributer: attributer)
        defer { fenced.observation?.cancel() }
        let middle = (line as NSString).range(of: "\(urlPrefix)\(count / 2)").location
        // URL の中と、その URL の窓のすぐ手前への打鍵。毎回違う文字を打つ。
        let inURL = try editing.measure(at: Position(0, middle + 20), distinct: true)
        let beforeURL = try editing.measure(at: Position(0, middle - 9), distinct: true)
        // フェンスの中にある同じ行の、URL の中への打鍵。
        let fencedInURL = try fenced.measure(at: Position(1, middle + 20), distinct: true)
        #expect(inURL.lines == 1)
        #expect(fencedInURL.lines == 1)
        print(
          "BENCH \(name) utf16=\((line as NSString).length) urls=\(count) openDocumentMedianMs=\(median(opens)) openDocumentMaxMs=\(opens.max()!) openFencedMedianMs=\(median(fencedOpens)) inURLMedianMs=\(median(inURL.times)) inURLMaxMs=\(inURL.times.max()!) beforeURLMedianMs=\(median(beforeURL.times)) beforeURLMaxMs=\(beforeURL.times.max()!) fencedInURLMedianMs=\(median(fencedInURL.times)) fencedInURLMaxMs=\(fencedInURL.times.max()!)"
        )
      }
    }

    /// `~~~` と字下げしたフェンスを開く打鍵、閉じる打鍵、本文をまだ一度も本文としてトークン化して
    /// いない状態で閉じる打鍵。比べるために ``` も同じ形で測る。ほかの計測と分けるのは、ここで作る
    /// 文書がほかの計測の値を変えないようにするため。
    @Test(.enabled(if: ProcessInfo.processInfo.environment["EDIRO_BENCHMARK"] == "1"))
    func measureFenceKinds() throws {
      let state = makeState()
      let attributer = MarkdownAttributer(theme: state.theme, preferences: state.preferences)
      for (name, unit) in [("links", Self.links), ("bareURLs", Self.bareURLs)] {
        let body = Self.body(of: unit, size: 25000)
        for (fenceName, fence) in [("backtick", "```"), ("tilde", "~~~"), ("indented", "  ```")] {
          // 先頭は、もう 1 文字でフェンスになる行にしておく。開く向きは本文の前に置き、閉じる
          // 向きは開いたフェンスの次に置く。
          let partial = String(fence.dropLast())
          let last = String(fence.last!)
          let column = (partial as NSString).length
          let opening = try Editing(text: partial + "\n" + body, attributer: attributer)
          defer { opening.observation?.cancel() }
          let closing = try Editing(text: fence + "\n" + partial + "\n" + body, attributer: attributer)
          defer { closing.observation?.cancel() }
          let open = try opening.measure(at: Position(0, column), last)
          let close = try closing.measure(at: Position(1, column), last)
          var coldCloses: [Double] = []
          for _ in 0..<5 {
            let cold = try Editing(text: fence + "\n" + partial + "\n" + body, attributer: attributer)
            defer { cold.observation?.cancel() }
            coldCloses.append(try cold.time(at: Position(1, column), last))
          }
          #expect(open.lines == opening.document.snapshot.lineCount, "\(fence)")
          #expect(close.lines == closing.document.snapshot.lineCount - 1, "\(fence)")
          print(
            "BENCH \(name) utf16=\(opening.document.snapshot.utf16Count) fence=\(fenceName) fenceMedianMs=\(median(open.times)) fenceMaxMs=\(open.times.max()!) closeMedianMs=\(median(close.times)) closeMaxMs=\(close.times.max()!) coldCloseMedianMs=\(median(coldCloses)) coldCloseMaxMs=\(coldCloses.max()!)"
          )
        }
      }
    }

    /// `>` が 2.2 万並ぶ行への打鍵。入れ子の引用ごとに、行の残りを覆うトークンができる。
    @Test(.enabled(if: ProcessInfo.processInfo.environment["EDIRO_BENCHMARK"] == "1"))
    func measureNestedQuotes() throws {
      let state = makeState()
      let attributer = MarkdownAttributer(theme: state.theme, preferences: state.preferences)
      let line = String(repeating: ">", count: 22000) + " 引用の*斜体*"
      let editing = try Editing(text: line, attributer: attributer)
      defer { editing.observation?.cancel() }
      let typing = try editing.measure(at: Position(0, 11000), ">")
      #expect(typing.lines == 1)
      print(
        "BENCH nestedQuotes utf16=\((line as NSString).length) typingMedianMs=\(median(typing.times)) typingMaxMs=\(typing.times.max()!)"
      )
    }

    private static func links(_: Int) -> String {
      "# Heading\n本文と**太字**と*斜体*。\n> 引用文です。\n- item [link](https://example.com)\n`code`\n\n"
    }
    // 和文の段落の途中に空白なしで続く素の URL を、リンクと同じ頻度で含める。URL の後ろにも
    // 段落が続く。URL はそれぞれ違い、検出結果を使い回せない。
    private static func bareURLs(_ index: Int) -> String {
      "# Heading\n本文と**太字**と*斜体*。詳しくはhttps://example.com/docs/page-\(index)を参照してください。この段落はさらに続き、URL の後ろにも和文が並ぶ様子を確かめるための文章を書いておきます。\n> 引用文です。\n- item [link](https://example.com)\n`code`\n\n"
    }

    /// `unit` を繰り返して `size` 字にした本文。
    private static func body(of unit: (Int) -> String, size: Int) -> String {
      var body = ""
      var index = 0
      while body.count < size {
        body += unit(index)
        index += 1
      }
      return String(body.prefix(size))
    }

    private func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }

    /// 本文を写した表示側と、打鍵の計測。
    private final class Editing {
      let document: Document
      let session: EditorSession
      let layout = EditorLayout()
      var observation: Subscription?
      var restyled = IndexSet()

      init(text: String, attributer: MarkdownAttributer) throws {
        document = Document(id: "bench", text: text, lineTokenizer: MarkdownTokenizer())
        session = try EditorSession(document: document)
        layout.setWidth(600)
        layout.replaceAll(with: document.snapshot.text)
        attributer.applyAll(of: document, to: layout.storage)
        layout.ensureLayout()
        observation = try document.observe { [unowned self] event in
          for batch in event.batches { self.layout.apply(batch) }
          attributer.apply(lines: event.retokenizedLines, of: self.document, to: self.layout.storage)
          self.restyled = event.retokenizedLines
        }
      }

      /// 打鍵 1 回の時間。
      func time(at position: Position, _ input: String) throws -> Double {
        try session.setSelections([Selection(position)])
        let start = ContinuousClock.now
        try session.type(input)
        return start.duration(to: .now) / .milliseconds(1)
      }

      /// 打鍵 1 回の時間と、属性を当て直した行の数。毎回取り消して同じ本文に戻す。
      /// `distinct` なら、`input` の代わりに毎回違う文字 (ひらがな) を打つ。
      func measure(at position: Position, _ input: String = "", distinct: Bool = false) throws -> (
        times: [Double], lines: Int
      ) {
        var times: [Double] = []
        var lines = 0
        for sample in 0..<60 {
          try session.setSelections([Selection(position)])
          let text = distinct ? String(UnicodeScalar(0x3041 + sample)!) : input
          let start = ContinuousClock.now
          try session.type(text)
          let time = start.duration(to: .now) / .milliseconds(1)
          lines = restyled.count
          try document.undo()
          if sample >= 10 { times.append(time) }
        }
        return (times, lines)
      }
    }
  }
}
