#!/usr/bin/env python3
"""Run MusicManager idle scheduling and empty-source publication checks without launching the app."""
from pathlib import Path
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / 'boringNotch/managers/MusicManager.swift').read_text()
method = source.split('    private func updateIdleState(state: Bool) {', 1)[1].split('    private var workItem:', 1)[0]
method = '    func updateIdleState(state: Bool) {' + method
empty = source.split('    private func updateFromPlaybackState(_ state: PlaybackState) {', 1)[1].split('        if isMusicSource != state.isMusicSource', 1)[0]
position = source.split('    public func estimatedPlaybackPosition(at date: Date = Date()) -> TimeInterval {', 1)[1].split('    func calculateAverageColor()', 1)[0]
skip = source.split('    func skip(seconds: TimeInterval) {', 1)[1].split('    func setVolume(to level:', 1)[0]
empty_check = '''
struct EmptySourceState { let bundleIdentifier = "" }
@MainActor final class EmptySourceCheck: ObservableObject {
    var coordinator: EmptySourceCheck { self }
    func hideMusicPreview() {}
    var bundleIdentifier: String?
    var songTitle = "", artistName = "", album = ""
    var usingAppIconForArtwork = false
    var albumArt = 0
    var artworkData: Data?
    var artworkTask: Task<Void, Never>?
    var artworkGeneration: UInt64 = 0
    var lastArtworkBundleIdentifier: String?
    func invalidateLyrics() { lyricsTask?.cancel(); lyricsTask = nil; lyricsTrack = nil }
    @Published var isPlaying = false
    @Published var isMusicSource = false
    @Published var isPlayerIdle = true
    @Published var elapsedTime: TimeInterval = 0
    @Published var timestampDate = Date()
    @Published var playbackRate: Double = 1
    @Published var isFetchingLyrics = false
    @Published var lyricsStatus = "Lyrics idle"
    var songDuration: TimeInterval = 100
    var lastSeek: TimeInterval = 0
    func seek(to position: TimeInterval) { lastSeek = position }
    func skip(seconds: TimeInterval) {
''' + skip + '''
    var debounceIdleTask: Task<Void, Never>?
    var lyricsTask: Task<Void, Never>?
    var lyricsGeneration: UInt64 = 0
    var lyricsTrack: String?
    func updateFromPlaybackState(_ state: EmptySourceState) {
''' + empty + '''    }
    func estimatedPlaybackPosition(at date: Date = Date()) -> TimeInterval {
''' + position + '''
}
'''
harness = '''import Foundation
import Combine
struct Defaults {
    struct IntervalKey { static let waitInterval = Self() }
    struct FlagKey { static let immersiveFocusEnabled = Self() }
    static var focus = false
    static subscript(_ key: IntervalKey) -> Double { 0.12 }
    static subscript(_ key: FlagKey) -> Bool { focus }
}
let defaultImage = 0
func withAnimation(_ action: () -> Void) { action() }
@MainActor final class IdleCheck {
    var isPlaying = true
    var isPlayerIdle = false
    var debounceIdleTask: Task<Void, Never>?
''' + method + '''
}
''' + empty_check + '''
@main struct Check {
    @MainActor static func main() async throws {
        let model = IdleCheck()
        model.isPlaying = false
        model.updateIdleState(state: false)
        try await Task.sleep(for: .milliseconds(20))
        model.isPlaying = true
        model.updateIdleState(state: true)
        // Pause again before the cancelled task has resumed. That old task must
        // not end this new pause's grace period early.
        model.isPlaying = false
        model.updateIdleState(state: false)
        try await Task.sleep(for: .milliseconds(30))
        assert(!model.isPlayerIdle, "Cancelled pause prematurely removed music")
        try await Task.sleep(for: .milliseconds(160))
        assert(model.isPlayerIdle, "Completed pause must enter idle")
        model.isPlaying = true
        model.updateIdleState(state: true)
        assert(!model.isPlayerIdle, "Resume must immediately present music")
        let transport = EmptySourceCheck()
        transport.isPlaying = true
        transport.elapsedTime = 10; transport.timestampDate = Date(timeIntervalSinceNow: -20)
        transport.playbackRate = 1.5
        transport.skip(seconds: 15)
        assert(abs(transport.lastSeek - 55) < 0.5, "Skip must advance from the live clock, not stale sampled elapsedTime")
        transport.skip(seconds: -15)
        assert(abs(transport.lastSeek - 25) < 0.5, "Backward skip must also use the live clock")
        transport.isPlaying = false
        transport.skip(seconds: 15)
        assert(transport.lastSeek == 25, "Paused skip must use the frozen position")
        transport.skip(seconds: -15)
        assert(transport.lastSeek == 0, "Backward skip must clamp to the track start")
        transport.elapsedTime = 95
        transport.skip(seconds: 15)
        assert(transport.lastSeek == 100, "Forward skip must clamp to the track duration")
        let source = EmptySourceCheck()
        source.bundleIdentifier = "test.music"; source.lastArtworkBundleIdentifier = "test.music"
        source.songTitle = "Example"; source.albumArt = 42
        source.isPlaying = true; source.isMusicSource = true; source.isPlayerIdle = false
        source.elapsedTime = 10; source.timestampDate = Date(timeIntervalSinceNow: -2); source.playbackRate = 1.5
        source.isFetchingLyrics = true; source.lyricsStatus = "Loading lyrics…"; source.lyricsTrack = "old track"
        let lyrics = Task<Void, Never> { try? await Task.sleep(for: .seconds(10)) }
        let idle = Task<Void, Never> { try? await Task.sleep(for: .seconds(10)) }
        source.lyricsTask = lyrics; source.debounceIdleTask = idle
        let generation = source.lyricsGeneration
        let playingDate = source.timestampDate
        var publications = 0
        let observer = source.objectWillChange.sink { publications += 1 }
        source.updateFromPlaybackState(EmptySourceState())
        assert(publications > 0 && !source.isPlaying && !source.isMusicSource && source.isPlayerIdle)
        assert(source.bundleIdentifier == nil && source.songTitle.isEmpty && source.albumArt == defaultImage
               && source.lastArtworkBundleIdentifier == nil, "Ordinary source loss retained metadata or a full-screen owner")
        let expectedPosition = 10 + source.timestampDate.timeIntervalSince(playingDate) * 1.5
        assert(source.playbackRate == 0 && abs(source.elapsedTime - expectedPosition) < 0.000001,
               "Source loss must freeze the current estimated position")
        assert(!source.isFetchingLyrics && source.lyricsStatus == "Lyrics idle" && source.lyricsTrack == nil)
        assert(source.lyricsGeneration > generation && lyrics.isCancelled && idle.isCancelled,
               "Source loss must invalidate old lyric publications and cancel pending work")
        assert(source.lyricsTask == nil && source.debounceIdleTask == nil, "Idle source must release cancelled task handles")
        let frozenDate = source.timestampDate, frozenPosition = source.elapsedTime
        publications = 0
        for _ in 0..<100 { source.updateFromPlaybackState(EmptySourceState()) }
        assert(publications == 0, "Repeated empty-source updates must not invalidate observers")
        assert(source.timestampDate == frozenDate && source.elapsedTime == frozenPosition,
               "Repeated empty-source updates must not advance a frozen clock")
        source.elapsedTime = 200; publications = 0
        source.updateFromPlaybackState(EmptySourceState())
        assert(source.elapsedTime == source.songDuration && publications == 1,
               "Deduplication must retain idle position clamping when the value actually changes")
        Defaults.focus = true
        source.bundleIdentifier = "test.video"; source.songTitle = "Video"
        source.artistName = "Video author"; source.album = "Video album"
        source.albumArt = 99; source.artworkData = Data([99])
        source.updateFromPlaybackState(EmptySourceState())
        assert(source.bundleIdentifier == nil && source.songTitle.isEmpty && source.artistName.isEmpty
               && source.album.isEmpty && source.albumArt == defaultImage && source.artworkData == nil,
               "An empty focused player must not retain video metadata in the expanded view")
        publications = 0
        source.updateFromPlaybackState(EmptySourceState())
        assert(publications == 0, "Empty focus must remain publication-idle")
        withExtendedLifetime(observer) {}
        print("Music idle checks passed: live-clock forward/backward skip, pause/resume grace period, source-loss freeze/cancellation, no duplicate idle publications")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='notch-idle-check-') as temp:
    swift = Path(temp) / 'Check.swift'
    binary = Path(temp) / 'check'
    swift.write_text(harness)
    env = dict(os.environ, DEVELOPER_DIR='/Applications/Xcode.app/Contents/Developer')
    sdk = subprocess.check_output(['xcrun', '--sdk', 'macosx', '--show-sdk-path'], env=env, text=True).strip()
    subprocess.run(['xcrun', 'swiftc', '-sdk', sdk, '-parse-as-library', str(swift), '-o', str(binary)], env=env, check=True)
    subprocess.run([str(binary)], check=True)
