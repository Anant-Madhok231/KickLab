//
//  Models.swift
//  KickLab
//
//  Created for KICKLAB PRO
//
//  Copyright (c) 2025 Anant Madhok. All rights reserved.
//

import Foundation
import CoreGraphics
import simd

// MARK: - Ball Type
enum BallType: String, CaseIterable, Identifiable {
    case soccer = "Soccer"
    case football = "American Football"
    case baseball = "Baseball"
    case tennis = "Tennis"
    case auto = "Auto-Detect"
    
    var id: String { rawValue }
    
    var icon: String {
        switch self {
        case .soccer: return "⚽"
        case .football: return "🏈"
        case .baseball: return "⚾"
        case .tennis: return "🎾"
        case .auto: return "🔍"
        }
    }
}

// MARK: - Speed Unit
enum SpeedUnit: String, CaseIterable {
    case mph = "mph"
    case kmh = "km/h"
    
    var conversionFactor: Double {
        switch self {
        case .mph: return 2.237 // m/s to mph
        case .kmh: return 3.6   // m/s to km/h
        }
    }
}

// MARK: - Measurement Data
struct MeasurementData {
    var speedMetersPerSecond: Double = 0.0 // Always stored in m/s for accuracy
    var spinRate: Double = 0.0 // RPM
    var timestamp: TimeInterval = 0.0
    
    // Computed property for speed in desired unit
    func speed(in unit: SpeedUnit) -> Double {
        return speedMetersPerSecond * unit.conversionFactor
    }
}

// MARK: - Ball Detection Result
struct BallDetection: Equatable {
    var center: CGPoint
    var radius: CGFloat? // For soccer/baseball
    var ellipseMajorAxis: CGFloat? // For football
    var ellipseMinorAxis: CGFloat? // For football
    var rotationAngle: Double? // For football spin
    var confidence: Double
    var ballType: BallType
    var timestamp: TimeInterval
    
    static func == (lhs: BallDetection, rhs: BallDetection) -> Bool {
        return abs(lhs.center.x - rhs.center.x) < 0.001 &&
               abs(lhs.center.y - rhs.center.y) < 0.001 &&
               lhs.radius == rhs.radius &&
               lhs.ellipseMajorAxis == rhs.ellipseMajorAxis &&
               lhs.ellipseMinorAxis == rhs.ellipseMinorAxis &&
               abs(lhs.confidence - rhs.confidence) < 0.001 &&
               lhs.ballType == rhs.ballType
    }
}

// MARK: - Trajectory Point
struct TrajectoryPoint {
    var position: CGPoint
    var timestamp: TimeInterval
}

// MARK: - Calibration Data
struct CalibrationData {
    var metersPerPixel: Double = 1.0
    var isCalibrated: Bool = false
    var referenceLength: Double = 0.0 // meters
    var referencePixels: Double = 0.0
}

// MARK: - Motion Data
struct MotionData {
    var userAcceleration: SIMD3<Double>
    var rotationRate: SIMD3<Double>
    var timestamp: TimeInterval
}

// MARK: - Record (Saved Measurement)
struct Record: Identifiable, Codable {
    var id: UUID
    var speedMetersPerSecond: Double
    var spinRate: Double
    var timestamp: Date
    
    init(measurements: MeasurementData) {
        self.id = UUID()
        self.speedMetersPerSecond = measurements.speedMetersPerSecond
        self.spinRate = measurements.spinRate
        self.timestamp = Date()
    }
    
    func speed(in unit: SpeedUnit) -> Double {
        return speedMetersPerSecond * unit.conversionFactor
    }
}

