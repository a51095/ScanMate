import SwiftUI

@main
struct ScanMateApp: App {
    @StateObject private var store = DocumentStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .tint(Color(red: 0.12, green: 0.35, blue: 0.32))
        }
    }
}
