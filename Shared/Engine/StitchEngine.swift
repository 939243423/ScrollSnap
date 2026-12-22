import Foundation
import CoreGraphics
#if canImport(UIKit)
import UIKit
#endif

public final class StitchEngine {
    public static let shared = StitchEngine()
    
    private let processingQueue = DispatchQueue(
        label: "com.scrollsnap.stitching.engine",
        qos: .userInitiated
    )
    
    private init() {
        // Concurrency safety: Zero synchronous singleton calls in init()
    }
    
    /// Aligns an array of slice file paths into an assembled StitchSession
    public func stitchSlices(
        fileRelativePaths: [String],
        source: StitchCaptureSource = .photoLibrary,
        presetMode: StitchPresetMode = .smartAuto,
        sourceAssetIdentifiers: [String] = [],
        onProgress: (@Sendable (Double, String) -> Void)? = nil
    ) async throws -> StitchSession {
        return try await withCheckedThrowingContinuation { continuation in
            processingQueue.async {
                guard !fileRelativePaths.isEmpty else {
                    continuation.resume(throwing: StitchError.emptySlices)
                    return
                }
                
                var loadedSlices: [(path: String, image: CGImage)] = []
                let inputCount = fileRelativePaths.count
                for (loadIdx, path) in fileRelativePaths.enumerated() {
                    autoreleasepool {
                        guard let fileURL = SharedStore.shared.resolveFileURL(relativePath: path),
                              let sourceData = try? Data(contentsOf: fileURL),
                              let uiImage = UIImage(data: sourceData) else {
                            return
                        }
                        #if canImport(UIKit)
                        let fixedCGImage: CGImage?
                        if uiImage.imageOrientation == .up, let cg = uiImage.cgImage {
                            fixedCGImage = cg
                        } else {
                            let format = UIGraphicsImageRendererFormat.default()
                            format.scale = 1.0
                            let renderer = UIGraphicsImageRenderer(size: uiImage.size, format: format)
                            let normalized = renderer.image { _ in
                                uiImage.draw(in: CGRect(origin: .zero, size: uiImage.size))
                            }
                            fixedCGImage = normalized.cgImage
                        }
                        #else
                        let fixedCGImage = uiImage.cgImage
                        #endif
                        if let cg = fixedCGImage {
                            loadedSlices.append((path: path, image: cg))
                        }
                    }
                    let loadRatio = Double(loadIdx + 1) / Double(inputCount)
                    onProgress?(0.02 + 0.22 * loadRatio, AppL10n.t("正在读取截图 (\(loadIdx + 1)/\(inputCount))...", "Loading screenshots (\(loadIdx + 1)/\(inputCount))..."))
                }
                
                guard !loadedSlices.isEmpty else {
                    continuation.resume(throwing: StitchError.emptySlices)
                    return
                }
                
                // Cache 480px grayscale buffers & 32-column fingerprints once per slice so trimming,
                // sequence ordering, frame deduplication, and final alignment share computed features.
                var analysisCache: [String: PreparedSliceAnalysis] = [:]
                let getPrepared: ((path: String, image: CGImage)) -> PreparedSliceAnalysis? = { slice in
                    if let cached = analysisCache[slice.path] {
                        return cached
                    }
                    guard let prepared = ImageOverlapDetector.prepareAnalysis(for: slice.image) else {
                        return nil
                    }
                    analysisCache[slice.path] = prepared
                    return prepared
                }
                
                if presetMode != .movieSubtitles && presetMode != .horizontalCompare {
                    onProgress?(0.28, AppL10n.t("正在识别固定导航栏与排列顺序...", "Analyzing layout and order..."))
                }
                
                // Trim leading ReplayKit app-switch / Control Center transition frames before stitching
                if source == .replayKitBroadcast && (presetMode != .movieSubtitles && presetMode != .horizontalCompare) {
                    loadedSlices = Self.trimLeadingTransitionFrames(slices: loadedSlices, preparedLookup: getPrepared)
                }
                
                // Intelligent Bidirectional Sequence Detection:
                // If user selected slices in reverse order (e.g. from newest to oldest in PhotosPicker),
                // evaluate forward vs reverse coarse correlation across multiple adjacent slice pairs to reach consensus.
                if loadedSlices.count >= 2 && (presetMode != .movieSubtitles && presetMode != .horizontalCompare) {
                    let pairsToTest = min(loadedSlices.count - 1, 3)
                    var forwardScore: Double = 0.0
                    var reverseScore: Double = 0.0
                    var forwardVotes: Int = 0
                    var reverseVotes: Int = 0
                    
                    for p in 0..<pairsToTest {
                        let sliceA = loadedSlices[p]
                        let sliceB = loadedSlices[p + 1]
                        let fwd: (offset: CGFloat, confidence: Double)
                        let rev: (offset: CGFloat, confidence: Double)
                        if let prepA = getPrepared(sliceA), let prepB = getPrepared(sliceB) {
                            let cFwd = ImageOverlapDetector.estimateCoarseOverlap(top: prepA, bottom: prepB)
                            let cRev = ImageOverlapDetector.estimateCoarseOverlap(top: prepB, bottom: prepA)
                            fwd = (cFwd.offset, cFwd.confidence)
                            rev = (cRev.offset, cRev.confidence)
                        } else {
                            let f = ImageOverlapDetector.findOverlap(topSlice: sliceA.image, bottomSlice: sliceB.image)
                            let r = ImageOverlapDetector.findOverlap(topSlice: sliceB.image, bottomSlice: sliceA.image)
                            fwd = (f.offset, f.confidence)
                            rev = (r.offset, r.confidence)
                        }
                        
                        forwardScore += fwd.confidence
                        reverseScore += rev.confidence
                        
                        if fwd.confidence > rev.confidence + 0.15 && fwd.confidence >= 0.40 {
                            forwardVotes += 1
                        } else if rev.confidence > fwd.confidence + 0.15 && rev.confidence >= 0.40 {
                            reverseVotes += 1
                        }
                    }
                    
                    let shouldReverse: Bool
                    if reverseVotes > forwardVotes && reverseScore > forwardScore {
                        shouldReverse = true
                    } else if reverseScore > forwardScore + (Double(pairsToTest) * 0.22) && reverseScore > Double(pairsToTest) * 0.35 {
                        shouldReverse = true
                    } else {
                        shouldReverse = false
                    }
                    
                    if shouldReverse {
                        loadedSlices.reverse()
                    }
                }
                
                // Adaptive Keyframe Selection & Deduplication Pass:
                // Only for screen recordings (replayKitBroadcast), filter out completely stationary duplicate pause frames.
                // Never discard user-selected manual screenshots from photo library!
                if source == .replayKitBroadcast && (presetMode != .movieSubtitles && presetMode != .horizontalCompare) {
                    onProgress?(0.36, AppL10n.t("正在过滤重复静止画面...", "Filtering duplicate frames..."))
                    loadedSlices = Self.filterRedundantFrames(slices: loadedSlices, preparedLookup: getPrepared) { ratio in
                        onProgress?(0.36 + 0.07 * ratio, AppL10n.t("正在过滤重复静止画面...", "Filtering duplicate frames..."))
                    }
                }
                
                // Session Persistence Isolation:
                // Copies slices to a permanent sessions/<sessionId>/ directory so that resetting active_session
                // in the broadcast extension does not invalidate or blank the active editor canvas.
                let sessionId = UUID()
                let persistedPaths = SharedStore.shared.persistSessionSlices(
                    fromRelativePaths: loadedSlices.map(\.path),
                    sessionId: sessionId
                )
                
                // Adaptive Scroll Zone Analysis:
                // Evaluates distributed slice pairs to achieve consensus on fixed and scrolling zones
                var detectedTopBar: CGFloat = 0
                var detectedBottomBar: CGFloat = 0
                var isSplitScreenMedia: Bool = false
                var isChatAppDetected: Bool = false
                var isCardFeedDetected: Bool = false
                var isWebArticleDetected: Bool = false
                var detectedScenario: AppLayoutScenario = .generalScroll
                
                if loadedSlices.count >= 2 && (presetMode != .movieSubtitles && presetMode != .horizontalCompare) {
                    let probeSampleIndices = Self.distributedSampleIndices(count: loadedSlices.count)
                    let sampledSlices = probeSampleIndices.map { loadedSlices[$0] }
                    let preparedSamples = sampledSlices.compactMap { getPrepared($0) }
                    let consensusZone: ScrollZoneDetectionResult
                    if preparedSamples.count >= 2 {
                        consensusZone = ImageOverlapDetector.detectConsensusScrollZone(preparedSlices: preparedSamples)
                    } else {
                        consensusZone = ImageOverlapDetector.detectConsensusScrollZone(slices: sampledSlices.map(\.image))
                    }
                    detectedTopBar = consensusZone.topAnchorHeight
                    detectedBottomBar = consensusZone.bottomAnchorHeight
                    isSplitScreenMedia = consensusZone.isSplitScreenMedia
                    isChatAppDetected = consensusZone.isChatAppDetected
                    isCardFeedDetected = consensusZone.isCardFeedDetected
                    isWebArticleDetected = consensusZone.isWebArticleDetected
                    detectedScenario = consensusZone.scenario
                }
                
                onProgress?(0.44, AppL10n.t("正在计算高清接缝对齐...", "Aligning seams..."))
                
                let effectiveScenario: AppLayoutScenario
                if presetMode == .smartAuto {
                    effectiveScenario = detectedScenario
                } else {
                    effectiveScenario = presetMode.correspondingScenario
                }
                
                // Scenario-adaptive fallback safety insets:
                // - Explicit .chatRecord mode or genuine .chatApp detection enforces WeChat nav/input bar safety floors when under-detected.
                // - In .smartAuto with .webArticle, preserve the dynamically detected compact browser bars instead of over-cropping with 240/160.
                if presetMode == .chatRecord || effectiveScenario == .chatApp {
                    if let firstImage = loadedSlices.first?.image {
                        let h = CGFloat(firstImage.height)
                        let chatTopFallback = min(h * 0.115, 294.0)
                        let chatBottomFallback = min(h * 0.105, 270.0)
                        detectedTopBar = max(detectedTopBar, chatTopFallback)
                        detectedBottomBar = max(detectedBottomBar, chatBottomFallback)
                    }
                } else if presetMode == .webArticle {
                    if let firstImage = loadedSlices.first?.image {
                        let h = CGFloat(firstImage.height)
                        if detectedTopBar < 20 {
                            detectedTopBar = min(h * 0.10, 240.0)
                        }
                        if detectedBottomBar < 20 {
                            detectedBottomBar = min(h * 0.07, 160.0)
                        }
                    }
                }
                
                var items: [StitchItem] = []
                let totalCount = loadedSlices.count
                
                for (index, slice) in loadedSlices.enumerated() {
                    let cgImage = slice.image
                    let persistentPath = index < persistedPaths.count ? persistedPaths[index] : slice.path
                    let width = CGFloat(cgImage.width)
                    let height = CGFloat(cgImage.height)
                    
                    var topCrop: CGFloat = 0
                    var bottomCrop: CGFloat = 0
                    
                    switch presetMode {
                    case .chatRecord, .smartAuto:
                        // First slice keeps top nav/video player; last slice keeps bottom input bar
                        if index == 0 {
                            topCrop = 0
                            bottomCrop = totalCount > 1 ? detectedBottomBar : 0
                        } else if index == totalCount - 1 {
                            topCrop = detectedTopBar
                            bottomCrop = 0
                        } else {
                            topCrop = detectedTopBar
                            bottomCrop = detectedBottomBar
                        }
                    case .webArticle:
                        if index == 0 {
                            topCrop = 0
                            bottomCrop = totalCount > 1 ? detectedBottomBar : 0
                        } else if index == totalCount - 1 {
                            topCrop = detectedTopBar
                            bottomCrop = 0
                        } else {
                            topCrop = detectedTopBar
                            bottomCrop = detectedBottomBar
                        }
                    case .continuousFeed:
                        if isSplitScreenMedia {
                            // In split-screen media apps (e.g. Xiaohongshu video notes), automatically deduplicate
                            // the upper video player and bottom input bar even in continuous mode to avoid repeating the video
                            if index == 0 {
                                topCrop = 0
                                bottomCrop = totalCount > 1 ? detectedBottomBar : 0
                            } else if index == totalCount - 1 {
                                topCrop = detectedTopBar
                                bottomCrop = 0
                            } else {
                                topCrop = detectedTopBar
                                bottomCrop = detectedBottomBar
                            }
                        } else {
                            topCrop = 0
                            bottomCrop = 0
                        }
                    case .movieSubtitles:
                        // Movie subtitles: slice 0 retains 100% full frame; slices 1..N retain bottom 18% subtitle bar
                        if index == 0 {
                            topCrop = 0
                            bottomCrop = 0
                        } else {
                            topCrop = height * 0.82
                            bottomCrop = 0
                        }
                    case .horizontalCompare:
                        topCrop = 0
                        bottomCrop = 0
                    }
                    
                    var overlapOffset: CGFloat = 0
                    var seamLineY: CGFloat = 0
                    var matchConfidence: Double = 1.0
                    
                    if index > 0 {
                        if presetMode == .movieSubtitles || presetMode == .horizontalCompare {
                            overlapOffset = 0
                            seamLineY = 0
                            matchConfidence = 1.0
                        } else {
                            let prevImage = loadedSlices[index - 1].image
                            let prevItem = items[index - 1]
                            
                            // Multi-Slice Velocity Continuity Prior:
                            // If preceding slice had a confident match, compute its implied scroll displacement
                            // to break periodic aliasing ties on repetitive feed cards or button rows.
                            var expectedDisplacement: CGFloat? = nil
                            if index >= 2 && prevItem.confidence > 0.60 && prevItem.calculatedOverlapWithPrevious > 20 {
                                let prevPrevItem = items[index - 2]
                                let prevDisplacement = prevPrevItem.originalHeight - prevPrevItem.bottomCropInset - prevItem.topCropInset - prevItem.calculatedOverlapWithPrevious
                                if prevDisplacement > 40 {
                                    expectedDisplacement = prevDisplacement
                                }
                            }
                            
                            let match: OverlapMatchResult
                            if let prevPrepared = getPrepared(loadedSlices[index - 1]),
                               let currPrepared = getPrepared(slice) {
                                match = ImageOverlapDetector.findOverlap(
                                    topPrepared: prevPrepared,
                                    bottomPrepared: currPrepared,
                                    topSliceTopCrop: prevItem.topCropInset,
                                    topSliceBottomCrop: prevItem.bottomCropInset,
                                    bottomSliceTopCrop: topCrop,
                                    bottomSliceBottomCrop: bottomCrop,
                                    expectedDisplacement: expectedDisplacement,
                                    scenario: effectiveScenario
                                )
                            } else {
                                match = ImageOverlapDetector.findOverlap(
                                    topSlice: prevImage,
                                    bottomSlice: cgImage,
                                    topSliceTopCrop: prevItem.topCropInset,
                                    topSliceBottomCrop: prevItem.bottomCropInset,
                                    bottomSliceTopCrop: topCrop,
                                    bottomSliceBottomCrop: bottomCrop,
                                    expectedDisplacement: expectedDisplacement,
                                    scenario: effectiveScenario
                                )
                            }
                            overlapOffset = match.offset
                            seamLineY = match.optimalSeamY
                            matchConfidence = match.confidence
                        }
                        let seamDenom = max(1, totalCount - 1)
                        let seamRatio = Double(index) / Double(seamDenom)
                        onProgress?(0.45 + 0.50 * seamRatio, AppL10n.t("正在对齐接缝 (\(index)/\(seamDenom))...", "Aligning seam \(index) of \(seamDenom)..."))
                    }
                    
                    let detectedRedactions: [RedactionRegion] = []
                    
                    let item = StitchItem(
                        id: UUID(),
                        relativeFilePath: persistentPath,
                        originalWidth: width,
                        originalHeight: height,
                        topCropInset: topCrop,
                        bottomCropInset: bottomCrop,
                        calculatedOverlapWithPrevious: overlapOffset,
                        manualOffsetAdjustment: 0,
                        optimalSeamLineY: seamLineY,
                        matchConfidence: matchConfidence,
                        redactions: detectedRedactions,
                        timestamp: Date()
                    )
                    items.append(item)
                }
                
                onProgress?(1.0, AppL10n.t("拼接完成", "Done"))
                let session = StitchSession(
                    id: sessionId,
                    createdAt: Date(),
                    source: source,
                    presetMode: presetMode,
                    slices: items,
                    title: "Stitched_\(Int(Date().timeIntervalSince1970))",
                    deviceScreenWidth: items.first?.originalWidth ?? 393,
                    deviceScreenScale: 3.0,
                    hasAppliedDeviceFrame: false,
                    sourceAssetIdentifiers: sourceAssetIdentifiers
                )
                
                continuation.resume(returning: session)
            }
        }
    }
    
