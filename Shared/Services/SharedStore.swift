import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

public final class SharedStore {
    public static let shared = SharedStore()
    
    private let suiteName = AppGroupConstants.suiteName
    private var reloadDebounceWorkItem: DispatchWorkItem?
    private let fileManager = FileManager.default
    
    private init() {
        // Concurrency safety: Zero synchronous singleton calls in init()
        ensureDirectoriesExist()
    }
    
    private func ensureDirectoriesExist() {
        let container = AppGroupConstants.containerURL
        let sessionDir = container.appendingPathComponent("active_session", isDirectory: true)
        let completeDir = container.appendingPathComponent("completed_stitches", isDirectory: true)
        let sessionsDir = container.appendingPathComponent("sessions", isDirectory: true)
        
        try? fileManager.createDirectory(at: sessionDir, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: completeDir, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
    }
    
    // MARK: - Active Broadcast Slices Management
    
    public func resetActiveBroadcastSession() {
        let dir = AppGroupConstants.activeSessionDirectory
        try? fileManager.removeItem(at: dir)
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    
    /// Copies temporary slice files into a persistent session-specific directory so they aren't deleted when active_session is reset
    public func persistSessionSlices(fromRelativePaths paths: [String], sessionId: UUID) -> [String] {
        let container = AppGroupConstants.containerURL
        let sessionDirName = "sessions/\(sessionId.uuidString)"
        let targetDir = container.appendingPathComponent(sessionDirName, isDirectory: true)
        try? fileManager.createDirectory(at: targetDir, withIntermediateDirectories: true)
        
        var persistedPaths: [String] = []
        for (idx, relPath) in paths.enumerated() {
            guard let srcURL = resolveFileURL(relativePath: relPath) else { continue }
            let ext = srcURL.pathExtension.isEmpty ? "jpg" : srcURL.pathExtension
            let destFileName = String(format: "slice_%04d.%@", idx, ext)
            let destURL = targetDir.appendingPathComponent(destFileName)
            
            try? fileManager.removeItem(at: destURL)
            if (try? fileManager.copyItem(at: srcURL, to: destURL)) != nil {
                persistedPaths.append("\(sessionDirName)/\(destFileName)")
            } else if fileManager.fileExists(atPath: srcURL.path) {
                persistedPaths.append(relPath)
            }
        }
        return persistedPaths
    }
    
    /// Prunes session directories older than 3 days to preserve disk storage
    public func cleanupOldSessions(maxAge: TimeInterval = 86400 * 3) {
        let container = AppGroupConstants.containerURL
        let sessionsDir = container.appendingPathComponent("sessions", isDirectory: true)
        guard let subdirs = try? fileManager.contentsOfDirectory(at: sessionsDir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let now = Date()
        for dir in subdirs {
            if let values = try? dir.resourceValues(forKeys: [.contentModificationDateKey]),
               let modDate = values.contentModificationDate,
               now.timeIntervalSince(modDate) > maxAge {
                try? fileManager.removeItem(at: dir)
            }
        }
    }
    
    public func writeBroadcastSlice(data: Data, index: Int) -> String? {
        let dir = AppGroupConstants.activeSessionDirectory
        let fileName = String(format: "slice_%04d.jpg", index)
        let fileURL = dir.appendingPathComponent(fileName)
        
        do {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            return "active_session/\(fileName)"
        } catch {
            print("[SharedStore] writeBroadcastSlice failed: \(error)")
            return nil
        }
    }
    
    /// Writes imported photo/video slices into an isolated temporary staging folder so they never pollute ReplayKit's active_session.
    public func writeImportSlice(data: Data, index: Int, importId: UUID) -> String? {
        let relDir = "sessions/import_\(importId.uuidString)"
        let dir = AppGroupConstants.containerURL.appendingPathComponent(relDir, isDirectory: true)
        let fileName = String(format: "slice_%04d.jpg", index)
        let fileURL = dir.appendingPathComponent(fileName)
        
        do {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            return "\(relDir)/\(fileName)"
        } catch {
            print("[SharedStore] writeImportSlice failed: \(error)")
            return nil
        }
    }
    
    /// Cleans up a temporary import staging folder after StitchEngine has persisted the final session slices.
    public func cleanupImportDirectory(importId: UUID) {
        let relDir = "sessions/import_\(importId.uuidString)"
        let dir = AppGroupConstants.containerURL.appendingPathComponent(relDir, isDirectory: true)
        try? fileManager.removeItem(at: dir)
    }
    
    public func listActiveBroadcastSlicePaths() -> [String] {
        let dir = AppGroupConstants.activeSessionDirectory
        guard let files = try? fileManager.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return []
        }
        
        let sliceFiles = files
            .filter { $0.pathExtension.lowercased() == "jpg" && $0.lastPathComponent.hasPrefix("slice_") }
            .sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        
        return sliceFiles.map { "active_session/\($0.lastPathComponent)" }
    }
    
    // MARK: - Disk File Resolution
    
    public func resolveFileURL(relativePath: String) -> URL? {
        let container = AppGroupConstants.containerURL
        return container.appendingPathComponent(relativePath)
    }
    
    // MARK: - Completed Stitches History
    
    /// Returns the most recently modified completed stitch image URL in completed_stitches.
    public func latestCompletedStitchURL() -> URL? {
        let dir = AppGroupConstants.completedStitchesDirectory
        guard let items = try? fileManager.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else {
            return nil
        }
        return items
            .filter { ["jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }
            .sorted { a, b in
                let dA = (try? a.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date.distantPast
                let dB = (try? b.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date.distantPast
                if dA != dB { return dA > dB }
                return a.lastPathComponent > b.lastPathComponent
            }
            .first
    }
    
    /// Saves a copy of the completed stitch to the AppGroup completed_stitches directory, keeping the latest N items
    @discardableResult
    public func saveCompletedStitch(data: Data, maxHistoryCount: Int = 20) -> URL? {
        let dir = AppGroupConstants.completedStitchesDirectory
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        let filename = String(format: "ScrollSnap_%ld.jpg", Int(Date().timeIntervalSince1970))
        let targetURL = dir.appendingPathComponent(filename)
        
        do {
            try data.write(to: targetURL, options: .atomic)
            cleanupOldCompletedStitches(maxCount: maxHistoryCount)
            notifyWidgetReloadDebounced()
            return targetURL
        } catch {
            print("[SharedStore] saveCompletedStitch failed: \(error)")
            return nil
        }
    }
    
    public func cleanupOldCompletedStitches(maxCount: Int = 20) {
        let dir = AppGroupConstants.completedStitchesDirectory
        guard let files = try? fileManager.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let imageFiles = files
            .filter { ["jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }
            .sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) // newest first
        
        if imageFiles.count > maxCount {
            for oldFile in imageFiles.dropFirst(maxCount) {
                try? fileManager.removeItem(at: oldFile)
            }
        }
    }
    
    // MARK: - Widget Reload Debounce (300ms)
    
    public func notifyWidgetReloadDebounced(kind: String = "RecentStitchWidget") {
        #if canImport(WidgetKit)
        reloadDebounceWorkItem?.cancel()
        let item = DispatchWorkItem {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
        reloadDebounceWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
        #endif
    }
}
