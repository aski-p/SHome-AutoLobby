import SwiftUI

@main
@MainActor
struct Nature80ClientApp: App {
    @StateObject private var model = ClientModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView(model: model, transport: model.transport, auth: model.auth)
                .onChange(of: scenePhase) { _, phase in
                    if phase != .active { model.becameInactive() }
                    if phase == .background { model.auth.cancelSignIn() }
                }
                .onDisappear { model.becameInactive() }
        }
    }
}
