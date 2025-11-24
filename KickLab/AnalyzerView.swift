//
//  AnalyzerView.swift
//  KickLab
//
//  Live analyzer screen with camera preview and HUD
//
//  Copyright (c) 2025 Anant Madhok. All rights reserved.
//

import SwiftUI
import AVFoundation
import Combine

struct AnalyzerView: View {
    let selectedBallType: BallType
    let calibration: CalibrationData
    
    // Lazy initialization - only created when view appears
    @StateObject private var cameraManager = CameraManager()
    @StateObject private var motionManager = MotionManager()
    @StateObject private var videoAnalyzer = VideoAnalyzer()
    
    // Lazy access - only accessed when saving records
    private var recordsManager: RecordsManager {
        return RecordsManager.shared
    }
    
    @State private var isInitialized = false
    
    @State private var isRecording = false
    @State private var countdown: Int? = nil
    @State private var countdownTimer: Timer?
    @State private var showAnalysisResults = false
    @State private var speedUnit: SpeedUnit = .mph
    
    // Track if we've cleaned up to prevent double cleanup
    @State private var hasCleanedUp = false
    
    @Environment(\.dismiss) var dismiss
    
    var body: some View {
        ZStack {
            // Show black background immediately
            Color.black.ignoresSafeArea()
            
            // Camera preview - appears when ready
            if isInitialized, let previewLayer = cameraManager.previewLayer {
                CameraPreviewView(previewLayer: previewLayer)
                    .ignoresSafeArea()
                    .onDisappear {
                        // Clean up when view disappears to prevent hanging
                        cleanup()
                    }
            } else if !isInitialized {
                // Show loading state immediately
                VStack(spacing: 20) {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: .white))
                        .scaleEffect(1.5)
                    
                    Text("Starting camera...")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(.white)
                }
            }
            
            // Error message overlay
            if let errorMessage = cameraManager.errorMessage {
                VStack {
                    Spacer()
                    VStack(spacing: 20) {
                        Image(systemName: "camera.fill")
                            .font(.system(size: 48))
                            .foregroundColor(Color(hex: "C5FF47"))
                        
                        Text(errorMessage)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundColor(.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 40)
                        
                        if !cameraManager.hasPermission {
                            Button(action: {
                                cameraManager.requestPermission()
                            }) {
                                Text("Grant Permission")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(Color(hex: "0A0A0C"))
                                    .padding(.horizontal, 30)
                                    .padding(.vertical, 12)
                                    .background(Color(hex: "C5FF47"))
                                    .cornerRadius(12)
                            }
                        }
                    }
                    .padding(30)
                    .background(Color.black.opacity(0.8))
                    .cornerRadius(20)
                    .padding(.horizontal, 40)
                    .padding(.bottom, 100)
                }
            }
            
            // Countdown overlay
            if let countdown = countdown {
                ZStack {
                    Color.black.opacity(0.7)
                        .ignoresSafeArea()
                    
                    Text("\(countdown)")
                        .font(.system(size: 120, weight: .bold))
                        .foregroundColor(Color(hex: "C5FF47"))
                }
            }
            
            // Show reticle during recording (no live tracking)
            if cameraManager.previewLayer != nil && cameraManager.errorMessage == nil && !showAnalysisResults {
                ReticleView()
            }
            
            // HUD at bottom - show during recording or after analysis
            if isRecording || showAnalysisResults {
                VStack {
                    Spacer()
                    
                    if showAnalysisResults, let measurements = videoAnalyzer.finalMeasurements {
                        // Show analysis results
                        AnalysisResultsView(
                            measurements: measurements,
                            speedUnit: speedUnit,
                            onSave: {
                                saveMeasurement(measurements)
                            }
                        )
                        .padding(.bottom, 40)
                    } else if isRecording {
                        // Show recording indicator
                        RecordingIndicatorView(fps: cameraManager.currentFPS)
                            .padding(.bottom, 40)
                    }
                }
            }
            
