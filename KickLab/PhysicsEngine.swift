 //
//  PhysicsEngine.swift
//  KickLab
//
//  Speed, spin, and curve calculations
//
//  Copyright (c) 2025 Anant Madhok. All rights reserved.
//

import Foundation
import CoreGraphics
import QuartzCore
import Combine

class PhysicsEngine: ObservableObject {
    @Published var currentMeasurements = MeasurementData()
    
    private var calibration: CalibrationData = CalibrationData()
    private var recentDetections: [BallDetection] = []
    private var previousSpinAngle: Double?
    private var previousSpinTimestamp: TimeInterval?
    
    // Motion compensation
    private var recentMotionData: [MotionData] = []
    private let maxMotionHistory = 50
    private var integratedVelocity: SIMD3<Double> = SIMD3(0, 0, 0)
    private var lastMotionTimestamp: TimeInterval = 0
    
    func updateCalibration(_ calibration: CalibrationData) {
        self.calibration = calibration
    }
    
    func updateMotionData(_ motionData: MotionData) {
        // Integrate velocity for more accurate displacement calculation
        if lastMotionTimestamp > 0 {
            let dt = motionData.timestamp - lastMotionTimestamp
            if dt > 0 && dt < 0.1 { // Sanity check: dt should be small
                // Integrate acceleration to get velocity: v = v0 + a * dt
                integratedVelocity += motionData.userAcceleration * dt
                
                // Apply damping to prevent velocity from growing unbounded
                integratedVelocity *= 0.95
            }
        }
        lastMotionTimestamp = motionData.timestamp
        
        recentMotionData.append(motionData)
        if recentMotionData.count > maxMotionHistory {
            recentMotionData.removeFirst()
        }
    }
    
    func processDetections(_ detections: [BallDetection], ballType: BallType) {
        // Always process detections, even if calibration isn't complete
        // Use default calibration if not calibrated
        guard !detections.isEmpty else { 
            // Still update with zero if no detections
            DispatchQueue.main.async {
                self.currentMeasurements = MeasurementData(
                    speedMetersPerSecond: 0.0,
                    spinRate: 0.0,
                    timestamp: CACurrentMediaTime()
                )
            }
            return 
        }
        
        // Update recent detections - keep ALL for accurate calculation
        // Don't append, replace to avoid duplicates
        // Use all detections for accuracy (YouTube video processes all frames)
        recentDetections = detections
        
        // Use calibration if available, otherwise speed calculation will use dynamic calibration
        // based on actual detected ball size (no assumptions)
        let effectiveCalibration = calibration.isCalibrated ? calibration : CalibrationData(metersPerPixel: 0.001, isCalibrated: false, referenceLength: 0.0, referencePixels: 0.0)
        
        // Temporarily set calibration for calculations (but speed uses dynamic calibration)
        let originalCalibration = calibration
        self.calibration = effectiveCalibration
        
        // Compensate for camera shake using motion data
        let compensatedDetections = compensateForCameraShake(detections: recentDetections)
        
        // Calculate speed with motion compensation - works with any speed
        // This uses the YouTube video logic: calibration-based speed calculation
        let speed = calculateSpeed(detections: compensatedDetections)
        
        // Calculate spin with improved algorithm
        let spinRate = calculateSpinRate(detections: compensatedDetections, ballType: ballType)
        
        // Restore original calibration
        self.calibration = originalCalibration
        
        DispatchQueue.main.async {
            self.currentMeasurements = MeasurementData(
                speedMetersPerSecond: max(0.0, speed), // Store in m/s for accuracy
                spinRate: max(0.0, spinRate),
                timestamp: CACurrentMediaTime()
            )
        }
    }
    
