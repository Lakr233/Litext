import SwiftUI

@main
struct LitextCatalogApp: App {
    var body: some Scene {
        WindowGroup { CatalogRootView() }
        #if os(macOS) || os(visionOS) || targetEnvironment(macCatalyst)
            .windowResizability(.contentMinSize)
        #endif
    }
}
