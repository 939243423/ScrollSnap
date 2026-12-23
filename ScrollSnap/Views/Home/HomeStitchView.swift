import SwiftUI
import PhotosUI
import Photos
import AVFoundation
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif
#if canImport(ReplayKit)
import ReplayKit
#endif
#if canImport(UIKit)
import UIKit
#endif

private struct MovieFile: Transferable {
    let url: URL
    
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent("imported_\(UUID().uuidString).\(received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension)")
            if FileManager.default.fileExists(atPath: copy.path) {
                try? FileManager.default.removeItem(at: copy)
            }
            try FileManager.default.copyItem(at: received.file, to: copy)
            return Self(url: copy)
        }
    }
}

public struct HomeStitchView: View {
    @StateObject private var photoObserver = PhotoLibraryObserver.shared
    @StateObject private var storeKit = StoreKitManager.shared
    @StateObject private var quotaManager = QuotaManager.shared
    
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var activeSessionToEdit: StitchSession?
    @State private var isShowingWebCapture = false
    @State private var webCaptureInitialURL: URL? = nil
    @State private var isShowingSettings = false
    @State private var isShowingPaywall = false
    @State private var isProcessingStitch = false
    @State private var isShowingBroadcastGuide = false
    @State private var isShowingActionShortcutGuide = false
    @State private var isShowingWhatsNew = false
    @State private var activeBroadcastSlices: [String] = []
    @State private var toastMessage: String = ""
    @State private var isShowingToast: Bool = false
    @State private var toastDismissTask: Task<Void, Never>? = nil
    @State private var detectedClipboardURL: URL?
    @State private var lastSavedImage: UIImage?
    @State private var selectedVideoPickerItems: [PhotosPickerItem] = []
    @State private var isDismissedRecentScreenshots = false
    @State private var isDismissedRecentVideo = false
    @State private var isDismissedClipboardURL = false
    @State private var processingStatusMessage = AppL10n.t("正在拼接长图...", "Stitching...")
    @State private var processingProgress: Double? = nil
    @State private var completedStitchFiles: [CompletedStitchItem] = []
    @State private var isShowingClearHistoryAlert: Bool = false
    
    public init() {}
    
    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    // Photo Permission Denied / Restricted Warning Banner
                    if photoObserver.authorizationStatus == .denied || photoObserver.authorizationStatus == .restricted {
                        photoPermissionDeniedBanner
                    }
                    
                    // Intelligent Contextual Hub: Single highest priority action to avoid banner fatigue
                    smartContextualHub
                    
                    // Core Actions Grid
                    coreActionsGrid
                    
