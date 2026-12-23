# Stitching & Cross-Target Invariants (防回归红线)

本规则约束 `Shared/Engine/` 算法改动与跨 Target 配置修改，避免修复单类页面时破坏通用基线或引入卡死/编译问题。

## 1. 算法与匹配核心红线 (`ImageOverlapDetector.swift` / `StitchEngine.swift`)

1. **严禁破坏普通信息流基线路径**：
   - `ImageOverlapDetector.swift` 中 `[minD...maxD]` 的单行位移遍历、外层 `UnsafeBufferPointer` 访问方式与默认 NCC/阈值参数为普通长列表与聊天截图基线，修改特殊布局时不得更改通用路径的默认判定灵敏度。
   - 正常信息流/普通页面在 `baseTopChrome <= 0.19` 时应保留原有的快速退出与直接匹配逻辑，避免把单张普通滚动图误判为分屏视频。
2. **上下分屏（视频+评论/静态广告）隔离原则**：
   - 上半屏视频 + 中间静态广告/Tabs + 下半屏评论（如 B 站、YouTube、IG）属于孤立场景：只有命中分屏特征（`isSplitMedia` / `topRatio > 0.19` / 共识投票）时才启用评论区局部裁切与底栏裁剪，不得影响普通信息流和聊天模式。
   - 切片增删重排后，必须保持 `StitchEngine` 端帽归一化与 `.smartAuto` 模式语义一致，不丢弃首尾有效边界。
3. **绝不卡死进度与主线程**：
   - `StitchEngine` 与 `VideoFrameExtractor` 的所有耗时阶段必须在后台队列执行，且任何提前分支（早退、跳过弱帧、低置信度兜底）都必须正常推进并最终完成进度回调，严禁出现进度停在中间百分比（如 78%）不跳转编辑页的情况。
   - Vision OCR、头像/手机号打码识别、导出（JPEG/PNG/PDF）、前后对比合成均不得在 `@MainActor` 同步阻塞执行。

## 2. ReplayKit 与跨进程边界

- `ScrollSnapBroadcast` 常驻内存硬红线 `< 50MB`；`BroadcastFrameProcessor` 禁止跨帧保留未释放的 `CVPixelBuffer` 或全分辨率大图。
- ReplayKit 唤起插件必须使用真实 Bundle ID `com.ruohui.scrollsnap.broadcast`。
- 主应用、Widget、Broadcast 扩展三端写入/读取最近拼图历史时，统一以 `SharedStore.latestCompletedStitchURL()`（按 `contentModificationDateKey` 排序）为准。

## 3. UI、StoreKit 与工程配置约束

- 编辑器保留 4 工具栏（`调接缝` / `打码` / `标注` / `切图`）与精简顶栏，禁止添加调试 HUD（如内存 MB、分辨率标签）。
- 全项目文案必须使用 `AppL10n.t(zh, en)` 双语（或 `.xcstrings` 覆盖 `en` / `zh-Hans` / `zh-Hant`）；绝对禁止自建激活码输入框（仅允许 StoreKit `.offerCodeRedemption`）。
- 改动 `Bundle ID`、`App Group`（`group.com.ruohui.scrollsnap`）、`TARGETED_DEVICE_FAMILY`、`PrivacyInfo.xcprivacy` 时，必须同时保持 `project.yml`、`ScrollSnap.xcodeproj/project.pbxproj` 与 3 个 `.entitlements` 一致。
