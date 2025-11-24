//
//  RecordsView.swift
//  KickLab
//
//  View to display saved records
//
//  Copyright (c) 2025 Anant Madhok. All rights reserved.
//

import SwiftUI

struct RecordsView: View {
    // @ObservedObject is fine here - RecordsView is only created when sheet appears
    // This means RecordsManager.shared is only accessed when user opens Records view
    @ObservedObject private var recordsManager = RecordsManager.shared
    @State private var speedUnit: SpeedUnit = .mph
    @Environment(\.dismiss) var dismiss
    
    private func formatSpeed(_ speed: Double) -> String {
        if speed < 0.1 {
            return String(format: "%.3f", speed)
        } else if speed < 1.0 {
            return String(format: "%.2f", speed)
        } else {
            return String(format: "%.1f", speed)
        }
    }
    
    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
    
    // Refresh records when view appears
    var body: some View {
        recordsContent
            .onAppear {
                // Ensure records are loaded
                recordsManager.loadRecords()
            }
    }
    
    private var recordsContent: some View {
        ZStack {
            Color(hex: "0A0A0C")
                .ignoresSafeArea()
            
            VStack(spacing: 0) {
                // Header
                HStack {
                    Button(action: { dismiss() }) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(12)
                            .background(Color(hex: "1A1A1C"))
                            .clipShape(Circle())
                    }
                    
                    Spacer()
                    
                    Text("RECORDS")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(.white)
                        .tracking(2)
                    
                    Spacer()
                    
                    // Speed unit toggle
                    Button(action: {
                        speedUnit = speedUnit == .mph ? .kmh : .mph
                    }) {
                        Text(speedUnit.rawValue)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(Color(hex: "C5FF47"))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color(hex: "1A1A1C"))
                            .cornerRadius(15)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 20)
                .padding(.bottom, 15)
                
                // Records list
                if recordsManager.records.isEmpty {
                    Spacer()
                    VStack(spacing: 20) {
                        Image(systemName: "tray")
                            .font(.system(size: 64))
                            .foregroundColor(Color(hex: "2A2A2C"))
                        
                        Text("No Records")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(Color(hex: "BFBFBF"))
                        
                        Text("Save your measurements to see them here")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(Color(hex: "666666"))
                            .multilineTextAlignment(.center)
                    }
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 15) {
                            ForEach(recordsManager.records) { record in
                                RecordRowView(
                                    record: record,
                                    speedUnit: speedUnit,
                                    formatSpeed: formatSpeed,
                                    formatDate: formatDate,
                                    onDelete: {
                                        // Remove animation for instant response
                                        recordsManager.deleteRecord(record)
                                    }
                                )
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                    }
                    // Remove animation for instant updates
                }
            }
        }
    }
}

// MARK: - Record Row View
struct RecordRowView: View {
    let record: Record
    let speedUnit: SpeedUnit
    let formatSpeed: (Double) -> String
    let formatDate: (Date) -> String
    let onDelete: () -> Void
    
    @State private var showingDeleteConfirmation = false
    
    var body: some View {
        HStack(spacing: 15) {
            // Main content
            VStack(alignment: .leading, spacing: 8) {
                // Speed
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(formatSpeed(record.speed(in: speedUnit)))
                        .font(.system(size: 28, weight: .bold))
                        .foregroundColor(.white)
                    
                    Text(speedUnit.rawValue)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(Color(hex: "BFBFBF"))
                }
                
                // RPM and Curve
                HStack(spacing: 20) {
                    HStack(spacing: 4) {
                        Text(String(format: "%.0f", record.spinRate))
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(Color(hex: "C5FF47"))
                        
                        Text("RPM")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Color(hex: "BFBFBF"))
                    }
                }
                
                // Date
                Text(formatDate(record.timestamp))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Color(hex: "666666"))
            }
            
            Spacer()
            
            // Delete button
            Button(action: {
                showingDeleteConfirmation = true
            }) {
                Image(systemName: "trash")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.red)
                    .padding(10)
                    .background(Color(hex: "1A1A1C"))
                    .clipShape(Circle())
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color(hex: "1A1A1C"))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(
                            LinearGradient(
                                colors: [Color(hex: "C5FF47").opacity(0.3), Color(hex: "00E7FF").opacity(0.3)],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            lineWidth: 1
                        )
                )
        )
        .alert("Delete Record?", isPresented: $showingDeleteConfirmation) {
            Button("Cancel", role: .cancel) { }
            Button("Delete", role: .destructive) {
                onDelete()
            }
        } message: {
            Text("This action cannot be undone.")
        }
    }
}