            // Analysis progress overlay
            if videoAnalyzer.isAnalyzing {
                ZStack {
                    Color.black.opacity(0.8)
                        .ignoresSafeArea()
                    
                    VStack(spacing: 20) {
                        ProgressView(value: videoAnalyzer.progress)
                            .progressViewStyle(LinearProgressViewStyle(tint: Color(hex: "C5FF47")))
                            .frame(width: 200)
                        
                        Text("Analyzing... \(Int(videoAnalyzer.progress * 100))%")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundColor(.white)
                    }
                    .padding(30)
                    .background(Color.black.opacity(0.9))
                    .cornerRadius(20)
                }
            }
            
            // Error message overlay for analysis errors
            if let errorMessage = videoAnalyzer.errorMessage, !videoAnalyzer.isAnalyzing {
                ZStack {
                    Color.black.opacity(0.8)
                        .ignoresSafeArea()
                    
                    VStack(spacing: 20) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 48))
                            .foregroundColor(.red)
                        
                        Text("Analysis Error")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundColor(.white)
                        
                        Text(errorMessage)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundColor(.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 40)
                        
                        Button(action: {
                            videoAnalyzer.errorMessage = nil
                            showAnalysisResults = false
                        }) {
                            Text("OK")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(Color(hex: "0A0A0C"))
                                .padding(.horizontal, 30)
                                .padding(.vertical, 12)
                                .background(Color(hex: "C5FF47"))
                                .cornerRadius(12)
                        }
                    }
                    .padding(30)
                    .background(Color.black.opacity(0.9))
                    .cornerRadius(20)
                    .padding(.horizontal, 40)
                }
            }
            
            // Top controls
            VStack {
                HStack {
                    Button(action: { dismiss() }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 32))
                            .foregroundColor(.white)
                            .background(Color.black.opacity(0.5))
                            .clipShape(Circle())
                    }
                    .padding()
                    
                    Spacer()
                    
                    HStack(spacing: 10) {
                        Text(selectedBallType.rawValue.uppercased())
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 8)
                            .background(Color.black.opacity(0.6))
                            .cornerRadius(20)
                        
                        // Speed unit toggle
                        Button(action: {
                            speedUnit = speedUnit == .mph ? .kmh : .mph
                        }) {
                            Text(speedUnit.rawValue)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(Color(hex: "C5FF47"))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.black.opacity(0.6))
                                .cornerRadius(15)
                        }
                    }
                    .padding()
                }
                
                // Record/Analyse buttons at bottom center
                VStack {
                    Spacer()
                    
                    if cameraManager.recordedVideoURL != nil && !isRecording && !videoAnalyzer.isAnalyzing {
                        // Show "Analyse" button after recording
                        Button(action: {
                            analyzeVideo()
                        }) {
                            HStack {
                                Image(systemName: "chart.bar.fill")
                                    .font(.system(size: 20))
                                Text("ANALYSE")
                                    .font(.system(size: 16, weight: .bold))
                            }
                            .foregroundColor(Color(hex: "0A0A0C"))
                            .padding(.horizontal, 30)
                            .padding(.vertical, 15)
                            .background(Color(hex: "C5FF47"))
                            .cornerRadius(25)
                            .shadow(radius: 10)
                        }
                        .padding(.bottom, 20)
                    } else if !videoAnalyzer.isAnalyzing {
                        // Show Record button
                        Button(action: {
                            if isRecording {
                                stopRecording()
                            } else {
                                startRecording()
                            }
                        }) {
                            HStack {
                                if isRecording {
                                    Circle()
                                        .fill(Color.white)
                                        .frame(width: 12, height: 12)
                                    Text("STOP")
                                        .font(.system(size: 16, weight: .bold))
                                } else {
                                    Image(systemName: "record.circle")
                                        .font(.system(size: 20))
                                    Text("RECORD")
                                        .font(.system(size: 16, weight: .bold))
                                }
                            }
                            .foregroundColor(isRecording ? .white : Color(hex: "0A0A0C"))
                            .padding(.horizontal, 30)
                            .padding(.vertical, 15)
                            .background(isRecording ? Color.red : Color(hex: "C5FF47"))
                            .cornerRadius(25)
                            .shadow(radius: 10)
                        }
                        .disabled(countdown != nil)
                        .padding(.bottom, 20)
                    }
                }
                
                Spacer()
            }
        }
        .task {
            // Reset cleanup flag when view appears
            hasCleanedUp = false
            
            // Initialize camera asynchronously - don't block UI
            await initializeCamera()
        }
        .onDisappear {
            // Clean up when view disappears - ensure main thread
            // Note: AnalyzerView is a struct, so we can't use [weak self]
            // But onDisappear is called synchronously, so direct access is safe
            stopRecording()
            cleanup()
        }
        .onReceive(videoAnalyzer.$analysisComplete) { complete in
            if complete {
                showAnalysisResults = true
                // Camera will restart when user goes back to recording (handled in initializeCamera)
            }
        }
        .onReceive(videoAnalyzer.$isAnalyzing) { analyzing in
            // When analysis completes, restart camera if view is still visible
            if !analyzing && isInitialized && !hasCleanedUp {
                // Restart camera for next recording
                Task {
                    await initializeCamera()
                }
            }
        }
    }
    
    private func initializeCamera() async {
        // Check permission status
        let currentStatus = AVCaptureDevice.authorizationStatus(for: .video)
        
        if currentStatus == .authorized {
            // Permission already granted - setup camera
            if !cameraManager.isSetupComplete {
                cameraManager.requestPermission()
            }
        } else {
            // Request permission
            cameraManager.requestPermission()
        }
        
        // Wait for setup to complete asynchronously
        await waitForCameraSetup()
        
        // Start motion updates (lightweight)
        motionManager.startMotionUpdates()
        
        // Start camera session (only if not analyzing - camera is stopped during analysis)
        if !videoAnalyzer.isAnalyzing {
            cameraManager.startSession()
        }
        
        // Mark as initialized
        await MainActor.run {
            isInitialized = true
        }
    }
    
    private func waitForCameraSetup() async {
        // Poll for setup completion with async delay
        var attempts = 0
        let maxAttempts = 20 // 2 seconds total
        
        while !cameraManager.isSetupComplete && attempts < maxAttempts {
            try? await Task.sleep(nanoseconds: 100_000_000) // 0.1 seconds
            attempts += 1
        }
    }
    
    private func startRecording() {
        // Reset cleanup flag
        hasCleanedUp = false
        
        // Reset previous state
        showAnalysisResults = false
        videoAnalyzer.finalMeasurements = nil
        videoAnalyzer.errorMessage = nil
        videoAnalyzer.analysisComplete = false
        videoAnalyzer.progress = 0.0
        
        // Clear old video if exists
        if let oldURL = cameraManager.recordedVideoURL {
            try? FileManager.default.removeItem(at: oldURL)
            cameraManager.recordedVideoURL = nil
        }
        
        // Start countdown
        countdown = 3
        
        countdownTimer?.invalidate()
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { timer in
            if let current = countdown {
                if current > 1 {
                    countdown = current - 1
                } else {
                    // Countdown finished - start recording
                    countdown = nil
                    isRecording = true
                    cameraManager.startRecording()
                    timer.invalidate()
                    countdownTimer = nil
                }
            }
        }
    }
    
    private func stopRecording() {
        isRecording = false
        cameraManager.stopRecording()
        countdownTimer?.invalidate()
        countdownTimer = nil
        countdown = nil
    }
    
    private func analyzeVideo() {
        guard let videoURL = cameraManager.recordedVideoURL else { return }
        showAnalysisResults = false
        
        // Stop camera during analysis to speed up processing
        cameraManager.stopSession()
        
        // Start analysis
        videoAnalyzer.analyzeVideo(url: videoURL, ballType: selectedBallType, calibration: calibration)
    }
    
    private func saveMeasurement(_ measurements: MeasurementData) {
        // Ensure we're on main thread and have valid data
        guard measurements.speedMetersPerSecond >= 0 && measurements.speedMetersPerSecond.isFinite else {
            return // Don't save invalid measurements
        }
        
        let record = Record(measurements: measurements)
        recordsManager.saveRecord(record)
    }
    
    private func cleanup() {
        // Prevent double cleanup
        guard !hasCleanedUp else { return }
        hasCleanedUp = true
        
        // Stop recording if active
        if isRecording {
            stopRecording()
        }
        
        // Cancel countdown timer
        countdownTimer?.invalidate()
        countdownTimer = nil
        countdown = nil
        
        // Cancel any ongoing analysis safely
        if videoAnalyzer.isAnalyzing {
            videoAnalyzer.isAnalyzing = false
            videoAnalyzer.analysisComplete = false
        }
        
        // Reset state for next recording
        showAnalysisResults = false
        videoAnalyzer.finalMeasurements = nil
        videoAnalyzer.errorMessage = nil
        videoAnalyzer.progress = 0.0
        
        // Clean up resources safely
        cameraManager.stopSession()
        
        // Stop motion updates safely (check if active first)
        if motionManager.isActive {
            motionManager.stopMotionUpdates()
        }
        
        // Clear recorded video on background queue
        if let videoURL = cameraManager.recordedVideoURL {
            DispatchQueue.global(qos: .utility).async {
                try? FileManager.default.removeItem(at: videoURL)
            }
            cameraManager.recordedVideoURL = nil
        }
    }
}