    // MARK: - Camera Shake Compensation
    private func compensateForCameraShake(detections: [BallDetection]) -> [BallDetection] {
        guard !recentMotionData.isEmpty, detections.count >= 2 else {
            return detections
        }
        
        var compensated: [BallDetection] = []
        
        for (_, detection) in detections.enumerated() {
            // Find corresponding motion data (closest timestamp)
            let motionData = findClosestMotionData(timestamp: detection.timestamp)
            
            // Calculate camera movement from accelerometer
            // Integrate acceleration to get displacement
            let cameraDisplacement = calculateCameraDisplacement(motionData: motionData, timeWindow: 0.1)
            
            // Compensate detection position
            let compensatedCenter = CGPoint(
                x: detection.center.x - cameraDisplacement.x,
                y: detection.center.y - cameraDisplacement.y
            )
            
            let compensatedDetection = BallDetection(
                center: compensatedCenter,
                radius: detection.radius,
                ellipseMajorAxis: detection.ellipseMajorAxis,
                ellipseMinorAxis: detection.ellipseMinorAxis,
                rotationAngle: detection.rotationAngle,
                confidence: detection.confidence,
                ballType: detection.ballType,
                timestamp: detection.timestamp
            )
            
            compensated.append(compensatedDetection)
        }
        
        return compensated.isEmpty ? detections : compensated
    }
    
    private func findClosestMotionData(timestamp: TimeInterval) -> MotionData? {
        return recentMotionData.min(by: { abs($0.timestamp - timestamp) < abs($1.timestamp - timestamp) })
    }
    
    private func calculateCameraDisplacement(motionData: MotionData?, timeWindow: Double) -> CGPoint {
        guard let motion = motionData else { return .zero }
        
        // Enhanced motion compensation using integrated velocity (more accurate)
        // Displacement = velocity * time (using pre-integrated velocity from updateMotionData)
        let pixelPerMeterPerSecond: Double = 75.0 // Calibration: pixels per m/s at typical distance
        
        // Use integrated velocity for displacement (more accurate than double integration)
        let velocityDisplacementX = integratedVelocity.x * timeWindow * pixelPerMeterPerSecond
        let velocityDisplacementY = integratedVelocity.y * timeWindow * pixelPerMeterPerSecond
        
        // Also add direct acceleration component for high-frequency shake
        let accelComponentX = motion.userAcceleration.x * timeWindow * timeWindow * 0.5 * pixelPerMeterPerSecond
        let accelComponentY = motion.userAcceleration.y * timeWindow * timeWindow * 0.5 * pixelPerMeterPerSecond
        
        // Compensate for rotational motion (gyroscope)
        // Rotation causes apparent translation - estimate based on rotation rate
        // At image center, rotation has less effect, but we still compensate
        let rotationCompensationX = motion.rotationRate.z * timeWindow * 30.0
        let rotationCompensationY = motion.rotationRate.x * timeWindow * 30.0
        
        // Combine all effects: velocity-based (low freq) + acceleration (high freq) + rotation
        let totalDisplacementX = velocityDisplacementX + accelComponentX + rotationCompensationX
        let totalDisplacementY = velocityDisplacementY + accelComponentY + rotationCompensationY
        
        return CGPoint(x: CGFloat(totalDisplacementX), y: CGFloat(totalDisplacementY))
    }
    
