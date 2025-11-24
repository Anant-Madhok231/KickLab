//
//  VideoAnalyzer.swift
//  KickLab
//
//  Analyzes recorded video to track ball and calculate speed/RPM
//
//  Copyright (c) 2025 Anant Madhok. All rights reserved.
//

import AVFoundation
import Vision
import CoreImage
import Combine

class VideoAnalyzer: ObservableObject {
    @Published var isAnalyzing = false
    @Published var progress: Double = 0.0
    @Published var analysisComplete = false
    @Published var finalMeasurements: MeasurementData?
    @Published var errorMessage: String?
    
    private let ballTracker = BallTracker()
    private let physicsEngine = PhysicsEngine()
    
    // Store calibration for use in processing
    private var currentCalibration: CalibrationData = CalibrationData()
    
    func analyzeVideo(url: URL, ballType: BallType, calibration: CalibrationData) {
        guard !isAnalyzing else { return }
        
        // Store calibration
        currentCalibration = calibration
        
        // Reset state
        isAnalyzing = true
        progress = 0.0
        analysisComplete = false
        errorMessage = nil
        finalMeasurements = nil
        
        // Reset trackers to clear previous state
        ballTracker.reset()
        physicsEngine.reset()
        physicsEngine.updateCalibration(calibration)
        
        // Process video asynchronously to avoid blocking UI
        Task {
            await self.processVideo(url: url, ballType: ballType)
        }
    }
    
