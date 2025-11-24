//
//  RecordsManager.swift
//  KickLab
//
//  Manages storage and retrieval of saved records
//
//  Copyright (c) 2025 Anant Madhok. All rights reserved.
//

import Foundation
import Combine

class RecordsManager: ObservableObject {
    // Truly lazy singleton - only initialized when first accessed
    // Using thread-safe lazy initialization
    private static var _shared: RecordsManager?
    private static let _lock = NSLock()
    
    static var shared: RecordsManager {
        _lock.lock()
        defer { _lock.unlock() }
        
        if _shared == nil {
            _shared = RecordsManager()
        }
        return _shared!
    }
    
    @Published var records: [Record] = []
    private let maxRecords = 12
    private let recordsKey = "KickLabRecords"
    private let loadQueue = DispatchQueue(label: "records.load.queue", qos: .utility)
    private var isLoaded = false
    private var loadTask: DispatchWorkItem?
    
    private init() {
        // Empty init - absolutely no work here
        // This ensures instant singleton creation
        // Records will be loaded lazily when first needed
    }
    
    // MARK: - Load Records (Async)
    func loadRecords() {
        // Prevent multiple simultaneous loads
        guard !isLoaded else { return }
        
        // Cancel any pending load task
        loadTask?.cancel()
        
        // Mark as loading to prevent duplicate loads
        isLoaded = true
        
        // Create load task
        let task = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            
            let loadedRecords: [Record]
            if let data = UserDefaults.standard.data(forKey: self.recordsKey),
               let decoded = try? JSONDecoder().decode([Record].self, from: data) {
                loadedRecords = decoded.sorted { $0.timestamp > $1.timestamp } // Newest first
            } else {
                loadedRecords = []
            }
            
            // Update on main thread
            DispatchQueue.main.async {
                self.records = loadedRecords
            }
        }
        
        loadTask = task
        
        // Load on background queue with low priority to avoid blocking UI
        loadQueue.async(execute: task)
    }
    
    // MARK: - Save Record
    func saveRecord(_ record: Record) {
        // Ensure records are loaded first
        if !isLoaded {
            loadRecords()
        }
        
        // Update on main thread (required for @Published)
        if Thread.isMainThread {
            saveRecordSync(record)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.saveRecordSync(record)
            }
        }
    }
    
    private func saveRecordSync(_ record: Record) {
        // Add new record at the beginning (newest first)
        records.insert(record, at: 0)
        
        // Keep only maxRecords (FIFO - remove oldest if exceeds limit)
        if records.count > maxRecords {
            records = Array(records.prefix(maxRecords))
        }
        
        // Save to disk on background queue
        saveToUserDefaults()
    }
    
    // MARK: - Delete Record
    func deleteRecord(_ record: Record) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.records.removeAll { $0.id == record.id }
            self.saveToUserDefaults()
        }
    }
    
    // MARK: - Clear All Records
    func clearAllRecords() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.records.removeAll()
            self.saveToUserDefaults()
        }
    }
    
    // MARK: - Private: Save to UserDefaults
    private func saveToUserDefaults() {
        // Capture records on main thread first (since we're already on main thread from saveRecordSync)
        let recordsToSave = records
        
        // Save on background queue to avoid blocking UI
        loadQueue.async { [weak self] in
            guard let self = self else { return }
            
            // Encode and save on background thread
            if !recordsToSave.isEmpty, let encoded = try? JSONEncoder().encode(recordsToSave) {
                UserDefaults.standard.set(encoded, forKey: self.recordsKey)
            }
        }
    }
}