    // MARK: - Image Loading Utility
    
    private static func loadCGImage(fromRelativePath path: String) -> CGImage? {
        guard let fileURL = SharedStore.shared.resolveFileURL(relativePath: path) else { return nil }
        #if canImport(UIKit)
        guard let uiImage = UIImage(contentsOfFile: fileURL.path) else { return nil }
        if uiImage.imageOrientation == .up, let cg = uiImage.cgImage {
            return cg
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: uiImage.size, format: format)
        let normalized = renderer.image { _ in
            uiImage.draw(in: CGRect(origin: .zero, size: uiImage.size))
        }
        return normalized.cgImage
        #else
        return nil
        #endif
    }
    
    // MARK: - Interactive Recomputation & Slice Management
    
    /// Normalizes top/bottom bar crops after slices are reordered or deleted so a promoted middle slice loses
    /// its top crop at index 0, a demoted former first/last slice inherits sibling crops, and the final slice keeps its footer.
    public static func normalizeEndCapsAfterOrderChange(in session: inout StitchSession) {
        let count = session.slices.count
        guard count > 0 else { return }
        
        if session.presetMode == .continuousFeed || session.presetMode == .horizontalCompare {
            for i in 0..<count {
                session.slices[i].topCropInset = 0
                session.slices[i].bottomCropInset = 0
            }
            return
        }
        
        let refTop = session.slices.map(\.topCropInset).filter { $0 > 0 }.sorted().first
            ?? (session.presetMode == .webArticle ? 240.0 : 0.0)
        let refBottom = session.slices.map(\.bottomCropInset).filter { $0 > 0 }.sorted().first
            ?? (session.presetMode == .webArticle ? 160.0 : 0.0)
        
        for i in 0..<count {
            session.slices[i].topCropInset = (i == 0) ? 0 : (session.slices[i].topCropInset > 0 ? session.slices[i].topCropInset : refTop)
            session.slices[i].bottomCropInset = (i == count - 1) ? 0 : (session.slices[i].bottomCropInset > 0 ? session.slices[i].bottomCropInset : refBottom)
        }
    }
    