// MARK: - Camera Preview View
struct CameraPreviewView: UIViewRepresentable {
    let previewLayer: AVCaptureVideoPreviewLayer
    
    func makeUIView(context: Context) -> CameraPreviewContainer {
        let container = CameraPreviewContainer()
        container.backgroundColor = .black
        container.setupPreviewLayer(previewLayer)
        return container
    }
    
    func updateUIView(_ uiView: CameraPreviewContainer, context: Context) {
        uiView.updateFrame()
    }
}

class CameraPreviewContainer: UIView {
    private var previewLayer: AVCaptureVideoPreviewLayer?
    
    func setupPreviewLayer(_ layer: AVCaptureVideoPreviewLayer) {
        // Remove existing layer if any
        if let existingLayer = previewLayer {
            existingLayer.removeFromSuperlayer()
        }
        
        previewLayer = layer
        layer.videoGravity = .resizeAspectFill
        self.layer.addSublayer(layer)
        updateFrame()
    }
    
    func updateFrame() {
        guard let layer = previewLayer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame = bounds
        CATransaction.commit()
    }
    
    override func layoutSubviews() {
        super.layoutSubviews()
        updateFrame()
    }
}

// MARK: - Ball Tracking Indicator (Eye Tracking Style)
struct BallTrackingIndicator: View {
    let detection: BallDetection
    let previewLayer: AVCaptureVideoPreviewLayer
    
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                // Convert camera image coordinates to screen coordinates
                let (finalX, finalY, ballRadius) = convertCoordinates(geometry: geometry)
                let clampedX = min(max(finalX, ballRadius), geometry.size.width - ballRadius)
                let clampedY = min(max(finalY, ballRadius), geometry.size.height - ballRadius)
                
