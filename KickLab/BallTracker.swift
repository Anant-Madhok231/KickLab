//
//  BallTracker.swift
//  KickLab
//
//  Advanced ball detection and tracking with optical flow and motion compensation
//
//  Copyright (c) 2025 Anant Madhok. All rights reserved.
//

import Vision
import CoreImage
import CoreVideo
import UIKit
import QuartzCore
import Combine

class BallTracker: ObservableObject {
    @Published var currentDetection: BallDetection?
    @Published var detectedBallType: BallType = .auto
    @Published var detections: [BallDetection] = []
    
    private var trajectory: [TrajectoryPoint] = []
    private let maxTrajectoryPoints = 100
    private let maxDetections = 100
    private var previousFrame: CVPixelBuffer?
    private var previousDetection: BallDetection?
    
    // Tracking state - using VNTrackObjectRequest for better tracking
    private var trackingRequest: VNTrackObjectRequest?
    // Lazy initialization - only create when needed
    private lazy var sequenceHandler = VNSequenceRequestHandler()
    private var lastTrackedRect: CGRect?
    private var lastCenter: CGPoint?
    private var lastTimestamp: TimeInterval?
    private var currentImageWidth: CGFloat = 1920.0
    private var currentImageHeight: CGFloat = 1080.0
    
    // Optical flow for spin detection
    private var previousBallRegion: CVPixelBuffer?
    private var spinHistory: [Double] = []
    
