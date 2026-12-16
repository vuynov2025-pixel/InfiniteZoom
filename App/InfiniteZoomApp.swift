import SwiftUI

@main
struct InfiniteZoomApp: App {
    var body: some Scene {
        WindowGroup {
            ZoomView()
                .background(Color.black)
                .preferredColorScheme(.dark)
        }
    }
}
