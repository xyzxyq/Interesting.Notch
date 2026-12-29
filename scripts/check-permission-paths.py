#!/usr/bin/env python3
"""Guard permission ownership and the absence of prompts on background paths."""
import subprocess
import tempfile
from pathlib import Path
root = Path(__file__).resolve().parents[1] / 'boringNotch'
audio = (root / 'managers/MusicEdgeAudio.swift').read_text()
configure = audio.split('func configure(', 1)[1].split('func stream(', 1)[0]
assert configure.index('guard CGPreflightScreenCaptureAccess()') < configure.index('SCShareableContent.')
assert 'CGRequestScreenCaptureAccess' not in configure
assert audio.count('CGRequestScreenCaptureAccess()') == 1
client = (root / 'XPCHelperClient/XPCHelperClient.swift').read_text()
auth = client.split('// MARK: - Accessibility', 1)[1].split('// MARK: - Keyboard Brightness', 1)[0]
assert 'ensureRemoteService' not in auth and 'AXIsProcessTrusted()' in auth
assert 'AXIsProcessTrustedWithOptions' in auth
coordinator = (root / 'BoringViewCoordinator.swift').read_text()
assert 'ensureAccessibilityAuthorization(promptIfNeeded: true)' not in coordinator
assert 'startMonitoringAccessibilityAuthorization()' in coordinator
interceptor = (root / 'observers/MediaKeyInterceptor.swift').read_text()
assert '.tapDisabledByTimeout' in interceptor and '.tapDisabledByUserInput' in interceptor
assert 'Unmanaged.passRetained(cgEvent)' not in interceptor
print('Permission path checks passed.')

# Run the preference observer and polling loop using a fake permission source.

monitor = client[client.index('    func startMonitoringAccessibilityAuthorization'):client.index('    // MARK: - Accessibility')]
observer = coordinator[coordinator.index('        hudReplacementCancellable ='):coordinator.index('        helloAnimationRunning = firstLaunch')]
fixture = r'''
import Combine
import Foundation

enum Defaults {
    enum Key { case hudReplacement }
    struct Change { let newValue: Bool }
    static let hud = CurrentValueSubject<Change, Never>(Change(newValue: false))
    static func publisher(_ key: Key) -> CurrentValueSubject<Change, Never> { hud }
    static subscript(key: Key) -> Bool {
        get { hud.value.newValue }
        set { hud.send(Change(newValue: newValue)) }
    }
}
@MainActor final class XPCHelperClient {
    static let shared = XPCHelperClient()
    var granted = true, checks = 0
    var monitoringTask: Task<Void, Never>?
    func isAccessibilityAuthorized() async -> Bool { checks += 1; return granted }
MONITOR
}
@MainActor final class MediaKeyInterceptor {
    static let shared = MediaKeyInterceptor()
    var active = false
    func start() async { active = true }
    func stop() { active = false }
}
@main @MainActor struct Check {
    static func main() async throws {
        var hudReplacementCancellable: AnyCancellable?
        let fake = XPCHelperClient.shared
        func settle() async throws { try await Task.sleep(for: .milliseconds(80)) }
OBSERVER
        defer { hudReplacementCancellable?.cancel() }
        try await settle()
        precondition(fake.checks == 0 && fake.monitoringTask == nil)
        Defaults[.hudReplacement] = true
        try await settle()
        let task = fake.monitoringTask!
        precondition(MediaKeyInterceptor.shared.active)
        Defaults[.hudReplacement] = false
        try await settle()
        precondition(task.isCancelled && !MediaKeyInterceptor.shared.active && fake.monitoringTask == nil)
        let count = fake.checks
        try await settle()
        precondition(count == fake.checks)
        fake.granted = false
        Defaults[.hudReplacement] = true
        try await settle()
        precondition(!Defaults[.hudReplacement] && fake.monitoringTask == nil && !MediaKeyInterceptor.shared.active)
        print("PASS: no background checks with HUD off, cancellation on disable, denied permission resets preference")
    }
}
'''.replace('MONITOR', monitor).replace('OBSERVER', observer)
with tempfile.TemporaryDirectory() as tmp:
    swift = Path(tmp)/'Monitor.swift'
    binary = Path(tmp)/'Monitor'
    swift.write_text(fixture)
    subprocess.run(['xcrun', 'swiftc', '-parse-as-library', '-swift-version', '5', swift, '-o', binary], check=True)
    subprocess.run([binary], cwd=tmp, timeout=10, check=True)
