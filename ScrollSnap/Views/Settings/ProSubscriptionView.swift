import SwiftUI
import StoreKit
#if canImport(UIKit)
import UIKit
#endif

public struct ProSubscriptionView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var storeKit = StoreKitManager.shared
    @StateObject private var quotaManager = QuotaManager.shared
    @State private var isPurchasing = false
    @State private var purchaseErrorMessage: String?
    @State private var selectedPlan: SubscriptionTier = .lifetimePro
    
    public init() {}
    
    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    // Hero Mascot Badge
                    VStack(spacing: 12) {
                        #if canImport(UIKit)
                        if let iconPath = Bundle.main.path(forResource: "AppIcon", ofType: "png"),
                           let uiImage = UIImage(contentsOfFile: iconPath) {
                            Image(uiImage: uiImage)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 84, height: 84)
                                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                                .shadow(color: ScrollSnapTheme.Colors.brandAccent.opacity(0.28), radius: 16, y: 8)
                        } else {
                            ZStack {
                                Circle()
                                    .fill(Color.accentColor.opacity(0.12))
                                    .frame(width: 80, height: 80)
                                Image(systemName: "checkmark.seal.fill")
                                    .symbolRenderingMode(.hierarchical)
                                    .foregroundStyle(Color.accentColor)
                                    .font(.system(size: 38))
                            }
                        }
                        #endif
                        
                        Text(heroTitleText)
                            .font(.system(.title2, design: .rounded).weight(.bold))
                        
                        Text(heroSubtitleText)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                    }
                    .padding(.top, 16)
                    
                    // Unified Perks & Status Card (Single cohesive background, zero nested boxes)
                    VStack(spacing: 16) {
                        if storeKit.isProUser {
                            HStack(spacing: 12) {
                                Image(systemName: "checkmark.seal.fill")
                                    .font(.system(size: 22, weight: .bold))
                                    .foregroundStyle(Color.accentColor)
                                
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(storeKit.currentTier == .lifetimePro ? "永久会员已激活" : "年度会员已激活")
                                        .font(.system(.subheadline, design: .rounded).weight(.bold))
                                        .foregroundStyle(.primary)
                                    Text("已解锁无限次拼接、无水印、无损 PNG 与 PDF 导出")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                
                                Spacer()
                            }
                            .padding(.horizontal, 4)
                        } else {
                            HStack(spacing: 10) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                                
                                Text("今日免费额度: 剩余 \(quotaManager.remainingDailyFreeStitches) / \(QuotaManager.defaultDailyLimit) 次")
                                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                                    .foregroundStyle(.primary)
                                
                                Spacer()
                                
                                Text("每日 00:00 自动刷新")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 4)
                        }
                        
                        Divider()
                        
                        VStack(spacing: 14) {
                            perkRow(
                                icon: "photo.on.rectangle.angled",
                                tint: .accentColor,
                                title: "无限次拼接与提取",
                                detail: "不限每日次数，随时拼接截图、录屏与网页（免费版每日 2 次）"
                            )
                            perkRow(
                                icon: "checkmark.seal",
                                tint: .accentColor,
                                title: "自动去除导出水印",
                                detail: "保存与分享长图干净无底部签名，可在设置中自由开关"
                            )
                            perkRow(
                                icon: "doc.richtext",
                                tint: .accentColor,
                                title: "无损 PNG 与 PDF 导出",
                                detail: "解锁超清无损 PNG 及多页可翻页 PDF 文档导出格式"
                            )
                            perkRow(
                                icon: "square.grid.3x3",
                                tint: .accentColor,
                                title: "完整编辑与切图工具",
                                detail: "调接缝、隐私打码、画笔标注与九宫格切图全支持"
                            )
                        }
                    }
                    .padding(ScrollSnapTheme.Spacing.lg)
                    .scrollSnapCard(radius: ScrollSnapTheme.Radius.xl)
                    
                    // Plan Selection & Purchase Action Block
                    VStack(spacing: 14) {
                        if storeKit.currentTier == .lifetimePro {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.seal.fill")
                                    .foregroundStyle(Color.accentColor)
                                Text("您已拥有永久会员资格")
                                    .font(.subheadline.bold())
                            }
                            .padding(.vertical, 8)
                        } else {
                            if storeKit.currentTier == .annualPro {
                                HStack(spacing: 8) {
                                    Image(systemName: "checkmark.seal.fill")
                                        .foregroundStyle(Color.accentColor)
                                    Text("已开通年度会员 · 全部功能已解锁")
                                        .font(.subheadline.bold())
                                }
                                .padding(.vertical, 4)
                            } else {
                                HStack(spacing: 12) {
                                    planOptionCard(
                                        tier: .annualPro,
                                        title: "年度会员",
                                        price: storeKit.annualPriceText,
                                        period: "/ 年",
                                        footnote: "按年自动续费 · 随时取消",
                                        badge: nil
                                    )
                                    
                                    planOptionCard(
                                        tier: .lifetimePro,
                                        title: "永久会员",
                                        price: storeKit.lifetimePriceText,
                                        period: "买断",
                                        footnote: "一次付费 · 永久使用",
                                        badge: "推荐"
                                    )
                                }
                            }
                            
                            Button {
                                executePurchase(for: storeKit.currentTier == .annualPro ? .lifetimePro : selectedPlan)
                            } label: {
                                HStack(spacing: 10) {
                                    if isPurchasing {
                                        ProgressView()
                                            .tint(.white)
                                            .controlSize(.small)
                                    } else {
                                        Image(systemName: "checkmark.seal.fill")
                                            .font(.body.bold())
                                    }
                                    
                                    Text(purchaseButtonTitle)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(ScrollSnapButtonStyle.heroPrimary(gradient: ScrollSnapTheme.Colors.primaryGradient))
                            .disabled(isPurchasing)
                            
                            if selectedPlan == .annualPro && storeKit.currentTier == .freeTier {
                                Text("确认订阅后将通过 Apple ID 扣款，到期前 24 小时自动续费，可在系统设置中随时取消。")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 8)
                            }
                        }
                        
                        // Restore Purchases
                        Button("恢复购买 (Restore Purchases)") {
                            Task {
                                await storeKit.restorePurchases()
                            }
                        }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        
                        #if DEBUG
                        // Developer Quick Unlock for Testing
                        Button("开发测试：模拟解锁（\(selectedPlan.title)）") {
                            storeKit.unlockLocally(tier: selectedPlan)
                            HapticFeedbackManager.shared.triggerSuccess()
                            dismiss()
                        }
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 2)
                        #endif
                        
                        // Legal Links (App Store Guideline 3.1.2 Compliance)
                        HStack(spacing: 14) {
                            Link("隐私政策", destination: URL(string: "https://939243423.github.io/protocol__ScrollSnap/privacy.html")!)
                            Text("·")
                            Link("服务条款与 EULA", destination: URL(string: "https://939243423.github.io/protocol__ScrollSnap/terms.html")!)
                        }
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 4)
                    }
                    .padding(.top, 4)
                }
                .padding(20)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("ScrollSnap Pro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
            .alert("购买提示", isPresented: Binding(
                get: { purchaseErrorMessage != nil },
                set: { if !$0 { purchaseErrorMessage = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(purchaseErrorMessage ?? "")
            }
        }
    }
    
    private func perkRow(icon: String, tint: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            LiquidGlassIconPod(
                systemName: icon,
                tint: tint,
                size: 34,
                cornerRadius: 10
            )
            
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }
    
    private var heroTitleText: String {
        switch storeKit.currentTier {
        case .lifetimePro:
            return "ScrollSnap 永久会员"
        case .annualPro:
            return "ScrollSnap 年度会员"
        case .freeTier:
            return "解锁 ScrollSnap 会员"
        }
    }
    
    private var heroSubtitleText: String {
        if storeKit.isProUser {
            return "您已解锁全部功能，享有无限制长截图拼接与无水印导出。"
        }
        return "每天免费提供 2 次拼图额度。按年仅 \(storeKit.annualPriceText)/年，或 \(storeKit.lifetimePriceText) 永久买断。"
    }
    
    private var purchaseButtonTitle: String {
        let targetTier = storeKit.currentTier == .annualPro ? .lifetimePro : selectedPlan
        switch targetTier {
        case .annualPro:
            return "开通年度会员 · \(storeKit.annualPriceText)/年"
        case .lifetimePro:
            return storeKit.currentTier == .annualPro
                ? "升级为永久买断 · \(storeKit.lifetimePriceText)"
                : "支付 \(storeKit.lifetimePriceText) 永久买断"
        case .freeTier:
            return ""
        }
    }
    
    @ViewBuilder
    private func planOptionCard(
        tier: SubscriptionTier,
        title: String,
        price: String,
        period: String,
        footnote: String,
        badge: String?
    ) -> some View {
        let isSelected = selectedPlan == tier
        Button {
            HapticFeedbackManager.shared.triggerSelection()
            selectedPlan = tier
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                    if let badge {
                        Text(badge)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(isSelected ? .white : Color.accentColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                Capsule()
                                    .fill(isSelected ? Color.accentColor : Color.accentColor.opacity(0.14))
                            )
                    }
                }
                
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(price)
                        .font(.system(.title3, design: .rounded).weight(.bold))
                        .foregroundStyle(isSelected ? Color.accentColor : .primary)
                    Text(period)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                
                Text(footnote)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: ScrollSnapTheme.Radius.lg, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.08) : Color(.secondarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: ScrollSnapTheme.Radius.lg, style: .continuous)
                    .stroke(isSelected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: isSelected ? 1.8 : 1)
            )
        }
        .buttonStyle(.plain)
    }
    
    private func executePurchase(for tier: SubscriptionTier) {
        isPurchasing = true
        Task {
            do {
                let success: Bool
                switch tier {
                case .annualPro:
                    success = try await storeKit.purchaseAnnualUnlock()
                case .lifetimePro:
                    success = try await storeKit.purchaseLifetimeUnlock()
                case .freeTier:
                    success = false
                }
                await MainActor.run {
                    self.isPurchasing = false
                    if success {
                        HapticFeedbackManager.shared.triggerSnap()
                        dismiss()
                    }
                }
            } catch {
                await MainActor.run {
                    self.isPurchasing = false
                    #if DEBUG
                    // 调试环境下内购未配置时自动兜底本地解锁，避免卡住
                    storeKit.unlockLocally(tier: tier)
                    HapticFeedbackManager.shared.triggerSnap()
                    dismiss()
                    #else
                    self.purchaseErrorMessage = "购买未完成，请重试"
                    #endif
                }
            }
        }
    }
}