                    // Recent Stitched Works
                    recentStitchesSection
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(AppL10n.t("长截图", "ScrollSnap"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        isShowingSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                            .symbolRenderingMode(.hierarchical)
                    }
                }
                
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isShowingPaywall = true
                    } label: {
                        if storeKit.isProUser {
                            HStack(spacing: 4) {
                                Image(systemName: "checkmark.seal.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                                Text(storeKit.currentTier == .lifetimePro ? AppL10n.t("永久会员", "Lifetime Pro") : AppL10n.t("年度会员", "Annual Pro"))
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.primary)
                            }
                            .padding(.horizontal, 4)
                            .padding(.vertical, 4)
                        } else {
                            HStack(spacing: 4) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                                Text(AppL10n.t("免费版 \(quotaManager.remainingDailyFreeStitches)/\(QuotaManager.defaultDailyLimit)", "Free \(quotaManager.remainingDailyFreeStitches)/\(QuotaManager.defaultDailyLimit)"))
                                    .font(.system(size: 12, weight: .medium, design: .rounded))
                                    .foregroundStyle(.primary)
                            }
                            .padding(.horizontal, 4)
                            .padding(.vertical, 4)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .sheet(item: $activeSessionToEdit, onDismiss: {
                refreshCompletedStitches()
                Task.detached(priority: .utility) {
                    AppCacheManager.shared.cleanupStaleCacheOnStartup(minAgeSeconds: 1800)
                }
            }) { session in
                StitchEditorView(session: session)
            }
            .sheet(isPresented: $isShowingWebCapture) {
                WebCaptureView(initialURL: webCaptureInitialURL) { newSession in
                    self.activeSessionToEdit = newSession
                }
            }
            .sheet(isPresented: $isShowingSettings, onDismiss: {
                refreshCompletedStitches()
            }) {
                SettingsView()
            }
            .sheet(isPresented: $isShowingPaywall) {
                ProSubscriptionView()
            }
            .sheet(isPresented: $isShowingBroadcastGuide) {
                BroadcastGuideSheet()
            }
            .sheet(isPresented: $isShowingActionShortcutGuide) {
                ActionShortcutGuideSheet()
            }
            .sheet(isPresented: $isShowingWhatsNew) {
                WhatsNewSheetView()
            }
            .alert(AppL10n.t("清空最近保存历史", "Clear Recent History"), isPresented: $isShowingClearHistoryAlert) {
                Button(AppL10n.t("清空", "Clear"), role: .destructive) {
                    clearCompletedHistory()
                }
                Button(AppL10n.t("取消", "Cancel"), role: .cancel) {}
            } message: {
                Text(AppL10n.t("清空后将从首页移除最近保存的长图快捷预览，不会影响系统相册中已保存的照片。", "This removes history previews from Home without deleting photos from your library."))
            }
            .onAppear {
                quotaManager.refreshQuota()
                refreshActiveBroadcastSlices()
                refreshCompletedStitches()
                checkClipboardForURL()
                if WhatsNewManager.shared.shouldShowWhatsNew() {
                    isShowingWhatsNew = true
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("RefreshBroadcastSession"))) { _ in
                refreshActiveBroadcastSlices()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("RefreshCompletedStitches"))) { _ in
                refreshCompletedStitches()
            }
            .onChange(of: selectedPhotoItems) { _, items in
                handleSelectedPhotoPickerItems(items)
            }
            .onChange(of: selectedVideoPickerItems) { _, items in
                handleSelectedVideoPickerItem(items)
            }
            .overlay(alignment: .bottom) {
                if isShowingToast {
                    toastOverlayView
                }
            }
            .scrollSnapLoadingHUD(
                isPresented: isProcessingStitch,
                message: processingStatusMessage,
                progress: processingProgress
            )
        }
    }
    
    private var toastOverlayView: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .symbolRenderingMode(.multicolor)
                    .font(.subheadline)
                Text(toastMessage)
                    .font(ScrollSnapTheme.FontToken.itemTitle)
                    .foregroundStyle(.primary)
            }
            
            #if canImport(UIKit)
            if let img = lastSavedImage {
                Button {
                    UIPasteboard.general.image = img
                    HapticFeedbackManager.shared.triggerSnap()
                    self.toastMessage = AppL10n.t("长截图已复制到剪贴板！", "Copied to clipboard")
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.doc.fill")
                        Text(AppL10n.t("复制长图", "Copy"))
                    }
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.secondary.opacity(0.18))
                    .foregroundStyle(.primary)
                    .clipShape(Capsule())
                }
                .buttonStyle(ScrollSnapButtonStyle.bouncy)
            }
            #endif
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .liquidGlassPill()
        .transition(.asymmetric(
            insertion: .scale(scale: 0.86).combined(with: .opacity).combined(with: .move(edge: .bottom)),
            removal: .scale(scale: 0.94).combined(with: .opacity)
        ))
        .padding(.bottom, 24)
    }
    
    private func showToast(message: String) {
        toastDismissTask?.cancel()
        self.toastMessage = message
        withAnimation(.spring(response: 0.38, dampingFraction: 0.62)) {
            self.isShowingToast = true
        }
        toastDismissTask = Task {
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    self.isShowingToast = false
                }
            }
        }
    }
    
    // MARK: - Subviews
    
    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(AppL10n.t("长截图", "Long Screenshot"))
                    .font(.system(.title2, design: .rounded).weight(.bold))
                    .foregroundStyle(.primary)
                Text(AppL10n.t("自动拼接长截图 · 支持轻点背面与快捷指令", "Auto-stitch long screenshots · Supports Back Tap & Shortcuts"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            Spacer()
        }
        .padding(.vertical, 2)
    }
    
    private var photoPermissionDeniedBanner: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.red.opacity(0.15))
                    .frame(width: 40, height: 40)
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.red)
            }
            
            VStack(alignment: .leading, spacing: 2) {
                Text(AppL10n.t("需要相册访问权限", "Photos Access Required"))
                    .font(ScrollSnapTheme.FontToken.itemTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(AppL10n.t("请在系统设置允许访问相册，以读取截图与保存长图", "Allow Photos access in Settings to read screenshots and save long images"))
                    .font(ScrollSnapTheme.FontToken.captionHint)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            
            Spacer()
            
            Button(AppL10n.t("去开启", "Settings")) {
                #if canImport(UIKit)
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
                #endif
            }
            .font(.system(.caption, design: .rounded).weight(.bold))
            .padding(.horizontal, ScrollSnapTheme.Spacing.md)
            .padding(.vertical, ScrollSnapTheme.Spacing.xs)
            .background(Color.red)
            .foregroundStyle(.white)
            .clipShape(Capsule())
        }
        .padding(ScrollSnapTheme.Spacing.md)
        .scrollSnapCard(radius: ScrollSnapTheme.Radius.lg)
    }
    
    private func contextualHubBannerCard<LeadingVisual: View>(
        title: String,
        badge: String,
        subtitle: String,
        actionTitle: String,
        isActionDisabled: Bool = false,
        onAction: @escaping () -> Void,
        onDismiss: @escaping () -> Void,
        @ViewBuilder leadingVisual: () -> LeadingVisual
    ) -> some View {
        VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                leadingVisual()
                    .frame(width: 44, height: 44)
                
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(ScrollSnapTheme.FontToken.itemTitle)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        
                        ScrollSnapBadge(badge, tint: .accentColor)
                            .fixedSize()
                    }
                    
                    Text(subtitle)
                        .font(ScrollSnapTheme.FontToken.captionHint)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                
                Button {
                    onDismiss()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(ScrollSnapButtonStyle.circleDismiss)
            }
            
            Button {
                HapticFeedbackManager.shared.triggerSnap()
                onAction()
            } label: {
                Text(actionTitle)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Color.accentColor)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: ScrollSnapTheme.Radius.sm, style: .continuous))
            }
            .buttonStyle(ScrollSnapButtonStyle.bouncy)
            .disabled(isActionDisabled)
        }
        .padding(ScrollSnapTheme.Spacing.md)
        .scrollSnapCard(radius: ScrollSnapTheme.Radius.lg)
    }
    
    private var activeBroadcastAlertBanner: some View {
        contextualHubBannerCard(
            title: AppL10n.t("滚动录屏完成", "Recording Ready"),
            badge: AppL10n.t("\(activeBroadcastSlices.count) 屏", "\(activeBroadcastSlices.count) frames"),
            subtitle: AppL10n.t("轻触立即拼接为长图", "Tap to stitch into a long screenshot"),
            actionTitle: AppL10n.t("一键拼长图", "Stitch"),
            onAction: {
                stitchActiveBroadcastSlices()
            },
            onDismiss: {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    SharedStore.shared.resetActiveBroadcastSession()
                    refreshActiveBroadcastSlices()
                }
            }
        ) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.12))
                    .frame(width: 40, height: 40)
                Image(systemName: "record.circle.fill")
                    .font(.body)
                    .foregroundStyle(Color.accentColor)
            }
        }
    }
    
    private func checkClipboardForURL() {
        #if canImport(UIKit)
        guard UIPasteboard.general.hasURLs else {
            self.detectedClipboardURL = nil
            return
        }
        if let url = UIPasteboard.general.url {
            self.detectedClipboardURL = url
        } else {
            self.detectedClipboardURL = nil
        }
        #endif
    }
    
    private func clipboardURLBanner(_ url: URL) -> some View {
        contextualHubBannerCard(
            title: AppL10n.t("剪贴板文章链接", "Copied Link"),
            badge: AppL10n.t("网页", "Web"),
            subtitle: url.host ?? url.absoluteString,
            actionTitle: AppL10n.t("整页直出", "Capture"),
            onAction: {
                guard quotaManager.canStitch() else {
                    isShowingPaywall = true
                    return
                }
                self.webCaptureInitialURL = url
                self.isShowingWebCapture = true
            },
            onDismiss: {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    isDismissedClipboardURL = true
                }
            }
        ) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.12))
                    .frame(width: 40, height: 40)
                Image(systemName: "safari.fill")
                    .font(.body)
                    .foregroundStyle(Color.accentColor)
            }
        }
    }
    
    private func recentScreenRecordingBanner(_ video: PHAsset) -> some View {
        let durationSec = max(1, Int(video.duration))
        return contextualHubBannerCard(
            title: AppL10n.t("相册新录屏", "New Recording"),
            badge: "\(durationSec)s",
            subtitle: AppL10n.t("自动提取画面并拼接为长图", "Auto-extract frames & stitch"),
            actionTitle: AppL10n.t("转为长图", "Convert"),
            isActionDisabled: isProcessingStitch,
            onAction: {
                stitchVideoAsset(video, deleteOriginalVideo: false, openInEditor: true)
            },
            onDismiss: {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    isDismissedRecentVideo = true
                }
            }
        ) {
            ZStack(alignment: .bottomTrailing) {
                AssetThumbnailView(asset: video, size: CGSize(width: 40, height: 40))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.3), lineWidth: 0.8)
                    )
                
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 14, height: 14)
                    .overlay(
                        Image(systemName: "film")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white)
                    )
                    .offset(x: 2, y: 2)
            }
        }
    }
    
    private var recentDetectedScreenshotsBanner: some View {
        let assets = photoObserver.recentScreenshotAssets
        let count = assets.count
        return contextualHubBannerCard(
            title: AppL10n.t("检测到连续截图", "Recent Screenshots"),
            badge: AppL10n.t("\(count) 张合辑", "\(count) photos"),
            subtitle: AppL10n.t("已自动按时间整理，可一键合并为长图", "Sorted chronologically and ready to stitch"),
            actionTitle: AppL10n.t("一键拼长图", "Stitch"),
            isActionDisabled: isProcessingStitch,
            onAction: {
                stitchRecentAssets(photoObserver.recentScreenshotAssets)
            },
            onDismiss: {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    isDismissedRecentScreenshots = true
                }
            }
        ) {
            ZStack {
                // Card 3 (back): tilted left
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.accentColor.opacity(0.12))
                    .frame(width: 32, height: 42)
                    .rotationEffect(.degrees(-6))
                    .offset(x: -3, y: 1)
                
                // Card 2 (middle): tilted right
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.accentColor.opacity(0.24))
                    .frame(width: 32, height: 42)
                    .rotationEffect(.degrees(4))
                    .offset(x: 2, y: -1)
                
                // Card 1 (front): showing actual recent screenshot thumbnail
                ZStack {
                    if let firstAsset = assets.first {
                        AssetThumbnailView(asset: firstAsset, size: CGSize(width: 32, height: 42))
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.accentColor)
                            .frame(width: 32, height: 42)
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.4), lineWidth: 0.8)
                )
                .shadow(color: Color.black.opacity(0.14), radius: 3, y: 1)
            }
        }
    }
    
    // MARK: - Smart Contextual Banners & Action Grid
    @ViewBuilder
    private var smartContextualHub: some View {
        if !activeBroadcastSlices.isEmpty {
            activeBroadcastAlertBanner
        } else if let videoAsset = photoObserver.recentScreenRecordingAsset, !isDismissedRecentVideo {
            recentScreenRecordingBanner(videoAsset)
        } else if photoObserver.recentScreenshotAssets.count >= 2, !isDismissedRecentScreenshots {
            recentDetectedScreenshotsBanner
        } else if let url = detectedClipboardURL, !isDismissedClipboardURL {
            clipboardURLBanner(url)
        }
    }
    
    private var hasStitchQuota: Bool {
        storeKit.isProUser || quotaManager.remainingDailyFreeStitches > 0
    }
    
    private var screenshotPickerCardContent: some View {
        HStack(spacing: 16) {
            LiquidGlassIconPod(
                systemName: "photo.on.rectangle.angled",
                tint: Color.accentColor,
                size: 46,
                cornerRadius: ScrollSnapTheme.Radius.md
            )
            
            VStack(alignment: .leading, spacing: 4) {
                Text(AppL10n.t("选择截图拼接", "Stitch Screenshots"))
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                Text(AppL10n.t("从相册选择连续截图自动拼接", "Pick screenshots from Photos to stitch automatically"))
                    .font(ScrollSnapTheme.FontToken.captionHint)
                    .foregroundStyle(.secondary)
            }
            
            Spacer()
            
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.tertiary)
                .padding(.trailing, 4)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .scrollSnapCard(radius: ScrollSnapTheme.Radius.lg)
    }
    
    private var videoPickerCardContent: some View {
        actionCard(
            title: AppL10n.t("录屏转长图", "Video to Stitch"),
            subtitle: AppL10n.t("相册视频自动提取", "Extract frames from video"),
            iconName: "film.stack.fill",
            tint: Color.accentColor
        )
    }
    
    private var coreActionsGrid: some View {
        VStack(spacing: 12) {
            // Main Hero Action Card: Photos Picker (gated when daily free quota exhausted)
            if hasStitchQuota {
                PhotosPicker(
                    selection: $selectedPhotoItems,
                    matching: .screenshots,
                    photoLibrary: .shared()
                ) {
                    screenshotPickerCardContent
                }
                .buttonStyle(ScrollSnapButtonStyle.bouncy)
            } else {
                Button {
                    guard quotaManager.canStitch() else {
                        isShowingPaywall = true
                        return
                    }
                } label: {
                    screenshotPickerCardContent
                }
                .buttonStyle(ScrollSnapButtonStyle.bouncy)
            }
            
            // Sub Actions Row 1: Real Tools (录屏转长图 & 网页长截图)
            HStack(spacing: 10) {
                // Screen Recording Video Picker (gated when daily free quota exhausted)
                if hasStitchQuota {
                    PhotosPicker(
                        selection: $selectedVideoPickerItems,
                        matching: .videos,
                        photoLibrary: .shared()
                    ) {
                        videoPickerCardContent
                    }
                    .buttonStyle(ScrollSnapButtonStyle.bouncy)
                } else {
                    Button {
                        guard quotaManager.canStitch() else {
                            isShowingPaywall = true
                            return
                        }
                    } label: {
                        videoPickerCardContent
                    }
                    .buttonStyle(ScrollSnapButtonStyle.bouncy)
                }
                
                // Web Page Capture
                Button {
                    guard quotaManager.canStitch() else {
                        isShowingPaywall = true
                        return
                    }
                    HapticFeedbackManager.shared.triggerSelection()
                    self.webCaptureInitialURL = nil
                    isShowingWebCapture = true
                } label: {
                    actionCard(
                        title: AppL10n.t("网页长截图", "Web Capture"),
                        subtitle: AppL10n.t("输入网址整页截取", "Full webpage screenshot"),
                        iconName: "safari.fill",
                        tint: Color.accentColor
                    )
                }
                .buttonStyle(ScrollSnapButtonStyle.bouncy)
            }
            
            // Sub Actions Row 2: Guides & Shortcuts (滚动录屏指南 & 轻点背面快捷拼)
            HStack(spacing: 10) {
                // Rolling Screen Recording Capture Guide
                Button {
                    HapticFeedbackManager.shared.triggerSelection()
                    isShowingBroadcastGuide = true
                } label: {
                    actionCard(
                        title: AppL10n.t("滚动录屏长截", "Live Scroll Record"),
                        subtitle: AppL10n.t("边录屏边滑动拼图", "Record while scrolling"),
                        iconName: "record.circle.fill",
                        tint: Color.accentColor
                    )
                }
                .buttonStyle(ScrollSnapButtonStyle.bouncy)
                
                // Action Button / Back Tap Shortcut Guide
                Button {
                    HapticFeedbackManager.shared.triggerSelection()
                    isShowingActionShortcutGuide = true
                } label: {
                    actionCard(
                        title: AppL10n.t("轻点背面快捷拼", "Back Tap Shortcut"),
                        subtitle: AppL10n.t("轻敲手机直接拼长图", "Tap back to quick stitch"),
                        iconName: "iphone.radiowaves.left.and.right",
                        tint: Color.accentColor
                    )
                }
                .buttonStyle(ScrollSnapButtonStyle.bouncy)
            }
        }
    }
    
    private func actionCard(
        title: String,
        subtitle: String,
        iconName: String,
        tint: Color,
        tag: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                LiquidGlassIconPod(
                    systemName: iconName,
                    tint: tint,
                    size: 38,
                    cornerRadius: ScrollSnapTheme.Radius.sm
                )
                Spacer()
                if let tag = tag {
                    ScrollSnapBadge(tag, tint: tint)
                }
            }
            
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(ScrollSnapTheme.FontToken.itemTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(subtitle)
                    .font(ScrollSnapTheme.FontToken.captionHint)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 104)
        .scrollSnapCard(radius: ScrollSnapTheme.Radius.lg)
    }
    
    // MARK: - Recent Stitches History
    private var recentStitchesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(completedStitchFiles.isEmpty ? AppL10n.t("最近保存", "Recent") : AppL10n.t("最近保存 (\(completedStitchFiles.count))", "Recent (\(completedStitchFiles.count))"))
                    .font(.system(.footnote, design: .rounded).weight(.bold))
                    .foregroundStyle(.secondary)
                
                Spacer()
                
                if !completedStitchFiles.isEmpty {
                    Button(AppL10n.t("清空", "Clear")) {
                        isShowingClearHistoryAlert = true
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }
            
            if !completedStitchFiles.isEmpty {
                let columns = [
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12)
                ]
                
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(completedStitchFiles) { item in
                        ZStack(alignment: .bottomTrailing) {
                            Button {
                                HapticFeedbackManager.shared.triggerSelection()
                                openCompletedStitch(item)
                            } label: {
                                ZStack(alignment: .bottomLeading) {
                                    // Top-aligned content preview loaded asynchronously without memory blowup
                                    GeometryReader { cardGeo in
                                        RecentStitchThumbnailView(url: item.url)
                                            .frame(width: cardGeo.size.width, height: cardGeo.size.height, alignment: .top)
                                            .clipped()
                                    }
                                    .frame(height: 210)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    
                                    // Subtle gradient overlay on bottom to signify continuation & ensure badge contrast
                                    LinearGradient(
                                        colors: [Color.black.opacity(0.0), Color.black.opacity(0.55)],
                                        startPoint: .center,
                                        endPoint: .bottom
                                    )
                                    .frame(height: 64)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(formatRecentTime(item.modifiedDate))
                                            .font(.system(size: 9, weight: .medium))
                                            .foregroundStyle(.white.opacity(0.88))
                                            .padding(.horizontal, 4)
                                        if item.pixelWidth > 0 && item.pixelHeight > 0 {
                                            HStack(spacing: 3) {
                                                Image(systemName: "arrow.up.and.down")
                                                    .font(.system(size: 8, weight: .bold))
                                                Text("\(item.pixelWidth) × \(item.pixelHeight)")
                                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                            }
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 3)
                                            .background(.ultraThinMaterial.opacity(0.85), in: Capsule())
                                        }
                                    }
                                    .padding(8)
                                }
                                .frame(height: 210)
                                .background(Color(uiColor: .secondarySystemGroupedBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
                                )
                            }
                            .buttonStyle(.plain)
                            
                            // One-tap quick copy button (sibling outside card Button to avoid nested tap conflict)
                            Button {
                                if let img = UIImage(contentsOfFile: item.url.path) {
                                    UIPasteboard.general.image = img
                                    HapticFeedbackManager.shared.triggerSnap()
                                    showToast(message: AppL10n.t("已复制长截图到剪贴板", "Copied to clipboard"))
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "doc.on.doc.fill")
                                        .font(.system(size: 9, weight: .semibold))
                                    Text(AppL10n.t("复制", "Copy"))
                                        .font(.system(size: 10, weight: .bold))
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.ultraThinMaterial, in: Capsule())
                                .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)
                            .padding(8)
                        }
                    }
                }
            } else {
                HStack(spacing: 12) {
                    Image(systemName: "photo.on.rectangle")
                        .font(.title3)
                        .foregroundStyle(.tertiary)
                    
                    Text(AppL10n.t("暂无长截图历史，保存后的长图会在此显示", "No recent stitches yet. Saved images appear here."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    
                    Spacer()
                }
                .padding(16)
                .scrollSnapCard(radius: ScrollSnapTheme.Radius.lg)
            }
        }
    }
    
    private func refreshCompletedStitches() {
        let dir = AppGroupConstants.completedStitchesDirectory
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let sortedURLs = items
            .filter { ["jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }
            .sorted(by: {
                let d1 = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date.distantPast
                let d2 = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date.distantPast
                return d1 > d2
            })
        
        self.completedStitchFiles = sortedURLs.map { url in
            var w = 0
            var h = 0
            if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
               let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
                w = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
                h = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
            }
            let modDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
            return CompletedStitchItem(id: url.path, url: url, pixelWidth: w, pixelHeight: h, modifiedDate: modDate)
        }
    }
    
    private func clearCompletedHistory() {
        let dir = AppGroupConstants.completedStitchesDirectory
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.completedStitchFiles = []
        HapticFeedbackManager.shared.triggerSelection()
    }
    
    // MARK: - Actions
    
    @MainActor
    private func updateStitchProgress(_ value: Double?, message: String) {
        guard isProcessingStitch else { return }
        self.processingProgress = value
        self.processingStatusMessage = message
    }
    
    @MainActor
    private func finishProcessingHUD() {
        self.isProcessingStitch = false
        self.processingProgress = nil
    }
    
    private func refreshActiveBroadcastSlices() {
        self.activeBroadcastSlices = SharedStore.shared.listActiveBroadcastSlicePaths()
    }
    
    private func stitchActiveBroadcastSlices() {
        guard quotaManager.canStitch() else {
            isShowingPaywall = true
            return
        }
        guard !activeBroadcastSlices.isEmpty else { return }
        processingProgress = 0.05
        processingStatusMessage = AppL10n.t("正在拼接录屏画面...", "Stitching recording...")
        isProcessingStitch = true
        
        Task {
            #if canImport(UIKit)
            let bgToken = BackgroundTaskToken(name: "ScrollSnap.BroadcastStitch")
            defer { bgToken.end() }
            #endif
            
            do {
                let session = try await StitchEngine.shared.stitchSlices(
                    fileRelativePaths: activeBroadcastSlices,
                    source: .replayKitBroadcast,
                    presetMode: .smartAuto
                ) { progress, message in
                    Task { @MainActor in
                        self.updateStitchProgress(progress, message: message)
                    }
                }
                await MainActor.run {
                    self.activeSessionToEdit = session
                    self.finishProcessingHUD()
                    SharedStore.shared.resetActiveBroadcastSession()
                    refreshActiveBroadcastSlices()
                }
            } catch {
                await MainActor.run {
                    self.finishProcessingHUD()
                    self.showToast(message: AppL10n.t("录屏未提取到足够的重合画面，请重新录制", "Not enough overlapping frames found. Please record again."))
                }
            }
        }
    }
    
    // MARK: - Photos & Video Picker Stitching
    private func handleSelectedPhotoPickerItems(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        guard quotaManager.canStitch() else {
            isShowingPaywall = true
            self.selectedPhotoItems.removeAll()
            return
        }
        
        processingProgress = 0.02
        processingStatusMessage = AppL10n.t("正在读取截图...", "Loading screenshots...")
        isProcessingStitch = true
        Task {
            #if canImport(UIKit)
            let bgToken = BackgroundTaskToken(name: "ScrollSnap.PhotoPickerStitch")
            defer { bgToken.end() }
            #endif
            
            struct LoadedCandidate {
                let originalIndex: Int
                let data: Data
                let captureDate: Date?
            }
            
            var candidates: [LoadedCandidate] = []
            let totalItems = items.count
            for (index, item) in items.enumerated() {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    let date = ExifDateParser.extractCaptureDate(from: data)
                    candidates.append(LoadedCandidate(originalIndex: index, data: data, captureDate: date))
                }
                await MainActor.run {
                    self.updateStitchProgress(
                        0.02 + 0.23 * Double(index + 1) / Double(max(1, totalItems)),
                        message: AppL10n.t("正在读取截图 (\(index + 1)/\(totalItems))...", "Loading screenshots (\(index + 1)/\(totalItems))...")
                    )
                }
            }
            
            guard candidates.count >= 2 else {
                await MainActor.run {
                    self.finishProcessingHUD()
                    self.selectedPhotoItems.removeAll()
                    self.showToast(message: AppL10n.t("请至少选择 2 张连续截图进行拼接", "Please select at least 2 screenshots to stitch"))
                }
                return
            }
            
            // Chronological auto-sorting:
            // When EXIF/TIFF capture timestamps exist, sort oldest-to-newest to ensure adjacent slices
            // align with the physical scroll path regardless of the order user tapped images in the picker.
            let hasValidDates = candidates.filter { $0.captureDate != nil }.count >= 2
            let sortedCandidates: [LoadedCandidate]
            if hasValidDates {
                sortedCandidates = candidates.sorted { (a, b) -> Bool in
                    if let da = a.captureDate, let db = b.captureDate {
                        if da != db {
                            return da < db
                        }
                    } else if a.captureDate != nil {
                        return true
                    } else if b.captureDate != nil {
                        return false
                    }
                    return a.originalIndex < b.originalIndex
                }
            } else {
                sortedCandidates = candidates
            }
            
            let importId = UUID()
            defer { SharedStore.shared.cleanupImportDirectory(importId: importId) }
            
            var paths: [String] = []
            for (idx, candidate) in sortedCandidates.enumerated() {
                if let savedRelPath = SharedStore.shared.writeImportSlice(data: candidate.data, index: idx, importId: importId) {
                    paths.append(savedRelPath)
                }
            }
            
            guard paths.count >= 2 else {
                await MainActor.run {
                    self.finishProcessingHUD()
                    self.selectedPhotoItems.removeAll()
                    self.showToast(message: AppL10n.t("请至少选择 2 张连续截图进行拼接", "Please select at least 2 screenshots to stitch"))
                }
                return
            }
            
            do {
                let session = try await StitchEngine.shared.stitchSlices(
                    fileRelativePaths: paths,
                    source: .photoLibrary,
                    presetMode: .smartAuto
                ) { progress, message in
                    Task { @MainActor in
                        self.updateStitchProgress(0.25 + 0.75 * progress, message: message)
                    }
                }
                await MainActor.run {
                    self.activeSessionToEdit = session
                    self.finishProcessingHUD()
                    self.selectedPhotoItems.removeAll()
                }
            } catch {
                await MainActor.run {
                    self.finishProcessingHUD()
                    self.selectedPhotoItems.removeAll()
                    self.showToast(message: AppL10n.t("截图无明显连续重合部分，请检查选取", "No continuous overlap found. Please check selected screenshots."))
                }
            }
        }
    }
    
    private func handleSelectedVideoPickerItem(_ items: [PhotosPickerItem]) {
        guard let item = items.first else { return }
        guard quotaManager.canStitch() else {
            isShowingPaywall = true
            self.selectedVideoPickerItems.removeAll()
            return
        }
        
        processingProgress = 0.02
        processingStatusMessage = AppL10n.t("正在导入录屏视频...", "Importing video...")
        isProcessingStitch = true
        Task {
            #if canImport(UIKit)
            let bgToken = BackgroundTaskToken(name: "ScrollSnap.VideoPickerStitch")
            defer { bgToken.end() }
            #endif
            
            let importId = UUID()
            var tempURL: URL?
            defer {
                SharedStore.shared.cleanupImportDirectory(importId: importId)
                if let url = tempURL {
                    try? FileManager.default.removeItem(at: url)
                }
            }
            if let movie = try? await item.loadTransferable(type: MovieFile.self) {
                tempURL = movie.url
            } else if let movieData = try? await item.loadTransferable(type: Data.self) {
                let fallback = FileManager.default.temporaryDirectory.appendingPathComponent("imported_\(UUID().uuidString).mov")
                try? movieData.write(to: fallback)
                tempURL = fallback
            }
            
            guard let videoURL = tempURL else {
                await MainActor.run {
                    self.finishProcessingHUD()
                    self.selectedVideoPickerItems.removeAll()
                    self.showToast(message: AppL10n.t("无法直接读取选中的视频，请确认相册权限或重试", "Could not read video. Check Photos permissions or try again."))
                }
                return
            }
            
            let avAsset = AVAsset(url: videoURL)
            do {
                let frames = try await VideoFrameExtractor.shared.extractFrames(
                    from: avAsset,
                    onProgress: { _, _ in
                        Task { @MainActor in
                            HapticFeedbackManager.shared.triggerDialDetent()
                        }
                    },
                    onDetailedProgress: { ratio, message in
                        Task { @MainActor in
                            self.updateStitchProgress(0.05 + 0.55 * ratio, message: message)
                        }
                    }
                )
                guard frames.count >= 2 else {
                    await MainActor.run {
                        self.finishProcessingHUD()
                        self.selectedVideoPickerItems.removeAll()
                        self.showToast(message: AppL10n.t("视频中未检测到足够的滑动画面", "Not enough scrolling detected in video"))
                    }
                    return
                }
                
                await MainActor.run {
                    self.updateStitchProgress(0.62, message: AppL10n.t("正在准备拼接画面...", "Preparing frames..."))
                }
                
                var paths: [String] = []
                for (index, frame) in frames.enumerated() {
                    if let data = frame.jpegData(compressionQuality: 0.9),
                       let path = SharedStore.shared.writeImportSlice(data: data, index: index, importId: importId) {
                        paths.append(path)
                    }
                }
                
                let session = try await StitchEngine.shared.stitchSlices(
                    fileRelativePaths: paths,
                    source: .replayKitBroadcast
                ) { progress, message in
                    Task { @MainActor in
                        self.updateStitchProgress(0.65 + 0.35 * progress, message: message)
                    }
                }
                await MainActor.run {
                    self.activeSessionToEdit = session
                    self.finishProcessingHUD()
                    self.selectedVideoPickerItems.removeAll()
                }
            } catch {
                await MainActor.run {
                    self.finishProcessingHUD()
                    self.selectedVideoPickerItems.removeAll()
                    self.showToast(message: AppL10n.t("视频抽帧拼接失败: \(error.localizedDescription)", "Video stitch failed: \(error.localizedDescription)"))
                }
            }
        }
    }
    
    private func quickSaveRecentAssets(_ assets: [PHAsset], deleteOriginals: Bool) {
        guard quotaManager.canStitch() else {
            isShowingPaywall = true
            return
        }
        
        processingProgress = 0.02
        processingStatusMessage = AppL10n.t("正在读取 \(assets.count) 张截图...", "Loading \(assets.count) screenshots...")
        isProcessingStitch = true
        let imageManager = PHImageManager.default()
        let requestOptions = PHImageRequestOptions()
        requestOptions.isSynchronous = true
        requestOptions.deliveryMode = .highQualityFormat
        requestOptions.isNetworkAccessAllowed = true
        
        Task.detached(priority: .userInitiated) {
            #if canImport(UIKit)
            let bgToken = await MainActor.run { BackgroundTaskToken(name: "ScrollSnap.QuickSave") }
            defer { Task { @MainActor in bgToken.end() } }
            #endif
            
            let importId = UUID()
            defer { SharedStore.shared.cleanupImportDirectory(importId: importId) }
            
            var paths: [String] = []
            let sortedAssets = assets.sorted { ($0.creationDate ?? Date.distantPast) < ($1.creationDate ?? Date.distantPast) }
            let totalAssets = sortedAssets.count
            for (index, asset) in sortedAssets.enumerated() {
                imageManager.requestImageDataAndOrientation(for: asset, options: requestOptions) { data, _, _, _ in
                    if let data = data,
                       let path = SharedStore.shared.writeImportSlice(data: data, index: index, importId: importId) {
                        paths.append(path)
                    }
                }
                await MainActor.run {
                    self.updateStitchProgress(
                        0.02 + 0.20 * Double(index + 1) / Double(max(1, totalAssets)),
                        message: AppL10n.t("正在读取截图 (\(index + 1)/\(totalAssets))...", "Loading screenshots (\(index + 1)/\(totalAssets))...")
                    )
                }
            }
            
            guard paths.count >= 2 else {
                await MainActor.run {
                    self.finishProcessingHUD()
                    self.showToast(message: AppL10n.t("相册未能获取到完整截图数据，请检查网络或重新选取", "Could not load screenshots from Photos. Please try again."))
                }
                return
            }
            
            do {
                let session = try await StitchEngine.shared.stitchSlices(
                    fileRelativePaths: paths,
                    source: .photoLibrary
                ) { progress, message in
                    Task { @MainActor in
                        self.updateStitchProgress(0.22 + 0.68 * progress, message: message)
                    }
                }
                await MainActor.run {
                    self.updateStitchProgress(0.92, message: AppL10n.t("正在生成高清长图...", "Saving long screenshot..."))
                }
                let tempOutput = FileManager.default.temporaryDirectory.appendingPathComponent("ScrollSnap_\(Int(Date().timeIntervalSince1970)).jpg")
                defer {
                    try? FileManager.default.removeItem(at: tempOutput)
                }
                let isPro = await MainActor.run { self.storeKit.isProUser }
                let shouldWatermark = await MainActor.run {
                    ExportWatermarkManager.shared.shouldAppendWatermark(isProUser: isPro)
                }
                try TiledImageRenderer.renderStitchedImageToFile(
                    session: session,
                    outputURL: tempOutput,
                    format: .jpeg,
                    quality: 0.95,
                    isWatermarkAppended: shouldWatermark
                )
                
                #if canImport(UIKit)
                // 1. Save stitched image to photo library directly from file without huge RAM duplicate
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: tempOutput)
                }
                
                if let jpegData = try? Data(contentsOf: tempOutput) {
                    SharedStore.shared.saveCompletedStitch(data: jpegData)
                }
                
                // 2. If user opted to delete raw temporary slices, request system deletion
                if deleteOriginals {
                    try? await PHPhotoLibrary.shared().performChanges {
                        PHAssetChangeRequest.deleteAssets(sortedAssets as NSArray)
                    }
                }
                
                let savedPreview = UIImage(contentsOfFile: tempOutput.path)
                #endif
                
                await MainActor.run {
                    self.finishProcessingHUD()
                    self.quotaManager.recordStitchUsage()
                    #if canImport(UIKit)
                    self.lastSavedImage = savedPreview
                    #endif
                    self.refreshCompletedStitches()
                    HapticFeedbackManager.shared.triggerSnap()
                    SoundEffectManager.shared.playShutter()
                    StoreReviewManager.shared.recordSuccessfulExport()
                    let msg = deleteOriginals
                        ? AppL10n.t("已保存长图，并已删除 \(sortedAssets.count) 张原截图", "Saved and deleted \(sortedAssets.count) originals")
                        : AppL10n.t("已保存长图至相册", "Saved to Photos")
                    self.showToast(message: msg)
                    self.photoObserver.scanRecentScreenshots()
                }
            } catch {
                await MainActor.run {
                    self.finishProcessingHUD()
                    self.showToast(message: AppL10n.t("截图无明显连续重合部分，请检查选取", "No continuous overlap found. Please check selected screenshots."))
                }
            }
        }
    }
    
    private func stitchRecentAssets(_ assets: [PHAsset]) {
        guard quotaManager.canStitch() else {
            isShowingPaywall = true
            return
        }
        
        processingProgress = 0.02
        processingStatusMessage = AppL10n.t("正在读取截图...", "Loading screenshots...")
        isProcessingStitch = true
        let imageManager = PHImageManager.default()
        let requestOptions = PHImageRequestOptions()
        requestOptions.isSynchronous = true
        requestOptions.deliveryMode = .highQualityFormat
        requestOptions.isNetworkAccessAllowed = true
        
        Task.detached(priority: .userInitiated) {
            #if canImport(UIKit)
            let bgToken = await MainActor.run { BackgroundTaskToken(name: "ScrollSnap.RecentStitch") }
            defer { Task { @MainActor in bgToken.end() } }
            #endif
            
            let importId = UUID()
            defer { SharedStore.shared.cleanupImportDirectory(importId: importId) }
            
            var paths: [String] = []
            let sortedAssets = assets.sorted { ($0.creationDate ?? Date.distantPast) < ($1.creationDate ?? Date.distantPast) }
            let totalAssets = sortedAssets.count
            for (index, asset) in sortedAssets.enumerated() {
                imageManager.requestImageDataAndOrientation(for: asset, options: requestOptions) { data, _, _, _ in
                    if let data = data,
                       let path = SharedStore.shared.writeImportSlice(data: data, index: index, importId: importId) {
                        paths.append(path)
                    }
                }
                await MainActor.run {
                    self.updateStitchProgress(
                        0.02 + 0.23 * Double(index + 1) / Double(max(1, totalAssets)),
                        message: AppL10n.t("正在读取截图 (\(index + 1)/\(totalAssets))...", "Loading screenshots (\(index + 1)/\(totalAssets))...")
                    )
                }
            }
            
            guard paths.count >= 2 else {
                await MainActor.run {
                    self.finishProcessingHUD()
                    self.showToast(message: AppL10n.t("相册未能获取到完整截图数据，请检查网络或重新选取", "Could not load screenshots from Photos. Please try again."))
                }
                return
            }
            
            if let session = try? await StitchEngine.shared.stitchSlices(
                fileRelativePaths: paths,
                source: .photoLibrary,
                sourceAssetIdentifiers: sortedAssets.map(\.localIdentifier)
            ) { progress, message in
                Task { @MainActor in
                    self.updateStitchProgress(0.25 + 0.75 * progress, message: message)
                }
            } {
                await MainActor.run {
                    self.activeSessionToEdit = session
                    self.finishProcessingHUD()
                }
            } else {
                await MainActor.run {
                    self.finishProcessingHUD()
                    self.showToast(message: AppL10n.t("截图无明显连续重合部分，请检查选取", "No continuous overlap found. Please check selected screenshots."))
                }
            }
        }
    }
    
    // MARK: - Screen Recording Extraction & Stitch
    private func stitchVideoAsset(_ asset: PHAsset, deleteOriginalVideo: Bool, openInEditor: Bool = false) {
        guard quotaManager.canStitch() else {
            isShowingPaywall = true
            return
        }
        
        processingProgress = 0.02
        processingStatusMessage = AppL10n.t("正在读取相册录屏...", "Loading screen recording...")
        isProcessingStitch = true
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        
        PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, _ in
            guard let avAsset = avAsset else {
                Task { @MainActor in
                    self.finishProcessingHUD()
                    self.showToast(message: AppL10n.t("无法读取视频，可能正在从 iCloud 下载", "Could not read video (may still be downloading from iCloud)"))
                }
                return
            }
            
            Task.detached(priority: .userInitiated) {
                #if canImport(UIKit)
                let bgToken = await MainActor.run { BackgroundTaskToken(name: "ScrollSnap.VideoAssetStitch") }
                defer { Task { @MainActor in bgToken.end() } }
                #endif
                
                let importId = UUID()
                defer { SharedStore.shared.cleanupImportDirectory(importId: importId) }
                
                do {
                    let frames = try await VideoFrameExtractor.shared.extractFrames(
                        from: avAsset,
                        onProgress: { _, _ in
                            Task { @MainActor in
                                HapticFeedbackManager.shared.triggerDialDetent()
                            }
                        },
                        onDetailedProgress: { ratio, message in
                            Task { @MainActor in
                                self.updateStitchProgress(0.05 + 0.50 * ratio, message: message)
                            }
                        }
                    )
                    guard frames.count >= 2 else {
                        await MainActor.run {
                            self.finishProcessingHUD()
                            self.showToast(message: AppL10n.t("视频未能提取到足够的滚动画面", "Not enough scrolling content found in video"))
                        }
                        return
                    }
                    
                    await MainActor.run {
                        self.updateStitchProgress(0.58, message: AppL10n.t("正在准备拼接画面...", "Preparing frames..."))
                    }
                    
                    var paths: [String] = []
                    for (index, frame) in frames.enumerated() {
                        if let data = frame.jpegData(compressionQuality: 0.9),
                           let path = SharedStore.shared.writeImportSlice(data: data, index: index, importId: importId) {
                            paths.append(path)
                        }
                    }
                    
                    let stitchEnd = openInEditor ? 1.0 : 0.90
                    let session = try await StitchEngine.shared.stitchSlices(
                        fileRelativePaths: paths,
                        source: .photoLibrary,
                        sourceAssetIdentifiers: [asset.localIdentifier]
                    ) { progress, message in
                        Task { @MainActor in
                            self.updateStitchProgress(0.60 + (stitchEnd - 0.60) * progress, message: message)
                        }
                    }
                    
                    if openInEditor {
                        await MainActor.run {
                            self.activeSessionToEdit = session
                            self.finishProcessingHUD()
                        }
                        return
                    }
                    
                    await MainActor.run {
                        self.updateStitchProgress(0.93, message: AppL10n.t("正在生成高清长图...", "Saving long screenshot..."))
                    }
                    
                    let tempOutput = FileManager.default.temporaryDirectory.appendingPathComponent("ScrollSnap_Video_\(Int(Date().timeIntervalSince1970)).jpg")
                    defer {
                        try? FileManager.default.removeItem(at: tempOutput)
                    }
                    let isPro = await MainActor.run { self.storeKit.isProUser }
                    let shouldWatermark = await MainActor.run {
                        ExportWatermarkManager.shared.shouldAppendWatermark(isProUser: isPro)
                    }
                    try TiledImageRenderer.renderStitchedImageToFile(
                        session: session,
                        outputURL: tempOutput,
                        format: .jpeg,
                        quality: 0.95,
                        isWatermarkAppended: shouldWatermark
                    )
                    
                    #if canImport(UIKit)
                    // 1. Save stitched image to photo library directly from file
                    try await PHPhotoLibrary.shared().performChanges {
                        PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: tempOutput)
                    }
                    
                    if let jpegData = try? Data(contentsOf: tempOutput) {
                        SharedStore.shared.saveCompletedStitch(data: jpegData)
                    }
                    
                    // 2. If requested, delete raw video
                    if deleteOriginalVideo {
                        try? await PHPhotoLibrary.shared().performChanges {
                            PHAssetChangeRequest.deleteAssets([asset] as NSArray)
                        }
                    }
                    
                    let savedPreview = UIImage(contentsOfFile: tempOutput.path)
                    #endif
                    
                    await MainActor.run {
                        self.finishProcessingHUD()
                        self.quotaManager.recordStitchUsage()
                        #if canImport(UIKit)
                        self.lastSavedImage = savedPreview
                        #endif
                        self.refreshCompletedStitches()
                        HapticFeedbackManager.shared.triggerSnap()
                        SoundEffectManager.shared.playShutter()
                        StoreReviewManager.shared.recordSuccessfulExport()
                        let msg = deleteOriginalVideo
                            ? AppL10n.t("已从录屏生成长图，并已删除原视频", "Saved from video and deleted original")
                            : AppL10n.t("已从录屏生成长图并保存至相册", "Saved from video to Photos")
                        self.showToast(message: msg)
                        self.photoObserver.scanRecentScreenshots()
                    }
                } catch {
                    await MainActor.run {
                        self.finishProcessingHUD()
                        self.showToast(message: AppL10n.t("视频画面未能找到足够重合部分，请放慢滑动速度重试", "Could not find enough overlap. Try scrolling a bit steadier."))
                    }
                }
            }
        }
    }
    
    private func openCompletedStitch(_ item: CompletedStitchItem) {
        if let image = UIImage(contentsOfFile: item.url.path) {
            let slice = StitchItem(
                relativeFilePath: "completed_stitches/\(item.url.lastPathComponent)",
                originalWidth: image.size.width * image.scale,
                originalHeight: image.size.height * image.scale,
                calculatedOverlapWithPrevious: 0,
                manualOffsetAdjustment: 0,
                optimalSeamLineY: 0
            )
            let session = StitchSession(
                slices: [slice],
                title: item.url.deletingPathExtension().lastPathComponent
            )
            self.activeSessionToEdit = session
        }
    }
}

