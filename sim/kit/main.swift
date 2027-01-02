import AppKit

// sim <video> <script file, or the name of a scene in Swift>
setbuf(stdout, nil)
MainActor.assumeIsolated {
    let sim = Sim(to: URL(fileURLWithPath: CommandLine.arguments[1])), name = CommandLine.arguments[2]
    var script: Script?, driver: Driver?
    if name == "-" {
        driver = Driver(sim)
    } else if let scene = scenes[name] {
        scene(sim)
    } else {
        guard let text = try? String(contentsOfFile: name, encoding: .utf8) else {
            Swift.print("There is no scene \(name). There are: \(scenes.keys.sorted().joined(separator: ", "))")
            exit(1)
        }
        script = Script(text, sim)
    }
    do { try sim.run() } catch { fatalError("\(error)") }
    withExtendedLifetime((script, driver)) {}
    // Without cleaning up, which takes a moment.
    exit(0)
}