    // MARK: - Speed Calculation (Following YouTube video logic: calibration-based)
    // Video logic: Compare two frames, use calibration (pixel_length vs real_length) to calculate speed
    private func calculateSpeed(detections: [BallDetection]) -> Double {
        guard detections.count >= 2 else { return 0.0 }
        
        // Use ALL detections for accurate calculation (like video: processes all frames)
        // This ensures we capture the full trajectory for accurate speed measurement
        let recent = detections
        guard recent.count >= 2 else { return 0.0 }
        
        // CALIBRATION: Calculate meters per pixel from actual ball size (like video: pixel_length vs real_length)
        // Video: measures pixel length (110 pixels) vs real length (85mm), then uses that ratio
        let ballRadii = recent.compactMap { $0.radius }.filter { $0 > 0 }
        guard !ballRadii.isEmpty else { return 0.0 }
        
        let avgBallRadiusPixels = ballRadii.reduce(0, +) / Double(ballRadii.count)
        
        // Real ball sizes in meters (diameter) - like video's real-world measurement
        let realBallSizes: [BallType: Double] = [
            .soccer: 0.22,      // 22cm = 0.22m soccer ball
            .football: 0.28,    // 28cm = 0.28m American football (long axis)
            .baseball: 0.074,   // 7.4cm = 0.074m baseball
            .tennis: 0.067      // 6.7cm = 0.067m tennis ball (ITF standard)
        ]
        
        // Determine ball type from detections
        let ballType = recent.first?.ballType ?? .soccer
        let realBallDiameter = realBallSizes[ballType] ?? 0.22 // Default to soccer ball
        
        // CALIBRATION: meters per pixel = real_length / pixel_length (like video)
        // Video: real_length (85mm) / pixel_length (110 pixels) = calibration factor
        let ballDiameterPixels = avgBallRadiusPixels * 2.0
        guard ballDiameterPixels > 0 else { return 0.0 }
        
        // Calibration factor: real_size / pixel_size (EXACTLY like video)
        let metersPerPixel = realBallDiameter / ballDiameterPixels
        
        var speeds: [Double] = []
        
        // Compare consecutive detections (like video: compare two photos)
        // Video: compares two frames and calculates movement
        for i in 1..<recent.count {
            let prevDetection = recent[i-1]
            let currDetection = recent[i]
            
            // Use ACTUAL timestamps from detections (like video uses frame timestamps)
            let timeDelta = currDetection.timestamp - prevDetection.timestamp
            
            // Accept reasonable time deltas (video processes frames at camera FPS)
            guard timeDelta > 0.001 && timeDelta < 0.5 else { continue }
            
            // Calculate pixel distance moved (like video: measures movement between frames)
            let dx = currDetection.center.x - prevDetection.center.x
            let dy = currDetection.center.y - prevDetection.center.y
            let pixelDistance = sqrt(dx * dx + dy * dy)
            
            // Process even small movements (video detects any movement)
            guard pixelDistance > 0.5 else { continue }
            
            // Convert pixel distance to real-world distance using calibration (like video)
            // Video: pixel_distance * (real_length / pixel_length) = real_distance
            let distanceMeters = pixelDistance * metersPerPixel
            
            // Calculate speed: distance / time (EXACTLY like video)
            // Video: speed = real_distance / time_elapsed
            // Store in m/s for accuracy (can convert to mph/kmh later)
            let speedMetersPerSecond = distanceMeters / timeDelta
            
            // Accept all valid speeds (video shows all detected speeds)
            // Max reasonable speed: ~200 mph = ~89 m/s
            if speedMetersPerSecond >= 0.0 && speedMetersPerSecond.isFinite && speedMetersPerSecond < 89.0 {
                speeds.append(speedMetersPerSecond)
            }
        }
        
        guard !speeds.isEmpty else { return 0.0 }
        
        // Use median for stable results (video shows consistent readings)
        let calculatedSpeed: Double
        if speeds.count >= 3 {
            let sorted = speeds.sorted()
            calculatedSpeed = sorted[sorted.count / 2]
        } else {
            calculatedSpeed = speeds.reduce(0, +) / Double(speeds.count)
        }
        
        // Return calculated speed (video shows all speeds, even low ones)
        return calculatedSpeed >= 0.0 ? calculatedSpeed : 0.0
    }
    
    // MARK: - Spin Rate Calculation
    private func calculateSpinRate(detections: [BallDetection], ballType: BallType) -> Double {
        switch ballType {
        case .soccer:
            return calculateSoccerSpin(detections: detections)
        case .football:
            return calculateFootballSpin(detections: detections)
        case .baseball:
            return calculateBaseballSpin(detections: detections)
        case .tennis:
            // Tennis balls use similar spin calculation to soccer/baseball
            return calculateSoccerSpin(detections: detections)
        case .auto:
            // Try to determine from detections
            if let first = detections.first {
                return calculateSpinRate(detections: detections, ballType: first.ballType)
            }
            return 0.0
        }
    }
    
