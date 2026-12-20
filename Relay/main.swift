import AppKit
import Darwin

func finish(_ status: Int32, _ message: String) -> Never {
    let handle = status == 0 ? FileHandle.standardOutput : FileHandle.standardError
    handle.write(Data((message + "\n").utf8))
    exit(status)
}

func usage() -> Never {
    finish(2, "Usage: XingyaCue [--no-launch] '<motion command, @motion score or @path formula>'\n       XingyaCue --no-launch --socket-dir <private directory> '<motion command>'")
}

var arguments = Array(CommandLine.arguments.dropFirst())
var launch = true
if arguments.first == "--no-launch" { launch = false; arguments.removeFirst() }
var directory = MotionWire.defaultDirectory
if arguments.first == "--socket-dir" {
    guard !launch, arguments.count >= 3 else { usage() }
    directory = arguments[1]
    arguments.removeFirst(2)
}
if arguments.first == "--", arguments.count == 2 { arguments.removeFirst() }
guard arguments.count == 1 else { usage() }
let input = arguments[0]
guard input.utf8.count < MotionWire.maxRequestBytes,
      !input.unicodeScalars.contains(where: { $0.value != 9 && (CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0)) }) else {
    finish(1, "REJECTED expected one short motion command")
}
let command: String
if let raw = MotionWire.payload(input) { command = raw }
else if !input.hasPrefix("@"), let line=StarRequest.parse(input)?.wire,let bounded=MotionWire.payload(line){command=bounded}
else if !input.hasPrefix("@"), let cue = Cue(input), let compiled = MotionWire.payload(cue.code) { command = compiled }
else { finish(1, "REJECTED unknown or invalid motion command") }
guard let directory = directory else { finish(2, "UNAVAILABLE missing user socket directory") }

var connection = MotionWire.connect(directory)
let startingErrors = [ENOENT, ECONNREFUSED, EAGAIN]
if connection.fd < 0, launch, startingErrors.contains(connection.error) {
    let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let macOS = executable.deletingLastPathComponent()
    let contents = macOS.deletingLastPathComponent()
    let app = contents.deletingLastPathComponent()
    let identifier = "local.xingya.astra.bionic"
    guard macOS.lastPathComponent == "MacOS", contents.lastPathComponent == "Contents",
          app.pathExtension == "app", let bundle = Bundle(url: app), bundle.bundleIdentifier == identifier,
          bundle.object(forInfoDictionaryKey: "CFBundleExecutable") as? String == "XingyaLive" else {
        finish(2, "UNAVAILABLE run XingyaCue from the installed Xingya app bundle")
    }
    let workspace = NSWorkspace.shared
    let running = workspace.runningApplications.contains { $0.bundleIdentifier == identifier && !$0.isTerminated }
    if !running {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        config.createsNewApplicationInstance = false
        config.promptsUserIfNeeded = false
        workspace.openApplication(at: app, configuration: config) { _, _ in }
    }
    // Only the explicit sender waits for the endpoint during startup. No cue
    // is retained after this invocation or sent while the application is absent.
    let deadline = Date().addingTimeInterval(15)
    while connection.fd < 0, startingErrors.contains(connection.error), Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.08))
        connection = MotionWire.connect(directory)
    }
}
guard connection.fd >= 0 else {
    finish(2, "UNAVAILABLE motion relay (\(String(cString: strerror(connection.error))))")
}
let fd = connection.fd
let sent = MotionWire.writeLine(fd, command, until: .now() + 1)
guard sent else { close(fd); finish(3, "UNCONFIRMED delivery interrupted") }
let receipt = MotionWire.readLine(fd, limit: MotionWire.maxReplyBytes, until: .now() + 4)
close(fd)
switch receipt {
case "ACCEPTED": finish(0, "ACCEPTED motion submitted to the application")
case "REJECTED invalid-motion", "REJECTED busy", "REJECTED expired", "REJECTED relay-stopped", "REJECTED application-declined":
    finish(1, receipt!)
default: finish(3, "UNCONFIRMED no valid application receipt")
}
