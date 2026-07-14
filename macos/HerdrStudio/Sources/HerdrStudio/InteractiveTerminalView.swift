import AppKit
@preconcurrency import SwiftTerm
import SwiftUI

enum TerminalFontChoice: String, CaseIterable, Identifiable {
  case systemMono = "System Mono"
  case sfMono = "SF Mono"
  case menlo = "Menlo"

  var id: String { rawValue }

  func font(size: CGFloat) -> NSFont {
    switch self {
    case .systemMono:
      return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    case .sfMono:
      return NSFont(name: "SFMono-Regular", size: size)
        ?? NSFont(name: "SF Mono", size: size)
        ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    case .menlo:
      return NSFont(name: "Menlo", size: size)
        ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }
  }
}

enum TerminalThemeChoice: String, CaseIterable, Identifiable {
  case system = "System"
  case dark = "Dark"
  case light = "Light"

  var id: String { rawValue }

  fileprivate var colors: (foreground: NSColor, background: NSColor) {
    switch self {
    case .system:
      return (.textColor, .textBackgroundColor)
    case .dark:
      return (
        NSColor(srgbRed: 0.84, green: 0.87, blue: 0.82, alpha: 1),
        NSColor(srgbRed: 0.07, green: 0.08, blue: 0.07, alpha: 1)
      )
    case .light:
      return (
        NSColor(srgbRed: 0.12, green: 0.13, blue: 0.12, alpha: 1),
        NSColor(srgbRed: 0.96, green: 0.96, blue: 0.94, alpha: 1)
      )
    }
  }
}

struct InteractiveTerminalView: NSViewRepresentable {
  let paneID: String
  let snapshot: TerminalRead?
  let fontChoice: TerminalFontChoice
  let fontSize: CGFloat
  let theme: TerminalThemeChoice
  let onInput: (String, Data) -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator(paneID: paneID, onInput: onInput)
  }

  func makeNSView(context: Context) -> TerminalView {
    let view = TerminalView(
      frame: .zero,
      font: fontChoice.font(size: fontSize)
    )
    view.terminalDelegate = context.coordinator
    view.allowMouseReporting = false
    view.optionAsMetaKey = true
    applyAppearance(to: view)
    DispatchQueue.main.async { [weak view] in
      guard let view else { return }
      view.window?.makeFirstResponder(view)
    }
    return view
  }

  func updateNSView(_ view: TerminalView, context: Context) {
    context.coordinator.paneID = paneID
    context.coordinator.onInput = onInput

    let signature = AppearanceSignature(
      fontChoice: fontChoice,
      fontSize: fontSize,
      theme: theme
    )
    if context.coordinator.appearance != signature {
      context.coordinator.appearance = signature
      view.font = fontChoice.font(size: fontSize)
      applyAppearance(to: view)
    }

    guard let snapshot, snapshot.paneID == paneID else {
      if context.coordinator.renderedPaneID != paneID {
        reset(view)
        context.coordinator.renderedPaneID = paneID
        context.coordinator.renderedRevision = nil
      }
      return
    }
    guard
      context.coordinator.renderedPaneID != paneID
        || context.coordinator.renderedRevision != snapshot.revision
    else {
      return
    }

    reset(view)
    let bytes = Array(snapshot.text.utf8)
    view.feed(byteArray: bytes[...])
    context.coordinator.renderedPaneID = paneID
    context.coordinator.renderedRevision = snapshot.revision
  }

  static func dismantleNSView(_ view: TerminalView, coordinator: Coordinator) {
    view.terminalDelegate = nil
  }

  private func applyAppearance(to view: TerminalView) {
    let colors = theme.colors
    view.nativeForegroundColor = colors.foreground
    view.nativeBackgroundColor = colors.background
    view.caretColor = colors.foreground
    view.layer?.backgroundColor = colors.background.cgColor
    view.needsDisplay = true
  }

  private func reset(_ view: TerminalView) {
    view.getTerminal().resetToInitialState()
    view.feed(text: "\u{001B}[2J\u{001B}[H")
  }

  final class Coordinator: NSObject, TerminalViewDelegate {
    var paneID: String
    var onInput: (String, Data) -> Void
    var renderedPaneID: String?
    var renderedRevision: UInt64?
    fileprivate var appearance: AppearanceSignature?

    init(paneID: String, onInput: @escaping (String, Data) -> Void) {
      self.paneID = paneID
      self.onInput = onInput
    }

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
      onInput(paneID, Data(data))
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
    func bell(source: TerminalView) {}
    func clipboardCopy(source: TerminalView, content: Data) {}
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
  }
}

private struct AppearanceSignature: Equatable {
  let fontChoice: TerminalFontChoice
  let fontSize: CGFloat
  let theme: TerminalThemeChoice
}
