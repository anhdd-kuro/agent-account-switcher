import AppKit

let arguments = Array(CommandLine.arguments.dropFirst())
if let status = ClaudeUsageImport.runIfRequested(arguments: arguments) {
    exit(status)
}
if ClaudeStatusline.runIfRequested(arguments: arguments) {
    exit(0)
}

AgentSessionEnvironment.clear()

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