                // Outer tracking circle (pulsing effect) - LOCKED ON indicator
                Circle()
                    .stroke(Color(hex: "C5FF47"), lineWidth: 3)
                    .frame(width: ballRadius * 2.5, height: ballRadius * 2.5)
                    .position(x: clampedX, y: clampedY)
                    .opacity(0.9)
                
                // Middle circle
                Circle()
                    .stroke(Color(hex: "00E7FF"), lineWidth: 2)
                    .frame(width: ballRadius * 2, height: ballRadius * 2)
                    .position(x: clampedX, y: clampedY)
                
                // Inner filled circle
                Circle()
                    .fill(Color(hex: "C5FF47").opacity(0.2))
                    .frame(width: ballRadius * 1.5, height: ballRadius * 1.5)
                    .position(x: clampedX, y: clampedY)
                
                // Center dot - shows exact tracking point
                Circle()
                    .fill(Color(hex: "C5FF47"))
                    .frame(width: 10, height: 10)
                    .position(x: clampedX, y: clampedY)
                
                // Crosshair at ball center
                Path { path in
                    let length: CGFloat = 25
                    // Horizontal line
                    path.move(to: CGPoint(x: clampedX - length, y: clampedY))
                    path.addLine(to: CGPoint(x: clampedX + length, y: clampedY))
                    // Vertical line
                    path.move(to: CGPoint(x: clampedX, y: clampedY - length))
                    path.addLine(to: CGPoint(x: clampedX, y: clampedY + length))
                }
                .stroke(Color(hex: "00E7FF"), lineWidth: 2)
            }
        }
    }
    
    private func convertCoordinates(geometry: GeometryProxy) -> (CGFloat, CGFloat, CGFloat) {
        let ballRadius = max(detection.radius ?? 30.0, 20.0)
        
        // Get session and input for proper coordinate conversion
        guard let session = previewLayer.session,
              let input = session.inputs.first as? AVCaptureDeviceInput else {
            // Fallback: center of screen
            return (geometry.size.width / 2, geometry.size.height / 2, ballRadius)
        }
        
        // Get video dimensions
        let videoDimensions = CMVideoFormatDescriptionGetDimensions(input.device.activeFormat.formatDescription)
        let imageWidth = CGFloat(videoDimensions.width)
        let imageHeight = CGFloat(videoDimensions.height)
        
        // Detection center is in image pixel coordinates (top-left origin)
        // Convert to normalized coordinates (0-1)
        let normalizedX = detection.center.x / imageWidth
        let normalizedY = detection.center.y / imageHeight
        
        // Use the geometry size (view size) for coordinate conversion, not layer bounds
        let viewWidth = geometry.size.width
        let viewHeight = geometry.size.height
        
        // Calculate the visible image area accounting for .resizeAspectFill
        let imageAspect = imageWidth / imageHeight
        let viewAspect = viewWidth / viewHeight
        
        var finalX: CGFloat
        var finalY: CGFloat
        
        // Preview layer uses .resizeAspectFill - calculate visible region
        if imageAspect > viewAspect {
            // Image is wider - scaled to fit width, letterboxed top/bottom
            let scaledHeight = viewWidth / imageAspect
            let yOffset = (viewHeight - scaledHeight) / 2.0
            finalX = normalizedX * viewWidth
            finalY = normalizedY * scaledHeight + yOffset
        } else {
            // Image is taller - scaled to fit height, letterboxed left/right
            let scaledWidth = viewHeight * imageAspect
            let xOffset = (viewWidth - scaledWidth) / 2.0
            finalX = normalizedX * scaledWidth + xOffset
            finalY = normalizedY * viewHeight
        }
        
        // Ensure coordinates are within bounds
        finalX = max(ballRadius, min(viewWidth - ballRadius, finalX))
        finalY = max(ballRadius, min(viewHeight - ballRadius, finalY))
        
        return (finalX, finalY, ballRadius)
    }
}

