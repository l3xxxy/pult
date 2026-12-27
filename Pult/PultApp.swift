import SwiftUI

@main
struct PultApp: App {
    @StateObject private var mac = Mac()
    @StateObject private var drafts = Drafts()
    @StateObject private var tools = Tools()

    var body: some Scene {
        WindowGroup {
            ProjectsView()
                .environmentObject(mac)
                .environmentObject(drafts)
                .environmentObject(tools)
                .preferredColorScheme(.dark)
                .tint(.orange)
        }
    }
}
