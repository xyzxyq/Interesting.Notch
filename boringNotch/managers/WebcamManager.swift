//
//  WebcamManager.swift
//  boringNotch
//
//  Created by Harsh Vardhan  Goswami  on 19/08/24.
//
import AVFoundation
import SwiftUI

final class WebcamManager: NSObject, ObservableObject {
    static let shared = WebcamManager()

    @Published private(set) var previewLayer: AVCaptureVideoPreviewLayer?
    @Published private(set) var isSessionRunning = false
    @Published private(set) var unavailable = false
    private var captureSession: AVCaptureSession?

    private let sessionQueue = DispatchQueue(label: "BoringNotch.WebcamManager.SessionQueue", qos: .userInitiated)
    
    // Accessed only on sessionQueue, including delayed setup/start callbacks.
    private var wantsSession = false
    
    private override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(deviceWasDisconnected), name: .AVCaptureDeviceWasDisconnected, object: nil)
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
        
        if let session = captureSession {
            if session.isRunning {
                session.stopRunning()
            }
        }
        captureSession = nil
            
        previewLayer = nil
    }

    // MARK: - Camera Management
    
    /// Sets up the capture session with a completion handler
    private func setupCaptureSession(completion: @escaping (Bool) -> Void) {
        guard self.wantsSession else { completion(false); return }
        // Clean up any existing session before creating a new one
        self.cleanupExistingSession()

        let session = AVCaptureSession()

        do {
            // Get available devices and prefer external camera if available
            let discoverySession = AVCaptureDevice.DiscoverySession(
                deviceTypes: [.external, .builtInWideAngleCamera],
                mediaType: .video,
                position: .unspecified
            )

            guard let videoDevice = discoverySession.devices.first else {
                NSLog("No video devices available")
                DispatchQueue.main.async {
                    self.isSessionRunning = false
                    self.unavailable = true
                }
                self.wantsSession = false
                completion(false)
                return
            }

            // Lock device for configuration
            try videoDevice.lockForConfiguration()
            defer { videoDevice.unlockForConfiguration() }

            let videoInput = try AVCaptureDeviceInput(device: videoDevice)
            guard session.canAddInput(videoInput) else {
                throw NSError(domain: "BoringNotch.WebcamManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Cannot add video input"])
            }

            session.beginConfiguration()
            session.sessionPreset = .high
            session.addInput(videoInput)

            session.commitConfiguration()

            self.captureSession = session

            // Create and set up preview layer on main thread
            DispatchQueue.main.async {
                self.unavailable = false
                let previewLayer = AVCaptureVideoPreviewLayer(session: session)
                previewLayer.videoGravity = .resizeAspectFill
                self.previewLayer = previewLayer

                // Setup is complete, let the caller know
                completion(true)
            }

            NSLog("Capture session setup completed successfully")
        } catch {
            NSLog("Failed to setup capture session: \(error.localizedDescription)")
            DispatchQueue.main.async {
                self.isSessionRunning = false
                self.unavailable = true
                self.previewLayer = nil
            }
            self.wantsSession = false
            completion(false)
        }
    }

    /// Cleans up an existing capture session, removing all inputs and outputs
    private func cleanupExistingSession() {
        if let existingSession = self.captureSession {
            // First stop the session if running
            if existingSession.isRunning {
                existingSession.stopRunning()
            }
            
            // Then perform configuration cleanup
            existingSession.beginConfiguration()
            
            // Remove all inputs and outputs
            for input in existingSession.inputs {
                existingSession.removeInput(input)
            }
            for output in existingSession.outputs {
                existingSession.removeOutput(output)
            }
            
            existingSession.commitConfiguration()
            self.captureSession = nil
            
            // Clear preview layer on main thread
            DispatchQueue.main.async {
                self.previewLayer = nil
            }
        }
    }

    @objc private func deviceWasDisconnected(notification: Notification) {
        guard let device = notification.object as? AVCaptureDevice else { return }
        sessionQueue.async { [weak self] in
            guard let self, let inputs = self.captureSession?.inputs,
                  inputs.contains(where: { ($0 as? AVCaptureDeviceInput)?.device === device }) else { return }
            self.stopSession()
            DispatchQueue.main.async { self.unavailable = true }
        }
    }

    private func updateSessionState() {
        let isRunning = self.captureSession?.isRunning ?? false
        DispatchQueue.main.async {
            self.isSessionRunning = isRunning
        }
    }
    
    func startSession() {
        DispatchQueue.main.async { self.unavailable = false }
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            
            guard !self.wantsSession else { return }
            self.wantsSession = true
            // If no session exists, create new session
            if self.captureSession == nil {
                self.setupCaptureSession { success in
                    if success {
                        // Only start the session if setup was successful
                        self.startRunningCaptureSession()
                    }
                }
            } else {
                // Session already exists, just start it
                self.startRunningCaptureSession()
            }
        }
    }
    
    private func startRunningCaptureSession() {
        sessionQueue.async { [weak self] in
            guard let self = self, self.wantsSession, let session = self.captureSession, !session.isRunning else {
                return
            }
            
            session.startRunning()
            
            // Update state on main thread
            self.updateSessionState()
            
            NSLog("Capture session started successfully")
        }
    }
    
    func stopSession() {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            
            self.wantsSession = false
            // Update state to indicate we're stopping
            DispatchQueue.main.async {
                self.isSessionRunning = false
            }
            
            self.cleanupExistingSession()
            
            NSLog("Capture session stopped and cleaned up")
        }
    }
}
