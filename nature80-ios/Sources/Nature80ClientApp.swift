import SwiftUI

@main
@MainActor
struct Nature80ClientApp: App {
    @StateObject private var model = ClientModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView(model: model, transport: model.transport, auth: model.auth)
                .onAppear { updateScene(scenePhase) }
                .onChange(of: scenePhase) { _, phase in
                    updateScene(phase)
                    if phase == .background { model.auth.cancelSignIn() }
                }
                .onDisappear { model.becameInactive() }
        }
    }

    private func updateScene(_ phase: ScenePhase) {
        switch phase {
        case .active: model.sceneChanged(.active)
        case .inactive: model.sceneChanged(.inactive)
        case .background: model.sceneChanged(.background)
        @unknown default: model.becameInactive()
        }
    }
}
