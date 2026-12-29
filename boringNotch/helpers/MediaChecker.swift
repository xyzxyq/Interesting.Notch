//
//  MediaChecker.swift
//  boringNotch
//
//  Created by Alexander on 2025-07-26.
//

import Foundation

final class MediaChecker: Sendable {
    enum MediaCheckerError: Error {
        case missingResources
        case processExecutionFailed
        case timeout
    }

    func checkDeprecationStatus() async throws -> Bool {
        guard let script = Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl"),
              let client = Bundle.main.url(forResource: "MediaRemoteAdapterTestClient", withExtension: nil),
              let framework = Bundle.main.privateFrameworksURL?.appending(path: "MediaRemoteAdapter.framework"),
              FileManager.default.fileExists(atPath: framework.path)
        else { throw MediaCheckerError.missingResources }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [script.path, framework.path, client.path, "test"]
        return try await probe(process)
    }

    func probe(_ process: Process, timeout: Duration = .seconds(10)) async throws -> Bool {
        try Task.checkCancellation()
        let (result, continuation) = AsyncStream<Bool>.makeStream()
        process.terminationHandler = { process in
            // Only a normal exit with code zero indicates a usable adapter.
            continuation.yield(process.terminationReason != .exit || process.terminationStatus != 0)
            continuation.finish()
        }
        do { try process.run() }
        catch { throw MediaCheckerError.processExecutionFailed }

        let deadline = Task {
            do { try await Task.sleep(for: timeout) } catch { return }
            continuation.finish()
        }
        defer {
            deadline.cancel()
            if process.isRunning { process.terminate() }
        }
        for await unavailable in result { return unavailable }
        try Task.checkCancellation()
        throw MediaCheckerError.timeout
    }
}
