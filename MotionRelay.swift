import Foundation
import Darwin

/// The trace channel transports only two bounded integers. It cannot carry
/// chat, a script, a path, voice input, account data, or a device request.
struct TraceWire:Equatable {
    let hand:Int,id:Int
    var raw:String {"@trace \(hand) \(id)"}
    init?(hand:Int,id:Int){
        guard (0...2).contains(hand) else{return nil}
        let character=(48...57).contains(id) || (65...90).contains(id) || (97...122).contains(id) || (0x3400...0x4DBF).contains(id) || (0x4E00...0x9FFF).contains(id)
        guard (1...6).contains(id) || character else{return nil}
        self.hand=hand;self.id=id
    }
    init?(_ value:String){
        guard value.utf8.count<=15,value.hasPrefix("@trace ") else{return nil}
        let fields=value.split(separator:" ",omittingEmptySubsequences:false)
        guard fields.count==3,let side=Int(fields[1]),let shape=Int(fields[2]),
              let checked=TraceWire(hand:side,id:shape),checked.raw==value else{return nil}
        self=checked
    }
}

// One bounded movement or stop request per local socket connection.
enum MotionWire {
    static let maxRequestBytes = 1800 // Score allows strictly fewer, plus LF.
    static let maxReplyBytes = 128
    static let defaultDirectory: String? = {
        let size = confstr(_CS_DARWIN_USER_TEMP_DIR, nil, 0)
        guard size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, size) == size else { return nil }
        return (String(cString: buffer) as NSString).appendingPathComponent("xingya-motion-v1")
    }()

    static func payload(_ input: String) -> String? {
        guard input.utf8.count < maxRequestBytes,
              input.utf8.allSatisfy({ $0 == 9 || (32...126).contains($0) }) else { return nil }
        #if PATH_COMPILER
        if input.hasPrefix("@path ") {
            if case .success=HandFormula.parse(input) {return input}
            return nil
        }
        #endif
        return input == "stop" || Score(input) != nil || TraceWire(input) != nil ? input : nil
    }

    static func socketPath(_ directory: String) -> String {
        (directory as NSString).appendingPathComponent("cue.sock")
    }

    // Do not follow a link or accept an endpoint directory accessible to
    // another user. The per-user Darwin temp directory avoids long home paths.
    static func privateDirectory(_ directory: String, create: Bool) -> Int32 {
        if create, mkdir(directory, 0o700) != 0, errno != EEXIST { return errno }
        var info = stat()
        guard lstat(directory, &info) == 0 else { return errno }
        guard info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == geteuid(), info.st_mode & 0o777 == 0o700 else { return EACCES }
        return 0
    }

    static func privateSocket(_ path: String, requirePrivateMode: Bool = true) -> Int32 {
        var info = stat()
        guard lstat(path, &info) == 0 else { return errno }
        guard info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == geteuid() else { return EACCES }
        // The directory is already private. A crash between bind and chmod
        // can leave an owned socket with its original mode behind.
        if requirePrivateMode, info.st_mode & 0o777 != 0o600 { return EAGAIN }
        return 0
    }

    static func address(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        let bytes = Array(path.utf8)
        guard !bytes.contains(0), bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { destination in
            destination.copyBytes(from: bytes)
        }
        return address
    }

    static func configure(_ fd: Int32) -> Bool {
        var yes: Int32 = 1
        return fcntl(fd, F_SETFD, FD_CLOEXEC) != -1 &&
            fcntl(fd, F_SETFL, O_NONBLOCK) != -1 &&
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size)) == 0
    }

    static func sameUser(_ fd: Int32) -> Bool {
        var uid: uid_t = 0
        var gid: gid_t = 0
        return getpeereid(fd, &uid, &gid) == 0 && uid == geteuid()
    }

    static func peerWaiting(_ fd: Int32) -> Bool {
        var state = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        let disconnected = Int16(POLLHUP | POLLERR | POLLNVAL)
        return poll(&state, 1, 0) > 0 && state.revents & disconnected == 0
    }

    static func wait(_ fd: Int32, events: Int32, until deadline: DispatchTime) -> Bool {
        var pfd = pollfd(fd: fd, events: Int16(events), revents: 0)
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline.uptimeNanoseconds else { return false }
            let remaining = deadline.uptimeNanoseconds - now
            let milliseconds = Int32(min(remaining / 1_000_000 + 1, UInt64(Int32.max)))
            let result = poll(&pfd, 1, milliseconds)
            if result > 0 { return true }
            if result == 0 || errno != EINTR { return false }
        }
    }

    // EOF frames one request. A newline embedded in a request, additional
    // requests in the same stream, or an oversized input are rejected.
    static func readLine(_ fd: Int32, limit: Int, until deadline: DispatchTime) -> String? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 512)
        while wait(fd, events: POLLIN, until: deadline) {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if count == 0 {
                guard data.last == 10 else { return nil }
                data.removeLast()
                guard !data.contains(10), !data.contains(13) else { return nil }
                return String(data: data, encoding: .utf8)
            }
            if count < 0 {
                if errno == EINTR || errno == EAGAIN { continue }
                return nil
            }
            guard data.count + count <= limit else { return nil }
            data.append(contentsOf: buffer.prefix(count))
        }
        return nil
    }

    static func writeLine(_ fd: Int32, _ message: String, until deadline: DispatchTime) -> Bool {
        let bytes = Array((message + "\n").utf8)
        return bytes.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return false }
            var offset = 0
            while offset < buffer.count, wait(fd, events: POLLOUT, until: deadline) {
                let count = Darwin.write(fd, base.advanced(by: offset), buffer.count - offset)
                if count < 0 {
                    if errno == EINTR || errno == EAGAIN { continue }
                    return false
                }
                if count == 0 { return false }
                offset += count
            }
            return offset == buffer.count && shutdown(fd, SHUT_WR) == 0
        }
    }

    static func connect(_ directory: String) -> (fd: Int32, error: Int32) {
        let directoryError = privateDirectory(directory, create: false)
        guard directoryError == 0 else { return (-1, directoryError) }
        let path = socketPath(directory)
        let socketError = privateSocket(path)
        guard socketError == 0 else { return (-1, socketError) }
        guard var address = address(path) else { return (-1, ENAMETOOLONG) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return (-1, errno) }
        func fail(_ error: Int32) -> (Int32, Int32) { close(fd); return (-1, error) }
        guard configure(fd) else { return fail(errno) }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if result != 0 {
            guard errno == EINPROGRESS else { return fail(errno) }
            guard wait(fd, events: POLLOUT, until: .now() + 0.5) else { return fail(ETIMEDOUT) }
            var error: Int32 = 0
            var length = socklen_t(MemoryLayout<Int32>.size)
            guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &length) == 0 else { return fail(errno) }
            guard error == 0 else { return fail(error) }
        }
        guard sameUser(fd) else { return fail(EACCES) }
        return (fd, 0)
    }
}

