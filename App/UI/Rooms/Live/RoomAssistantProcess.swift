//
//  RoomAssistantProcess.swift
//  Greenroom Rooms
//
//  The assistant\u{2019}s program while it runs (`RoomAssistantRunner`): lines out of it, lines into it, and a sure end.
//

import Darwin
import Foundation

/// One running program: lines out of it, lines into it, and a sure end.
@MainActor final class RoomAssistantProcess {
    private let process = Process()
    private let input = Pipe(), output = Pipe(), errors = Pipe()
    private var partial = Data()
    private(set) var errorText = ""
    var onLine: (String) -> Void = { _ in }
    /// It closed its output: it has ended, or is about to.
    var onEnd: () -> Void = {}

    var pid: pid_t { process.processIdentifier }

    init(path: String, arguments: [String], environment: [String: String], folder: URL) throws {
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = folder
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        // Writing to a program that has gone must fail, not take the app with it.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.read(data) } }
        }
        errors.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.complain(data) } }
        }
    }

    private func read(_ data: Data) {
        // A moment for the last of what it complained of.
        if data.isEmpty { return DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.onEnd() } }
        partial.append(data)
        if partial.count > 2_000_000 { partial = Data() }
        while let end = partial.firstIndex(of: 0x0A) {
            let line = String(decoding: partial[partial.startIndex..<end], as: UTF8.self)
            partial = Data(partial[partial.index(after: end)...])
            onLine(line)
        }
    }

    private func complain(_ data: Data) {
        errorText = String((errorText + String(decoding: data, as: UTF8.self)).suffix(4_000))
    }

    func write(_ line: String) throws {
        try input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
    }

    /// Now, with whatever it started: its own group, which `Process` gives it.
    func kill() {
        onLine = { _ in }
        onEnd = {}
        output.fileHandleForReading.readabilityHandler = nil
        errors.fileHandleForReading.readabilityHandler = nil
        try? input.fileHandleForWriting.close()
        guard process.isRunning else { return }
        let id = process.processIdentifier
        if getpgid(id) == id { _ = Darwin.kill(-id, SIGKILL) }
        _ = Darwin.kill(id, SIGKILL)
    }
}