    /// Re-runs adaptive scroll zone detection (chat vs web vs split-media vs feed) for `.smartAuto` mode
    /// and re-aligns all adjacent seams without resetting to hardcoded fallback presets.
    public static func reapplySmartAuto(in session: inout StitchSession) {
        let count = session.slices.count
        guard count >= 2 else { return }
        
        let sampleIndices = distributedSampleIndices(count: count)
        var preparedSamples: [PreparedSliceAnalysis] = []
        for idx in sampleIndices {
            if let img = loadCGImage(fromRelativePath: session.slices[idx].relativeFilePath),
               let prep = ImageOverlapDetector.prepareAnalysis(for: img) {
                preparedSamples.append(prep)
            }
        }
        
        guard preparedSamples.count >= 2 else {
            recomputeSlices(in: &session)
            return
        }
        
        let zone = ImageOverlapDetector.detectConsensusScrollZone(preparedSlices: preparedSamples)
        var detectedTop = zone.topAnchorHeight
        var detectedBottom = zone.bottomAnchorHeight
        if zone.scenario == .chatApp, let firstH = session.slices.first?.originalHeight {
            detectedTop = max(detectedTop, min(firstH * 0.115, 294.0))
            detectedBottom = max(detectedBottom, min(firstH * 0.105, 270.0))
        }
        
        for i in 0..<count {
            session.slices[i].topCropInset = (i == 0) ? 0 : detectedTop
            session.slices[i].bottomCropInset = (i == count - 1) ? 0 : detectedBottom
        }
        
        for index in 0..<count {
            if index == 0 {
                session.slices[0].calculatedOverlapWithPrevious = 0
                session.slices[0].manualOffsetAdjustment = 0
                session.slices[0].optimalSeamLineY = 0
                session.slices[0].matchConfidence = 1.0
                continue
            }
            let prev = session.slices[index - 1]
            var cur = session.slices[index]
            recalculateSingleSeam(topSliceItem: prev, bottomSliceItem: &cur, scenario: zone.scenario)
            session.slices[index] = cur
        }
    }
    
