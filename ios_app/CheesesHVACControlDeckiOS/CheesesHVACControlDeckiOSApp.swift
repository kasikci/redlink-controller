import SwiftUI

@main
struct CheesesHVACControlDeckiOSApp: App {
    @StateObject private var settings = AppSettings()
    @StateObject private var controller = ClimateController()

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                ContentView(settings: settings, controller: controller)
                    .navigationTitle("Cheeses HVAC")
                    .navigationBarTitleDisplayMode(.inline)
            }
            .preferredColorScheme(.dark)
        }
    }
}
