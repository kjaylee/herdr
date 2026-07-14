import SwiftUI

@main
struct HerdrStudioApp: App {
  @StateObject private var store = StudioStore()

  var body: some Scene {
    WindowGroup {
      StudioView(store: store)
    }
    .defaultSize(width: 1_180, height: 760)
  }
}
