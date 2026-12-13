import AppKit
import Foundation

signal(SIGPIPE, SIG_IGN)
if CommandLine.arguments.contains("--apply-update") {
    let exitCode = GitHubUpdater.runApplyHelper(arguments: CommandLine.arguments)
    exit(exitCode)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
