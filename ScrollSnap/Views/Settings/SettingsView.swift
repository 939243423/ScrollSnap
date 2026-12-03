import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

public struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var storeKit = StoreKitManager.shared
    @StateObject private var quotaManager = QuotaManager.shared
    @StateObject private var storeReview = StoreReviewManager.shared
    @StateObject private var whatsNew = WhatsNewManager.shared
    
    @State private var isShowingProPaywall = false
    @State private var isShowingWhatsNew = false
    @State private var isShowingShareAppSheet = false
    @State private var temporaryCacheBytes: Int64 = 0
    @State private var recentSavesBytes: Int64 = 0
    @State private var isShowingClearRecentAlert = false
    @State private var isWatermarkEnabled: Bool = ExportWatermarkManager.shared.isWatermarkEnabled
    @State private var isSoundEnabled: Bool = SoundEffectManager.shared.isSoundEnabled
    
    public init() {}
    
    public var body: some View {
        NavigationStack {
            List {
                // Subscription Section
                Section {
                    Button {
                        isShowingProPaywall = true
                    } label: {
                        HStack(spacing: 12) {
                            LiquidGlassIconPod(
                                systemName: "checkmark.seal.fill",
                                tint: .accentColor,
                                size: 36,
                                cornerRadius: ScrollSnapTheme.Radius.sm
                            )
                            
                            VStack(alignment: .leading, spacing: 2) {
                                Text(storeKit.isProUser ? (storeKit.currentTier == .lifetimePro ? AppL10n.t("已激活永久会员", "Lifetime Pro Active") : AppL10n.t("已激活年度会员", "Annual Pro Active")) : "ScrollSnap Pro")
                                    .font(ScrollSnapTheme.FontToken.itemTitle)
                                    .foregroundStyle(.primary)
                                Text(storeKit.isProUser ? AppL10n.t("无限制长截图拼接、打码与切图", "Unlimited stitching, redaction, and exports") : AppL10n.t("每日免费 2 次 · \(storeKit.annualPriceText)/年 或 \(storeKit.lifetimePriceText) 永久", "2 free/day · \(storeKit.annualPriceText)/yr or \(storeKit.lifetimePriceText) lifetime"))
                                    .font(ScrollSnapTheme.FontToken.captionHint)
                                    .foregroundStyle(.secondary)
                            }
                            
                            Spacer()
                            
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    
                    if storeKit.currentTier == .annualPro {
                        Button {
                            Task {
                                await storeKit.openManageSubscriptions()
                            }
                        } label: {
                            HStack {
                                Label {
                                    Text(AppL10n.t("管理订阅", "Manage Subscription"))
                                        .foregroundStyle(.primary)
                                } icon: {
                                    Image(systemName: "creditcard")
                                        .foregroundStyle(Color.accentColor)
                                }
                                Spacer()
                                Image(systemName: "arrow.up.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
                
                // Rating & Community Growth (App Store Ranking Driver)
                Section(AppL10n.t("支持与互动", "Support & Feedback")) {
                    Button {
                        storeReview.openAppStoreReviewPage()
                    } label: {
                        HStack {
                            Label {
                                Text(AppL10n.t("在 App Store 给予五星好评", "Rate on the App Store"))
                                    .foregroundStyle(.primary)
                            } icon: {
                                Image(systemName: "star.fill")
                                    .foregroundStyle(Color.accentColor)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    
                    Button {
                        storeReview.sendFeedbackEmail()
                    } label: {
                        HStack {
                            Label {
                                Text(AppL10n.t("建议与问题反馈", "Send Feedback"))
                                    .foregroundStyle(.primary)
                            } icon: {
                                Image(systemName: "envelope.fill")
                                    .foregroundStyle(Color.accentColor)
                            }
                            Spacer()
                            Text(StoreReviewManager.developerEmail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    
                    Button {
                        isShowingShareAppSheet = true
                    } label: {
                        HStack {
                            Label {
                                Text(AppL10n.t("推荐 ScrollSnap 给朋友", "Share ScrollSnap"))
                                    .foregroundStyle(.primary)
                            } icon: {
                                Image(systemName: "square.and.arrow.up")
                                    .foregroundStyle(Color.accentColor)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
                
                // Version & Highlights Section
                Section(AppL10n.t("版本信息", "About")) {
                    Button {
                        isShowingWhatsNew = true
                    } label: {
                        HStack {
                            Label {
                                Text(AppL10n.t("新功能介绍", "What's New"))
                                    .foregroundStyle(.primary)
                            } icon: {
                                Image(systemName: "newspaper.fill")
                                    .foregroundStyle(Color.accentColor)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    
                    HStack {
                        Label {
                            Text(AppL10n.t("当前版本", "Version"))
                                .foregroundStyle(.primary)
                        } icon: {
                            Image(systemName: "info.circle")
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(whatsNew.currentVersion) (\(whatsNew.currentBuild))")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                
                // Export & Haptic Preferences
                Section(AppL10n.t("导出与交互偏好", "Preferences")) {
                    if storeKit.isProUser {
                        Toggle(isOn: Binding(
                            get: { !isWatermarkEnabled },
                            set: { newValue in
                                isWatermarkEnabled = !newValue
                                ExportWatermarkManager.shared.isWatermarkEnabled = !newValue
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(AppL10n.t("去除导出水印", "Remove Export Watermark"))
                                    .font(.body)
                                Text(AppL10n.t("导出的长截图干净无底部签名", "Keep exported long screenshots free of footer signature"))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        Button {
                            isShowingProPaywall = true
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(AppL10n.t("去除导出水印", "Remove Export Watermark"))
                                            .font(.body)
                                            .foregroundStyle(.primary)
                                        Text("PRO")
                                            .font(.system(size: 9, weight: .bold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Color.accentColor.opacity(0.14))
                                            .foregroundStyle(Color.accentColor)
                                            .clipShape(Capsule())
                                    }
                                    Text(AppL10n.t("当前为免费版，长图底部附带极简签名 · 升级可去除", "Free exports include a small footer signature · Upgrade to remove"))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                    
                    Toggle(isOn: $isSoundEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(AppL10n.t("按键与操作音效", "Sound Effects"))
                                .font(.body)
                            Text(AppL10n.t("转动微调滚轮与保存图片时播放声音", "Play subtle audio feedback when tuning seams or saving"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onChange(of: isSoundEnabled) { _, newValue in
                        SoundEffectManager.shared.isSoundEnabled = newValue
                    }
                }
                
                // Cache & Storage Section
                Section(AppL10n.t("存储与缓存", "Storage")) {
                    HStack {
                        Text(AppL10n.t("临时制作缓存", "Temporary Cache"))
                        Spacer()
                        Text(formatBytes(temporaryCacheBytes))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    
                    HStack {
                        Text(AppL10n.t("最近保存记录", "Recent History"))
                        Spacer()
                        Text(formatBytes(recentSavesBytes))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    
                    Button(AppL10n.t("清理临时缓存", "Clear Temporary Cache"), role: .destructive) {
                        clearTemporaryCache()
                    }
                    
                    if recentSavesBytes > 0 {
                        Button(AppL10n.t("清空最近保存历史", "Clear Recent History"), role: .destructive) {
                            isShowingClearRecentAlert = true
                        }
                    }
                }
                
                #if DEBUG
                // Developer Debug Tools
                Section(AppL10n.t("开发测试与调试 (Debug)", "Developer Tools (Debug)")) {
                    HStack {
                        Text(AppL10n.t("当前会员状态", "Current Plan"))
                        Spacer()
                        Text(storeKit.isProUser ? AppL10n.t("\(storeKit.currentTier.title) (已激活)", "\(storeKit.currentTier.title) (Active)") : AppL10n.t("免费版 (未激活)", "Free Tier"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(storeKit.isProUser ? .green : .secondary)
                    }
                    
                    Button(storeKit.isProUser ? AppL10n.t("模拟切换为免费版 (未购买)", "Switch to Free Tier (Debug)") : AppL10n.t("一键模拟购买 PRO 会员 (本地解锁)", "Simulate Pro Unlock (Debug)")) {
                        storeKit.toggleDebugProStatus()
                        isWatermarkEnabled = ExportWatermarkManager.shared.isWatermarkEnabled
                        quotaManager.refreshQuota()
                        HapticFeedbackManager.shared.triggerSuccess()
                    }
                    
                    HStack {
                        Text(AppL10n.t("今日免费拼图配额", "Daily Free Quota"))
                        Spacer()
                        Text(AppL10n.t("\(quotaManager.remainingDailyFreeStitches) / \(QuotaManager.defaultDailyLimit) 次", "\(quotaManager.remainingDailyFreeStitches) / \(QuotaManager.defaultDailyLimit) left"))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    
                    Button(AppL10n.t("重置免费拼图额度为满额", "Reset Daily Quota")) {
                        quotaManager.resetQuotaForTesting()
                        HapticFeedbackManager.shared.triggerSuccess()
                    }
                }
                #endif
                
                // Privacy & Architecture
                Section(AppL10n.t("隐私与安全", "Privacy")) {
                    HStack {
                        Text(AppL10n.t("离线处理", "Offline Processing"))
                        Spacer()
                        Text(AppL10n.t("100% 本地运算", "100% On-Device"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    
                    HStack {
                        Text(AppL10n.t("数据收集", "Data Collection"))
                        Spacer()
                        Text(AppL10n.t("无任何上传", "None"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                
                // Legal Section
                Section(AppL10n.t("条款与政策", "Legal")) {
                    Link(destination: URL(string: "https://939243423.github.io/protocol__ScrollSnap/privacy.html")!) {
                        HStack {
                            Text(AppL10n.t("隐私政策", "Privacy Policy"))
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    
                    Link(destination: URL(string: "https://939243423.github.io/protocol__ScrollSnap/terms.html")!) {
                        HStack {
                            Text(AppL10n.t("用户服务协议与 EULA", "Terms of Service & EULA"))
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    
                    Link(destination: URL(string: "https://939243423.github.io/protocol__ScrollSnap/")!) {
                        HStack {
                            Text(AppL10n.t("合规与政策中心", "Legal & Compliance"))
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle(AppL10n.t("设置", "Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(AppL10n.t("完成", "Done")) {
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $isShowingProPaywall) {
                ProSubscriptionView()
            }
            .sheet(isPresented: $isShowingWhatsNew) {
                WhatsNewSheetView()
            }
            .alert(AppL10n.t("清空最近保存历史", "Clear Recent History"), isPresented: $isShowingClearRecentAlert) {
                Button(AppL10n.t("清空", "Clear"), role: .destructive) {
                    clearRecentSaves()
                }
                Button(AppL10n.t("取消", "Cancel"), role: .cancel) {}
            } message: {
                Text(AppL10n.t("清空后将从首页移除最近保存的长图快捷预览，不会影响系统相册中已保存的照片。", "This only removes quick previews from the app home screen. Photos saved in your library won't be deleted."))
            }
            .sheet(isPresented: $isShowingShareAppSheet) {
                #if canImport(UIKit)
                if let shareURL = URL(string: "https://apps.apple.com/app/id\(StoreReviewManager.appStoreAppId)") {
                    ShareSheetView(activityItems: [AppL10n.t("推荐一款好用的长截图应用 ScrollSnap：", "Check out ScrollSnap for stitching long screenshots on iPhone:"), shareURL])
                }
                #endif
            }
            .onAppear {
                calculateCacheSize()
            }
        }
    }
    
    private func calculateCacheSize() {
        Task.detached(priority: .utility) {
            let breakdown = AppCacheManager.shared.calculateCacheBreakdown()
            await MainActor.run {
                self.temporaryCacheBytes = breakdown.temporaryCacheBytes
                self.recentSavesBytes = breakdown.recentSavesBytes
            }
        }
    }
    
    private func clearTemporaryCache() {
        AppCacheManager.shared.clearTemporaryCache()
        calculateCacheSize()
        HapticFeedbackManager.shared.triggerSuccess()
    }
    
    private func clearRecentSaves() {
        AppCacheManager.shared.clearRecentSaves()
        calculateCacheSize()
        HapticFeedbackManager.shared.triggerSuccess()
        NotificationCenter.default.post(name: NSNotification.Name("RefreshCompletedStitches"), object: nil)
    }
    
    private func formatBytes(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0.0 MB" }
        if bytes < 1024 * 1024 {
            let kb = Double(bytes) / 1024.0
            return String(format: "%.1f KB", kb)
        } else {
            let mb = Double(bytes) / (1024.0 * 1024.0)
            return String(format: "%.1f MB", mb)
        }
    }
}