private struct CompletedStitchItem: Identifiable {
    let id: String
    let url: URL
    let pixelWidth: Int
    let pixelHeight: Int
    let modifiedDate: Date
}

private func formatRecentTime(_ date: Date) -> String {
    let diff = Date().timeIntervalSince(date)
    if diff < 60 { return AppL10n.t("刚刚", "Just now") }
    if diff < 3600 { return AppL10n.t("\(Int(diff / 60)) 分钟前", "\(Int(diff / 60))m ago") }
    let formatter = DateFormatter()
    formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "MM-dd HH:mm"
    return formatter.string(from: date)
}

private struct RecentStitchThumbnailView: View {
    let url: URL
    @State private var thumbnail: UIImage? = nil
    
    var body: some View {
        ZStack {
            if let image = thumbnail {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.secondary.opacity(0.08)
            }
        }
        .task(id: url.path) {
            await loadThumbnail()
        }
    }
    
    private func loadThumbnail() async {
        let fileURL = url
        let thumb = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let imageSource = CGImageSourceCreateWithURL(fileURL as CFURL, nil) else { return nil }
            let maxPixelSize: CGFloat = 640
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
            ]
            guard let cgThumb = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary) else {
                return UIImage(contentsOfFile: fileURL.path)
            }
            return UIImage(cgImage: cgThumb)
        }.value
        
        await MainActor.run {
            self.thumbnail = thumb
        }
    }
}

