import SwiftUI

@main
struct TooManySelfiesApp: App {
    @State private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    #if DEBUG
    @State private var triedRefresh = false
    #endif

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
            #if DEBUG
            // BGTaskScheduler can't be made to fire in the simulator: this runs the same
            // refresh in place of the first scan, to try it out.
            if phase == .active, !triedRefresh, ProcessInfo.processInfo.arguments.contains("-backgroundRefreshNow") {
                triedRefresh = true
                Task { await model.backgroundRefresh() }
                return
            }
            #endif
            model.scenePhaseChanged(phase)
        }
        // iOS runs this now and then with the app off screen, to keep the icon's count current.
        .backgroundTask(.appRefresh(AppModel.refreshTaskID)) { [model] in
            await model.backgroundRefresh()
        }
    }
}
