import AppKit
import Foundation

if CommandLine.arguments.contains("--apply-update") {
    let exitCode = GitHubUpdater.runApplyHelper(arguments: CommandLine.arguments)
    exit(exitCode)
}

signal(SIGPIPE, SIG_IGN)
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
