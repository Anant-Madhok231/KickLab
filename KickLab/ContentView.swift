//
//  ContentView.swift
//  KickLab
//
//  Main content view - Home screen
//
//  Copyright (c) 2025 Anant Madhok. All rights reserved.
//

import SwiftUI

struct ContentView: View {
    @State private var selectedBallType: BallType = .auto
    @State private var autoDetect: Bool = true
    
    var body: some View {
        HomeView(selectedBallType: $selectedBallType, autoDetect: $autoDetect)
    }
}

#Preview {
    ContentView()
}
