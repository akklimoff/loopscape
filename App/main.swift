import AppKit

// launchd's RunAtLoad and a manual launch can race; a second instance would stack
// another set of desktop windows and double the decode cost.
let mine = ProcessInfo.processInfo.processIdentifier
let bundleID = Bundle.main.bundleIdentifier ?? "com.aklimoff.loopscape"
let options = LaunchOptions.parse(CommandLine.arguments)

// After an update the old copy starts this one and then quits.
if let old = options.replacedProcess {
    let deadline = Date().addingTimeInterval(15)
    while kill(old, 0) == 0, Date() < deadline { usleep(50_000) }
}
// A copy that has just quit can still be listed, with the process id -1, for which kill succeeds.
if NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains(where: {
    $0.processIdentifier > 0 && $0.processIdentifier != mine && kill($0.processIdentifier, 0) == 0
}) {
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate(options: options)
app.delegate = delegate
app.run()
