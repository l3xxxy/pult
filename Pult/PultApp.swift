import SwiftUI

@main
struct PultApp: App {
    @StateObject private var mac = Mac()
    @StateObject private var drafts = Drafts()

    var body: some Scene {
        WindowGroup {
            ProjectsView()
                .environmentObject(mac)
                .environmentObject(drafts)
                .preferredColorScheme(.dark)
                .tint(.orange)
        }
    }
}