    /// Recomputes overlaps for all adjacent slices in a session after slices were added, removed, or reordered.
    /// Preserves existing crop insets if present.
    public static func recomputeSlices(in session: inout StitchSession) {
        let totalCount = session.slices.count
        guard totalCount >= 1 else { return }
        
        let scenario = session.presetMode.correspondingScenario
        
        for index in 0..<totalCount {
            if index == 0 {
                session.slices[0].calculatedOverlapWithPrevious = 0
                session.slices[0].manualOffsetAdjustment = 0
                session.slices[0].optimalSeamLineY = 0
                session.slices[0].matchConfidence = 1.0
                session.slices[0].topCropInset = 0
                continue
            }
            
            let prevSlice = session.slices[index - 1]
            var currentSlice = session.slices[index]
            
            recalculateSingleSeam(
                topSliceItem: prevSlice,
                bottomSliceItem: &currentSlice,
                scenario: scenario
            )
            
            session.slices[index] = currentSlice
        }
    }
    
    /// Recalculates overlap detection for a single seam between two adjacent slices.
    public static func recalculateSingleSeam(
        topSliceItem: StitchItem,
        bottomSliceItem: inout StitchItem,
        scenario: AppLayoutScenario = .generalScroll
    ) {
        guard let topImage = loadCGImage(fromRelativePath: topSliceItem.relativeFilePath),
              let botImage = loadCGImage(fromRelativePath: bottomSliceItem.relativeFilePath) else {
            return
        }
        
        let match = ImageOverlapDetector.findOverlap(
            topSlice: topImage,
            bottomSlice: botImage,
            topSliceTopCrop: topSliceItem.topCropInset,
            topSliceBottomCrop: topSliceItem.bottomCropInset,
            bottomSliceTopCrop: bottomSliceItem.topCropInset,
            bottomSliceBottomCrop: bottomSliceItem.bottomCropInset,
            scenario: scenario
        )
        
        bottomSliceItem.calculatedOverlapWithPrevious = match.offset
        bottomSliceItem.optimalSeamLineY = match.optimalSeamY
        bottomSliceItem.matchConfidence = match.confidence
        bottomSliceItem.manualOffsetAdjustment = 0
    }
    
