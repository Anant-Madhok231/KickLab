//
//  VisualCalibrationView.swift
//  KickLab
//
//  Visual calibration with on-screen measurement tool
//
//  Copyright (c) 2025 Anant Madhok. All rights reserved.
//

import SwiftUI

struct VisualCalibrationView: View {
    @Binding var calibration: CalibrationData
    @Environment(\.dismiss) var dismiss
    
    @State private var startPoint: CGPoint?
    @State private var endPoint: CGPoint?
    @State private var referenceLengthText: String = ""
    @State private var isMeasuring = false
    
    var body: some View {
        ZStack {
            Color(hex: "0A0A0C")
                .ignoresSafeArea()
            
            GeometryReader { geometry in
                ZStack {
                    // Measurement overlay
                    if let start = startPoint, let end = endPoint {
                        Path { path in
                            path.move(to: start)
                            path.addLine(to: end)
                        }
                        .stroke(Color(hex: "C5FF47"), lineWidth: 3)
                        
                        // Distance label
                        let distance = sqrt(pow(end.x - start.x, 2) + pow(end.y - start.y, 2))
                        Text(String(format: "%.1f pixels", distance))
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(.white)
                            .padding(8)
                            .background(Color.black.opacity(0.7))
                            .cornerRadius(8)
                            .position(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2 - 30)
                    }
                    
                    // Instructions
                    VStack {
                        Spacer()
                        
                        VStack(spacing: 20) {
                            Text(isMeasuring ? "Drag to measure distance" : "Tap and drag to draw a line")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(Color(hex: "C5FF47"))
                            
                            if let start = startPoint, let end = endPoint {
                                let pixelDistance = sqrt(pow(end.x - start.x, 2) + pow(end.y - start.y, 2))
                                
                                VStack(spacing: 15) {
                                    Text("Measured: \(String(format: "%.1f", pixelDistance)) pixels")
                                        .font(.system(size: 24, weight: .bold))
                                        .foregroundColor(.white)
                                    
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text("Real-world length (meters)")
                                            .font(.system(size: 14, weight: .medium))
                                            .foregroundColor(Color(hex: "BFBFBF"))
                                        
                                        TextField("0.0", text: $referenceLengthText)
                                            .keyboardType(.decimalPad)
                                            .font(.system(size: 20, weight: .bold))
                                            .foregroundColor(.white)
                                            .padding()
                                            .background(Color(hex: "1A1A1C"))
                                            .cornerRadius(12)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 12)
                                                    .stroke(Color(hex: "00E7FF"), lineWidth: 2)
                                            )
                                    }
                                    .padding(.horizontal, 30)
                                    
                                    Button(action: {
                                        calculateCalibration(pixelDistance: pixelDistance)
                                    }) {
                                        Text("CALIBRATE")
                                            .font(.system(size: 20, weight: .bold))
                                            .foregroundColor(Color(hex: "0A0A0C"))
                                            .frame(maxWidth: .infinity)
                                            .padding()
                                            .background(
                                                LinearGradient(
                                                    colors: [Color(hex: "C5FF47"), Color(hex: "00E7FF")],
                                                    startPoint: .leading,
                                                    endPoint: .trailing
                                                )
                                            )
                                            .cornerRadius(16)
                                    }
                                    .padding(.horizontal, 30)
                                    .disabled(referenceLengthText.isEmpty)
                                    .opacity(referenceLengthText.isEmpty ? 0.5 : 1.0)
                                    
                                    Button(action: {
                                        startPoint = nil
                                        endPoint = nil
                                        isMeasuring = false
                                    }) {
                                        Text("Reset")
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundColor(Color(hex: "BFBFBF"))
                                    }
                                }
                            }
                        }
                        .padding(30)
                        .background(Color.black.opacity(0.8))
                        .cornerRadius(20)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 50)
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !isMeasuring {
                                startPoint = value.startLocation
                                isMeasuring = true
                            }
                            endPoint = value.location
                        }
                        .onEnded { _ in
                            isMeasuring = false
                        }
                )
            }
            
            // Top bar
            VStack {
                HStack {
                    Button(action: { dismiss() }) {
                        HStack(spacing: 8) {
                            Image(systemName: "chevron.left")
                            Text("Back")
                        }
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(Color(hex: "C5FF47"))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color(hex: "1A1A1C"))
                        .cornerRadius(12)
                    }
                    .padding(.leading, 20)
                    .padding(.top, 10)
                    
                    Spacer()
                }
                
                Spacer()
            }
        }
    }
    
    private func calculateCalibration(pixelDistance: CGFloat) {
        guard let length = Double(referenceLengthText), length > 0 else {
            return
        }
        
        calibration.metersPerPixel = Double(length) / Double(pixelDistance)
        calibration.isCalibrated = true
        calibration.referenceLength = Double(length)
        calibration.referencePixels = Double(pixelDistance)
        
        dismiss()
    }
}

