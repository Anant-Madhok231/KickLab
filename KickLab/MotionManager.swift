//
//  MotionManager.swift
//  KickLab
//
//  CoreMotion manager for accelerometer and gyroscope at 120Hz
//
//  Copyright (c) 2025 Anant Madhok. All rights reserved.
//

import CoreMotion
import Combine
import QuartzCore

class MotionManager: ObservableObject {
    @Published var motionData: MotionData?
    @Published var isActive = false
    
    private let motionManager = CMMotionManager()
    private let motionQueue = OperationQueue()
    
    init() {
        motionQueue.name = "motion.queue"
        motionQueue.maxConcurrentOperationCount = 1
    }
    
    func startMotionUpdates() {
        guard motionManager.isDeviceMotionAvailable else {
            print("Device motion not available")
            return
        }
        
        // Configure for 120Hz
        motionManager.deviceMotionUpdateInterval = 1.0 / 120.0
        motionManager.showsDeviceMovementDisplay = false
        
        // Start device motion updates (includes accelerometer + gyroscope)
        motionManager.startDeviceMotionUpdates(using: .xMagneticNorthZVertical, to: motionQueue) { [weak self] (motion, error) in
            guard let self = self,
                  let motion = motion,
                  error == nil else {
                if let error = error {
                    print("Motion update error: \(error)")
                }
                return
            }
            
            let timestamp = CACurrentMediaTime()
            
            // Extract user acceleration (gravity removed) and rotation rate
            let userAccel = SIMD3<Double>(
                motion.userAcceleration.x,
                motion.userAcceleration.y,
                motion.userAcceleration.z
            )
            
            let rotationRate = SIMD3<Double>(
                motion.rotationRate.x,
                motion.rotationRate.y,
                motion.rotationRate.z
            )
            
            let data = MotionData(
                userAcceleration: userAccel,
                rotationRate: rotationRate,
                timestamp: timestamp
            )
            
            DispatchQueue.main.async {
                self.motionData = data
                self.isActive = true
            }
        }
    }
    
    func stopMotionUpdates() {
        // Stop motion updates safely - stopDeviceMotionUpdates is safe to call even if not active
        motionManager.stopDeviceMotionUpdates()
        
        // Update state on main thread
        DispatchQueue.main.async { [weak self] in
            self?.isActive = false
            self?.motionData = nil
        }
    }
    
    deinit {
        stopMotionUpdates()
    }
}