// MARK: - Reticle View (Static - shown when no ball detected)
struct ReticleView: View {
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                // Crosshair
                Path { path in
                    let centerX = geometry.size.width / 2
                    let centerY = geometry.size.height / 2
                    let length: CGFloat = 30
                    
                    // Horizontal line
                    path.move(to: CGPoint(x: centerX - length, y: centerY))
                    path.addLine(to: CGPoint(x: centerX + length, y: centerY))
                    
                    // Vertical line
                    path.move(to: CGPoint(x: centerX, y: centerY - length))
                    path.addLine(to: CGPoint(x: centerX, y: centerY + length))
                }
                .stroke(Color(hex: "C5FF47"), lineWidth: 2)
                
                // Outer circle
                Circle()
                    .stroke(Color(hex: "00E7FF"), lineWidth: 2)
                    .frame(width: 100, height: 100)
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
            }
        }
    }
}

// MARK: - HUD View
struct HUDView: View {
    let measurements: MeasurementData
    let ballType: BallType
    let fps: Double
    let isRecording: Bool
    let speedUnit: SpeedUnit
    
    // Format speed to show more precision for low speeds
    private func formatSpeed(_ speed: Double) -> String {
        if speed < 0.1 {
            // Show 3 decimal places for very low speeds
            return String(format: "%.3f", speed)
        } else if speed < 1.0 {
            // Show 2 decimal places for low speeds
            return String(format: "%.2f", speed)
        } else {
            // Show 1 decimal place for normal speeds
            return String(format: "%.1f", speed)
        }
    }
    
    var body: some View {
        VStack(spacing: 20) {
            // Speed (large)
            VStack(spacing: 5) {
                    Text("SPEED")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(Color(hex: "BFBFBF"))
                    .tracking(2)
                
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(formatSpeed(measurements.speed(in: speedUnit)))
                        .font(.system(size: 42, weight: .bold))
                        .foregroundColor(.white)
                    
                    Text(speedUnit.rawValue)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundColor(Color(hex: "BFBFBF"))
                }
            }
            
            // Spin and Curve row
            HStack(spacing: 30) {
                // Spin
                VStack(spacing: 5) {
                    Text("SPIN")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(Color(hex: "BFBFBF"))
                        .tracking(1)
                    
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(String(format: "%.0f", measurements.spinRate))
                            .font(.system(size: 20, weight: .bold))
                            .foregroundColor(Color(hex: "C5FF47"))
                        
                        Text("RPM")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(Color(hex: "BFBFBF"))
                    }
                }
            }
            
