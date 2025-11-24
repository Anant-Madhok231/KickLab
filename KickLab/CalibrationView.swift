//
//  CalibrationView.swift
//  KickLab
//
//  Calibration UI for distance setup
//
//  Copyright (c) 2025 Anant Madhok. All rights reserved.
//

import SwiftUI

struct CalibrationView: View {
    @Binding var calibration: CalibrationData
    @Environment(\.dismiss) var dismiss
    
    @State private var referenceLengthText: String = ""
    @State private var referencePixelsText: String = ""
    @State private var showingPresets = false
    
    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()
            
            VStack(spacing: 30) {
                // Top bar with back button
                HStack {
                    Button(action: { dismiss() }) {
                        HStack(spacing: 8) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 16, weight: .semibold))
                            Text("Back")
                                .font(.system(size: 16, weight: .medium))
                        }
                        .foregroundColor(.green)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color(white: 0.1))
                        .cornerRadius(12)
                    }
                    .padding(.leading, 20)
                    .padding(.top, 10)
                    
                    Spacer()
                }
                
                // Header
                VStack(spacing: 10) {
                    Text("CALIBRATION")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundColor(.white)
                    
                    Text("Set reference distance for accurate measurements")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(.gray)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 20)
                
                // Preset buttons
                VStack(spacing: 15) {
                    Text("Quick Presets")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(.green)
                    
                    HStack(spacing: 15) {
                        PresetButton(title: "Soccer Goal\n7.32m", value: 7.32) {
                            referenceLengthText = "7.32"
                        }
                        PresetButton(title: "Baseball Mound\n18.44m", value: 18.44) {
                            referenceLengthText = "18.44"
                        }
                        PresetButton(title: "Custom", value: nil) {
                            // Custom will use manual input
                        }
                    }
                }
                .padding(.horizontal)
                
                // Manual input
                VStack(spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Length (meters)")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(.gray)
                        
                        TextField("0.0", text: $referenceLengthText)
                            .keyboardType(.decimalPad)
                            .font(.system(size: 24, weight: .bold))
                            .foregroundColor(.white)
                            .padding()
                            .background(Color(white: 0.1))
                            .cornerRadius(12)
                    }
                    
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Width (pixels)")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(.gray)
                        
                        TextField("0.0", text: $referencePixelsText)
                            .keyboardType(.decimalPad)
                            .font(.system(size: 24, weight: .bold))
                            .foregroundColor(.white)
                            .padding()
                            .background(Color(white: 0.1))
                            .cornerRadius(12)
                    }
                }
                .padding(.horizontal, 30)
                
                Spacer()
                
                // Calculate button
                Button(action: calculateCalibration) {
                    Text("CALIBRATE")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(.black)
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(Color.green)
                        .cornerRadius(16)
                }
                .padding(.horizontal, 30)
                .padding(.bottom, 40)
                .disabled(referenceLengthText.isEmpty || referencePixelsText.isEmpty)
                .opacity(referenceLengthText.isEmpty || referencePixelsText.isEmpty ? 0.5 : 1.0)
            }
        }
    }
    
    private func calculateCalibration() {
        guard let length = Double(referenceLengthText),
              let pixels = Double(referencePixelsText),
              pixels > 0 else {
            return
        }
        
        calibration.metersPerPixel = length / pixels
        calibration.isCalibrated = true
        calibration.referenceLength = length
        calibration.referencePixels = pixels
        
        dismiss()
    }
}

struct PresetButton: View {
    let title: String
    let value: Double?
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(Color(white: 0.1))
                .cornerRadius(12)
        }
    }
}

// MARK: - Color Extension (Optimized)
extension Color {
    // Lazy cache - only created when first needed
    private static var colorCache: [String: Color] = {
        return [
            "0A0A0C": Color(red: 0.039, green: 0.039, blue: 0.047),
            "C5FF47": Color(red: 0.773, green: 1.0, blue: 0.278),
            "00E7FF": Color(red: 0.0, green: 0.906, blue: 1.0),
            "BFBFBF": Color(red: 0.749, green: 0.749, blue: 0.749),
            "1A1A1C": Color(red: 0.102, green: 0.102, blue: 0.110),
            "2A2A2C": Color(red: 0.165, green: 0.165, blue: 0.173),
            "151515": Color(red: 0.082, green: 0.082, blue: 0.082),
            "666666": Color(red: 0.4, green: 0.4, blue: 0.4)
        ]
    }()
    
    init(hex: String) {
        // Check cache first for instant access (lazy initialization)
        if let cached = Self.colorCache[hex.uppercased()] {
            self = cached
            return
        }
        
        // Fast hex parsing for uncached colors
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        for char in hex.uppercased() {
            int <<= 4
            if let digit = char.hexDigitValue {
                int += UInt64(digit)
            }
        }
        let a, r, g, b: UInt64
        switch hex.count {
        case 3: // RGB (12-bit)
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6: // RGB (24-bit)
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8: // ARGB (32-bit)
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 0, 0, 0)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: Double(a) / 255
        )
    }
}

