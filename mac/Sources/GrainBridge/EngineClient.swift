// Ported from Negs (macos/Sources/NegsApp/Engine.swift, commit 8cff4c2).
// Copyright © 2026 Noah Haasis. GPL-3.0-only.
// Changes: dropped the exporters, scratch-space locks and catalog cache; added the
// protocol check, latest-wins preview requests and an exclusive render-then-save.
import Darwin
import Foundation

struct EngineError: LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }
}

/// Where the helper and its data live: inside the app bundle, or overridden for tests and dev runs.
struct EnginePaths {
    let helper: URL
    let data: URL

    static func locate(environment env: [String: String] = ProcessInfo.processInfo.environment,
                       bundle: Bundle = .main) throws -> EnginePaths {
        let helper = env["GRAINBRIDGE_HELPER"].map(URL.init(fileURLWithPath:))
            ?? bundle.executableURL!.deletingLastPathComponent().appendingPathComponent("spektrafilm-native")
        let data = env["GRAINBRIDGE_DATA"].map(URL.init(fileURLWithPath:))
            ?? bundle.resourceURL!.appendingPathComponent("negs-data")
        guard FileManager.default.isExecutableFile(atPath: helper.path) else {
            throw EngineError(message: "The image engine is missing at \(helper.path). Rebuild the app with just app.")
        }
        guard FileManager.default.fileExists(atPath: data.path) else {
            throw EngineError(message: "The engine data is missing at \(data.path). Rebuild the app with just app.")
        }
        return EnginePaths(helper: helper, data: data)
    }
}

/// Talks to `spektrafilm-native` over JSON lines. One request at a time on a serial
/// queue, so no pipe reads or image work happen on the main thread.
final class EngineClient: @unchecked Sendable {
    static let supportedProtocol = 1

    let paths: EnginePaths
    private let logURL: URL
    private let queue = DispatchQueue(label: "studio.doubletree.grainbridge.engine", qos: .userInitiated)
    private let lock = NSLock()
    private var process: Process?
    private var stopped = false
    private var input: FileHandle?
    private var output: FileHandle?
    private var log: FileHandle?
    private var pending = Data()
    private var sequence = 0
    /// The newest ticket per slot. Previews and loupe crops replace only their own kind.
    private var latestTickets: [String: Int] = [:]

    init(paths: EnginePaths, logURL: URL = FileManager.default.temporaryDirectory.appendingPathComponent("grain-bridge-engine.log")) {
        self.paths = paths
        self.logURL = logURL
    }

    /// Fetches the catalog, refusing a helper that speaks another protocol.
    func catalog() async throws -> JSONValue {
        let (_, catalog) = try await request(["command": .string("catalog")])
        guard catalog["protocol"].int == Self.supportedProtocol else {
            throw EngineError(message: "The image engine speaks protocol \(catalog["protocol"].int), but this app needs \(Self.supportedProtocol). Rebuild with just setup-mac.")
        }
        return catalog
    }

    /// Sends one command and returns its request id (a `save` needs the render's id) and result.
    func request(_ command: [String: JSONValue]) async throws -> (id: Int, result: JSONValue) {
        try await onQueue { try self.exchange(command) }
    }

    /// A render that a newer `latestRequest` call in the same slot replaces while it waits in line.
    /// Returns nil when replaced, so a slider drag renders only the newest position.
    func latestRequest(_ command: [String: JSONValue], slot: String = "preview") async throws -> (id: Int, result: JSONValue)? {
        let ticket = lock.withLock { latestTickets[slot, default: 0] += 1; return latestTickets[slot]! }
        return try await onQueue {
            guard self.lock.withLock({ ticket == self.latestTickets[slot] }) else { return nil }
            return try self.exchange(command)
        }
    }

    /// Renders and saves as one unit, so no preview can replace the render that `save` writes.
    func renderThenSave(render: [String: JSONValue], save: [String: JSONValue]) async throws -> JSONValue {
        try await onQueue {
            let (id, _) = try self.exchange(render)
            var save = save
            save["command"] = .string("save")
            save["render_id"] = .number(Double(id))
            return try self.exchange(save).1
        }
    }

    func stop() {
        lock.lock(); stopped = true
        if let child = process, child.isRunning { kill(child.processIdentifier, SIGKILL) }
        lock.unlock()
        queue.sync {
            // Wait for stdout to end instead of waitUntilExit, which spins the run loop.
            _ = try? self.output?.readToEnd()
            self.closeHandles()
        }
    }

    private func onQueue<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try work() }) }
        }
    }

    private func exchange(_ command: [String: JSONValue]) throws -> (Int, JSONValue) {
        try startIfNeeded()
        sequence += 1
        let id = sequence
        var body = command
        body["id"] = .number(Double(id))
        var data = try JSONEncoder().encode(JSONValue.object(body))
        data.append(10)
        do {
            try input!.write(contentsOf: data)
            while !pending.contains(10) {
                let bytes = output!.availableData
                guard !bytes.isEmpty else { throw EngineError(message: "The image engine stopped unexpectedly. Try again.") }
                pending.append(bytes)
            }
            let newline = pending.firstIndex(of: 10)!
            let line = Data(pending[..<newline])
            pending.removeSubrange(...newline)
            let reply = try JSONDecoder().decode(JSONValue.self, from: line)
            guard reply["id"].int == id else { throw EngineError(message: "The image engine replied out of order.") }
            if !reply["error"].string.isEmpty { throw EngineError(message: reply["error"].string) }
            return (id, reply["result"])
        } catch {
            // A dead helper is relaunched by the next request.
            if process?.isRunning != true { closeHandles() }
            throw error
        }
    }

    private func startIfNeeded() throws {
        lock.lock(); defer { lock.unlock() }
        guard !stopped else { throw CancellationError() }
        if process?.isRunning == true { return }
        closeHandles()
        let child = Process(), stdin = Pipe(), stdout = Pipe()
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        log = try FileHandle(forWritingTo: logURL)
        child.executableURL = paths.helper
        child.arguments = ["--data-dir", paths.data.path]
        child.standardInput = stdin
        child.standardOutput = stdout
        child.standardError = log
        try child.run()
        // A write to a helper that just died fails with EPIPE instead of SIGPIPE ending the app.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        process = child
        input = stdin.fileHandleForWriting
        output = stdout.fileHandleForReading
    }

    private func closeHandles() {
        try? input?.close(); try? output?.close(); try? log?.close()
        input = nil; output = nil; log = nil
        pending.removeAll()
    }
}
