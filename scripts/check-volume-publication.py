#!/usr/bin/env python3
"""Exercise production volume publication closures without reading/writing audio hardware."""
from pathlib import Path
import os
import platform
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / 'boringNotch/managers/VolumeManager.swift').read_text()

def block_after(marker, text=source):
    start = text.index(marker) + len(marker)
    depth, end = 1, start
    while depth:
        depth += (text[end] == '{') - (text[end] == '}')
        end += 1
    return text[start:end - 1]

volume = block_after('DispatchQueue.main.async {', source[source.index('private func fetchCurrentVolume'):])
mute = block_after('DispatchQueue.main.async {\n                        ')
publish = block_after('private func publish(volume: Float32, muted: Bool, touchDate: Bool) {')
code = '''import Foundation
import Combine
@MainActor final class Model: ObservableObject {
    @Published var rawVolume: Float = 0
    @Published var isMuted = false
    @Published var lastChangeAt = Date.distantPast
    var didInitialFetch = false
    func receiveVolume(_ avg: Float) { VOLUME }
    func receiveMute(_ newMuted: Bool) { MUTE }
    func publish(volume: Float32, muted: Bool, touchDate: Bool) { PUBLISH }
}
@main struct Check {
    @MainActor static func main() async throws {
        let model = Model()
        var events = 0
        let observer = model.objectWillChange.sink { events += 1 }
        model.receiveVolume(0.5)
        assert(events == 1 && model.didInitialFetch && model.lastChangeAt == .distantPast)
        events = 0
        for _ in 0..<100 { model.receiveVolume(0.5); model.receiveMute(false) }
        assert(events == 0, "Identical hardware callbacks must not publish")
        model.receiveVolume(0.75)
        assert(events == 2 && model.rawVolume == 0.75 && model.lastChangeAt != .distantPast)
        let date = model.lastChangeAt
        model.receiveMute(true)
        assert(events == 4 && model.isMuted && model.lastChangeAt >= date)
        events = 0
        for _ in 0..<100 { model.publish(volume: 0.75, muted: true, touchDate: false) }
        try await Task.sleep(for: .milliseconds(100))
        assert(events == 0, "Repeated control snapshots must not publish")
        model.publish(volume: 0.75, muted: true, touchDate: true)
        try await Task.sleep(for: .milliseconds(20))
        assert(events == 1, "Explicit user action must refresh the HUD lifetime even at a volume limit")
        model.publish(volume: 0, muted: false, touchDate: true)
        try await Task.sleep(for: .milliseconds(20))
        assert(events == 4 && model.rawVolume == 0 && !model.isMuted)
        withExtendedLifetime(observer) {}
        print("Volume publication checks passed: 400 duplicate field publications suppressed; initial fetch, changes, mute and explicit HUD touches retained")
    }
}
'''.replace('VOLUME', volume).replace('MUTE', mute).replace('PUBLISH', publish)
with tempfile.TemporaryDirectory(prefix='notch-volume-check-') as directory:
    path = Path(directory)
    (path / 'Check.swift').write_text(code)
    env = dict(os.environ, DEVELOPER_DIR='/Applications/Xcode.app/Contents/Developer')
    env.pop('SDKROOT', None)
    subprocess.run(['xcrun', 'swiftc', '-target', f'{platform.machine()}-apple-macos14.0', '-swift-version', '5', '-parse-as-library', str(path / 'Check.swift'), '-o', str(path / 'check')], env=env, check=True)
    subprocess.run([str(path / 'check')], check=True)
