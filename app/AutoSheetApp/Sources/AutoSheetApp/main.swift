import SwiftUI

@main
struct AutoSheetApp: App {
    @StateObject private var store = Store()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .frame(minWidth: 960, minHeight: 640)
                .background(Color.black.opacity(0.85))
        }
    }
}
