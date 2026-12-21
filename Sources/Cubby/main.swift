import AppKit

if CommandLine.arguments.contains("--self-test") { SelfTest.run() }

MainActor.assumeIsolated { // top-level code runs on the main thread
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