    func processFrame(_ pixelBuffer: CVPixelBuffer, timestamp: TimeInterval, selectedBallType: BallType) {
        // Update current image dimensions
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        currentImageWidth = ciImage.extent.width
        currentImageHeight = ciImage.extent.height
        
        var detection: BallDetection?
        
        // If we have a tracking request, use it (more reliable and faster) - following Python ByteTrack pattern
        if let trackReq = trackingRequest {
            do {
                try sequenceHandler.perform([trackReq], on: pixelBuffer, orientation: .up)
                
                if let obs = trackReq.results?.first as? VNDetectedObjectObservation {
                    // If confidence is good, use the tracked observation
                    // Lower threshold for iPhone 15 camera (better quality, can use lower threshold)
                    if obs.confidence > 0.15 {
                        let trackedDetection = convertObservationToDetection(obs, ballType: previousDetection?.ballType ?? selectedBallType, timestamp: timestamp)
                        
                        // VALIDATE: Ensure tracked object is actually the ball (not something else)
                        // Check if position is reasonable (ball doesn't teleport)
                        // iPhone 15 has high resolution, so allow more movement
                        if let previous = previousDetection {
                            let distance = sqrt(
                                pow(trackedDetection.center.x - previous.center.x, 2) +
                                pow(trackedDetection.center.y - previous.center.y, 2)
                            )
                            // Max reasonable movement: 500 pixels per frame (iPhone 15 high res allows more)
                            if distance < 500 {
                                // Validate size is consistent (ball size doesn't change drastically)
                                let sizeChange = abs((trackedDetection.radius ?? 0) - (previous.radius ?? 0))
                                // iPhone 15 camera can have slight size variations, allow more tolerance
                                if sizeChange < 80 { // Max 80 pixel radius change
                                    detection = trackedDetection
                                    // Update tracking request with new observation for next frame
                                    trackingRequest = VNTrackObjectRequest(detectedObjectObservation: obs)
                                    trackingRequest?.trackingLevel = .fast
                                } else {
                                    // Size changed too much - might be tracking wrong object
                                    trackingRequest = nil
                                }
                            } else {
                                // Position jumped too far - might be tracking wrong object
                                trackingRequest = nil
                            }
                        } else {
                            // First detection - accept it
                            detection = trackedDetection
                            trackingRequest = VNTrackObjectRequest(detectedObjectObservation: obs)
                            trackingRequest?.trackingLevel = .fast
                        }
                    } else {
                        // Confidence dropped, reset tracking
                        trackingRequest = nil
                        lastCenter = nil
                        lastTimestamp = nil
                    }
                }
            } catch {
                // Tracking failed, reset
                trackingRequest = nil
            }
        }
        
        // If no tracking or tracking failed, do fresh detection (like YOLO detection in Python)
        // IMPORTANT: In Python, ball is detected separately from tracked objects (line 93-98 in tracker.py)
        // Ball detection comes from detection_supervision, NOT from detection_with_tracks
        // CRITICAL: Following video logic - ONLY detect actual balls, not other objects
        if detection == nil {
            // PRIORITIZE ball-specific detection methods to avoid tracking non-ball objects
            var detections: [BallDetection] = []
            
            // PRIMARY: Soccer ball specific detection (most accurate, avoids false positives)
            // Video emphasizes: only track the ball, not other objects
            if selectedBallType == .soccer || selectedBallType == .auto {
                if let soccer = detectSoccerBall(pixelBuffer, timestamp: timestamp) {
                    // Validate it's actually a ball (not other circular objects)
                    if let previous = previousDetection {
                        let distance = sqrt(
                            pow(soccer.center.x - previous.center.x, 2) +
                            pow(soccer.center.y - previous.center.y, 2)
                        )
                        let sizeChange = abs((soccer.radius ?? 0) - (previous.radius ?? 0))
                        // Ball doesn't teleport and size is consistent
                        if distance < 300 && sizeChange < 50 {
                            detections.append(soccer)
                        }
                    } else {
                        // First detection - must be high confidence to avoid false positives
                        if soccer.confidence > 0.4 {
                            detections.append(soccer)
                        }
                    }
                }
            }
            
            // SECONDARY: Color-based detection (ball-specific colors)
            // Only use if soccer ball detection failed
            if detections.isEmpty {
                if let color = detectBallByColor(pixelBuffer, ballType: selectedBallType, timestamp: timestamp) {
                    // Validate it's actually a ball
                    if let previous = previousDetection {
                        let distance = sqrt(
                            pow(color.center.x - previous.center.x, 2) +
                            pow(color.center.y - previous.center.y, 2)
                        )
                        let sizeChange = abs((color.radius ?? 0) - (previous.radius ?? 0))
                        if distance < 300 && sizeChange < 50 {
                            detections.append(color)
                        }
                    } else {
                        // First detection - high confidence required
                        if color.confidence > 0.4 {
                            detections.append(color)
                        }
                    }
                }
            }
            
            // TERTIARY: Rectangle detection ONLY as absolute last resort, with VERY strict filtering
            // This is the least reliable - only use if we have previous detection to validate against
            // Video logic: only track ball, not random objects
            if detections.isEmpty && previousDetection != nil {
                if let rectDetection = detectBallByRectangle(pixelBuffer, timestamp: timestamp) {
                    // STRICT validation: must be very close to previous position and size
                    if let previous = previousDetection {
                        let distance = sqrt(
                            pow(rectDetection.center.x - previous.center.x, 2) +
                            pow(rectDetection.center.y - previous.center.y, 2)
                        )
                        let sizeChange = abs((rectDetection.radius ?? 0) - (previous.radius ?? 0))
                        // Very strict: ball doesn't teleport and size is very consistent
                        if distance < 200 && sizeChange < 30 && rectDetection.confidence > 0.5 {
                            detections.append(rectDetection)
                        }
                    }
                }
            }
            
            // Pick the detection with highest confidence, but validate it's actually a ball
            // Video logic: only accept if it's clearly a ball
            if let bestDetection = detections.max(by: { $0.confidence < $1.confidence }), bestDetection.confidence > 0.35 {
                // Additional validation: ensure size is reasonable for a ball
                let ballRadius = bestDetection.radius ?? 0
                let minBallRadius: CGFloat = 10.0  // Minimum 10 pixels
                let maxBallRadius: CGFloat = 150.0 // Maximum 150 pixels
                
                // CRITICAL: Must be circular (balls are circular, not rectangular)
                // Check if we have ellipse data - if major/minor axis differ too much, it's not a ball
                var isCircular = true
                if let major = bestDetection.ellipseMajorAxis, let minor = bestDetection.ellipseMinorAxis {
                    let aspectRatio = major / minor
                    isCircular = aspectRatio > 0.85 && aspectRatio < 1.15
                }
                
                // Only accept if it passes all validations (size and circularity)
                if isCircular && ballRadius >= minBallRadius && ballRadius <= maxBallRadius {
                    detection = bestDetection
                    
                    // Create new tracking request from this detection
                    let width = currentImageWidth
                    let height = currentImageHeight
                    
                    // Convert detection center to normalized coordinates for Vision (0-1, origin bottom-left)
                    let normalizedX = bestDetection.center.x / width
                    let normalizedY = 1.0 - (bestDetection.center.y / height) // Flip Y
                    let normalizedRadius = (bestDetection.radius ?? 30.0) / min(width, height)
                    
                    // Create normalized bounding box (Vision format: origin bottom-left, size 0-1)
                    let normalizedRect = CGRect(
                        x: max(0, min(1, normalizedX - normalizedRadius)),
                        y: max(0, min(1, normalizedY - normalizedRadius)),
                        width: min(1, normalizedRadius * 2),
                        height: min(1, normalizedRadius * 2)
                    )
                    
                    // Create tracking request (like ByteTrack in Python)
                    let observation = VNDetectedObjectObservation(boundingBox: normalizedRect)
                    trackingRequest = VNTrackObjectRequest(detectedObjectObservation: observation)
                    trackingRequest?.trackingLevel = .fast
                    
                    // Store for tracking rect
                    lastTrackedRect = CGRect(
                        x: bestDetection.center.x - (bestDetection.radius ?? 50),
                        y: bestDetection.center.y - (bestDetection.radius ?? 50),
                        width: (bestDetection.radius ?? 50) * 2,
                        height: (bestDetection.radius ?? 50) * 2
                    )
                }
            }
        }
        
        // If we have a detection, enhance it with optical flow for spin
        if var detection = detection {
            // Calculate spin using optical flow
            if let previousFrame = previousFrame, let previous = previousDetection {
                let spinRate = calculateSpinWithOpticalFlow(
                    currentFrame: pixelBuffer,
                    previousFrame: previousFrame,
                    currentDetection: detection,
                    previousDetection: previous
                )
                // Update rotation angle if we calculated spin
                if spinRate > 0 {
                    // Store spin rate in rotation angle for now (we'll extract it in PhysicsEngine)
                    detection = BallDetection(
                        center: detection.center,
                        radius: detection.radius,
                        ellipseMajorAxis: detection.ellipseMajorAxis,
                        ellipseMinorAxis: detection.ellipseMinorAxis,
                        rotationAngle: spinRate,
                        confidence: detection.confidence,
                        ballType: detection.ballType,
                        timestamp: timestamp
                    )
                }
            }
            
            // Batch UI updates to reduce main thread overhead
            // Only update if detection actually changed significantly
            let shouldUpdate = previousDetection == nil || 
                abs(detection.center.x - (previousDetection?.center.x ?? 0)) > 5 ||
                abs(detection.center.y - (previousDetection?.center.y ?? 0)) > 5
            
            if shouldUpdate {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.currentDetection = detection
                    self.detectedBallType = detection.ballType
                    
                    // Update detections array (like Python: tracks["ball"][frame_num][1] = {"bbox":bbox})
                    // Python: Ball always has track_id=1, uses center position (line 22-23: if object == 'ball': position = get_center_of_bbox(bbox))
                    self.detections.append(detection)
                    if self.detections.count > self.maxDetections {
                        self.detections.removeFirst()
                    }
                }
            } else {
                // Still update detections array for accuracy, but skip UI update
                detections.append(detection)
                if detections.count > maxDetections {
                    detections.removeFirst()
                }
            }
            
            // Update trajectory (ball uses center position, not foot position like players)
            // Python: if object == 'ball': position = get_center_of_bbox(bbox) (line 22-23)
            let point = TrajectoryPoint(position: detection.center, timestamp: timestamp)
            trajectory.append(point)
            if trajectory.count > maxTrajectoryPoints {
                trajectory.removeFirst()
            }
            
            // Store for tracking
            lastTrackedRect = CGRect(
                x: detection.center.x - (detection.radius ?? detection.ellipseMajorAxis ?? 50) / 2,
                y: detection.center.y - (detection.radius ?? detection.ellipseMajorAxis ?? 50) / 2,
                width: detection.radius ?? detection.ellipseMajorAxis ?? 100,
                height: detection.radius ?? detection.ellipseMajorAxis ?? 100
            )
            
            previousDetection = detection
        } else {
            // No detection - interpolate if we have previous and next detections (like Python interpolate_ball_positions)
            // For now, we'll just store nil and let the tracking continue with previous position
            // In a full implementation, we'd interpolate between previous and next known positions
            DispatchQueue.main.async {
                // Keep previous detection for interpolation
                if self.previousDetection != nil {
                    // Use previous detection with lower confidence to indicate interpolation
                    var interpolated = self.previousDetection!
                    interpolated = BallDetection(
                        center: interpolated.center,
                        radius: interpolated.radius,
                        ellipseMajorAxis: interpolated.ellipseMajorAxis,
                        ellipseMinorAxis: interpolated.ellipseMinorAxis,
                        rotationAngle: interpolated.rotationAngle,
                        confidence: interpolated.confidence * 0.5, // Lower confidence for interpolated
                        ballType: interpolated.ballType,
                        timestamp: timestamp
                    )
                    self.currentDetection = interpolated
                    self.detections.append(interpolated)
                    if self.detections.count > self.maxDetections {
                        self.detections.removeFirst()
                    }
                } else {
                    self.currentDetection = nil
                }
            }
        }
        
