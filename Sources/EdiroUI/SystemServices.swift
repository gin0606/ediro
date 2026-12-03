import AppKit

/// アプリがほかのアプリや利用者と共有するもの。どれも利用者の環境に跡を残すので、
/// テストは本物の代わりを渡す。既定値を持たせず、作る側に選ばせる。
struct SystemServices {
  /// コピー・カット・ペーストが読み書きするクリップボード。
  var pasteboard: NSPasteboard
  /// 操作を受け付けなかったときに鳴らす。
  var beep: () -> Void
  /// URL を開き、開けたかを返す。
  var open: (URL) -> Bool
  /// ウィンドウを前面に出し、アプリを活性化する。
  var present: (NSWindow) -> Void
  /// アプリを隠す。
  var hideApp: () -> Void

  /// 利用者のクリップボード、警告音、既定のブラウザ、画面。
  static var system: Self {
    Self(
      pasteboard: .general,
      beep: { NSSound.beep() },
      open: { NSWorkspace.shared.open($0) },
      present: { window in
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
      },
      hideApp: { NSApp.hide(nil) })
  }
}
