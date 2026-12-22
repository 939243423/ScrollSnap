import Foundation
import AppIntents
#if canImport(UIKit)
import UIKit
#endif
#if canImport(Photos)
import Photos
#endif
#if canImport(WidgetKit)
import WidgetKit
#endif

// MARK: - 1. 快捷复制最新长截图

public struct CopyRecentStitchIntent: AppIntent {
    public static var title: LocalizedStringResource = "Copy Latest Long Screenshot"
    public static var description = IntentDescription("Copies the most recently stitched long screenshot to the clipboard")
    
    public init() {}
    
    public func perform() async throws -> some IntentResult & ReturnsValue<String> {
        #if canImport(UIKit)
        if let latest = SharedStore.shared.latestCompletedStitchURL(),
           let image = UIImage(contentsOfFile: latest.path) {
            await MainActor.run {
                UIPasteboard.general.image = image
            }
            #if canImport(WidgetKit)
            WidgetCenter.shared.reloadTimelines(ofKind: "RecentStitchWidget")
            #endif
            return .result(value: AppL10n.t("已复制最新长截图", "Copied latest long screenshot"))
        }
        #endif
        
        return .result(value: AppL10n.t("未找到历史长截图", "No recent long screenshots found"))
    }
}

// MARK: - 2. 拼接最近连续截屏 (支持操作按钮 Action Button & 轻点背面 Back Tap)

public struct QuickStitchRecentScreenshotsIntent: AppIntent {
    public static var title: LocalizedStringResource = "Stitch Recent Screenshots & Copy"
    public static var description = IntentDescription("Finds screenshots taken within the last 5 minutes, stitches them, and saves to Photos and Clipboard")
    
    public static var openAppWhenRun: Bool = false
    
    public init() {}
    
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        #if canImport(Photos) && canImport(UIKit)
        // 1. 优先检查是否存在未完成的录屏广播切片
        let broadcastSlices = SharedStore.shared.listActiveBroadcastSlicePaths()
        if broadcastSlices.count >= 2 {
            let session = try await StitchEngine.shared.stitchSlices(
                fileRelativePaths: broadcastSlices,
                source: .replayKitBroadcast,
                presetMode: .smartAuto
            )
            
            let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("Stitch_Broadcast_\(UUID().uuidString).jpg")
            defer { try? FileManager.default.removeItem(at: outURL) }
            try TiledImageRenderer.renderStitchedImageToFile(session: session, outputURL: outURL)
            
            if let jpegData = try? Data(contentsOf: outURL) {
                SharedStore.shared.saveCompletedStitch(data: jpegData)
            }
            if let image = UIImage(contentsOfFile: outURL.path) {
                await MainActor.run {
                    UIPasteboard.general.image = image
                }
            }
            try? await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: outURL)
            }
            SharedStore.shared.resetActiveBroadcastSession()
            SharedStore.shared.notifyWidgetReloadDebounced()
            return .result(dialog: "\(AppL10n.t("已拼接 \(broadcastSlices.count) 屏录屏内容，并保存至相册与剪贴板", "Stitched \(broadcastSlices.count) screen recording frames and saved to Photos and Clipboard"))")
        }
        
        // 2. 扫描相册中 5 分钟内的连续截屏
        let cutoff = Date().addingTimeInterval(-5 * 60)
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(
            format: "mediaType == %d AND creationDate >= %@ AND (mediaSubtypes & %d) != 0",
            PHAssetMediaType.image.rawValue,
            cutoff as NSDate,
            PHAssetMediaSubtype.photoScreenshot.rawValue
        )
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        
        let assets = PHAsset.fetchAssets(with: fetchOptions)
        guard assets.count >= 2 else {
            return .result(dialog: "\(AppL10n.t("未找到 5 分钟内的连续截图，请先截屏后再试", "No recent screenshots found in the last 5 minutes"))")
        }
        
        let importId = UUID()
        defer { SharedStore.shared.cleanupImportDirectory(importId: importId) }
        
        var paths: [String] = []
        let manager = PHImageManager.default()
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        
        for i in 0..<assets.count {
            let asset = assets.object(at: i)
            manager.requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                if let data = data,
                   let savedPath = SharedStore.shared.writeImportSlice(data: data, index: i, importId: importId) {
                    paths.append(savedPath)
                }
            }
        }
        
        guard paths.count >= 2 else {
            return .result(dialog: "\(AppL10n.t("读取截图失败，请检查相册访问权限", "Could not read screenshots. Please check Photos access."))")
        }
        
        let session = try await StitchEngine.shared.stitchSlices(
            fileRelativePaths: paths,
            source: .photoLibrary,
            presetMode: .smartAuto
        )
        
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("Stitch_Quick_\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: outURL) }
        try TiledImageRenderer.renderStitchedImageToFile(session: session, outputURL: outURL)
        
        if let jpegData = try? Data(contentsOf: outURL) {
            SharedStore.shared.saveCompletedStitch(data: jpegData)
        }
        if let image = UIImage(contentsOfFile: outURL.path) {
            await MainActor.run {
                UIPasteboard.general.image = image
            }
        }
        try? await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: outURL)
        }
        SharedStore.shared.notifyWidgetReloadDebounced()
        return .result(dialog: "\(AppL10n.t("已拼接 \(paths.count) 张截图，并保存至相册与剪贴板", "Stitched \(paths.count) screenshots and saved to Photos and Clipboard"))")
        #else
        return .result(dialog: "\(AppL10n.t("长截图生成失败", "Failed to create long screenshot"))")
        #endif
    }
}

// MARK: - 3. 放弃录屏或重置切片

public struct DiscardActiveSessionIntent: AppIntent {
    public static var title: LocalizedStringResource = "Discard Active Capture"
    public static var description = IntentDescription("Clears any pending screen recording frames")
    
    public init() {}
    
    public func perform() async throws -> some IntentResult {
        SharedStore.shared.resetActiveBroadcastSession()
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadTimelines(ofKind: "RecentStitchWidget")
        #endif
        return .result()
    }
}

// MARK: - 4. 系统 App Shortcuts 暴露中心 (供操作按钮/轻点背面自动发现)

public struct ScrollSnapShortcutsProvider: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: QuickStitchRecentScreenshotsIntent(),
            phrases: [
                "Stitch screenshots with \(.applicationName)",
                "Combine recent screenshots with \(.applicationName)"
            ],
            shortTitle: "Stitch Screenshots",
            systemImageName: "camera.viewfinder"
        )
        AppShortcut(
            intent: CopyRecentStitchIntent(),
            phrases: [
                "Copy latest long screenshot from \(.applicationName)"
            ],
            shortTitle: "Copy Long Screenshot",
            systemImageName: "doc.on.doc.fill"
        )
    }
}
