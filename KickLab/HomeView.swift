//
//  HomeView.swift
//  KickLab
//
//  Home screen with ball type selection
//
//  Copyright (c) 2025 Anant Madhok. All rights reserved.
//

import SwiftUI

struct HomeView: View {
    @Binding var selectedBallType: BallType
    @Binding var autoDetect: Bool
    @State private var showingCalibration = false
    @State private var showingRecords = false
    // Lazy initialization - only created when needed
    @State private var calibration: CalibrationData?
    @State private var navigateToAnalyzer = false
    
    var body: some View {
        ZStack {
            // Use system color for instant rendering - no hex parsing delay
            Color.black
                .ignoresSafeArea()
            
            VStack(spacing: 40) {
                // Header - minimal modifiers for speed
                VStack(spacing: 15) {
                    Text("KICKLAB PRO")
                        .font(.system(size: 42, weight: .bold))
                        .foregroundColor(.white)
                    
                    Text("Tactical Pro Performance Lab")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(.green)
                }
                .padding(.top, 60)
                
                Spacer()
                
                // Ball type selection
                VStack(spacing: 20) {
                    Text("SELECT BALL TYPE")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(.gray)
                    
                    // Auto-detect toggle
                    HStack {
                        Text("Auto-Detect")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundColor(.white)
                        
                        Spacer()
                        
                        Toggle("", isOn: $autoDetect)
                            .tint(.green)
                            .onChange(of: autoDetect) { oldValue, newValue in
                                if newValue {
                                    selectedBallType = .auto
                                }
                            }
                    }
                    .padding()
                    .background(Color(white: 0.1))
                    .cornerRadius(12)
                    
                    // Ball type buttons
                    if !autoDetect {
                        ForEach([BallType.soccer, .football, .baseball, .tennis]) { ballType in
                            BallTypeButton(
                                ballType: ballType,
                                isSelected: selectedBallType == ballType
                            ) {
                                selectedBallType = ballType
                            }
                        }
                    }
                }
                .padding(.horizontal, 30)
                
                Spacer()
                
                // Action buttons
                VStack(spacing: 15) {
                    // Calibration button
                    Button(action: { showingCalibration = true }) {
                        HStack {
                            Image(systemName: "ruler")
                            Text("CALIBRATE")
                        }
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.cyan)
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(Color(white: 0.1))
                        .cornerRadius(12)
                    }
                    
                    // Records button
                    Button(action: { showingRecords = true }) {
                        HStack {
                            Image(systemName: "tray.full")
                            Text("RECORDS")
                        }
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.green)
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(Color(white: 0.1))
                        .cornerRadius(12)
                    }
                    
                    // Start tracking button
                    Button(action: { navigateToAnalyzer = true }) {
                        Text("START TRACKING")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundColor(.black)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color.green)
                            .cornerRadius(16)
                    }
                }
                .padding(.horizontal, 30)
                .padding(.bottom, 50)
            }
        }
        .sheet(isPresented: $showingCalibration) {
            CalibrationView(calibration: Binding(
                get: { 
                    if calibration == nil {
                        calibration = CalibrationData()
                    }
                    return calibration ?? CalibrationData()
                },
                set: { self.calibration = $0 }
            ))
        }
        .sheet(isPresented: $showingRecords) {
            RecordsView()
        }
        .fullScreenCover(isPresented: $navigateToAnalyzer) {
            AnalyzerView(
                selectedBallType: selectedBallType,
                calibration: calibration ?? CalibrationData()
            )
        }
    }
}

struct BallTypeButton: View {
    let ballType: BallType
    let isSelected: Bool
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            HStack {
                Text(ballType.icon)
                    .font(.system(size: 32))
                
                Text(ballType.rawValue)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.white)
                
                Spacer()
                
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                        .font(.system(size: 24))
                }
            }
            .padding()
            .background(isSelected ? Color(white: 0.1) : Color(white: 0.08))
            .cornerRadius(12)
        }
    }
}

