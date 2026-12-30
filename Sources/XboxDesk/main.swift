import AppKit
import PlatformXboxMac
import PAL

// Process-level routing happens before any original application object can exist.
if CommandLine.arguments.contains("--probe") {
    let observer = XboxControllerBackend()
    var edges = 0
    observer.onStatus = { family, state, link in print("family=\(family) state=\(state) link=\(link)") }
    observer.onSample = { sample in
        edges += 1
        if CommandLine.arguments.contains("--live") {
            print(sample.buttons.sorted(), sample.lx, sample.ly, sample.rx, sample.ry, sample.lt, sample.rt)
        }
    }
    observer.start()
    RunLoop.main.run(until: Date().addingTimeInterval(CommandLine.arguments.contains("--live") ? 120 : 2))
    observer.onStatus = { _,_,_ in }
    observer.stop()
    print("samples=\(edges)")
    exit(0)
}
