import EditorMarkdown
import Foundation

/// Markdown の構文要素に割り当てる見た目。要素の中の要素は、外側の見た目に自分の性質を
/// 足した見た目になる (`inside(_:)`)。
public struct SyntaxStyle: Hashable, Sendable {
  /// nil なら外側の色を引き継ぐ。
  public let color: RGBA?
  public let bold: Bool
  public let italic: Bool
  public let monospaced: Bool
  /// 本文サイズに対する倍率。見出しだけが持ち、nil なら外側の大きさを引き継ぐ。
  public let scale: Double?
  /// 文字の色で下線を引く。
  public let underline: Bool
  /// 文字の色で取り消し線を引く。
  public let strikethrough: Bool

  public init(
    color: RGBA? = nil, bold: Bool = false, italic: Bool = false,
    monospaced: Bool = false, scale: Double? = nil, underline: Bool = false,
    strikethrough: Bool = false
  ) {
    self.color = color
    self.bold = bold
    self.italic = italic
    self.monospaced = monospaced
    self.scale = scale
    self.underline = underline
    self.strikethrough = strikethrough
  }

  /// `outer` の要素の中にあるときの見た目。色と大きさは持っていれば自分のものを使い、
  /// 太字・斜体・等幅・下線・取り消し線はどちらかが持てば付く。
  public func inside(_ outer: SyntaxStyle) -> SyntaxStyle {
    SyntaxStyle(
      color: color ?? outer.color, bold: bold || outer.bold, italic: italic || outer.italic,
      monospaced: monospaced || outer.monospaced, scale: scale ?? outer.scale,
      underline: underline || outer.underline, strikethrough: strikethrough || outer.strikethrough)
  }
}

public struct SyntaxPalette: Sendable {
  public let theme: Theme

  public init(theme: Theme) {
    self.theme = theme
  }

  private var isDark: Bool { theme.appearance == .dark }

  private var accent: RGBA { isDark ? RGBA(hex: 0x4FC1FF) : RGBA(hex: 0x0069FF) }
  private var code: RGBA { isDark ? RGBA(hex: 0xCE9178) : RGBA(hex: 0xA31515) }
  private var muted: RGBA { isDark ? RGBA(hex: 0x8A8A8A) : RGBA(hex: 0x6E6E6E) }

  /// 太字・斜体・取り消し線は色を持たず、外側の色で描く。取り消し線は書体も変えず、線だけを足す。
  /// URL は色も書体も変えず、下線だけを足す。
  /// Cmd+クリックで開ける範囲 (`url` トークン) を、マウスを載せる前から見分けられるようにする。
  public func style(for kind: MarkdownTokenKind) -> SyntaxStyle {
    switch kind {
    case .heading(let level):
      // 見出しは浅いほど大きく。
      let scale = 1.6 - (Double(min(max(level, 1), 6)) - 1) * 0.12
      return SyntaxStyle(color: accent, bold: true, scale: scale)
    case .strong:
      return SyntaxStyle(bold: true)
    case .emphasis:
      return SyntaxStyle(italic: true)
    case .strikethrough:
      return SyntaxStyle(strikethrough: true)
    case .inlineCode, .codeBlock:
      return SyntaxStyle(color: code, monospaced: true)
    case .link:
      return SyntaxStyle(color: accent)
    case .listMarker, .taskMarker:
      return SyntaxStyle(color: accent, bold: true)
    case .blockquote:
      return SyntaxStyle(color: muted, italic: true)
    case .thematicBreak:
      return SyntaxStyle(color: muted)
    case .url:
      return SyntaxStyle(underline: true)
    }
  }
}