    // MARK: - Soccer Spin (Enhanced with Rotation Angle)
    private func calculateSoccerSpin(detections: [BallDetection]) -> Double {
        guard detections.count >= 2 else { return 0.0 }
        
        // Use more detections for better accuracy
        let recent = Array(detections.suffix(30))
        guard recent.count >= 2 else { return 0.0 }
        
        // First, try to use rotation angle if available (from optical flow)
        var totalAngleChange: Double = 0.0
        var totalTime: Double = 0.0
        var hasRotationData = false
        
        for i in 1..<recent.count {
            if let prevAngle = recent[i-1].rotationAngle,
               let currAngle = recent[i].rotationAngle {
                hasRotationData = true
                let timeDelta = recent[i].timestamp - recent[i-1].timestamp
                guard timeDelta > 0.001 && timeDelta < 0.5 else { continue }
                
                var angleDiff = currAngle - prevAngle
                // Normalize to -180 to 180 range
                while angleDiff > 180 { angleDiff -= 360 }
                while angleDiff < -180 { angleDiff += 360 }
                
                totalAngleChange += abs(angleDiff)
                totalTime += timeDelta
            }
        }
        
        if hasRotationData && totalTime > 0 {
            // Convert degrees per second to RPM
            let degreesPerSecond = totalAngleChange / totalTime
            let rpm = degreesPerSecond * 60.0 / 360.0
            return rpm
        }
        
        // Fallback: Use trajectory curvature analysis for spin estimation
        var totalAngularChange: Double = 0.0
        totalTime = 0.0
        var validPairs = 0
        
        for i in 2..<recent.count {
            let prev = recent[i-1]
            let curr = recent[i]
            let prevPrev = recent[i-2]
            
            let timeDelta = curr.timestamp - prev.timestamp
            guard timeDelta > 0.001 && timeDelta < 0.5 else { continue }
            
            // Calculate direction vectors
            let prevDx = prev.center.x - prevPrev.center.x
            let prevDy = prev.center.y - prevPrev.center.y
            let currDx = curr.center.x - prev.center.x
            let currDy = curr.center.y - prev.center.y
            
            // Calculate angles
            let angle1 = atan2(prevDy, prevDx)
            let angle2 = atan2(currDy, currDx)
            
            // Calculate angular difference (normalized to -π to π)
            var angleDiff = angle2 - angle1
            while angleDiff > .pi { angleDiff -= 2 * .pi }
            while angleDiff < -.pi { angleDiff += 2 * .pi }
            
            totalAngularChange += abs(angleDiff)
            totalTime += timeDelta
            validPairs += 1
        }
        
        guard totalTime > 0 && validPairs > 0 else { return 0.0 }
        
        // Convert radians per second to RPM
        let angularVelocityRadPerSec = totalAngularChange / totalTime
        let rpm = angularVelocityRadPerSec * 60.0 / (2.0 * .pi)
        
        return rpm
    }
    
    // MARK: - Football Spin (Ellipse Rotation)
    private func calculateFootballSpin(detections: [BallDetection]) -> Double {
        guard detections.count >= 2 else { return 0.0 }
        
        // Use more detections for better accuracy
        let recent = Array(detections.suffix(30))
        guard recent.count >= 2 else { return 0.0 }
        
        var totalAngleChange: Double = 0.0
        var totalTime: Double = 0.0
        var validPairs = 0
        
        for i in 1..<recent.count {
            guard let prevAngle = recent[i-1].rotationAngle,
                  let currAngle = recent[i].rotationAngle else {
                continue
            }
            
            let timeDelta = recent[i].timestamp - recent[i-1].timestamp
            guard timeDelta > 0.001 && timeDelta < 0.5 else { continue }
            
            // Calculate angle change (handle wrap-around)
            var angleDiff = currAngle - prevAngle
            while angleDiff > 180 { angleDiff -= 360 }
            while angleDiff < -180 { angleDiff += 360 }
            
            totalAngleChange += abs(angleDiff)
            totalTime += timeDelta
            validPairs += 1
        }
        
        guard totalTime > 0 && validPairs > 0 else { return 0.0 }
        
        // Average angular velocity in degrees per second
        let degreesPerSecond = totalAngleChange / totalTime
        
        // Convert to RPM: (degrees/sec) * (60 sec/min) / (360 degrees/revolution) = RPM
        let rpm = degreesPerSecond * 60.0 / 360.0
        
        return rpm
    }
    
    // MARK: - Baseball Spin (Seam Tracking)
    private func calculateBaseballSpin(detections: [BallDetection]) -> Double {
        // Similar to soccer, use trajectory analysis as proxy
        // Full implementation would track seam pattern rotation
        return calculateSoccerSpin(detections: detections)
    }
    
    func reset() {
        recentDetections.removeAll()
        previousSpinAngle = nil
        previousSpinTimestamp = nil
        currentMeasurements = MeasurementData()
        recentMotionData.removeAll()
        integratedVelocity = SIMD3(0, 0, 0)
        lastMotionTimestamp = 0
    }
}

