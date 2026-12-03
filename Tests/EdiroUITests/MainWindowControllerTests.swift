import AppKit
import EdiroCore
import Testing

@testable import EdiroUI

extension AppKitTests {
  struct MainWindowControllerTests {
    @Test func 起動時にエディタがキー入力を受け取る() {
      var presented: [NSWindow] = []
      var system = SystemServices.testing
      system.present = { presented.append($0) }
      let controller = MainWindowController(state: makeState(), system: system)
      controller.show()
      #expect(presented == [controller.window])
      // ビュー階層を探して当てるのではなく、持っている実体をそのまま指す
      #expect(controller.window.firstResponder === controller.editor.editorView)
    }

    @Test func 最前面固定がウィンドウのレベルに反映される() async {
      let state = makeState()
      let controller = MainWindowController(state: state)
      #expect(controller.window.level == .normal)

      state.isAlwaysOnTop = true
      #expect(await waitUntil { controller.window.level == .floating })

      state.isAlwaysOnTop = false
      #expect(await waitUntil { controller.window.level == .normal })
    }

    @Test func 閉じる操作ではウィンドウを閉じない() {
      var hidden = 0
      var system = SystemServices.testing
      system.hideApp = { hidden += 1 }
      let controller = MainWindowController(state: makeState(), system: system)
      // 下書きが常駐している前提なので、閉じる代わりにアプリを隠す
      #expect(controller.windowShouldClose(controller.window) == false)
      #expect(hidden == 1)
    }

    @Test func 設定が開いているうちの閉じる操作は設定だけを閉じる() {
      let state = makeState()
      state.isShowingPreferences = true
      var hidden = 0
      var system = SystemServices.testing
      system.hideApp = { hidden += 1 }
      let controller = MainWindowController(state: state, system: system)
      nonisolated(unsafe) var closed = false
      let observer = NotificationCenter.default.addObserver(
        forName: NSWindow.willCloseNotification, object: controller.window, queue: nil
      ) { _ in closed = true }
      defer { NotificationCenter.default.removeObserver(observer) }

      // Cmd+W はメニューから performClose(_:) に届く。閉じるボタンと同じ判断を通ること
      controller.window.performClose(nil)

      #expect(state.isShowingPreferences == false)
      #expect(!closed, "設定だけでなくウィンドウまで閉じている")
      #expect(hidden == 0, "設定だけでなくアプリまで隠している")
    }

    @Test func テーマの明暗がウィンドウの外観に反映される() async {
      let state = makeState()
      state.preferences.themeID = "dark"
      let controller = MainWindowController(state: state)
      #expect(controller.window.appearance?.name == .darkAqua)

      state.preferences.themeID = "light"
      #expect(await waitUntil { controller.window.appearance?.name == .aqua })
    }
  }
}
