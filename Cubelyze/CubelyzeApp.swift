import SwiftUI

@main
enum CubelyzeMain {
    static func main() {
        // `Cubelyze cube …` is the cube simulator the reconstruction model calls; it never opens a window.
        let arguments = CommandLine.arguments
        if arguments.count > 1, arguments[1] == "cube" {
            exit(CubeCLI.run(Array(arguments.dropFirst(2))))
        }
        CubelyzeApp.main()
    }
}

struct CubelyzeApp: App {
    var body: some Scene {
        Window("Cubelyze", id: "main") {
            ContentView()
        }
        .defaultSize(width: 1200, height: 850)
    }
}
