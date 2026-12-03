import Foundation
import SwiftUI

public struct WhatsNewFeature: Identifiable {
    public let id = UUID()
    public let iconName: String
    public let title: String
    public let description: String
    public let iconColor: Color
    
    public init(iconName: String, title: String, description: String, iconColor: Color) {
        self.iconName = iconName
        self.title = title
        self.description = description
        self.iconColor = iconColor
    }
}

/// Version update highlights manager.
/// Surfaces key features once per release cycle in Apple's signature "What's New" design pattern.
@MainActor
public final class WhatsNewManager: ObservableObject {
    public static let shared = WhatsNewManager()
    
    private let keyLastSeenVersion = "ScrollSnap_WhatsNew_LastSeenVersion"
    
    public var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }
    
    public var currentBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }
    
    // Key highlights for current major/minor release
    public let features: [WhatsNewFeature] = [
        WhatsNewFeature(
            iconName: "photo.stack",
            title: AppL10n.t("聊天记录智能拼接", "Smart Chat Stitching"),
            description: AppL10n.t(
                "自动识别微信等聊天页面的导航栏与输入框，保留首尾完整界面，中间对话无缝消除重复。",
                "Automatically keeps the top header and bottom input bar once while removing repeated bars in chats."
            ),
            iconColor: .accentColor
        ),
        WhatsNewFeature(
            iconName: "rectangle.split.2x1",
            title: AppL10n.t("视频评论与信息流适配", "Video & Comments Support"),
            description: AppL10n.t(
                "支持 B 站、YouTube、Ins 等上半屏视频+下半屏评论滚动布局，自动保留首屏视频并连贯拼接评论。",
                "Handles split-screen video players above scrolling comments in YouTube, Instagram, and social feeds."
            ),
            iconColor: .accentColor
        ),
        WhatsNewFeature(
            iconName: "arrow.up.and.down",
            title: AppL10n.t("拼图对比与逐张浏览", "Before/After & Seam Tuner"),
            description: AppL10n.t(
                "支持左右拖动滑块对比拼接效果，也可以像画册一样横向逐张滑动浏览原始截图。",
                "Slide to compare before and after stitching, or fine-tune any seam with ghost overlay."
            ),
            iconColor: .accentColor
        ),
        WhatsNewFeature(
            iconName: "eye.slash",
            title: AppL10n.t("一键打码与隐私保护", "One-Tap Privacy Redaction"),
            description: AppL10n.t(
                "本地自动识别手机号与头像，提供模糊、马赛克与涂黑保护隐私，全程无需联网。",
                "Detect avatars and phone numbers locally with blur, mosaic, or blackout—100% offline."
            ),
            iconColor: .accentColor
        )
    ]
    
    private init() {}
    
    /// Determines whether the What's New modal should be presented.
    public func shouldShowWhatsNew() -> Bool {
        let lastSeen = UserDefaults.standard.string(forKey: keyLastSeenVersion)
        return lastSeen != currentVersion
    }
    
    /// Marks the current version as seen so user won't be interrupted again.
    public func markCurrentVersionAsSeen() {
        UserDefaults.standard.set(currentVersion, forKey: keyLastSeenVersion)
    }
}