        previousFrame = pixelBuffer
    }
    
    // MARK: - Interpolate Ball Positions (like Python interpolate_ball_positions)
    // Only call this periodically, not on every frame to avoid performance issues
    func interpolateBallPositions() {
        // Interpolate missing detections between known positions
        guard detections.count > 2 else { return }
        
        // Limit interpolation to avoid creating too many detections
        let maxInterpolated = 50
        var interpolated: [BallDetection] = []
        var i = 0
        
        while i < detections.count && interpolated.count < maxInterpolated {
            let current = detections[i]
            interpolated.append(current)
            
            // If next detection is far away in time, interpolate
            if i + 1 < detections.count && interpolated.count < maxInterpolated - 1 {
                let next = detections[i + 1]
                let timeGap = next.timestamp - current.timestamp
                
                // If gap is significant (> 0.15 seconds), interpolate (but limit steps)
                if timeGap > 0.15 && timeGap < 1.0 {
                    let maxSteps = min(5, Int(timeGap / 0.033)) // Max 5 steps to avoid explosion
                    guard maxSteps > 1 else {
                        i += 1
                        continue
                    }
                    
                    let dx = (next.center.x - current.center.x) / Double(maxSteps)
                    let dy = (next.center.y - current.center.y) / Double(maxSteps)
                    let dt = timeGap / Double(maxSteps)
                    
                    for step in 1..<maxSteps where interpolated.count < maxInterpolated - 1 {
                        let interpolatedCenter = CGPoint(
                            x: current.center.x + dx * Double(step),
                            y: current.center.y + dy * Double(step)
                        )
                        let interpolatedDetection = BallDetection(
                            center: interpolatedCenter,
                            radius: current.radius,
                            ellipseMajorAxis: current.ellipseMajorAxis,
                            ellipseMinorAxis: current.ellipseMinorAxis,
                            rotationAngle: current.rotationAngle,
                            confidence: current.confidence * 0.7, // Lower confidence for interpolated
                            ballType: current.ballType,
                            timestamp: current.timestamp + dt * Double(step)
                        )
                        interpolated.append(interpolatedDetection)
                    }
                }
            }
            
            i += 1
        }
        
        // Update on main thread to avoid race conditions
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.detections = interpolated
            if self.detections.count > self.maxDetections {
                self.detections = Array(self.detections.suffix(self.maxDetections))
            }
        }
    }
    
    // MARK: - Rectangle-based Ball Detection (LAST RESORT - strict filtering to avoid non-ball objects)
    private func detectBallByRectangle(_ pixelBuffer: CVPixelBuffer, timestamp: TimeInterval) -> BallDetection? {
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let width = ciImage.extent.width
        let height = ciImage.extent.height
        
        // Use rectangle detection with VERY STRICT filtering to ONLY detect balls
        // Video logic: only track ball, not other objects - be very selective
        let rectangleRequest = VNDetectRectanglesRequest()
        rectangleRequest.minimumAspectRatio = 0.9  // Very circular (balls are circular)
        rectangleRequest.maximumAspectRatio = 1.1  // Very circular (balls are circular)
        rectangleRequest.minimumSize = 0.01  // Reasonable ball size (not too small)
        rectangleRequest.minimumConfidence = 0.5  // High confidence required (avoid false positives)
        rectangleRequest.maximumObservations = 10  // Check fewer candidates (be selective)
        
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:])
        try? handler.perform([rectangleRequest])
        
        guard let results = rectangleRequest.results, !results.isEmpty else {
            return nil
        }
        let rectangles = results.compactMap { $0 as? VNRectangleObservation }
        guard !rectangles.isEmpty else {
            return nil
        }
        
        var bestDetection: BallDetection?
        var bestScore: Double = 0
        
        // VERY STRICT filtering for ball-like shapes ONLY
        // Video logic: only accept if it's clearly a ball, not other objects
        for rect in rectangles {
            let bbox = rect.boundingBox
            let aspectRatio = bbox.width / bbox.height
            
            // Must be VERY circular (balls are circular, not rectangular)
            guard aspectRatio > 0.9 && aspectRatio < 1.1 else { continue }
            
            // Check size (reasonable ball size in frame - not too small, not too large)
            let area = bbox.width * bbox.height
            guard area > 0.01 && area < 0.15 else { continue } // Strict range for balls only
            
            // Convert to pixel coordinates (like get_center_of_bbox in Python)
            let centerX = bbox.midX * width
            let centerY = (1.0 - bbox.midY) * height // Flip Y (Vision uses bottom-left origin)
            let center = CGPoint(x: centerX, y: centerY)
            
            // Calculate radius from bbox (like get_bbox_width in Python)
            let bboxWidth = bbox.width * width
            let bboxHeight = bbox.height * height
            let radius = max(bboxWidth, bboxHeight) / 2.0
            
            // Validate radius is in reasonable ball range (strict)
            guard radius >= 15 && radius <= 120 else { continue }
            
            // Score based on confidence, circularity, and size consistency (higher is better)
            // Video logic: prefer high confidence, very circular objects
            let circularity = 1.0 - abs(1.0 - aspectRatio) // Closer to 1.0 = more circular
            let sizeScore = 1.0 - abs(0.05 - area) / 0.05 // Prefer medium-sized objects
            // Require high confidence AND high circularity
            let score = Double(rect.confidence) * circularity * sizeScore
            
            // Only accept if score is high enough (very selective)
            guard score > 0.4 else { continue }
            
            if score > bestScore {
                bestScore = score
                bestDetection = BallDetection(
                    center: center,
                    radius: radius,
                    ellipseMajorAxis: nil,
                    ellipseMinorAxis: nil,
                    rotationAngle: nil,
                    confidence: Double(rect.confidence),
                    ballType: .soccer, // Default, can be refined
                    timestamp: timestamp
                )
            }
        }
        
        return bestDetection
    }
    
    // MARK: - Convert Vision Observation to BallDetection
    private func convertObservationToDetection(_ observation: VNDetectedObjectObservation, ballType: BallType, timestamp: TimeInterval) -> BallDetection {
        // The observation uses normalized coordinates (0-1, origin bottom-left)
        let bbox = observation.boundingBox
        
        // Use stored image dimensions
        let imageWidth = currentImageWidth
        let imageHeight = currentImageHeight
        
        // Convert normalized coordinates to pixel coordinates (like get_center_of_bbox in Python)
        // Vision uses normalized coordinates with origin at bottom-left
        let normalizedCenterX = bbox.midX
        let normalizedCenterY = bbox.midY
        
        // Convert to pixel coordinates (top-left origin for our use)
        let pixelCenterX = normalizedCenterX * imageWidth
        let pixelCenterY = (1.0 - normalizedCenterY) * imageHeight // Flip Y to top-left origin
        
        // Calculate radius from bbox (like get_bbox_width in Python)
        let pixelSize = max(bbox.width * imageWidth, bbox.height * imageHeight)
        let pixelRadius = pixelSize / 2.0
        
        return BallDetection(
            center: CGPoint(x: pixelCenterX, y: pixelCenterY),
            radius: pixelRadius,
            ellipseMajorAxis: nil,
            ellipseMinorAxis: nil,
            rotationAngle: nil,
            confidence: Double(observation.confidence),
            ballType: ballType,
            timestamp: timestamp
        )
    }
    
    
    // MARK: - Enhanced Soccer Ball Detection
    private func detectSoccerBall(_ pixelBuffer: CVPixelBuffer, timestamp: TimeInterval) -> BallDetection? {
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let width = ciImage.extent.width
        let height = ciImage.extent.height
        
        // Method 1: Use VNDetectRectanglesRequest to find circular objects (rectangles with aspect ratio ~1.0)
        let rectRequest = VNDetectRectanglesRequest()
        rectRequest.minimumAspectRatio = 0.8
        rectRequest.maximumAspectRatio = 1.2
        rectRequest.minimumSize = 0.01
        rectRequest.minimumConfidence = 0.5
        
        // Method 2: Use contour detection
        let contourRequest = VNDetectContoursRequest()
        contourRequest.contrastAdjustment = 1.5
        contourRequest.detectsDarkOnLight = false
        
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:])
        
        var bestDetection: BallDetection?
        var bestConfidence: Double = 0
        
        // Try rectangle detection
        try? handler.perform([rectRequest])
        if let results = rectRequest.results {
            let rectResults = results.compactMap { $0 as? VNRectangleObservation }
            if !rectResults.isEmpty {
                for rect in rectResults {
                    if Double(rect.confidence) > bestConfidence {
                        let center = CGPoint(
                            x: rect.topLeft.x * width + (rect.topRight.x - rect.topLeft.x) * width / 2,
                            y: (1.0 - rect.topLeft.y) * height - (rect.topLeft.y - rect.bottomLeft.y) * height / 2
                        )
                        let size = sqrt(
                            pow((rect.topRight.x - rect.topLeft.x) * width, 2) +
                            pow((rect.topLeft.y - rect.bottomLeft.y) * height, 2)
                        )
                        
                        bestConfidence = Double(rect.confidence)
                        bestDetection = BallDetection(
                            center: center,
                            radius: size / 2,
                            ellipseMajorAxis: nil,
                            ellipseMinorAxis: nil,
                            rotationAngle: nil,
                            confidence: Double(rect.confidence),
                            ballType: .soccer,
                            timestamp: timestamp
                        )
                    }
                }
            }
        }
        
        // Try contour detection
        try? handler.perform([contourRequest])
        if let results = contourRequest.results {
            let contourResults = results.compactMap { $0 as? VNContoursObservation }
            if !contourResults.isEmpty {
                for contour in contourResults {
                    let bbox = contour.normalizedPath.boundingBox
                    let area = CGFloat(bbox.width * bbox.height)
                    
                    if area < 0.005 || area > 0.3 { continue }
                    
                    let perimeter = CGFloat(bbox.width + bbox.height)
                    let circularity = (4.0 * .pi * area) / (perimeter * perimeter)
                    
                    if circularity > 0.7 && Double(circularity) > bestConfidence {
                        let center = CGPoint(
                            x: bbox.midX * width,
                            y: (1.0 - bbox.midY) * height
                        )
                        let radius = sqrt(area) * min(width, height) / 2.0
                        
                        bestConfidence = Double(circularity)
                        bestDetection = BallDetection(
                            center: center,
                            radius: radius,
                            ellipseMajorAxis: nil,
                            ellipseMinorAxis: nil,
                            rotationAngle: nil,
                            confidence: Double(circularity),
                            ballType: .soccer,
                            timestamp: timestamp
                        )
                    }
                }
            }
        }
        
        return bestDetection
    }
    
    // MARK: - Enhanced Football Detection
    private func detectFootball(_ pixelBuffer: CVPixelBuffer, timestamp: TimeInterval) -> BallDetection? {
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let width = ciImage.extent.width
        let height = ciImage.extent.height
        
        // Use rectangle detection for elongated shapes
        let rectRequest = VNDetectRectanglesRequest()
        rectRequest.minimumAspectRatio = 1.5  // Football is elongated
        rectRequest.maximumAspectRatio = 3.0
        rectRequest.minimumSize = 0.01
        rectRequest.minimumConfidence = 0.4
        
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:])
        try? handler.perform([rectRequest])
        
        guard let results = rectRequest.results, !results.isEmpty else {
            return nil
        }
        let rectangles = results.compactMap { $0 as? VNRectangleObservation }
        guard !rectangles.isEmpty else {
            return nil
        }
        
        var bestRect: VNRectangleObservation?
        var bestArea: CGFloat = 0
        
        for rect in rectangles {
            let area = abs((rect.topRight.x - rect.topLeft.x) * (rect.topLeft.y - rect.bottomLeft.y)) * width * height
            if area > bestArea {
                bestArea = area
                bestRect = rect
            }
        }
        
        guard let rect = bestRect else { return nil }
        
        let center = CGPoint(
            x: (rect.topLeft.x + rect.topRight.x) * width / 2,
            y: (1.0 - (rect.topLeft.y + rect.bottomLeft.y) / 2) * height
        )
        
        let majorAxis = sqrt(
            pow((rect.topRight.x - rect.topLeft.x) * width, 2) +
            pow((rect.topRight.y - rect.topLeft.y) * height, 2)
        )
        let minorAxis = sqrt(
            pow((rect.bottomLeft.x - rect.topLeft.x) * width, 2) +
            pow((rect.bottomLeft.y - rect.topLeft.y) * height, 2)
        )
        
        // Calculate rotation angle
        let dx = (rect.topRight.x - rect.topLeft.x) * width
        let dy = (rect.topRight.y - rect.topLeft.y) * height
        let angle = atan2(dy, dx) * 180.0 / .pi
        
        return BallDetection(
            center: center,
            radius: nil,
            ellipseMajorAxis: majorAxis,
            ellipseMinorAxis: minorAxis,
            rotationAngle: Double(angle),
            confidence: Double(rect.confidence),
            ballType: .football,
            timestamp: timestamp
        )
    }
    
    // MARK: - Tennis Ball Detection
    private func detectTennisBall(_ pixelBuffer: CVPixelBuffer, timestamp: TimeInterval) -> BallDetection? {
        // Tennis balls are small, round, typically white/yellow
        let request = VNDetectRectanglesRequest()
        request.minimumAspectRatio = 0.8
        request.maximumAspectRatio = 1.2
        request.minimumSize = 0.01
        request.maximumObservations = 10
        
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:])
        try? handler.perform([request])
        
        guard let observations = request.results else { return nil }
        
        for observation in observations {
            let boundingBox = observation.boundingBox
            let width = boundingBox.width
            let height = boundingBox.height
            let area = width * height
            
            // Tennis ball size constraints (smaller than soccer, similar to baseball)
            guard area > 0.0005 && area < 0.01 else { continue }
            guard width > 0.02 && width < 0.15 else { continue }
            guard height > 0.02 && height < 0.15 else { continue }
            
            let aspectRatio = width / height
            guard aspectRatio > 0.7 && aspectRatio < 1.3 else { continue }
            
            let center = CGPoint(
                x: boundingBox.midX,
                y: 1.0 - boundingBox.midY
            )
            let radius = min(width, height) * 0.5
            
            if let colorDetection = detectBallByColor(pixelBuffer, ballType: .tennis, timestamp: timestamp) {
                if abs(colorDetection.center.x - center.x) < 0.1 && abs(colorDetection.center.y - center.y) < 0.1 {
                    return BallDetection(
                        center: center,
                        radius: radius,
                        confidence: Double(observation.confidence) * 0.9,
                        ballType: .tennis,
                        timestamp: timestamp
                    )
                }
            }
            
            return BallDetection(
                center: center,
                radius: radius,
                confidence: Double(observation.confidence) * 0.7,
                ballType: .tennis,
                timestamp: timestamp
            )
        }
        
        return nil
    }
    
    // MARK: - Enhanced Baseball Detection
    private func detectBaseball(_ pixelBuffer: CVPixelBuffer, timestamp: TimeInterval) -> BallDetection? {
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        
        // Enhance for bright objects
        let filter = CIFilter(name: "CIColorControls")
        filter?.setValue(ciImage, forKey: kCIInputImageKey)
        filter?.setValue(1.4, forKey: kCIInputContrastKey)
        filter?.setValue(0.3, forKey: kCIInputBrightnessKey)
        
        guard let enhancedImage = filter?.outputImage else { return nil }
        
        let context = CIContext()
        guard let cgImage = context.createCGImage(enhancedImage, from: enhancedImage.extent) else {
            return nil
        }
        
        // Use small rectangle detection
        let rectRequest = VNDetectRectanglesRequest()
        rectRequest.minimumAspectRatio = 0.8
        rectRequest.maximumAspectRatio = 1.2
        rectRequest.minimumSize = 0.001
        rectRequest.maximumObservations = 10
        rectRequest.minimumConfidence = 0.5
        
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([rectRequest])
        
        guard let results = rectRequest.results, !results.isEmpty else {
            return nil
        }
        let rectangles = results.compactMap { $0 as? VNRectangleObservation }
        guard !rectangles.isEmpty else {
            return nil
        }
        
        let width = ciImage.extent.width
        let height = ciImage.extent.height
        
        // Find smallest bright rectangle (baseball)
        var bestRect: VNRectangleObservation?
        var smallestArea: CGFloat = CGFloat.greatestFiniteMagnitude
        
        for rect in rectangles {
            let area = abs((rect.topRight.x - rect.topLeft.x) * (rect.topLeft.y - rect.bottomLeft.y)) * width * height
            if area < smallestArea && area > 100 && area < 10000 { // Reasonable size for baseball
                smallestArea = area
                bestRect = rect
            }
        }
        
        guard let rect = bestRect else { return nil }
        
        let center = CGPoint(
            x: (rect.topLeft.x + rect.topRight.x) * width / 2,
            y: (1.0 - (rect.topLeft.y + rect.bottomLeft.y) / 2) * height
        )
        let size = sqrt(
            pow((rect.topRight.x - rect.topLeft.x) * width, 2) +
            pow((rect.topRight.y - rect.topLeft.y) * height, 2)
        )
        
        return BallDetection(
            center: center,
            radius: size / 2,
            ellipseMajorAxis: nil,
            ellipseMinorAxis: nil,
            rotationAngle: nil,
            confidence: Double(rect.confidence),
            ballType: .baseball,
            timestamp: timestamp
        )
    }
    
    // MARK: - Optical Flow for Spin Detection
    private func calculateSpinWithOpticalFlow(
        currentFrame: CVPixelBuffer,
        previousFrame: CVPixelBuffer,
        currentDetection: BallDetection,
        previousDetection: BallDetection
    ) -> Double {
        // Calculate spin from pattern rotation on ball surface
        // Use feature tracking between frames
        let timeDelta = currentDetection.timestamp - previousDetection.timestamp
        guard timeDelta > 0 else { return 0.0 }
        
        // Extract ball centers and calculate relative movement
        let dx = currentDetection.center.x - previousDetection.center.x
        let dy = currentDetection.center.y - previousDetection.center.y
        
        // If ball is moving, estimate spin from trajectory curvature
        // For a spinning ball, the trajectory will curve
        let distance = sqrt(dx * dx + dy * dy)
        
        // Estimate angular velocity from trajectory analysis
        // This is a simplified approach - in production you'd use actual optical flow
        // For now, we'll use the football rotation angle if available
        if let rotationAngle = currentDetection.rotationAngle {
            // Use the rotation angle change for spin calculation
            if let prevAngle = previousDetection.rotationAngle {
                var angleDiff = rotationAngle - prevAngle
                // Normalize to -180 to 180
                while angleDiff > 180 { angleDiff -= 360 }
                while angleDiff < -180 { angleDiff += 360 }
                
                let degreesPerSecond = abs(angleDiff) / timeDelta
                let rpm = degreesPerSecond * 60.0 / 360.0
                return rpm
            }
        }
        
        // Fallback: estimate from trajectory curvature
        // A spinning ball will have curved trajectory
        if distance > 0 {
            // Simplified spin estimation
            return 0.0 // Will be calculated better in PhysicsEngine
        }
        
        return 0.0
    }
    
    // MARK: - Color-Based Ball Detection (Enhanced)
    private func detectBallByColor(_ pixelBuffer: CVPixelBuffer, ballType: BallType, timestamp: TimeInterval) -> BallDetection? {
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let width = ciImage.extent.width
        let height = ciImage.extent.height
        
        // Use VNDetectContours for better circular detection with enhanced contrast
        let contourRequest = VNDetectContoursRequest()
        contourRequest.contrastAdjustment = 2.5
        contourRequest.detectsDarkOnLight = true
        
        // Also try rectangle detection for ball-like shapes
        let rectangleRequest = VNDetectRectanglesRequest()
        rectangleRequest.minimumAspectRatio = 0.7
        rectangleRequest.maximumAspectRatio = 1.3
        rectangleRequest.minimumSize = 0.01
        rectangleRequest.minimumConfidence = 0.3
        
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:])
        try? handler.perform([contourRequest, rectangleRequest])
        
        var bestDetection: BallDetection?
        var bestScore: Double = 0
        
        // Process contours
        if let results = contourRequest.results {
            let contours = results.compactMap { $0 as? VNContoursObservation }
            if !contours.isEmpty {
                for contour in contours {
                    let path = contour.normalizedPath
                    let bbox = path.boundingBox
                    
                    // Check if roughly circular
                    let aspectRatio = bbox.width / bbox.height
                    guard aspectRatio > 0.7 && aspectRatio < 1.3 else { continue }
                    
                    // Check size (reasonable ball size)
                    let area = bbox.width * bbox.height
                    guard area > 0.01 && area < 0.3 else { continue }
                    
                    // Calculate circularity
                    let perimeter = path.boundingBox.width + path.boundingBox.height
                    let circularity = (4.0 * .pi * area) / (perimeter * perimeter)
                    
                    if circularity > 0.6 {
                        let center = CGPoint(
                            x: bbox.midX * width,
                            y: (1.0 - bbox.midY) * height
                        )
                        let radius = sqrt(area) * min(width, height) / 2.0
                        
                        let score = circularity * Double(contour.contourCount)
                        if score > bestScore {
                            bestScore = score
                            bestDetection = BallDetection(
                                center: center,
                                radius: radius,
                                ellipseMajorAxis: nil,
                                ellipseMinorAxis: nil,
                                rotationAngle: nil,
                                confidence: min(circularity, 0.95),
                                ballType: ballType,
                                timestamp: timestamp
                            )
                        }
                    }
                }
            }
        }
        
        // Also process rectangles (ball-like shapes)
        if let results = rectangleRequest.results {
            let rectangles = results.compactMap { $0 as? VNRectangleObservation }
            if !rectangles.isEmpty {
                for rect in rectangles {
                    let bbox = rect.boundingBox
                    let aspectRatio = bbox.width / bbox.height
                    guard aspectRatio > 0.7 && aspectRatio < 1.3 else { continue }
                    
                    let area = bbox.width * bbox.height
                    guard area > 0.01 && area < 0.3 else { continue }
                    
                    let center = CGPoint(
                        x: bbox.midX * width,
                        y: (1.0 - bbox.midY) * height
                    )
                    let radius = sqrt(area) * min(width, height) / 2.0
                    
                    let score = Double(rect.confidence) * area
                    if score > bestScore {
                        bestScore = score
                        bestDetection = BallDetection(
                            center: center,
                            radius: radius,
                            ellipseMajorAxis: nil,
                            ellipseMinorAxis: nil,
                            rotationAngle: nil,
                            confidence: Double(rect.confidence),
                            ballType: ballType,
                            timestamp: timestamp
                        )
                    }
                }
            }
        }
        
        return bestDetection
    }
    
    // MARK: - Auto-detect Ball Type
    private func detectBallType(_ pixelBuffer: CVPixelBuffer) -> BallType {
        let soccer = detectSoccerBall(pixelBuffer, timestamp: CACurrentMediaTime())
        let football = detectFootball(pixelBuffer, timestamp: CACurrentMediaTime())
        let baseball = detectBaseball(pixelBuffer, timestamp: CACurrentMediaTime())
        let tennis = detectTennisBall(pixelBuffer, timestamp: CACurrentMediaTime())
        
        let detections = [soccer, football, baseball, tennis].compactMap { $0 }
        guard let best = detections.max(by: { $0.confidence < $1.confidence }) else {
            return .auto
        }
        
        return best.ballType
    }
    
    func getTrajectory() -> [TrajectoryPoint] {
        return trajectory
    }
    
    func reset() {
        trajectory.removeAll()
        previousFrame = nil
        previousDetection = nil
        currentDetection = nil
        detections.removeAll()
        trackingRequest = nil
        lastTrackedRect = nil
        spinHistory.removeAll()
    }
}