    /// Forces a seam to directly connect with zero overlap (for non-overlapping consecutive captures)
    public static func directAppendSeam(bottomSliceItem: inout StitchItem) {
        bottomSliceItem.calculatedOverlapWithPrevious = 0
        bottomSliceItem.manualOffsetAdjustment = 0
        bottomSliceItem.optimalSeamLineY = 0
        bottomSliceItem.matchConfidence = 1.0
    }
    
    // MARK: - Keyframe Selection & Deduplication
    
    /// Drops up to 3 leading unrelated transition frames (e.g. Control Center / Home Screen captured right after ReplayKit countdown)
    /// when they exhibit zero overlap with the subsequent screen, before a coherent overlapping scroll run begins.
    public static func trimLeadingTransitionFrames(
        slices: [(path: String, image: CGImage)]
    ) -> [(path: String, image: CGImage)] {
        return trimLeadingTransitionFrames(slices: slices) { slice in
            ImageOverlapDetector.prepareAnalysis(for: slice.image)
        }
    }
    
    static func trimLeadingTransitionFrames(
        slices: [(path: String, image: CGImage)],
        preparedLookup: ((path: String, image: CGImage)) -> PreparedSliceAnalysis?
    ) -> [(path: String, image: CGImage)] {
        guard slices.count >= 4 else { return slices }
        
        let maxTrim = min(3, slices.count - 2)
        for startIdx in 0..<maxTrim {
            let pairConfidence: Double
            let pairOverlap: CGFloat
            if let prepA = preparedLookup(slices[startIdx]),
               let prepB = preparedLookup(slices[startIdx + 1]) {
                let fwd = ImageOverlapDetector.estimateCoarseOverlap(top: prepA, bottom: prepB)
                let rev = ImageOverlapDetector.estimateCoarseOverlap(top: prepB, bottom: prepA)
                pairConfidence = max(fwd.confidence, rev.confidence)
                pairOverlap = max(fwd.offset, rev.offset)
            } else {
                let fwd = ImageOverlapDetector.findOverlap(topSlice: slices[startIdx].image, bottomSlice: slices[startIdx + 1].image)
                let rev = ImageOverlapDetector.findOverlap(topSlice: slices[startIdx + 1].image, bottomSlice: slices[startIdx].image)
                pairConfidence = max(fwd.confidence, rev.confidence)
                pairOverlap = max(fwd.offset, rev.offset)
            }
            
            if pairConfidence >= 0.40 && pairOverlap > 10 {
                return startIdx > 0 ? Array(slices.dropFirst(startIdx)) : slices
            }
            // If current leading pair is unrelated (< 0.30), continue checking if the next pair forms a valid overlap;
            // stop early if even pairConfidence is borderline (0.30..<0.40) so normal fast scrolls aren't trimmed.
            if pairConfidence >= 0.30 {
                return slices
            }
        }
        
        return slices
    }
    