private struct AssetThumbnailView: View {
    let asset: PHAsset
    let size: CGSize
    @State private var thumbnail: UIImage? = nil
    
    var body: some View {
        ZStack {
            if let image = thumbnail {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .clipped()
            } else {
                Color.accentColor.opacity(0.15)
                    .frame(width: size.width, height: size.height)
            }
        }
        .onAppear {
            loadThumbnail()
        }
    }
    
    private func loadThumbnail() {
        let manager = PHImageManager.default()
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.isNetworkAccessAllowed = true
        let scale = UIScreen.main.scale
        let targetSize = CGSize(width: size.width * scale, height: size.height * scale)
        manager.requestImage(for: asset, targetSize: targetSize, contentMode: .aspectFill, options: options) { img, _ in
            if let img = img {
                self.thumbnail = img
            }
        }
    }
}

#if canImport(ReplayKit)
private struct BroadcastPickerViewRepresentable: UIViewRepresentable {
    let preferredExtension: String
    
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        picker.preferredExtension = preferredExtension
        picker.showsMicrophoneButton = false
        return picker
    }
    
    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}
}
#endif

private struct BroadcastGuideSheet: View {
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    // Header Hero
                    VStack(spacing: 8) {
                        LiquidGlassIconPod(
                            systemName: "record.circle.fill",
                            tint: Color.accentColor,
                            size: 54,
                            cornerRadius: ScrollSnapTheme.Radius.md
                        )
                        Text(AppL10n.t("滚动录屏拼接长图", "Live Scroll Screen Capture"))
                            .font(.system(.title3, design: .rounded).weight(.bold))
                            .foregroundStyle(.primary)
                        Text(AppL10n.t("在任意应用内匀速向下滑动屏幕，系统录屏将在后台自动提取画面并拼接成长图，无需多次截屏。", "Scroll smoothly inside any app while recording. ScrollSnap stitches the frames offline automatically."))
                            .font(ScrollSnapTheme.FontToken.captionHint)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                    }
                    .padding(.top, 8)
                    
