//
//  NSItemProvider+LoadHelpers.swift
//  boringNotch
//
//  Created by Alexander on 2025-09-24.
//


import AppKit
import Foundation
import UniformTypeIdentifiers

extension NSItemProvider {
    
    func extractItem() async -> URL? {
        return await loadFileURL(typeIdentifier: UTType.item.identifier)
    }

    
    /// Detects if this is a file dragged from the filesystem
    func extractFileURL() async -> URL? {
        if hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            return await loadFileURL(typeIdentifier: UTType.fileURL.identifier)
        }
        return nil
    }
    
    func loadDroppedData() async -> TempFileType? {
        let type = UTType.data.identifier
        guard hasItemConformingToTypeIdentifier(type) else { return nil }
        let name = suggestedName
        return await withCheckedContinuation { continuation in
            loadItem(forTypeIdentifier: type, options: nil) { item, error in
                if error != nil {
                    continuation.resume(returning: nil)
                } else if let data = item as? Data {
                    continuation.resume(returning: .data(data, suggestedName: name))
                } else if let url = item as? URL, url.isFileURL,
                          url.path.contains("com.apple.SwiftUI.filePromises"),
                          let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
                    // Only the provider owns the source and its parent directory.
                    continuation.resume(returning: .data(data, suggestedName: name ?? url.lastPathComponent))
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    func extractURL() async -> URL? {
        let type = UTType.url.identifier
        guard hasItemConformingToTypeIdentifier(type) else { return nil }
        return await loadURL(typeIdentifier: type)
    }

    func extractText() async -> String? {
        let textTypes = [UTType.utf8PlainText.identifier, UTType.plainText.identifier]

        for typeIdentifier in textTypes where self.hasItemConformingToTypeIdentifier(typeIdentifier) {
            if let text = await loadText(typeIdentifier: typeIdentifier) {
                return text
            }
        }

        return nil
    }

    private func loadFileURL(typeIdentifier: String) async -> URL? {
        guard let url = await loadURL(typeIdentifier: typeIdentifier, allowBookmark: true),
              url.isFileURL else { return nil }
        return url
    }

    private func loadURL(typeIdentifier: String, allowBookmark: Bool = false) async -> URL? {
        await withCheckedContinuation { continuation in
            loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, error in
                guard error == nil else { continuation.resume(returning: nil); return }
                let data = item as? Data
                let string = item as? String ?? data.flatMap { String(data: $0, encoding: .utf8) }
                if let url = item as? URL, url.scheme != nil {
                    continuation.resume(returning: url)
                } else if let string, string.hasPrefix("/") {
                    continuation.resume(returning: URL(fileURLWithPath: string))
                } else if let string, let url = URL(string: string), url.scheme != nil {
                    continuation.resume(returning: url)
                } else if allowBookmark, let data {
                    continuation.resume(returning: Bookmark(data: data).resolveURL())
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    /// Loads text from the provider for the given type identifier.
    func loadText(typeIdentifier: String) async -> String? {
        await withCheckedContinuation { (cont: CheckedContinuation<String?, Never>) in
            self.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, error in
                if error != nil {
                    cont.resume(returning: nil)
                    return
                }

                if let string = item as? String {
                    cont.resume(returning: string)
                } else if let data = item as? Data,
                          let string = String(data: data, encoding: .utf8) {
                    cont.resume(returning: string)
                } else {
                    cont.resume(returning: nil)
                }
            }
        }
    }
}
