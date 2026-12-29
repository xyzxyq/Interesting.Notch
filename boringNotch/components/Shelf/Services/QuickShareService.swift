//
//  QuickShareService.swift
//  boringNotch
//
//  Created by Alexander on 2025-09-24.
//

import AppKit
import Foundation
import UniformTypeIdentifiers

/// Dynamic representation of a sharing provider discovered at runtime
struct QuickShareProvider: Identifiable, Hashable, Sendable {
    let id: String
    let displayName: String
    let supportsRawText: Bool

    static let system = QuickShareProvider(id: "System Share Menu",
                                           displayName: String(localized: "System Share Menu"),
                                           supportsRawText: true)
}

final class QuickShareService: ObservableObject {
    static let shared = QuickShareService()
    
    @Published private(set) var availableProviders: [QuickShareProvider] = [.system]
    @Published var isPickerOpen = false
    private var cachedServices: [String: NSSharingService] = [:]
   
    private var discovering = false

    func provider(for id: String) -> QuickShareProvider {
        // Earlier versions saved the localized service title, including for AirDrop.
        availableProviders.first { $0.id == id } ?? availableProviders.first { $0.displayName == id } ?? .system
    }

    @MainActor
    func image(for provider: QuickShareProvider) -> NSImage? {
        cachedServices[provider.id]?.image
    }

    // MARK: - Provider Discovery
    
    @MainActor
    func discoverAvailableProviders() async {
        guard !discovering else { return }
        discovering = true
        defer { discovering = false }
        let finder = ShareServiceFinder()

        // Use simple test items without creating actual temp files
        // This avoids issues with the Share Sheet retaining references to deleted files
        let testItems: [Any] = [
            URL(string:"http://example.com") ?? URL(fileURLWithPath: "/"),
            "Test Text" as NSString
        ]

        let services = await finder.findApplicableServices(for: testItems)

        guard !services.isEmpty else { return }
        cachedServices.removeAll(keepingCapacity: true)
        var providers: [QuickShareProvider] = []
        let airDropTitle = NSSharingService(named: .sendViaAirDrop)?.title
        for service in services {
            let id = service.title == airDropTitle ? "AirDrop" : service.title
            guard id != QuickShareProvider.system.id, cachedServices[id] == nil else { continue }
            cachedServices[id] = service
            let provider = QuickShareProvider(id: id, displayName: service.title,
                                              supportsRawText: service.canPerform(withItems: ["Test Text"]))
            if id == "AirDrop" {
                providers.insert(provider, at: 0)
            } else {
                providers.append(provider)
            }
        }
        providers.append(.system)
        self.availableProviders = providers
    }
    
    // MARK: - File Picker
    @MainActor
    func showFilePicker(for provider: QuickShareProvider, from view: NSView?) async {
        guard !isPickerOpen else {
            print("⚠️ QuickShareService: File picker already open")
            return
        }

        isPickerOpen = true
        SharingStateManager.shared.beginInteraction()

        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.title = provider.displayName
        panel.message = String(localized: "Choose files to share via \(provider.displayName)")

        let completion: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            defer {
                self?.isPickerOpen = false
                SharingStateManager.shared.endInteraction()
            }

            if response == .OK && !panel.urls.isEmpty {
                Task {
                    await self?.shareFilesOrText(panel.urls, using: provider, from: view)
                }
            }
        }

        let response = panel.runModal()
        completion(response)
    }
    
    // MARK: - Sharing
    @MainActor
    func shareFilesOrText(_ items: [Any], using provider: QuickShareProvider, from view: NSView?, onFinish: (() -> Void)? = nil) async {
        let fileURLs = items.compactMap { $0 as? URL }.filter { $0.isFileURL }
        let accessingURLs = fileURLs.filter { $0.startAccessingSecurityScopedResource() }
        // Each share owns its access until the service confirms completion or cancellation.
        let delegate = SharingStateManager.shared.makeDelegate {
            accessingURLs.forEach { $0.stopAccessingSecurityScopedResource() }
            onFinish?()
        }

        if let svc = cachedServices[provider.id], svc.canPerform(withItems: items) {
            // For direct service path, explicitly mark service interaction start
            delegate.markServiceBegan()
            svc.delegate = delegate
            svc.perform(withItems: items)
        } else {
            let picker = NSSharingServicePicker(items: items)
            picker.delegate = delegate
            delegate.markPickerBegan()
            if let view {
                picker.show(relativeTo: .zero, of: view, preferredEdge: .minY)
            } else {
                delegate.sharingServicePicker(picker, didChoose: nil)
            }
        }
    }

    func shareDroppedFiles(_ providers: [NSItemProvider], using shareProvider: QuickShareProvider, from view: NSView?) async {
        var itemsToShare: [Any] = []
        var foundText: String?

        for provider in providers {
            if let webURL = await provider.extractURL() {
                itemsToShare.append(webURL)
            } else if foundText == nil, let text = await provider.extractText() {
                foundText = text
            } else if let itemFileURL = await provider.extractItem() {
                let resolvedURL = await resolveShelfItemBookmark(for: itemFileURL) ?? itemFileURL
                itemsToShare.append(resolvedURL)
            }
        }

        // If text was found, prioritize sharing it.
        if let text = foundText {
            if shareProvider.supportsRawText {
                await shareFilesOrText([text], using: shareProvider, from: view)
            } else {
                if let tempTextURL = await TemporaryFileStorageService.shared.createTempFile(for: .text(text)) {
                    await shareFilesOrText([tempTextURL], using: shareProvider, from: view) {
                        TemporaryFileStorageService.shared.removeTemporaryFileIfNeeded(at: tempTextURL)
                    }
                } else {
                    await shareFilesOrText([text], using: shareProvider, from: view)
                }
            }
        } else if !itemsToShare.isEmpty {
            await shareFilesOrText(itemsToShare, using: shareProvider, from: view)
        }
    }

    private func resolveShelfItemBookmark(for fileURL: URL) async -> URL? {
        let items = await ShelfStateViewModel.shared.items

        for itm in items {
            if let resolved = await ShelfStateViewModel.shared.resolveAndUpdateBookmark(for: itm) {
                if resolved.standardizedFileURL.path == fileURL.standardizedFileURL.path {
                    return resolved
                }
            }
        }
        print("❌ Failed to resolve bookmark for shelf item")
        return nil
    }
}