                    #if canImport(ReplayKit)
                    // Quick Launch Action Box
                    VStack(spacing: 8) {
                        Text(AppL10n.t("快捷启动", "Quick Start"))
                            .font(.system(.caption, design: .rounded).weight(.semibold))
                            .foregroundStyle(.secondary)
                        
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.accentColor.opacity(0.12))
                            
                            HStack(spacing: 8) {
                                Image(systemName: "record.circle.fill")
                                    .foregroundStyle(Color.accentColor)
                                Text(AppL10n.t("启动 ScrollSnap 录屏", "Start ScrollSnap Recording"))
                                    .font(.system(size: 14, weight: .bold, design: .rounded))
                                    .foregroundStyle(Color.accentColor)
                            }
                            
                            // ReplayKit Broadcast Picker covering the button to receive tap
                            let broadcastExtID = Bundle.main.bundleIdentifier.map { "\($0).broadcast" } ?? "com.ruohui.scrollsnap.broadcast"
                            BroadcastPickerViewRepresentable(preferredExtension: broadcastExtID)
                                .opacity(0.015)
                        }
                        .frame(height: 50)
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.accentColor.opacity(0.25), lineWidth: 1)
                        )
                    }
                    .padding(.horizontal, 4)
                    #endif
                    
                    // 4 Step-by-Step Flow Cards
                    VStack(spacing: 12) {
                        guideStepCard(
                            stepNumber: "1",
                            title: AppL10n.t("长按控制中心的录屏按钮", "Hold Control Center Record"),
                            description: AppL10n.t("打开控制中心，长按录屏图标，勾选「ScrollSnap」后点击「开始直播」。", "Open Control Center, long-press Screen Record, select ScrollSnap and tap Start Broadcast."),
                            iconName: "hand.tap.fill",
                            tint: Color.accentColor
                        )
                        guideStepCard(
                            stepNumber: "2",
                            title: AppL10n.t("切换到目标应用", "Switch to Target App"),
                            description: AppL10n.t("切回微信、网页或聊天记录等需要长截图的界面，等待 3 秒倒计时结束。", "Switch to the chat, article, or feed you want to capture after the 3s countdown."),
                            iconName: "app.badge.fill",
                            tint: Color.accentColor
                        )
                        guideStepCard(
                            stepNumber: "3",
                            title: AppL10n.t("匀速向下滑动", "Scroll Down Steadily"),
                            description: AppL10n.t("平稳向下滑动屏幕，系统会在后台自动去除重合部分。", "Scroll smoothly down the page; frames are captured automatically."),
                            iconName: "arrow.down.circle.fill",
                            tint: Color.accentColor
                        )
                        guideStepCard(
                            stepNumber: "4",
                            title: AppL10n.t("点击顶部红点停止录屏", "Tap Red Indicator to Stop"),
                            description: AppL10n.t("滑完后点击灵动岛或状态栏红点停止录制，打开 ScrollSnap 即可查看长图。", "Tap the status bar/Dynamic Island indicator to stop, then return to ScrollSnap."),
                            iconName: "checkmark.seal.fill",
                            tint: Color.accentColor
                        )
                    }
                    
                    // Privacy & Performance Guarantee
                    HStack(spacing: 12) {
                        Image(systemName: "lock.shield.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(AppL10n.t("本地离线处理 · 不上传网络", "On-Device Privacy · Offline"))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.primary)
                            Text(AppL10n.t("所有录屏画面均在手机本地处理，不经过任何外部服务器。", "All captured frames are processed locally on your iPhone and never leave your device."))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(14)
                    .scrollSnapCard(radius: ScrollSnapTheme.Radius.md, strokeColor: Color.primary.opacity(0.08))
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(AppL10n.t("滚动录屏指南", "Scroll Capture Guide"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(AppL10n.t("完成", "Done")) { dismiss() }
                        .font(.body.weight(.bold))
                }
            }
        }
    }
    
    private func guideStepCard(stepNumber: String, title: String, description: String, iconName: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle()
                    .fill(tint.opacity(0.18))
                    .frame(width: 36, height: 36)
                Text(stepNumber)
                    .font(.system(size: 14, weight: .black, design: .rounded))
                    .foregroundStyle(tint)
            }
            
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: iconName)
                        .font(.caption)
                        .foregroundStyle(tint)
                }
                Text(description)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .scrollSnapCard(radius: ScrollSnapTheme.Radius.lg, strokeColor: tint.opacity(0.25))
    }
}

