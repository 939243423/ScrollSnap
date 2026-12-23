# ScrollSnap 精准代码地图 (Codebase Map)

> **定位**：AI 与开发者速查索引（按需 `StartLine~EndLine` 精准阅读，避免整文件扫描浪费上下文）。  
> **工程版本**：iOS 17.0+ (iPhone-only, `TARGETED_DEVICE_FAMILY = 1`), Swift 5.9, `MARKETING_VERSION = 1.0.0`。  
> **Target 拓扑**：`ScrollSnap` (`com.ruohui.scrollsnap`) · `ScrollSnapBroadcast` (`.broadcast`) · `ScrollSnapWidget` (`.widget`) · `Shared/` (全 Target 共享) · `Tests/ScrollSnapCoreTests/`。

---

## 1. 强绑定联动清单（改一处必同步以下文件）

| 改动类型 | 必须同步检查的文件 |
| :--- | :--- |
| **Bundle ID / Team / Signing / Target** | `project.yml` · `ScrollSnap.xcodeproj/project.pbxproj` · `ScrollSnap/Views/Home/HomeStitchView.swift` (`preferredExtension`) |
| **App Group ID** (`group.com.ruohui.scrollsnap`) | `Shared/Models/AppGroupConstants.swift` · `ScrollSnap/*.entitlements` · `ScrollSnapBroadcast/*.entitlements` · `ScrollSnapWidget/*.entitlements` |
| **内购 Product ID** (`com.scrollsnap.annual.tier1` / `.lifetime.tier1`) | `ScrollSnap/Services/StoreKitManager.swift` · `ScrollSnap/Resources/ScrollSnap.storekit` · `Shared/Models/SubscriptionTier.swift` |
| **多语言 (`en` / `zh-Hans` / `zh-Hant`)** | `Shared/Services/AppL10n.swift` (`AppL10n.t`) · `ScrollSnap/Resources/InfoPlist.xcstrings` · `ScrollSnap/Resources/Localizable.xcstrings` |
| **权限与隐私合规** | `ScrollSnap/Resources/Info.plist` · `Shared/PrivacyInfo.xcprivacy` · `docs/privacy.html` & `docs/terms.html` |
| **商店 App ID** | `ScrollSnap/Services/StoreReviewManager.swift` (`appStoreAppId`) |

---

## 2. 核心算法与跨进程引擎 (`Shared/`)

| 文件 (行数) | 核心类型 / 入口 | 关键分区与阅读定位 |
| :--- | :--- | :--- |
| `Shared/Engine/ImageOverlapDetector.swift` (~1813) | `ImageOverlapDetector`, `ImageBuffer2D`, `OverlapMatchResult`, `ScrollZoneDetectionResult` | `L116` 列指纹结构 · `L170` 灰度降采样 · `L245` 静态栏隔离 · `L435` 全局位移搜索（`L505` 单行指针扫描 / `L641` 分屏视频门控）· `L899` 1px 精调 · `L1122` 重叠入口 · `L1321` 场景检测入口 · `L1569` 接缝寻优 |
| `Shared/Engine/StitchEngine.swift` (~696) | `StitchEngine`, `StitchError` | `L20` `stitchSlices(...)` 主编排 · `L90` ReplayKit 过渡帧过滤 · `L391` 图像加载 · `L413` `recomputeOverlap` / 切片重排重算 · `L554` 关键帧去重 |
| `Shared/Engine/FloatingChromeRemover.swift` (~81) | `FloatingChromeRemover`, `StaticChromeResult` | 固定顶/底栏像素行差检测 |
| `Shared/Engine/VideoFrameExtractor.swift` (~515) | `VideoFrameExtractor` | `L15` `extractFrames(...)` 录屏抽帧 · `L254` 多列空间指纹 · `L354` `estimateVerticalShift` · `L487` 静止帧判定 |
| `Shared/Engine/TiledImageRenderer.swift` (~963) | `TiledImageRenderer`, `ExportFormat`, `SliceCanvasLayout` | 超长图分块布局计算、JPEG/PNG/多页 PDF 离屏流式渲染、免费版水印叠加 |
| `Shared/Engine/ImageSlicer.swift` (~144) | `ImageSlicer` | 社交九宫格/分块切图逻辑 |
| `Shared/Engine/MovieSubtitleStitcher.swift` (~106) | `MovieSubtitleStitcher` | 电影台词拼接（首图完整 + 后续截取底部字幕） |
| `Shared/Services/SharedStore.swift` (~202) | `SharedStore` | App Group 目录管理 (`active_session` / `sessions` / `completed_stitches`)、`latestCompletedStitchURL()`、Widget 刷新防抖 |
| `Shared/Services/AppCacheManager.swift` (~163) | `AppCacheManager` | 临时缓存清理与磁盘占用统计 |
| `Shared/Services/SliceImageCache.swift` (~87) | `SliceImageCache` | 编辑器切片内存 LRU 缓存 |
| `Shared/Services/CrossProcessNotifier.swift` (~49) | `CrossProcessNotifier` | Darwin Notification 跨进程通知 |
| `Shared/Services/ExifDateParser.swift` (~76) | `ExifDateParser` | EXIF 时间解析与连续截屏排序 |
| `Shared/Services/AppL10n.swift` (~17) | `AppL10n` | `AppL10n.t(zh, en)` 运行时语言判定 |
| `Shared/Services/HapticFeedbackManager.swift` (~78) | `HapticFeedbackManager` | 触觉反馈分级调度（内部使用 `systemUptime` 节流） |
| `Shared/Intents/StitchActionIntents.swift` (~188) | App Intents 动作 | 操作按钮 / 轻点背面快捷指令（`QuickStitchRecentScreenshotsIntent` 等） |
| `Shared/Models/*` | `StitchSession`, `StitchItem`, `RedactionStroke`, `AnnotationItem`, `DeviceFrameStyles`, `SubscriptionTier`, `StitchActivityAttributes`, `AppGroupConstants` | 会话状态、序列化结构、会员档位、App Group 常量 |
| `Shared/Views/*` | `LiquidGlassStyle.swift`, `ScrollSnapTheme.swift`, `Stage3DCoverFlowView.swift` | 主题 Token、卡片样式、共享视觉组件 |