    /// Filters out completely redundant stationary duplicate frames from screen recordings (e.g. pauses during scrolling)
    /// Never discards normal moving frames.
    public static func filterRedundantFrames(
        slices: [(path: String, image: CGImage)]
    ) -> [(path: String, image: CGImage)] {
        var cache: [String: PreparedSliceAnalysis] = [:]
        return filterRedundantFrames(slices: slices) { slice in
            if let cached = cache[slice.path] { return cached }
            guard let prep = ImageOverlapDetector.prepareAnalysis(for: slice.image) else { return nil }
            cache[slice.path] = prep
            return prep
        }
    }
    
    static func filterRedundantFrames(
        slices: [(path: String, image: CGImage)],
        preparedLookup: ((path: String, image: CGImage)) -> PreparedSliceAnalysis?,
        onStepProgress: ((Double) -> Void)? = nil
    ) -> [(path: String, image: CGImage)] {
        guard slices.count >= 3 else { return slices }
        
        let sampleIndices = distributedSampleIndices(count: slices.count)
        let sampled = sampleIndices.map { slices[$0] }
        let preparedSamples = sampled.compactMap { preparedLookup($0) }
        let consensusZone = preparedSamples.count >= 2
            ? ImageOverlapDetector.detectConsensusScrollZone(preparedSlices: preparedSamples)
            : ImageOverlapDetector.detectConsensusScrollZone(slices: sampled.map(\.image))
        let topCrop = consensusZone.topAnchorHeight
        let bottomCrop = consensusZone.bottomAnchorHeight
        
        var selected: [(path: String, image: CGImage)] = []
        var currentCandidate = slices[0]
        selected.append(currentCandidate)
        let denom = max(1, slices.count - 1)
        
        for i in 1..<slices.count {
            let nextSlice = slices[i]
            let h = CGFloat(currentCandidate.image.height)
            
            // Fast single-pass displacement check using consensus crop bounds instead of repeating full chrome + split search
            let displacement: CGFloat
            let confidence: Double
            if let prepA = preparedLookup(currentCandidate),
               let prepB = preparedLookup(nextSlice) {
                let fast = ImageOverlapDetector.estimateActiveDisplacement(
                    topPrepared: prepA,
                    bottomPrepared: prepB,
                    topChromePx: topCrop,
                    bottomChromePx: bottomCrop
                )
                displacement = fast.displacementPx
                confidence = fast.confidence
            } else {
                let zone = ImageOverlapDetector.detectAdaptiveScrollZone(
                    topImage: currentCandidate.image,
                    bottomImage: nextSlice.image
                )
                displacement = zone.scrollVelocityEstimate
                confidence = zone.confidence
            }
            
            onStepProgress?(Double(i) / Double(denom))
            
            let activeHeight = max(1.0, h - topCrop - bottomCrop)
            let displacementRatio = displacement / activeHeight
            
            // Only drop if it is an identical stationary frame (no scroll movement at all in active zone, e.g. pause during recording)
            if displacementRatio < 0.03 && displacement < 25 && confidence > 0.75 {
                // If ending frame has subtle forward settling (4..24px), replace the last slice so the final view
                // extends to the true bottom without creating a duplicated slice
                if i == slices.count - 1 && displacement > 4 && !selected.isEmpty {
                    selected[selected.count - 1] = nextSlice
                }
                continue
            }
            
            selected.append(nextSlice)
            currentCandidate = nextSlice
        }
        
        return selected.count >= 2 ? selected : slices
    }
    
    /// Picks distributed front, middle, and late slice indices for consensus scroll-zone sampling.
    private static func distributedSampleIndices(count: Int) -> [Int] {
        var indices = Array(0..<min(count, 5))
        if count > 6 {
            let mid = (count - 1) / 2
            for idx in [mid, mid + 1, count - 2, count - 1] where idx >= 0 && idx < count && !indices.contains(idx) {
                indices.append(idx)
            }
        }
        return indices
    }
}