private struct ActionShortcutGuideSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var isCopiedShortcutName = false
    
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    // Header Hero
                    VStack(spacing: 8) {
                        LiquidGlassIconPod(
                            systemName: "iphone.radiowaves.left.and.right",
                            tint: Color.accentColor,
                            size: 54,
                            cornerRadius: ScrollSnapTheme.Radius.md
                        )
                        Text(AppL10n.t("轻点背面与操作按钮拼图", "Back Tap & Action Button"))
                            .font(.system(.title3, design: .rounded).weight(.bold))
                            .foregroundStyle(.primary)
                        Text(AppL10n.t("截屏后轻点手机背面两下，或长按侧边操作按钮，自动将最近截取的图片拼成长图并存入相册。", "Take screenshots, then double-tap the back of your iPhone or press the Action Button to stitch and save automatically."))
                            .font(ScrollSnapTheme.FontToken.captionHint)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                    }
                    .padding(.top, 8)
                    
                    // Quick Action Strip
                    HStack(spacing: 12) {
                        Button {
                            #if canImport(UIKit)
                            UIPasteboard.general.string = AppL10n.t("拼接最近截图并复制", "Stitch Recent Screenshots & Copy")
                            HapticFeedbackManager.shared.triggerSnap()
                            withAnimation { isCopiedShortcutName = true }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                withAnimation { isCopiedShortcutName = false }
                            }
                            #endif
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: isCopiedShortcutName ? "checkmark" : "doc.on.doc.fill")
                                Text(isCopiedShortcutName ? AppL10n.t("已复制指令名", "Copied") : AppL10n.t("复制快捷指令名称", "Copy Shortcut Name"))
                            }
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.accentColor.opacity(0.12))
                            .foregroundStyle(Color.accentColor)
                            .clipShape(Capsule())
                        }
                        
                        Button {
                            #if canImport(UIKit)
                            if let url = URL(string: "shortcuts://") {
                                UIApplication.shared.open(url)
                            }
                            #endif
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.up.right.square")
                                Text(AppL10n.t("打开快捷指令 App", "Open Shortcuts"))
                            }
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.primary.opacity(0.08))
                            .foregroundStyle(.primary)
                            .clipShape(Capsule())
                        }
                    }
                    
                    // 2 Core Setup Methods
                    VStack(spacing: 14) {
                        // Method 1: Back Tap (Every iPhone)
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                ScrollSnapBadge(AppL10n.t("方案 A · 所有 iPhone 通用", "Option A · All iPhones"), tint: .accentColor)
                                Spacer()
                                Text(AppL10n.t("最推荐", "Recommended")).font(.caption2.bold()).foregroundStyle(Color.accentColor)
                            }
                            Text(AppL10n.t("轻点背面两下拼长图", "Double Back Tap to Stitch"))
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                            
                            VStack(alignment: .leading, spacing: 6) {
                                Text(AppL10n.t("1. 打开系统「设置」->「辅助功能」->「触控」；", "1. Open Settings → Accessibility → Touch;"))
                                Text(AppL10n.t("2. 滑到最底部，点击「轻点背面」；", "2. Scroll down and tap Back Tap;"))
                                Text(AppL10n.t("3. 选择「轻点两下」（或轻点三下）；", "3. Choose Double Tap (or Triple Tap);"))
                                Text(AppL10n.t("4. 在快捷指令列表勾选「ScrollSnap: 拼接最近截图并复制」。", "4. Pick \"Stitch Recent Screenshots & Copy\" under ScrollSnap."))
                            }
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(16)
                        .scrollSnapCard(radius: ScrollSnapTheme.Radius.lg, strokeColor: Color.accentColor.opacity(0.2))
                        
                        // Method 2: Action Button (15 Pro / 16)
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                ScrollSnapBadge(AppL10n.t("方案 B · iPhone 15 Pro / 16", "Option B · Action Button"), tint: .accentColor)
                                Spacer()
                                Text(AppL10n.t("侧键直出", "Hardware Key")).font(.caption2.bold()).foregroundStyle(Color.accentColor)
                            }
                            Text(AppL10n.t("长按操作按钮 (Action Button)", "Press & Hold Action Button"))
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                            
                            VStack(alignment: .leading, spacing: 6) {
                                Text(AppL10n.t("1. 打开系统「设置」->「操作按钮」；", "1. Open Settings → Action Button;"))
                                Text(AppL10n.t("2. 左右划动转盘，选择「快捷指令」；", "2. Swipe to Shortcut;"))
                                Text(AppL10n.t("3. 点击选取，选择「ScrollSnap: 拼接最近截图并复制」；", "3. Select \"Stitch Recent Screenshots & Copy\" from ScrollSnap;"))
                                Text(AppL10n.t("4. 截屏后长按操作按钮，自动完成拼接。", "4. Take screenshots, then hold Action Button to stitch instantly."))
                            }
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(16)
                        .scrollSnapCard(radius: ScrollSnapTheme.Radius.lg, strokeColor: Color.accentColor.opacity(0.2))
                    }
                    
                    // Usage Scenario Callout
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: "info.circle.fill")
                                .foregroundStyle(Color.accentColor)
                            Text(AppL10n.t("使用示例", "Example"))
                                .font(.system(size: 13, weight: .bold))
                        }
                        Text(AppL10n.t(
                            "在微信中连续截几张图，轻敲手机背面两下听到快门提示音，回到聊天输入框长按粘贴即可发送。无需手动打开应用。",
                            "Take consecutive screenshots in WhatsApp, Safari, or any app, double-tap the back of your iPhone, and paste the stitched image directly without opening the app."
                        ))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(14)
                    .scrollSnapCard(radius: ScrollSnapTheme.Radius.md, strokeColor: Color.primary.opacity(0.08))
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(AppL10n.t("快捷拼图设置", "Shortcut Setup"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(AppL10n.t("完成", "Done")) { dismiss() }
                        .font(.body.weight(.bold))
                }
            }
        }
    }
}

#if canImport(UIKit)
/// Guards UIApplication background execution so switching away from ScrollSnap mid-stitch
/// keeps extraction/stitching running safely within iOS's background task window (~25-30s).
@MainActor
private final class BackgroundTaskToken {
    private var identifier: UIBackgroundTaskIdentifier = .invalid
    
    init(name: String) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            self?.end()
        }
    }
    
    func end() {
        guard identifier != .invalid else { return }
        let id = identifier
        identifier = .invalid
        UIApplication.shared.endBackgroundTask(id)
    }
}
#endif
