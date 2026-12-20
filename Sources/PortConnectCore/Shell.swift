import Foundation

public struct ProcessResult: Sendable {
    public let status: Int32
    public let output: String
    public var succeeded: Bool { status == 0 }
}

public enum PortConnectError: LocalizedError {
    case commandFailed(String, Int32, String)
    case message(String)

    public var errorDescription: String? {
        switch self {
        case let .commandFailed(command, status, output):
            let tail = output.split(separator: "\n").suffix(15).joined(separator: "\n")
            return "Команда «\(command)» завершилась с кодом \(status).\n\(tail)"
        case let .message(text):
            return text
        }
    }
}

final class OutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""
    func append(_ s: String) { lock.lock(); text += s; lock.unlock() }
    var value: String { lock.lock(); defer { lock.unlock() }; return text }
}

public enum Shell {
    /// Runs a process to completion, collecting stdout+stderr.
    ///
    /// Wine leaves `wineserver` running with our pipe inherited, so the output is not read
    /// to EOF after exit (that would block until wineserver quits); trailing output may be lost.
    @discardableResult
    public static func run(
        _ executable: URL,
        _ arguments: [String],
        environment: [String: String]? = nil,
        currentDirectory: URL? = nil,
        timeout: TimeInterval? = nil,
        onOutput: (@Sendable (String) -> Void)? = nil
    ) async throws -> ProcessResult {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let environment { process.environment = environment }
        if let currentDirectory { process.currentDirectoryURL = currentDirectory }
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        let buffer = OutputBuffer()
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            let chunk = String(decoding: data, as: UTF8.self)
            buffer.append(chunk)
            onOutput?(chunk)
        }
        return try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { finished in
                // Give the reader a moment to drain what is already in the pipe.
                Thread.sleep(forTimeInterval: 0.2)
                pipe.fileHandleForReading.readabilityHandler = nil
                continuation.resume(returning: ProcessResult(status: finished.terminationStatus, output: buffer.value))
            }
            do {
                try process.run()
                if let timeout {
                    // Stop processes that hang (wineserver -w, installers waiting for input…).
                    DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                        if process.isRunning {
                            buffer.append("\n[PortConnect] остановлено по таймауту \(Int(timeout)) с\n")
                            process.terminate()
                        }
                    }
                }
            } catch {
                pipe.fileHandleForReading.readabilityHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }

    /// Like `run`, but throws when the exit status is not zero.
    @discardableResult
    public static func check(
        _ executable: URL,
        _ arguments: [String],
        environment: [String: String]? = nil,
        currentDirectory: URL? = nil,
        timeout: TimeInterval? = nil,
        onOutput: (@Sendable (String) -> Void)? = nil
    ) async throws -> ProcessResult {
        let result = try await run(executable, arguments, environment: environment,
                                   currentDirectory: currentDirectory, timeout: timeout, onOutput: onOutput)
        guard result.succeeded else {
            let command = ([executable.lastPathComponent] + arguments).joined(separator: " ")
            throw PortConnectError.commandFailed(command, result.status, result.output)
        }
        return result
    }

    public static func tool(_ path: String) -> URL { URL(fileURLWithPath: path) }
}

/// Splits a command-line string into arguments, honouring single and double quotes.
public enum ArgumentSplitter {
    public static func split(_ line: String) -> [String] {
        var result: [String] = []
        var current = ""
        var quote: Character?
        var hasToken = false
        var escape = false
        for ch in line {
            if escape { current.append(ch); escape = false; continue }
            if ch == "\\" && quote != "'" { escape = true; hasToken = true; continue }
            if let q = quote {
                if ch == q { quote = nil } else { current.append(ch) }
                continue
            }
            if ch == "\"" || ch == "'" { quote = ch; hasToken = true; continue }
            if ch == " " || ch == "\t" || ch == "\n" {
                if hasToken { result.append(current); current = ""; hasToken = false }
                continue
            }
            current.append(ch)
            hasToken = true
        }
        if hasToken { result.append(current) }
        return result
    }
}
