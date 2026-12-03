import Foundation
import Testing

/// UI のテストが利用者の環境に触れる書き方をしていないことを確かめる。テストは開発者が
/// 作業している環境で走るので、ウィンドウを前面に出す、アプリを活性化する・隠す、
/// クリップボードを書き換える、音を鳴らす、ブラウザで開く、のどれも作業を遮る。
///
/// ウィンドウは画面に出さなくても、ビュー階層への配置、ファーストレスポンダ、座標の変換、
/// レイアウトが働く。本番のコードを通るクリップボード・警告音・URL を開く処理・前面化・アプリを
/// 隠す処理は、テストが `SystemServices.testing` を渡して防ぐ。ここで見るのは、テストのソースに
/// 直接書いた呼び出しの典型的な書き方だけ。
@Test func UIのテストは利用者の環境に触れない() throws {
  let tests = URL(filePath: #filePath).deletingLastPathComponent()  // EdiroUITests
  let this = URL(filePath: #filePath).lastPathComponent

  let files = try #require(
    FileManager.default.enumerator(at: tests, includingPropertiesForKeys: nil)
  )
  .compactMap { $0 as? URL }
  .filter { $0.pathExtension == "swift" && $0.lastPathComponent != this }
  #expect(!files.isEmpty, "走査対象が見つからない: \(tests.path())")

  let calls = [
    // 画面とアプリの状態
    "orderFront(", "orderFrontRegardless(", "makeKeyAndOrderFront(", "makeKey(", "orderWindow(",
    "setIsVisible(true)", "toggleFullScreen(", "orderFrontStandardAboutPanel(", "showAbout(",
    "orderBack(", "runModal(", "NSApp.activate(", "NSApp.hide(", "NSApplication.shared.activate(",
    "NSApplication.shared.hide(", "NSRunningApplication.current.activate(",
    // 音とブラウザ
    "NSSound.beep(", "NSBeep(", "NSWorkspace.shared.open(",
    // 全アプリで共有のスペル辞書 (`unlearnWord(` も含む)
    "learnWord(",
    // 本番の `SystemServices.system` は、上のものを使う。
    "SystemServices.system", "system: .system",
  ]
  // 利用者のクリップボード。`NSPasteboard.general` のほか、型から推論させる `.general` も拾う。
  // 参照の NSTextView が汎用のペーストボードを受け取ったか比べる一箇所だけは除く。
  // `\b` は Unicode の単語境界で、`.general.clearContents()` の `.general` の後に境界を置かない。
  let general = /\.general(?![\p{L}\p{N}_])/
  let allowedGeneral = "pboard == .general"
  for file in files {
    // 規約を説明するコメントは対象にしない。
    let code = try String(contentsOf: file, encoding: .utf8)
      .split(separator: "\n", omittingEmptySubsequences: false)
      .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
      .joined(separator: "\n")
    for call in calls {
      #expect(!code.contains(call), "\(file.lastPathComponent) が \(call) を使っている")
    }
    #expect(
      !code.replacing(allowedGeneral, with: "").contains(general),
      "\(file.lastPathComponent) が汎用のペーストボード (.general) を使っている")
  }
}
