import Foundation

/// A text-only offline helper. All mutable process state is on a private serial queue.
/// UI callbacks are dispatched to the main queue. Call close() to release model memory.
final class LocalLanguageWorker {
    struct Message: Codable {
        enum Role: String, Codable {
            case user, assistant
        }
        let role: Role
        let text: String
    }

    struct Reply {
        let text: String
        let durationMS: Double
        let firstVisibleMS: Double?
        let tokens: Int
        let truncated: Bool
    }

    enum Failure: LocalizedError {
        case unavailable, invalidInput, busy, cancelled, timeout, protocolError
        case engine(String)

        var errorDescription: String? {
            switch self {
            case .unavailable: return "Offline language resources are unavailable"
            case .invalidInput: return "Offline text or history exceeds the supported format"
            case .busy: return "An offline response is already generating"
            case .cancelled: return "Offline response cancelled"
            case .timeout: return "Offline language worker timed out"
            case .protocolError: return "Invalid offline language worker response"
            case .engine(let reason): return "Offline language worker failed: \(reason)"
            }
        }
    }

    typealias StartCompletion = (Result<Void, Failure>) -> Void
    typealias ReplyCompletion = (Result<Reply, Failure>) -> Void

    private struct Request: Encodable {
        let id: String
        let text: String
        let history: [Message]
    }

    private struct Event: Decodable {
        let event: String
        let id: String?
        let ms: Double?
        let maxTokens: Int?
        let hex: String?
        let tokens: Int?
        let stop: String?
        let reason: String?
    }

