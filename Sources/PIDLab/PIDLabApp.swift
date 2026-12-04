import SwiftUI

@main
struct PIDLabApp: App {
    init() {
        CommandLineTool.runIfRequested()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .defaultSize(width: 1280, height: 860)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .help) {
                Link(
                    "PID Lab on GitHub",
                    destination: URL(string: "https://github.com/AeroCrafter/PIDLab")!
                )
            }
        }
    }
}
