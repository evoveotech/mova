import SwiftUI

@main
struct StrandiOSApp: App {
    @StateObject private var model = AppModel()

    var body some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .environmentObject(model.live)
                .environmentObject(model.repo)
                .environmentObject(model.profile)
                .environmentObject(model.behavior)
                .environmentObject(model.intelligence)
                .environmentObject(model.coach)
                .preferredColorScheme(.dark)
        }
    }
}
