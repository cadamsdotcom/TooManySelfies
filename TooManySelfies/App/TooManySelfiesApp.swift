import SwiftUI

@main
struct TooManySelfiesApp: App {
    @State private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        // For the UI tests: start as a fresh install would, before anything saved is read.
        if ProcessInfo.processInfo.arguments.contains("-resetState") { Persistence.deleteAll() }
        #endif
        _model = State(initialValue: AppModel())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            model.scenePhaseChanged(phase)
        }
    }
}
