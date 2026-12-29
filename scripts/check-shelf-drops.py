#!/usr/bin/env python3
"""Pass real AppKit providers through the shelf using only disposable files."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1] / 'boringNotch'
shelf = root / 'components/Shelf/Services'
fixture = r'''
import AppKit
import UniformTypeIdentifiers
struct Bookmark {
    let data: Data
    init(data: Data) { self.data = data }
    init(url: URL) throws {
        if url.lastPathComponent == "reject.bin" { throw CocoaError(.fileWriteUnknown) }
        data = url.dataRepresentation
    }
    func resolveURL() -> URL? { URL(dataRepresentation: data, relativeTo: nil) }
}
@MainActor struct ShelfItem {
    enum Kind { case file(bookmark: Data), link(url: URL), text(string: String) }
    let kind: Kind
    let isTemporary: Bool
}
@main @MainActor struct Check {
    static func main() async throws {
        let fm = FileManager.default
        let folder = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true).appendingPathComponent("com.apple.SwiftUI.filePromises-test")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = folder.appendingPathComponent("测试 1.txt")
        let payload = Data("abc".utf8)
        try payload.write(to: file)
        let promise = NSItemProvider(item: file as NSURL, typeIdentifier: UTType.data.identifier)
        let raw = NSItemProvider(item: payload as NSData, typeIdentifier: UTType.data.identifier)
        raw.suggestedName = "bytes.bin"
        let path = NSItemProvider(item: Data(file.path.utf8) as NSData, typeIdentifier: UTType.fileURL.identifier)
        let link = NSItemProvider(item: "https://example.org/" as NSString, typeIdentifier: UTType.url.identifier)
        let result = await ShelfDropService.items(from: [promise, raw, path, link])
        precondition(result.count == 4)
        for (item, name) in zip(result, ["测试 1.txt", "bytes.bin", "测试 1.txt"]) {
            guard case .file(let bookmark) = item.kind, let url = Bookmark(data: bookmark).resolveURL() else { fatalError() }
            precondition(url.isFileURL && url.lastPathComponent == name)
            precondition((try? Data(contentsOf: url)) == payload)
            precondition(item.isTemporary == (url != file))
            if item.isTemporary { TemporaryFileStorageService.shared.removeTemporaryFileIfNeeded(at: url) }
        }
        guard case .link(let address) = result[3].kind, address.host == "example.org" else { fatalError() }
        promise.suggestedName = "reject.bin"
        let failed = await ShelfDropService.items(from: [promise])
        precondition(failed.isEmpty && (try? Data(contentsOf: file)) == payload)
        let copies = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true).appendingPathComponent("InterestingNotch-Shelf")
        let remaining = try fm.contentsOfDirectory(atPath: copies.path)
        precondition(remaining.isEmpty)
        print("PASS: file promise ownership, raw data, UTF-8 absolute path, web URL and failed bookmark cleanup")
    }
}
'''
with tempfile.TemporaryDirectory() as tmp:
    source = Path(tmp) / 'Check.swift'
    source.write_text(fixture)
    storage = Path(tmp) / 'IsolatedStorage.swift'
    production = (shelf / 'TemporaryFileStorageService.swift').read_text()
    assert production.count('FileManager.default.temporaryDirectory') == 1
    storage.write_text(production.replace('FileManager.default.temporaryDirectory',
        'URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)'))
    binary = Path(tmp) / 'check'
    subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', root / 'extensions/NSItemProvider+LoadHelpers.swift',
                    storage, shelf / 'ShelfDropService.swift', source, '-o', binary], check=True)
    subprocess.run([binary], check=True, timeout=10, cwd=tmp)