/// Call start and stop from the AppKit main thread. The callback also runs on
/// the main thread. Its true result acknowledges that the application accepted
/// the command for motion; false acknowledges an application-level refusal.
final class MotionRelay {
    private let directory: String?
    private let queue = DispatchQueue(label: "local.xingya.motion-relay", qos: .userInitiated)
    private var source: DispatchSourceRead?
    private var handler: ((String) -> Bool)?
    private var generation = UUID()
    private(set) var startupError: String?
    var isListening: Bool { source != nil }

    init(directory: String? = MotionWire.defaultDirectory) { self.directory = directory }

    func start(_ run: @escaping (String) -> Bool) {
        precondition(Thread.isMainThread)
        guard source == nil else { return }
        startupError = nil
        guard let directory = directory else { startupError = "Missing user socket directory"; return }
        let error = MotionWire.privateDirectory(directory, create: true)
        guard error == 0 else { fail(error); return }
        let lockPath = (directory as NSString).appendingPathComponent("listener.lock")
        let lock = open(lockPath, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard lock >= 0 else { fail(errno); return }
        var info = stat()
        guard fstat(lock, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == geteuid(), info.st_mode & 0o777 == 0o600 else {
            close(lock); fail(EACCES); return
        }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            let error = errno; close(lock); fail(error); return
        }
        let path = MotionWire.socketPath(directory)
        let existing = MotionWire.privateSocket(path, requirePrivateMode: false)
        guard existing == ENOENT || (existing == 0 && unlink(path) == 0) else {
            close(lock); fail(existing == 0 ? errno : existing); return
        }
        guard var address = MotionWire.address(path) else {
            close(lock); fail(ENAMETOOLONG); return
        }
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0 else { let error = errno; close(lock); fail(error); return }
        guard MotionWire.configure(listener) else {
            let error = errno; close(listener); close(lock); fail(error); return
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else {
            let error = errno; close(listener); close(lock); fail(error); return
        }
        guard chmod(path, 0o600) == 0, listen(listener, 8) == 0 else {
            let error = errno; close(listener); unlink(path); close(lock); fail(error); return
        }

        handler = run
        generation = UUID()
        let token = generation
        let pending = DispatchSemaphore(value: 8)
        let readSource = DispatchSource.makeReadSource(fileDescriptor: listener, queue: queue)
        readSource.setEventHandler { [weak self] in
            self?.receive(listener, token: token, pending: pending)
        }
        readSource.setCancelHandler {
            close(listener)
            unlink(path)
            close(lock)
        }
        source = readSource
        readSource.resume()
    }

    func stop() {
        precondition(Thread.isMainThread)
        generation = UUID()
        handler = nil
        source?.cancel()
        source = nil
    }

    deinit { source?.cancel() }

    private func fail(_ error: Int32) {
        startupError = String(cString: strerror(error))
        NSLog("Motion relay unavailable: %@", startupError ?? "unknown error")
    }

    private func receive(_ listener: Int32, token: UUID, pending: DispatchSemaphore) {
        let client = accept(listener, nil, nil)
        guard client >= 0 else { return }
        guard MotionWire.configure(client), MotionWire.sameUser(client) else { close(client); return }
        guard pending.wait(timeout: .now()) == .success else {
            reply(client, "REJECTED busy"); return
        }
        let expiration = DispatchTime.now() + 3
        guard let line = MotionWire.readLine(client, limit: MotionWire.maxRequestBytes, until: .now() + 1),
              let command = MotionWire.payload(line) else {
            reply(client, "REJECTED invalid-motion")
            pending.signal()
            return
        }
        DispatchQueue.main.async { [weak self] in
            defer { pending.signal() }
            guard let self = self, self.generation == token, let handler = self.handler else {
                Self.finish(client, "REJECTED relay-stopped"); return
            }
            guard DispatchTime.now() < expiration else {
                Self.finish(client, "REJECTED expired"); return
            }
            // A sender that has already disconnected must not have its
            // abandoned request start later when the main thread is available.
            guard MotionWire.peerWaiting(client) else { close(client); return }
            let accepted = handler(command)
            Self.finish(client, accepted ? "ACCEPTED" : "REJECTED application-declined")
        }
    }

    private func reply(_ fd: Int32, _ message: String) { Self.finish(fd, message) }
    private static func finish(_ fd: Int32, _ message: String) {
        // A fixed, tiny receipt is written without waiting on the UI thread.
        let bytes = Array((message + "\n").utf8)
        _ = bytes.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        shutdown(fd, SHUT_WR)
        close(fd)
    }
}
