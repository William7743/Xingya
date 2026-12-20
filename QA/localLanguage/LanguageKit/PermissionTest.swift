import Foundation

@main
struct PermissionTest {
    static func main() throws {
        let fm = FileManager.default
        let base = URL(fileURLWithPath: fm.currentDirectoryPath).standardizedFileURL
        let probe = base.appendingPathComponent("build/PermissionProbe").path
        let fixture = base.appendingPathComponent("build/permission-fixtures", isDirectory: true)
        try fm.createDirectory(at: fixture, withIntermediateDirectories: true)
        let allowed = fixture.appendingPathComponent("allowed.txt").path
        let denied = fixture.appendingPathComponent("blocked.txt").path
        let written = fixture.appendingPathComponent("should-not-create.txt").path
        try "synthetic permitted".write(toFile: allowed, atomically: true, encoding: .utf8)
        try "synthetic denied".write(toFile: denied, atomically: true, encoding: .utf8)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        p.arguments = ["-D","WORKER=\(probe)","-D","MODEL=\(allowed)",
                       "-D","USERHOME=\(fm.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path)",
                       "-p",LocalLanguageWorker.sandboxProfile,probe,allowed,denied,written]
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0, !fm.fileExists(atPath: written) else {
            fatalError("permission regression failed")
        }
        print("PASS sandbox permission path (only synthetic fixtures)")
    }
}