---

## 3. 扩展进程 (`ScrollSnapBroadcast/` & `ScrollSnapWidget/`)

| 文件 (行数) | 核心类型 | 职责 |
| :--- | :--- | :--- |
| `ScrollSnapBroadcast/SampleHandler.swift` (~29) | `SampleHandler` | ReplayKit `RPBroadcastSampleHandler` 回调，转发帧至处理器 |
| `ScrollSnapBroadcast/BroadcastFrameProcessor.swift` (~206) | `BroadcastFrameProcessor` | 控制 50MB 内存红线、帧差降采样与 JPEG 切片写入 `active_session` |
| `ScrollSnapWidget/StitchActivityWidget.swift` (~135) | `StitchActivityWidget` | 灵动岛与锁屏 Live Activity |
| `ScrollSnapWidget/RecentStitchWidget.swift` (~117) | `RecentStitchWidget` | 桌面最近拼接组件（读 `SharedStore.latestCompletedStitchURL()`） |
| `ScrollSnapWidget/ScrollSnapWidgetBundle.swift` (~12) | `ScrollSnapWidgetBundle` | WidgetKit 入口 |

---

## 4. 主应用业务服务与界面 (`ScrollSnap/`)

### 服务层 (`ScrollSnap/Services/`)
- `StoreKitManager.swift` (~234)：StoreKit 2 购买、恢复购买、`refreshAfterOfferCodeRedemption()`、年费管理、Debug 测试开关。
- `QuotaManager.swift` (~78)：每日 2 次免费配额计数与日切重置。
- `ExportWatermarkManager.swift` (~87)：免费/Pro 水印开关。
- `StoreReviewManager.swift` (~149)：Aha 时刻评分弹窗（45 天冷却）+ 问题反馈邮件模板。
- `PhotoLibraryObserver.swift` (~96)：5 分钟内连续系统截屏监听与提取。
- `PrivacySanitizer.swift` (~119)：Vision 人脸/头像检测与手机号正则脱敏坐标生成。
- `TextExtractor.swift` (~69)：Vision 离线 OCR 提取文字。
- `WhatsNewManager.swift` (~87) / `SoundEffectManager.swift` (~58)：版本特性提醒 / 棘轮与快门音效。

### 视图层 (`ScrollSnap/Views/`)
| 文件 (行数) | 核心分区与阅读定位 |
| :--- | :--- |
| `ScrollSnapApp.swift` (~42) | 根入口，监听跨进程通知与 StoreKit |
| `Home/HomeStitchView.swift` (~1980) | `L32` 主视图 & 状态 · `L261` 子视图（相册/视频/网页入口、最近保存网格）· `L900` 动作（选图、选视频、后台任务保活 `BackgroundTaskToken`、`stitchRecentAssets`、`stitchVideoAsset`）· `L1636` 录屏 Picker 与指引 Sheet |
| `StitchEditor/StitchEditorView.swift` (~2378) | `L7` 工具枚举 · `L32` 主视图 & 顶栏 · `L328` 浮层 HUD · `L483` 长图画布 · `L716` 接缝线 · `L797` 重影叠加 · `L876` 标注绘制 · `L1252` 接缝范围 · `L1266` 底部控制栏（4 工具）· `L1785` 保存/复制/OCR/导出动作（后台线程渲染）· `L2299` ShareSheet / TextExtractorSheet |
| `StitchEditor/TactileSeamDialView.swift` (~619) | 调接缝滑轮与切顶底栏面板 |
| `StitchEditor/BeforeAfterComparisonView.swift` (~323) | 滑动对比帘幕 & 逐张原图浏览 |
| `StitchEditor/LiquidBrushRedactionView.swift` (~285) | 打码笔刷（马赛克/模糊/涂黑）与自动打码控制条 |
| `StitchEditor/SliceManagerSheet.swift` (~225) | 切片排序、删除及端点裁切归一化 |
| `StitchEditor/CanvasMinimapView.swift` (~193) / `InteractiveLoupeView.swift` (~104) / `SocialGridStageView.swift` (~133) | 缩略雷达、光学放大镜、切九宫格展台 |
| `WebCapture/WebCaptureView.swift` (~633) | 内置 `WKWebView` 自动滚动截屏与 PDF/长图后台渲染 |
| `Settings/ProSubscriptionView.swift` (~450) | 付费墙、`¥3/年` 与 `¥18 永久`、恢复购买、优惠码兑换、隐私/EULA 链接 |
| `Settings/SettingsView.swift` (~420) | 设置页（水印、音效、缓存清理、好评反馈、会员入口） |
| `WhatsNew/WhatsNewSheetView.swift` (~98) | 新版本特性弹窗 |

---

## 5. 测试 (`Tests/`)

- `Tests/ScrollSnapCoreTests/ScrollSnapCoreTests.swift` (~1333 行，通过 `Package.swift` 的 `ScrollSnapCore` Target 覆盖模型、布局、去重阈值、单行像素匹配、B 站/YouTube/IG 分屏场景及端帽归一化单测)。
