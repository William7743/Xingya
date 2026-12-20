import Foundation
import Darwin

@main struct TestServer {
    static func main() {
        guard CommandLine.arguments.count == 3 else { exit(2) }
        let relay = MotionRelay(directory: CommandLine.arguments[1])
        let events = URL(fileURLWithPath: CommandLine.arguments[2])
        FileManager.default.createFile(atPath: events.path, contents: nil)
        guard let log = try? FileHandle(forWritingTo: events) else { exit(2) }
        relay.start { command in
            precondition(Thread.isMainThread)
            if command.hasPrefix("@motion yaw ") { return false }
            log.write(Data((command + "\n").utf8))
            return true
        }
        guard relay.isListening else { exit(2) }
        signal(SIGTERM, SIG_IGN)
        signal(SIGUSR1, SIG_IGN)
        let blockMain = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        blockMain.setEventHandler {
            let marker = events.appendingPathExtension("blocked")
            try? Data().write(to: marker)
            Thread.sleep(forTimeInterval: 3.5)
            try? FileManager.default.removeItem(at: marker)
        }
        blockMain.resume()
        let shutdown = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        shutdown.setEventHandler {
            relay.stop()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { exit(0) }
        }
        shutdown.resume()
        RunLoop.main.run()
    }
}