    private func processVideo(url: URL, ballType: BallType) async {
        // Use AVURLAsset instead of deprecated AVAsset(url:)
        let asset = AVURLAsset(url: url)
        
        do {
            // Use loadTracks instead of deprecated tracks(withMediaType:)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            guard let track = tracks.first else {
                await MainActor.run {
                    self.errorMessage = "No video track found"
                    self.isAnalyzing = false
                }
                return
            }
            
            // Load duration and frame rate
            let duration = try await asset.load(.duration)
            let frameRate = try await track.load(.nominalFrameRate)
            
            await processVideoTrack(track: track, asset: asset, duration: duration, frameRate: frameRate, ballType: ballType)
        } catch {
            await MainActor.run {
                self.errorMessage = "Failed to load video: \(error.localizedDescription)"
                self.isAnalyzing = false
            }
        }
    }
    
    private func processVideoTrack(track: AVAssetTrack, asset: AVURLAsset, duration: CMTime, frameRate: Float, ballType: BallType) async {
        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            await MainActor.run {
                self.errorMessage = "Failed to create video reader: \(error.localizedDescription)"
                self.isAnalyzing = false
            }
            return
        }
        
        // Configure video output
        let outputSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        
        let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        readerOutput.alwaysCopiesSampleData = false
        
        guard reader.canAdd(readerOutput) else {
            await MainActor.run {
                self.errorMessage = "Cannot add video output to reader"
                self.isAnalyzing = false
            }
            return
        }
        
        reader.add(readerOutput)
        
        guard reader.startReading() else {
            await MainActor.run {
                self.errorMessage = "Failed to start reading video"
                self.isAnalyzing = false
            }
            return
        }
        
        // Get video duration for progress calculation
        let durationSeconds = CMTimeGetSeconds(duration)
        var frameCount = 0
        var totalFrames: Int = 0
        
        // Estimate total frames (30 fps default if frame rate is 0)
        let effectiveFrameRate = frameRate > 0 ? Double(frameRate) : 30.0
        totalFrames = Int(durationSeconds * effectiveFrameRate)
        
        var allDetections: [BallDetection] = []
        var framesWithBall = 0
        var framesWithoutBall = 0
        var consecutiveFramesWithoutBall = 0
        var maxConsecutiveFramesWithoutBall = 0
        var totalFramesProcessed = 0
        
        // Read frames with autoreleasepool to manage memory
        while reader.status == .reading {
            // Extract frame data synchronously within autoreleasepool
            let frameData: (pixelBuffer: CVPixelBuffer?, timestamp: Double)? = autoreleasepool {
                guard let sampleBuffer = readerOutput.copyNextSampleBuffer() else {
                    return nil
                }
                
                guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                    return nil
                }
                
                let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
                return (pixelBuffer, timestamp)
            }
            
            guard let frameData = frameData, let pixelBuffer = frameData.pixelBuffer else {
                break
            }
            
            let timestamp = frameData.timestamp
            
            // Process frame for ball detection
            ballTracker.processFrame(pixelBuffer, timestamp: timestamp, selectedBallType: ballType)
            
            totalFramesProcessed += 1
            
            // Collect detections and track detection statistics
            // Only store detections with sufficient confidence to reduce memory
            if let detection = ballTracker.currentDetection, detection.confidence > 0.15 {
                allDetections.append(detection)
                framesWithBall += 1
                consecutiveFramesWithoutBall = 0
                
                // Limit detections array size to prevent memory issues (keep last 1000 for accuracy)
                if allDetections.count > 1000 {
                    allDetections.removeFirst(allDetections.count - 1000)
                }
            } else {
                framesWithoutBall += 1
                consecutiveFramesWithoutBall += 1
                maxConsecutiveFramesWithoutBall = max(maxConsecutiveFramesWithoutBall, consecutiveFramesWithoutBall)
            }
            
            frameCount += 1
            
            // Update progress more frequently to avoid getting stuck
            // Update every frame for smooth progress, but throttle UI updates
            if totalFrames > 0 {
                let currentProgress = Double(totalFramesProcessed) / Double(totalFrames)
                // Cap at 80% during frame reading to leave room for processing
                // Only update UI every 5 frames to reduce overhead but ensure smooth progress
                if totalFramesProcessed % 5 == 0 {
                    await MainActor.run {
                        self.progress = min(currentProgress * 0.80, 0.80)
                    }
                }
            }
        }
        
        // Update progress to 80% after frame reading is complete
        await MainActor.run {
            self.progress = 0.80
        }
        
        // Process detections (this might take a moment)
        // Update progress to 82% before validation checks
        await MainActor.run {
            self.progress = 0.82
        }
        
        // Analyze detection quality and provide specific error messages
        let ballDetectionRate = totalFramesProcessed > 0 ? Double(framesWithBall) / Double(totalFramesProcessed) : 0.0
        let maxGapRatio = totalFramesProcessed > 0 ? Double(maxConsecutiveFramesWithoutBall) / Double(totalFramesProcessed) : 0.0
        
        // Determine error type
        if allDetections.isEmpty {
            await MainActor.run {
                self.errorMessage = "No ball detected in video. Please ensure:\n• The ball is visible in the frame\n• There is good lighting\n• No objects are blocking the ball\n• The ball type matches the selected type"
                self.isAnalyzing = false
            }
            return
        }
        
        // Check if ball was detected in less than 10% of frames (likely blocked or not visible)
        if ballDetectionRate < 0.1 {
            await MainActor.run {
                self.errorMessage = "Ball was rarely detected in video. Possible issues:\n• Person or object blocking the ball\n• Ball moves too fast or out of frame\n• Poor lighting conditions\n• Ball type mismatch\n\nPlease record again with better visibility."
                self.isAnalyzing = false
            }
            return
        }
        
        // Check if there's a large gap where ball wasn't detected (likely blocked)
        if maxGapRatio > 0.5 {
            await MainActor.run {
                self.errorMessage = "Ball tracking was lost for too long. Possible causes:\n• Person or object blocked the ball\n• Ball went out of frame\n• Camera movement too fast\n\nPlease record again keeping the ball in frame."
                self.isAnalyzing = false
            }
            return
        }
        
        // Check if we have enough detections for accurate measurement (need at least 2 for speed calculation)
        if allDetections.count < 2 {
            await MainActor.run {
                self.errorMessage = "Insufficient ball detections for accurate measurement. Please record a longer video with the ball clearly visible."
                self.isAnalyzing = false
            }
            return
        }
        
        // Process all detections to calculate final measurements
        // IMPORTANT: Use ALL detections for accurate calculation (like video processes all frames)
        let detectedBallType = ballTracker.detectedBallType
        
        // Ensure calibration is set (should already be set in analyzeVideo, but double-check)
        physicsEngine.updateCalibration(currentCalibration)
        
        // Update progress to 85% before processing detections
        await MainActor.run {
            self.progress = 0.85
        }
        
        // Process all detections - this calculates speed, spin, and curve
        // This uses the YouTube video logic: calibration-based speed calculation
        physicsEngine.processDetections(allDetections, ballType: detectedBallType)
        
        // Update progress to 90% after processing
        await MainActor.run {
            self.progress = 0.90
        }
        
        // Wait for async updates to complete (processDetections uses DispatchQueue.main.async)
        try? await Task.sleep(nanoseconds: 200_000_000) // 0.2 seconds to ensure async updates complete
        
        // Get final measurements - ensure we're on main thread since it's @Published
        let finalMeasurements = await MainActor.run {
            return self.physicsEngine.currentMeasurements
        }
        
        // Final progress update - 100% complete
        await MainActor.run {
            self.progress = 1.0
            self.finalMeasurements = finalMeasurements
            self.analysisComplete = true
            self.isAnalyzing = false
        }
    }
}


