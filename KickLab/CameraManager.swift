//
//  CameraManager.swift
//  KickLab
//
//  High FPS camera capture using AVFoundation
//
//  Copyright (c) 2025 Anant Madhok. All rights reserved.
//

import AVFoundation
import UIKit
import Combine
import QuartzCore

class CameraManager: NSObject, ObservableObject {
    @Published var previewLayer: AVCaptureVideoPreviewLayer?
    @Published var isSessionRunning = false
    @Published var currentFPS: Double = 0.0
    @Published var errorMessage: String?
    @Published var hasPermission: Bool = false
    @Published var isSetupComplete: Bool = false
    @Published var isRecording: Bool = false
    @Published var recordedVideoURL: URL?
    
    private let session = AVCaptureSession()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let movieFileOutput = AVCaptureMovieFileOutput()
    private let sessionQueue = DispatchQueue(label: "camera.session.queue")
    
    var frameHandler: ((CMSampleBuffer, TimeInterval) -> Void)?
    
    private var frameCount = 0
    private var lastFPSUpdate = Date()
    private var shouldStartSession = false
    
    override init() {
        super.init()
        // Don't auto-setup in init - let the view control when to start
        // This prevents issues with timing and view lifecycle
    }
    
    private func checkPermissionAndSetup() {
        // Check current authorization status
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        
        switch status {
        case .authorized:
            DispatchQueue.main.async { [weak self] in
                self?.hasPermission = true
            }
            setupCamera()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                if granted {
                    DispatchQueue.main.async {
                        self?.hasPermission = true
                    }
                    // Small delay to ensure iOS has fully processed the permission grant
                    // Then setup camera on the session queue
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        self?.setupCamera()
                    }
                } else {
                    DispatchQueue.main.async {
                        self?.hasPermission = false
                        self?.errorMessage = "Camera permission denied. Please enable it in Settings."
                    }
                }
            }
        case .denied, .restricted:
            DispatchQueue.main.async { [weak self] in
                self?.hasPermission = false
                self?.errorMessage = "Camera access denied. Please enable it in Settings > Privacy & Security > Camera."
            }
        @unknown default:
            DispatchQueue.main.async { [weak self] in
                self?.hasPermission = false
                self?.errorMessage = "Unknown camera permission status."
            }
        }
    }
    
    private func setupCamera() {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            
            // Check if running on simulator
            #if targetEnvironment(simulator)
            DispatchQueue.main.async {
                self.errorMessage = "Camera is not available in Simulator. Please test on a physical device."
                self.isSetupComplete = false
            }
            return
            #endif
            
            // Verify permission again before setup
            guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
                DispatchQueue.main.async {
                    self.errorMessage = "Camera permission not granted."
                    self.isSetupComplete = false
                }
                return
            }
            
            self.session.beginConfiguration()
            self.session.sessionPreset = .high
            
            // Find back camera
            guard let videoDevice = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
                DispatchQueue.main.async {
                    self.errorMessage = "No camera found. Please use a physical device."
                    self.isSetupComplete = false
                }
                self.session.commitConfiguration()
                return
            }
            
            guard let videoDeviceInput = try? AVCaptureDeviceInput(device: videoDevice) else {
                DispatchQueue.main.async {
                    self.errorMessage = "Failed to create camera input."
                    self.isSetupComplete = false
                }
                self.session.commitConfiguration()
                return
            }
            
            // Remove existing inputs
            for input in self.session.inputs {
                self.session.removeInput(input)
            }
            
            if self.session.canAddInput(videoDeviceInput) {
                self.session.addInput(videoDeviceInput)
            } else {
                DispatchQueue.main.async {
                    self.errorMessage = "Cannot add camera input to session."
                    self.isSetupComplete = false
                }
                self.session.commitConfiguration()
                return
            }
            
            // Remove existing outputs
            for output in self.session.outputs {
                self.session.removeOutput(output)
            }
            
            // Configure video output (for preview)
            self.videoOutput.setSampleBufferDelegate(self, queue: DispatchQueue(label: "camera.frame.queue"))
            self.videoOutput.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
            self.videoOutput.alwaysDiscardsLateVideoFrames = true
            
            if self.session.canAddOutput(self.videoOutput) {
                self.session.addOutput(self.videoOutput)
            } else {
                DispatchQueue.main.async {
                    self.errorMessage = "Cannot add video output to session."
                    self.isSetupComplete = false
                }
                self.session.commitConfiguration()
                return
            }
            
            // Configure movie file output (for recording)
            if self.session.canAddOutput(self.movieFileOutput) {
                self.session.addOutput(self.movieFileOutput)
                // Configure movie file output connection
                if let connection = self.movieFileOutput.connection(with: .video) {
                    if connection.isVideoStabilizationSupported {
                        connection.preferredVideoStabilizationMode = .auto
                    }
                    if connection.isVideoOrientationSupported {
                        connection.videoOrientation = .portrait
                    }
                }
            }
            
            // Configure for highest FPS
            do {
                try videoDevice.lockForConfiguration()
                
                // Try 240fps first, fallback to 120fps, then 60fps
                var targetFPS: Double = 240.0
                var format: AVCaptureDevice.Format?
                
                for availableFormat in videoDevice.formats {
                    let ranges = availableFormat.videoSupportedFrameRateRanges
                    if let range = ranges.first,
                       range.maxFrameRate >= targetFPS {
                        format = availableFormat
                        break
                    }
                }
                
                if format == nil {
                    targetFPS = 120.0
                    for availableFormat in videoDevice.formats {
                        let ranges = availableFormat.videoSupportedFrameRateRanges
                        if let range = ranges.first,
                           range.maxFrameRate >= targetFPS {
                            format = availableFormat
                            break
                        }
                    }
                }
                
                if format == nil {
                    targetFPS = 60.0
                }
                
                if let format = format {
                    videoDevice.activeFormat = format
                    videoDevice.activeVideoMinFrameDuration = CMTime(value: 1, timescale: Int32(targetFPS))
                    videoDevice.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: Int32(targetFPS))
                }
                
                // Enable video stabilization
                if let connection = self.videoOutput.connection(with: .video) {
                    if connection.isVideoStabilizationSupported {
                        connection.preferredVideoStabilizationMode = .auto
                    }
                    // Ensure proper orientation - use new API if available
                    if #available(iOS 17.0, *) {
                        if connection.isVideoRotationAngleSupported(90.0) {
                            connection.videoRotationAngle = 90.0
                        }
                    } else {
                        // Fallback for older iOS versions
                        if connection.isVideoOrientationSupported {
                            connection.videoOrientation = .portrait
                        }
                    }
                }
                
                videoDevice.unlockForConfiguration()
            } catch {
                print("Failed to configure camera: \(error)")
                DispatchQueue.main.async {
                    self.errorMessage = "Failed to configure camera settings: \(error.localizedDescription)"
                    self.isSetupComplete = false
                }
                self.session.commitConfiguration()
                return
            }
            
            self.session.commitConfiguration()
            
            // Setup preview layer on main thread
            DispatchQueue.main.async {
                let preview = AVCaptureVideoPreviewLayer(session: self.session)
                preview.videoGravity = .resizeAspectFill
                self.previewLayer = preview
                self.errorMessage = nil // Clear any previous errors
                self.isSetupComplete = true
                
                // Always try to start the session after setup is complete
                // If startSession was called before setup completed, start now
                if self.shouldStartSession || !self.session.isRunning {
                    self.shouldStartSession = false
                    self.startSessionInternal()
                }
            }
        }
    }
    
    func requestPermission() {
        checkPermissionAndSetup()
    }
    
    func startSession() {
        // Check permission status
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        guard status == .authorized else {
            DispatchQueue.main.async { [weak self] in
                self?.errorMessage = "Camera permission required. Please grant access."
            }
            checkPermissionAndSetup()
            return
        }
        
        #if targetEnvironment(simulator)
        DispatchQueue.main.async { [weak self] in
            self?.errorMessage = "Camera is not available in Simulator. Please test on a physical device."
        }
        return
        #endif
        
        // If setup is not complete yet, mark that we want to start
        if !isSetupComplete {
            shouldStartSession = true
            return
        }
        
        startSessionInternal()
    }
    
    private func startSessionInternal() {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            
            // Double-check permission
            guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
                DispatchQueue.main.async {
                    self.errorMessage = "Camera permission not granted."
                }
                return
            }
            
            guard self.previewLayer != nil else {
                DispatchQueue.main.async {
                    self.errorMessage = "Camera not initialized. Please check permissions."
                }
                return
            }
            
            // Ensure session is configured
            guard self.session.inputs.count > 0 && self.session.outputs.count > 0 else {
                DispatchQueue.main.async {
                    self.errorMessage = "Camera session not properly configured."
                }
                return
            }
            
            if !self.session.isRunning {
                // Start the session
                self.session.startRunning()
                
                // Verify it started
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                    guard let self = self else { return }
                    if self.session.isRunning {
                        self.isSessionRunning = true
                        self.errorMessage = nil
                    } else {
                        self.isSessionRunning = false
                        self.errorMessage = "Failed to start camera session. Please try again."
                    }
                }
            } else {
                DispatchQueue.main.async {
                    self.isSessionRunning = true
                    self.errorMessage = nil
                }
            }
        }
    }
    
    func stopSession() {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
                DispatchQueue.main.async {
                    self.isSessionRunning = false
                }
            }
        }
    }
    
    private func updateFPS() {
        frameCount += 1
        let now = Date()
        let elapsed = now.timeIntervalSince(lastFPSUpdate)
        
        if elapsed >= 1.0 {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.currentFPS = Double(self.frameCount) / elapsed
            }
            frameCount = 0
            lastFPSUpdate = now
        }
    }
    
    // MARK: - Video Recording
    func startRecording() {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            
            guard !self.movieFileOutput.isRecording else { return }
            
            // Create temporary file URL for recording
            let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let videoPath = documentsPath.appendingPathComponent("kicklab_recording_\(Date().timeIntervalSince1970).mov")
            
            // Remove old recording if exists
            if let oldURL = self.recordedVideoURL {
                try? FileManager.default.removeItem(at: oldURL)
            }
            
            // Start recording
            self.movieFileOutput.startRecording(to: videoPath, recordingDelegate: self)
            
            DispatchQueue.main.async {
                self.isRecording = true
            }
        }
    }
    
    func stopRecording() {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            
            guard self.movieFileOutput.isRecording else { return }
            
            self.movieFileOutput.stopRecording()
            
            DispatchQueue.main.async {
                self.isRecording = false
            }
        }
    }
}

// MARK: - AVCaptureFileOutputRecordingDelegate
extension CameraManager: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        DispatchQueue.main.async { [weak self] in
            if let error = error {
                self?.errorMessage = "Recording failed: \(error.localizedDescription)"
                self?.recordedVideoURL = nil
            } else {
                self?.recordedVideoURL = outputFileURL
                self?.errorMessage = nil
            }
        }
    }
}

// MARK: - AVCaptureVideoDataOutputSampleBufferDelegate
extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        
        updateFPS()
        
        frameHandler?(sampleBuffer, timestamp)
    }
}