            // FPS indicator
            Text("\(Int(fps)) FPS")
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(Color(hex: "666666"))
        }
        .padding(25)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(Color.black.opacity(0.75))
                .overlay(
                    RoundedRectangle(cornerRadius: 20)
                        .stroke(
                            LinearGradient(
                                colors: [Color(hex: "C5FF47"), Color(hex: "00E7FF")],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            lineWidth: 2
                        )
                )
        )
        .padding(.horizontal, 20)
    }
}

// MARK: - Analysis Results View
struct AnalysisResultsView: View {
    let measurements: MeasurementData
    let speedUnit: SpeedUnit
    let onSave: (() -> Void)?
    
    @State private var isSaved = false
    
    init(measurements: MeasurementData, speedUnit: SpeedUnit, onSave: (() -> Void)? = nil) {
        self.measurements = measurements
        self.speedUnit = speedUnit
        self.onSave = onSave
    }
    
    private func formatSpeed(_ speed: Double) -> String {
        if speed < 0.1 {
            return String(format: "%.3f", speed)
        } else if speed < 1.0 {
            return String(format: "%.2f", speed)
        } else {
            return String(format: "%.1f", speed)
        }
    }
    
    var body: some View {
        VStack(spacing: 20) {
            Text("ANALYSIS RESULTS")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(Color(hex: "C5FF47"))
                .tracking(2)
            
            // Speed (large)
            VStack(spacing: 5) {
                Text("SPEED")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(Color(hex: "BFBFBF"))
                    .tracking(2)
                
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(formatSpeed(measurements.speed(in: speedUnit)))
                        .font(.system(size: 42, weight: .bold))
                        .foregroundColor(.white)
                    
                    Text(speedUnit.rawValue)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundColor(Color(hex: "BFBFBF"))
                }
            }
            
            // Spin and Curve row
            HStack(spacing: 30) {
                // Spin
                VStack(spacing: 5) {
                    Text("SPIN")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(Color(hex: "BFBFBF"))
                        .tracking(1)
                    
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(String(format: "%.0f", measurements.spinRate))
                            .font(.system(size: 20, weight: .bold))
                            .foregroundColor(Color(hex: "C5FF47"))
                        
                        Text("RPM")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(Color(hex: "BFBFBF"))
                    }
                }
            }
            
            // Save button
            if let onSave = onSave {
                Button(action: {
                    onSave()
                    isSaved = true
                    // Reset saved state after 2 seconds
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        isSaved = false
                    }
                }) {
                    HStack {
                        Image(systemName: isSaved ? "checkmark.circle.fill" : "square.and.arrow.down")
                            .font(.system(size: 16, weight: .semibold))
                        
                        Text(isSaved ? "SAVED" : "SAVE TO RECORDS")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundColor(isSaved ? Color(hex: "C5FF47") : Color(hex: "0A0A0C"))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(isSaved ? Color(hex: "1A1A1C") : Color(hex: "C5FF47"))
                    .cornerRadius(12)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(isSaved ? Color(hex: "C5FF47") : Color.clear, lineWidth: 2)
                    )
                }
                .disabled(isSaved)
            }
        }
        .padding(25)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(Color.black.opacity(0.75))
                .overlay(
                    RoundedRectangle(cornerRadius: 20)
                        .stroke(
                            LinearGradient(
                                colors: [Color(hex: "C5FF47"), Color(hex: "00E7FF")],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            lineWidth: 2
                        )
                )
        )
        .padding(.horizontal, 20)
    }
}

// MARK: - Recording Indicator View
struct RecordingIndicatorView: View {
    let fps: Double
    
    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(Color.red)
                .frame(width: 12, height: 12)
            
            Text("RECORDING")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.white)
            
            Text("\(Int(fps)) FPS")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(Color(hex: "BFBFBF"))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color.black.opacity(0.7))
        .cornerRadius(20)
    }
}

