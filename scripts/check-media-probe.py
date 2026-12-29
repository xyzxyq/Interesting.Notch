#!/usr/bin/env python3
"""Exercise adapter detection without contacting any player."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
project = (root / 'boringNotch.xcodeproj/project.pbxproj').read_text()
assert 'MediaRemoteAdapter.framework in Embed Frameworks' in project
assert 'MediaRemoteAdapter.framework in Frameworks' not in project
source = r'''
import Foundation
@main struct Check {
    static func main() async throws {
        let checker = MediaChecker()
        func command(_ name: String, _ argument: String) -> Process {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: name)
            process.arguments = [argument]
            return process
        }
        for status in [0, 1, 2, 127] {
            let test = command("/bin/sh", "-c")
            test.arguments = ["-c", "exit \(status)"]
            let unavailable = try await checker.probe(test)
            precondition(unavailable == (status != 0))
        }
        do {
            _ = try await checker.probe(command("/nonexistent-fixture", ""))
            fatalError("Unexpected success launching a missing executable")
        } catch MediaChecker.MediaCheckerError.processExecutionFailed {}
        for cancel in [true, false] {
            let child = command("/bin/sleep", "8")
            let task = Task { try await checker.probe(child, timeout: .milliseconds(150)) }
            while !child.isRunning { try await Task.sleep(for: .milliseconds(1)) }
            if cancel { task.cancel() }
            do {
                _ = try await task.value
                fatalError("Interrupted probe must not be treated as success")
            } catch is CancellationError { precondition(cancel) }
            catch MediaChecker.MediaCheckerError.timeout { precondition(!cancel) }
            for _ in 0..<50 where child.isRunning { try await Task.sleep(for: .milliseconds(10)) }
            precondition(!child.isRunning)
        }
        print("PASS: embedded adapter is optional, probe status, missing executable, timeout and cancellation")
    }
}
'''
with tempfile.TemporaryDirectory() as temp:
    main = Path(temp)/'Check.swift'
    main.write_text(source)
    binary = Path(temp)/'Check'
    subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', root/'boringNotch/helpers/MediaChecker.swift', main, '-o', binary], check=True)
    subprocess.run([binary], timeout=12, cwd=temp, check=True)
