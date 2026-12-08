import SwiftUI

@main
struct Player360App: App {
    var body: some Scene {
        WindowGroup {
            SpikePlayerView()
                .preferredColorScheme(.dark)
        }
    }
}