    private final class DeliveryGate {
        private let lock = NSLock()
        private var allowed = true
        func revoke() {
            lock.lock()
            allowed = false
            lock.unlock()
        }
        func isAllowed() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return allowed
        }
    }

    private final class Pending {
        let request: Request
        let onToken: (String) -> Void
        let completion: ReplyCompletion
        let gate = DeliveryGate()
        var sent = false
        var text = ""
        var partialUTF8 = Data()
        var firstVisibleMS: Double?
        var tokenEvents = 0

        init(request: Request, onToken: @escaping (String) -> Void,
             completion: @escaping ReplyCompletion) {
            self.request = request
            self.onToken = onToken
            self.completion = completion
        }
    }

    private let workerURL: URL
    private let modelURL: URL
    private let threads: Int
    private let state = DispatchQueue(label: "Xingya.LocalLanguageWorker", qos: .utility)
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var buffer = Data()
    private var epoch = 0
    private var ready = false
    private var pending: Pending?
    private var starters: [StartCompletion] = []

    convenience init(bundle: Bundle = .main, threads: Int = 2) {
        let contents = bundle.bundleURL.appendingPathComponent("Contents", isDirectory: true)
        self.init(workerURL: contents.appendingPathComponent("MacOS/XingyaLanguage"),
                  modelURL: contents.appendingPathComponent("Resources/LocalLanguage/Qwen3-0.6B-Q4_0.gguf"),
                  threads: threads)
    }

    /// Alternate trusted file locations for integration tests or a portable bundle.
    init(workerURL: URL, modelURL: URL, threads: Int = 2) {
        self.workerURL = workerURL.standardizedFileURL.resolvingSymlinksInPath()
        self.modelURL = modelURL.standardizedFileURL.resolvingSymlinksInPath()
        self.threads = threads == 1 ? 1 : 2
    }

    deinit {
        output?.readabilityHandler = nil
        if let process, process.isRunning {
            process.terminate()
        }
        try? input?.close()
        try? output?.close()
    }

    /// Loads the weights and computes the fixed system prompt's KV cache.
    func start(completion: @escaping StartCompletion) {
        state.async { [self] in
            if ready {
                DispatchQueue.main.async { completion(.success(())) }
            } else {
                starters.append(completion)
                ensureStarted()
            }
        }
    }

    func warmup(completion: @escaping StartCompletion) {
        start(completion: completion)
    }

    /// History is optional, caller-owned, and never persisted. Supply complete user/assistant pairs.
    func ask(_ text: String, history: [Message] = [], onToken: @escaping (String) -> Void = { _ in },
             completion: @escaping ReplyCompletion) {
        state.async { [self] in
            let validHistory = history.count <= 6 && history.count % 2 == 0 &&
                history.enumerated().allSatisfy { index, message in
                    message.role == (index % 2 == 0 ? .user : .assistant) &&
                    !message.text.isEmpty && message.text.utf8.count <= 1024 &&
                    !message.text.contains("\0")
                }
            guard validHistory, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  text.utf8.count <= 2048, !text.contains("\0") else {
                DispatchQueue.main.async { completion(.failure(.invalidInput)) }
                return
            }
            guard pending == nil else {
                DispatchQueue.main.async { completion(.failure(.busy)) }
                return
            }
            pending = Pending(request: Request(id: UUID().uuidString, text: text, history: history),
                              onToken: onToken, completion: completion)
            ensureStarted()
            if ready { sendPending() }
        }
    }

    /// Cancelling terminates the process, invalidating the generation and model context.
    /// The next ask or warmup can start a fresh process.
    func cancel() {
        state.async { [self] in shutdown(.cancelled) }
    }

    /// Releases all process memory and callbacks. The instance can be warmed again.
    func close(completion: (() -> Void)? = nil) {
        state.async { [self] in
            shutdown(.cancelled)
            if let completion { DispatchQueue.main.async(execute: completion) }
        }
    }

    /// Kept internal so the permission regression can exercise exactly this profile.
    static let sandboxProfile = """
    (version 1)
    (allow default)
    (deny network*)
    (deny file-write*)
    (deny process-exec)
    (allow process-exec (literal (param "WORKER")))
    (deny file-read-data (subpath (param "USERHOME")))
    (allow file-read-data (literal (param "WORKER")) (literal (param "MODEL")))
    """

    private func ensureStarted() {
        guard process == nil else { return }
        let manager = FileManager.default
        guard workerURL.isFileURL, modelURL.isFileURL,
              workerURL.lastPathComponent == "XingyaLanguage",
              modelURL.lastPathComponent == "Qwen3-0.6B-Q4_0.gguf",
              manager.isExecutableFile(atPath: workerURL.path),
              let attributes = try? manager.attributesOfItem(atPath: modelURL.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              (attributes[.size] as? NSNumber)?.int64Value == 428970080,
              manager.isExecutableFile(atPath: "/usr/bin/sandbox-exec") else {
            shutdown(.unavailable)
            return
        }
        let child = Process()
        let stdin = Pipe()
        let stdout = Pipe()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/nice")
        child.arguments = ["-n","15","/usr/bin/sandbox-exec",
                           "-D","WORKER=\(workerURL.path)",
                           "-D","MODEL=\(modelURL.path)",
                           "-D","USERHOME=\(manager.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path)",
                           "-p",Self.sandboxProfile, workerURL.path, modelURL.path, String(threads)]
        child.environment = ["PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"]
        child.standardInput = stdin
        child.standardOutput = stdout
        child.standardError = FileHandle.nullDevice
        input = stdin.fileHandleForWriting
        output = stdout.fileHandleForReading
        process = child
        buffer.removeAll(keepingCapacity: false)
        ready = false
        epoch += 1
        let generation = epoch

        output?.readabilityHandler = { [weak self] handle in
            let bytes = handle.availableData
            self?.state.async { [weak self] in
                guard let self = self, self.epoch == generation else { return }
                if bytes.isEmpty {
                    self.shutdown(.engine("closed"))
                } else {
                    self.receive(bytes)
                }
            }
        }
        child.terminationHandler = { [weak self] _ in
            self?.state.async { [weak self] in
                guard let self = self, self.epoch == generation else { return }
                self.shutdown(.engine("terminated"))
            }
        }
        do {
            try child.run()
            // Child process inherits only its pipe endpoints; parent closes its copies.
            try? stdin.fileHandleForReading.close()
            try? stdout.fileHandleForWriting.close()
        } catch {
            shutdown(.unavailable)
            return
        }
        state.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self = self, self.epoch == generation, !self.ready else { return }
            self.shutdown(.timeout)
        }
    }

    private func sendPending() {
        guard ready, let current = pending, !current.sent, let input = input else { return }
        do {
            var bytes = try JSONEncoder().encode(current.request)
            guard bytes.count < 16384 else {
                finish(.failure(.invalidInput))
                return
            }
            bytes.append(10)
            try input.write(contentsOf: bytes)
            current.sent = true
        } catch {
            shutdown(.engine("pipe write"))
            return
        }
        let id = current.request.id
        let generation = epoch
        state.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self = self, self.epoch == generation, self.pending?.request.id == id else { return }
            self.shutdown(.timeout)
        }
    }

    private func receive(_ bytes: Data) {
        buffer.append(bytes)
        guard buffer.count <= 131072 else {
            shutdown(.protocolError)
            return
        }
        while let newline = buffer.firstIndex(of: 10) {
            let line = Data(buffer[..<newline])
            buffer.removeSubrange(...newline)
            guard let event = try? JSONDecoder().decode(Event.self, from: line) else {
                shutdown(.protocolError)
                return
            }
            accept(event)
            if process == nil { return }
        }
    }

    private func accept(_ event: Event) {
        if event.event == "ready" {
            guard !ready, event.maxTokens == 90 else {
                shutdown(.protocolError)
                return
            }
            ready = true
            let callbacks = starters
            starters.removeAll()
            DispatchQueue.main.async { callbacks.forEach { $0(.success(())) } }
            sendPending()
            return
        }
        guard let current = pending, current.sent, event.id == current.request.id else {
            shutdown(.protocolError)
            return
        }
        switch event.event {
        case "token":
            guard let hex = event.hex, let data = Self.hexData(hex),
                  let milliseconds = event.ms, milliseconds.isFinite, milliseconds >= 0 else {
                shutdown(.protocolError)
                return
            }
            current.tokenEvents += 1
            guard current.tokenEvents <= 90 else {
                shutdown(.protocolError)
                return
            }
            current.partialUTF8.append(data)
            if let value = String(data: current.partialUTF8, encoding: .utf8) {
                current.partialUTF8.removeAll(keepingCapacity: false)
                current.text.append(value)
                if current.firstVisibleMS == nil, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    current.firstVisibleMS = milliseconds
                }
                let gate = current.gate
                let callback = current.onToken
                DispatchQueue.main.async {
                    if gate.isAllowed() { callback(value) }
                }
            } else if current.partialUTF8.count > 4096 {
                shutdown(.protocolError)
            }
        case "done":
            guard let elapsed = event.ms, elapsed.isFinite, elapsed >= 0,
                  let tokens = event.tokens, tokens == current.tokenEvents, (0...90).contains(tokens),
                  let stop = event.stop, stop == "eog" || stop == "limit",
                  !current.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                shutdown(.protocolError)
                return
            }
            finish(.success(Reply(text: current.text, durationMS: elapsed,
                                  firstVisibleMS: current.firstVisibleMS, tokens: tokens,
                                  truncated: stop == "limit" || !current.partialUTF8.isEmpty)))
        case "error":
            finish(.failure(.engine(event.reason ?? "unknown")))
        default:
            shutdown(.protocolError)
        }
    }

    private static func hexData(_ input: String) -> Data? {
        let bytes = Array(input.utf8)
        guard bytes.count % 2 == 0, bytes.count <= 2048 else { return nil }
        func digit(_ c: UInt8) -> UInt8? {
            if (48...57).contains(c) { return c - 48 }
            if (97...102).contains(c) { return c - 97 + 10 }
            return nil
        }
        var result = Data()
        for i in stride(from: 0, to: bytes.count, by: 2) {
            guard let a = digit(bytes[i]), let b = digit(bytes[i+1]) else { return nil }
            result.append(a * 16 + b)
        }
        return result
    }

    private func finish(_ result: Result<Reply, Failure>) {
        guard let current = pending else { return }
        pending = nil
        if case .failure = result { current.gate.revoke() }
        DispatchQueue.main.async { current.completion(result) }
    }

    private func shutdown(_ reason: Failure) {
        epoch += 1
        ready = false
        let child = process
        process = nil
        output?.readabilityHandler = nil
        if let child, child.isRunning {
            child.terminate()
            child.waitUntilExit()
        }
        try? input?.close()
        try? output?.close()
        input = nil
        output = nil
        buffer.removeAll(keepingCapacity: false)
        let callbacks = starters
        starters.removeAll()
        DispatchQueue.main.async { callbacks.forEach { $0(.failure(reason)) } }
        finish(.failure(reason))
    }
}
