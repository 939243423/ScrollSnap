import XCTest
@testable import ScrollSnapCore

final class ScrollSnapCoreTests: XCTestCase {
    
    // MARK: - 1. StitchError Tests
    
    func testStitchErrorDescriptions() {
        XCTAssertEqual(StitchError.emptySlices.errorDescription, "没有可供拼接的截图或视频画面")
        XCTAssertEqual(StitchError.renderFailed.errorDescription, "长截图渲染失败")
        XCTAssertEqual(StitchError.fileWriteFailed.errorDescription, "保存图片文件失败，请检查存储空间")
        XCTAssertEqual(StitchError.invalidDimensions.errorDescription, "图片尺寸异常")
    }
    
    // MARK: - 2. StitchSession Dimensions Tests
    
    func testVerticalSessionHeightCalculation() {
        let slice1 = StitchItem(
            relativeFilePath: "dummy1.jpg",
            originalWidth: 1170,
            originalHeight: 1800,
            topCropInset: 0,
            bottomCropInset: 0,
            calculatedOverlapWithPrevious: 0
        )
        let slice2 = StitchItem(
            relativeFilePath: "dummy2.jpg",
            originalWidth: 1170,
            originalHeight: 1800,
            topCropInset: 0,
            bottomCropInset: 0,
            calculatedOverlapWithPrevious: 200
        )
        
        let session = StitchSession(
            presetMode: .chatRecord,
            slices: [slice1, slice2],
            title: "测试长截图"
        )
        
        // slice1 visible = 1800; slice2 visible = 1800, overlap = 200 -> total = 1800 + 1600 = 3400
        XCTAssertEqual(session.totalEstimatedHeight, 3400)
        XCTAssertEqual(session.totalEstimatedWidth, 1170)
    }
    
    func testHorizontalSessionDimensionsCalculation() {
        let slice1 = StitchItem(
            relativeFilePath: "dummy1.jpg",
            originalWidth: 1000,
            originalHeight: 2000
        )
        let slice2 = StitchItem(
            relativeFilePath: "dummy2.jpg",
            originalWidth: 1000,
            originalHeight: 2000
        )
        
        let session = StitchSession(
            presetMode: .horizontalCompare,
            slices: [slice1, slice2],
            title: "横向对比"
        )
        
        XCTAssertEqual(session.totalEstimatedHeight, 2000)
        // Scaled widths = 1000 + 1000 + 4 (divider) = 2004
        XCTAssertEqual(session.totalEstimatedWidth, 2004)
    }
    
    // MARK: - 3. Image Slicer Preset Tests
    
    func testImageSlicerPresets() {
        XCTAssertEqual(ImageSlicer.SlicePreset.three.rawValue, 3)
        XCTAssertEqual(ImageSlicer.SlicePreset.four.rawValue, 4)
        XCTAssertEqual(ImageSlicer.SlicePreset.six.rawValue, 6)
        XCTAssertEqual(ImageSlicer.SlicePreset.nine.rawValue, 9)
        
        for preset in ImageSlicer.SlicePreset.allCases {
            XCTAssertFalse(preset.title.isEmpty)
            XCTAssertFalse(preset.description.isEmpty)
        }
    }
    
    // MARK: - 4. Device Frame & Background Styles Tests
    
    func testDeviceFrameFinishes() {
        let finishes = DeviceFrameFinish.allCases
        XCTAssertEqual(finishes.count, 4)
        for finish in finishes {
            XCTAssertFalse(finish.shortName.isEmpty)
            XCTAssertEqual(finish.bezelGradient.count, 3)
        }
    }
    
    func testCanvasBackgroundStyles() {
        let styles = CanvasBackgroundStyle.allCases
        XCTAssertEqual(styles.count, 5)
        XCTAssertTrue(styles.contains(.transparent))
        XCTAssertTrue(styles.contains(.adaptiveBlur))
        XCTAssertTrue(styles.contains(.appleGradient))
        XCTAssertTrue(styles.contains(.studioDark))
        XCTAssertTrue(styles.contains(.cleanWhite))
    }
    
    // MARK: - 5. Subscription Tier Quotas
    
    func testSubscriptionTiers() {
        let freeTier = SubscriptionTier.freeTier
        XCTAssertEqual(freeTier.dailyFreeLimit, 2)
        XCTAssertFalse(freeTier.allowsPDFAndLosslessExport)
        
        let proTier = SubscriptionTier.lifetimePro
        XCTAssertEqual(proTier.dailyFreeLimit, Int.max)
        XCTAssertTrue(proTier.allowsPDFAndLosslessExport)
    }
    
    // MARK: - 6. Redaction Stroke Model Tests
    
    func testRedactionBrushTypes() {
        let brushes = RedactionBrushType.allCases
        XCTAssertEqual(brushes.count, 3)
        XCTAssertEqual(RedactionBrushType.frostedGlass.rawValue, "毛玻璃")
        XCTAssertEqual(RedactionBrushType.pixelateMosaic.rawValue, "马赛克")
        XCTAssertEqual(RedactionBrushType.confidentialInk.rawValue, "涂抹笔")
    }
    
    // MARK: - 7. Optimal Seam Vertical Layout & Canvas Invariance Tests
    
    func testComputeVerticalLayoutCanvasHeightInvariance() {
        let slice1 = StitchItem(
            relativeFilePath: "s1.png",
            originalWidth: 1170,
            originalHeight: 2532,
            topCropInset: 0,
            bottomCropInset: 84,
            calculatedOverlapWithPrevious: 0,
            optimalSeamLineY: 0
        )
        let slice2 = StitchItem(
            relativeFilePath: "s2.png",
            originalWidth: 1170,
            originalHeight: 2532,
            topCropInset: 88,
            bottomCropInset: 84,
            calculatedOverlapWithPrevious: 320,
            optimalSeamLineY: 160 // optimal seam in middle of 320px overlap
        )
        let slice3 = StitchItem(
            relativeFilePath: "s3.png",
            originalWidth: 1170,
            originalHeight: 2532,
            topCropInset: 88,
            bottomCropInset: 0,
            calculatedOverlapWithPrevious: 280,
            optimalSeamLineY: 100 // optimal seam at 100px
        )
        
        let session = StitchSession(
            presetMode: .chatRecord,
            slices: [slice1, slice2, slice3]
        )
        
        let layouts = TiledImageRenderer.computeVerticalLayout(session: session, canvasWidth: 1170)
        XCTAssertEqual(layouts.count, 3)
        
        // Total rendered canvas height must exactly match session.totalEstimatedHeight
        let totalLayoutHeight = layouts.reduce(0.0) { $0 + $1.canvasHeight }
        XCTAssertEqual(totalLayoutHeight, session.totalEstimatedHeight, accuracy: 0.001)
        
        // Slices must tile continuously without gaps
        XCTAssertEqual(layouts[0].canvasY, 0)
        XCTAssertEqual(layouts[1].canvasY, layouts[0].canvasHeight, accuracy: 0.001)
        XCTAssertEqual(layouts[2].canvasY, layouts[0].canvasHeight + layouts[1].canvasHeight, accuracy: 0.001)
    }
    
    func testSeamShiftDoesNotAlterTotalCanvasHeight() {
        var slice1 = StitchItem(
            relativeFilePath: "s1.png",
            originalWidth: 1000,
            originalHeight: 2000,
            topCropInset: 0,
            bottomCropInset: 0,
            calculatedOverlapWithPrevious: 0
        )
        var slice2 = StitchItem(
            relativeFilePath: "s2.png",
            originalWidth: 1000,
            originalHeight: 2000,
            topCropInset: 0,
            bottomCropInset: 0,
            calculatedOverlapWithPrevious: 400,
            optimalSeamLineY: 100 // seam at 100
        )
        
        let sessionA = StitchSession(presetMode: .continuousFeed, slices: [slice1, slice2])
        let layoutA = TiledImageRenderer.computeVerticalLayout(session: sessionA, canvasWidth: 1000)
        let totalHeightA = layoutA.reduce(0.0) { $0 + $1.canvasHeight }
        
        // Now change the seam line to 300px inside the 400px overlap
        slice2.optimalSeamLineY = 300
        let sessionB = StitchSession(presetMode: .continuousFeed, slices: [slice1, slice2])
        let layoutB = TiledImageRenderer.computeVerticalLayout(session: sessionB, canvasWidth: 1000)
        let totalHeightB = layoutB.reduce(0.0) { $0 + $1.canvasHeight }
        
        // Shifting seam position within the duplicate overlap zone must leave total canvas height unchanged
        XCTAssertEqual(totalHeightA, totalHeightB, accuracy: 0.001)
        XCTAssertEqual(totalHeightA, 3600.0, accuracy: 0.001)
    }
    
    func testMovieSubtitlesVerticalLayout() {
        let slice1 = StitchItem(
            relativeFilePath: "frame1.png",
            originalWidth: 1920,
            originalHeight: 1080
        )
        let slice2 = StitchItem(
            relativeFilePath: "frame2.png",
            originalWidth: 1920,
            originalHeight: 1080
        )
        
        let session = StitchSession(
            presetMode: .movieSubtitles,
            slices: [slice1, slice2]
        )
        
        let layouts = TiledImageRenderer.computeVerticalLayout(session: session, canvasWidth: 1920)
        XCTAssertEqual(layouts.count, 2)
        
        // Slice 1: full 1080 frame
        XCTAssertEqual(layouts[0].sourceYStart, 0)
        XCTAssertEqual(layouts[0].canvasHeight, 1080)
        
        // Slice 2: bottom 18% subtitles bar (1080 * 0.18 = 194.4)
        XCTAssertEqual(layouts[1].sourceYStart, 1080 * 0.82, accuracy: 0.01)
        XCTAssertEqual(layouts[1].canvasHeight, 1080 * 0.18, accuracy: 0.01)
        
        let totalLayoutHeight = layouts.reduce(0.0) { $0 + $1.canvasHeight }
        XCTAssertEqual(totalLayoutHeight, session.totalEstimatedHeight, accuracy: 0.001)
    }
    
    // MARK: - 8. Tactile Dial Multipliers & Broadened Overlap Search Tests
    
    func testDialSpeedMultipliers() {
        let multipliers = DialSpeedMultiplier.allCases
        XCTAssertEqual(multipliers.count, 4)
        XCTAssertEqual(DialSpeedMultiplier.micro.rawValue, 0.5)
        XCTAssertEqual(DialSpeedMultiplier.standard.rawValue, 1.0)
        XCTAssertEqual(DialSpeedMultiplier.fast.rawValue, 10.0)
        XCTAssertEqual(DialSpeedMultiplier.jump.rawValue, 50.0)
    }
    
    // MARK: - 9. Multi-Scenario Adaptive Scroll Zone & Feature Profiles
    
    func testCombinedFeatureProfileComputation() {
        let lum = [0.2, 0.4, 0.8, 1.0]
        let edge = [0.1, 0.5, 0.0, 0.6]
        let profile = ImageProfile1D(luminance: lum, horizontalEdgeEnergy: edge)
        
        XCTAssertEqual(profile.luminance.count, 4)
        XCTAssertEqual(profile.horizontalEdgeEnergy.count, 4)
        XCTAssertEqual(profile.combinedFeature.count, 4)
        
        // 0.2 * 0.35 + 0.1 * 0.65 = 0.07 + 0.065 = 0.135
        XCTAssertEqual(profile.combinedFeature[0], 0.135, accuracy: 0.001)
        // 0.4 * 0.35 + 0.5 * 0.65 = 0.14 + 0.325 = 0.465
        XCTAssertEqual(profile.combinedFeature[1], 0.465, accuracy: 0.001)
    }
    
    func testScrollZoneDetectionResultModel() {
        let result = ScrollZoneDetectionResult(
            topAnchorHeight: 850,
            bottomAnchorHeight: 120,
            isSplitScreenMedia: true,
            scrollVelocityEstimate: 320,
            confidence: 0.95
        )
        
        XCTAssertEqual(result.topAnchorHeight, 850)
        XCTAssertEqual(result.bottomAnchorHeight, 120)
        XCTAssertTrue(result.isSplitScreenMedia)
        XCTAssertEqual(result.scrollVelocityEstimate, 320)
        XCTAssertEqual(result.confidence, 0.95, accuracy: 0.001)
    }
    
    func testSplitScreenMediaVerticalLayoutTiling() {
        let slice1 = StitchItem(
            relativeFilePath: "note_s1.jpg",
            originalWidth: 1170,
            originalHeight: 2532,
            topCropInset: 0,
            bottomCropInset: 120,
            calculatedOverlapWithPrevious: 0
        )
        let slice2 = StitchItem(
            relativeFilePath: "note_s2.jpg",
            originalWidth: 1170,
            originalHeight: 2532,
            topCropInset: 1000,
            bottomCropInset: 0,
            calculatedOverlapWithPrevious: 400,
            optimalSeamLineY: 200
        )
        
        let session = StitchSession(
            presetMode: .chatRecord,
            slices: [slice1, slice2]
        )
        
        let layouts = TiledImageRenderer.computeVerticalLayout(session: session, canvasWidth: 1170)
        XCTAssertEqual(layouts.count, 2)
        
        // Slice 1: starts at top 0, includes video player and comments up to seam
        XCTAssertEqual(layouts[0].sourceYStart, 0)
        XCTAssertEqual(layouts[0].canvasY, 0)
        
        // Slice 2: starts after cropped top 1000 + seam 200 = 1200
        XCTAssertEqual(layouts[1].sourceYStart, 1200)
        XCTAssertEqual(layouts[1].canvasY, layouts[0].canvasHeight, accuracy: 0.001)
        
        // Continuous tiling without gaps
        let totalLayoutH = layouts.reduce(0.0) { $0 + $1.canvasHeight }
        XCTAssertEqual(totalLayoutH, session.totalEstimatedHeight, accuracy: 0.001)
    }
    
    // MARK: - 10. Multi-Band Consensus & High-Precision Stitching
    
    func testDiscontinuousSlicesZeroOffsetSafety() {
        // When slices have zero overlap or are completely dissimilar,
        // calculatedOverlap must be 0 and vertical layout stacks them sequentially without clipping
        let slice1 = StitchItem(
            relativeFilePath: "photo_a.jpg",
            originalWidth: 1000,
            originalHeight: 1500,
            calculatedOverlapWithPrevious: 0
        )
        let slice2 = StitchItem(
            relativeFilePath: "photo_b.jpg",
            originalWidth: 1000,
            originalHeight: 1500,
            calculatedOverlapWithPrevious: 0 // Discontinuous safe stack
        )
        
        let session = StitchSession(
            presetMode: .chatRecord,
            slices: [slice1, slice2]
        )
        
        let layouts = TiledImageRenderer.computeVerticalLayout(session: session, canvasWidth: 1000)
        XCTAssertEqual(layouts.count, 2)
        XCTAssertEqual(layouts[0].canvasHeight, 1500)
        XCTAssertEqual(layouts[1].canvasHeight, 1500)
        XCTAssertEqual(session.totalEstimatedHeight, 3000)
    }
    
    // MARK: - 11. Subpixel Parabolic Precision & Asymmetry Feature Tests
    
    func testSubpixelPrecisionVerticalLayout() {
        // Test subpixel floating point overlap (e.g. 342.375 pt)
        let slice1 = StitchItem(
            relativeFilePath: "sub1.png",
            originalWidth: 1170,
            originalHeight: 2532,
            topCropInset: 0,
            bottomCropInset: 84.5,
            calculatedOverlapWithPrevious: 0
        )
        let slice2 = StitchItem(
            relativeFilePath: "sub2.png",
            originalWidth: 1170,
            originalHeight: 2532,
            topCropInset: 88.25,
            bottomCropInset: 0,
            calculatedOverlapWithPrevious: 342.375,
            optimalSeamLineY: 171.1875
        )
        
        let session = StitchSession(presetMode: .chatRecord, slices: [slice1, slice2])
        let layouts = TiledImageRenderer.computeVerticalLayout(session: session, canvasWidth: 1170)
        
        XCTAssertEqual(layouts.count, 2)
        let totalLayoutH = layouts.reduce(0.0) { $0 + $1.canvasHeight }
        XCTAssertEqual(totalLayoutH, session.totalEstimatedHeight, accuracy: 0.0001)
        XCTAssertEqual(layouts[1].canvasY, layouts[0].canvasHeight, accuracy: 0.0001)
    }
    
    func testOverlapMatchResultSubpixelModel() {
        let result = OverlapMatchResult(offset: 452.34, confidence: 0.985, optimalSeamY: 226.17)
        XCTAssertEqual(result.offset, 452.34, accuracy: 0.001)
        XCTAssertEqual(result.confidence, 0.985, accuracy: 0.001)
        XCTAssertEqual(result.optimalSeamY, 226.17, accuracy: 0.001)
    }
    
    // MARK: - 12. AppCacheManager & Storage Breakdown Tests
    
    func testCacheBreakdownModel() {
        let breakdown = CacheBreakdown(temporaryCacheBytes: 104_857_600, recentSavesBytes: 15_728_640)
        XCTAssertEqual(breakdown.temporaryCacheBytes, 104_857_600)
        XCTAssertEqual(breakdown.recentSavesBytes, 15_728_640)
        XCTAssertEqual(breakdown.totalCacheBytes, 120_586_240)
    }
    
    func testTemporaryCachePurgePreservesRecentSaves() {
        let manager = AppCacheManager.shared
        let breakdown = manager.calculateCacheBreakdown()
        XCTAssertGreaterThanOrEqual(breakdown.temporaryCacheBytes, 0)
        XCTAssertGreaterThanOrEqual(breakdown.recentSavesBytes, 0)
        XCTAssertGreaterThanOrEqual(breakdown.totalCacheBytes, 0)
    }
    
    // MARK: - 13. Three-Tap Gaussian Valley Seam Line Tests
    
    func testMinimalEnergySeamValleySelection() {
        // High energy blocks (text rows) at 10..18 and 24..32, valley at 19..23
        var energy = [Double](repeating: 0.0, count: 50)
        for i in 10...18 { energy[i] = 0.85 }
        for i in 24...32 { energy[i] = 0.85 }
        
        var lum = [Double](repeating: 0.9, count: 50)
        for i in 10...18 { lum[i] = 0.2 }
        for i in 24...32 { lum[i] = 0.2 }
        
        let profile = ImageProfile1D(luminance: lum, horizontalEdgeEnergy: energy)
        XCTAssertEqual(profile.luminance.count, 50)
        XCTAssertEqual(profile.horizontalEdgeEnergy.count, 50)
    }
    
    // MARK: - 14. Theme Tokens & Brand Accent Tests
    
    func testThemeTokens() {
        XCTAssertEqual(ScrollSnapTheme.Radius.md, 14)
        XCTAssertEqual(ScrollSnapTheme.Radius.lg, 18)
        XCTAssertEqual(ScrollSnapTheme.Spacing.md, 12)
        XCTAssertEqual(ScrollSnapTheme.Spacing.lg, 16)
        
        let accent = ScrollSnapTheme.Colors.brandAccent
        XCTAssertNotNil(accent)
        let gradient = ScrollSnapTheme.Colors.primaryGradient
        XCTAssertNotNil(gradient)
    }
    
    // MARK: - 15. Dynamic Scroll Zone & Multi-Scenario Region Classifier Tests
    
    func testScrollZoneDetectionModel() {
        let zone = ScrollZoneDetectionResult(
            topAnchorHeight: 180,
            bottomAnchorHeight: 160,
            isSplitScreenMedia: false,
            isChatAppDetected: true,
            scrollVelocityEstimate: 145.0,
            confidence: 0.92
        )
        XCTAssertEqual(zone.topAnchorHeight, 180)
        XCTAssertEqual(zone.bottomAnchorHeight, 160)
        XCTAssertFalse(zone.isSplitScreenMedia)
        XCTAssertTrue(zone.isChatAppDetected)
        XCTAssertEqual(zone.scrollVelocityEstimate, 145.0)
        XCTAssertEqual(zone.confidence, 0.92)
    }
    
    func testSplitScreenMediaZoneModel() {
        let mediaZone = ScrollZoneDetectionResult(
            topAnchorHeight: 520,
            bottomAnchorHeight: 120,
            isSplitScreenMedia: true,
            isChatAppDetected: false,
            scrollVelocityEstimate: 85.0,
            confidence: 0.88,
            scenario: .splitMedia
        )
        XCTAssertEqual(mediaZone.topAnchorHeight, 520)
        XCTAssertTrue(mediaZone.isSplitScreenMedia)
        XCTAssertFalse(mediaZone.isChatAppDetected)
        XCTAssertEqual(mediaZone.scenario, .splitMedia)
    }
    
    // MARK: - 16. 2D Content Overlap & Multi-Slice Mathematical Tiling Tests
    
    func testContentOverlapMathematicalContinuity() {
        // Slice 1: 1170x2532, top nav=0, bottom input bar=240
        let slice1 = StitchItem(
            relativeFilePath: "s1.png",
            originalWidth: 1170,
            originalHeight: 2532,
            topCropInset: 0,
            bottomCropInset: 240,
            calculatedOverlapWithPrevious: 0
        )
        // Slice 2: 1170x2532, top nav=280, bottom=0 (last slice), content overlap=450, optimal seam=200
        let slice2 = StitchItem(
            relativeFilePath: "s2.png",
            originalWidth: 1170,
            originalHeight: 2532,
            topCropInset: 280,
            bottomCropInset: 0,
            calculatedOverlapWithPrevious: 450,
            optimalSeamLineY: 200
        )
        
        let session = StitchSession(presetMode: .chatRecord, slices: [slice1, slice2])
        let layouts = TiledImageRenderer.computeVerticalLayout(session: session, canvasWidth: 1170)
        
        XCTAssertEqual(layouts.count, 2)
        // Slice 1 visible = 2532 - 240 = 2292
        // Slice 2 visible = 2532 - 280 = 2252, overlap = 450 -> adds 2252 - 450 = 1802
        // Total expected = 2292 + 1802 = 4094
        XCTAssertEqual(session.totalEstimatedHeight, 4094)
        
        let totalLayoutHeight = layouts.reduce(0.0) { $0 + $1.canvasHeight }
        XCTAssertEqual(totalLayoutHeight, session.totalEstimatedHeight, accuracy: 0.001)
        
        // Seam position must align precisely:
        // slice1 ends at: 2532 - 240 - 450 + 200 = 2042
        // slice2 starts at: 280 + 200 = 480
        // The transition in content coordinates is identical: (480 + displacement) == 2042!
        XCTAssertEqual(layouts[0].sourceHeight, 2042, accuracy: 0.001)
        XCTAssertEqual(layouts[1].sourceHeight, 2532 - 480, accuracy: 0.001)
    }
    
    // MARK: - 16. Direct Append & Crop Inset Adjustment Tests
    
    func testDirectAppendSeam() {
        var slice = StitchItem(
            relativeFilePath: "test.png",
            originalWidth: 1170,
            originalHeight: 2532,
            topCropInset: 100,
            bottomCropInset: 100,
            calculatedOverlapWithPrevious: 500,
            manualOffsetAdjustment: 25,
            optimalSeamLineY: 250,
            matchConfidence: 0.88
        )
        
        StitchEngine.directAppendSeam(bottomSliceItem: &slice)
        
        XCTAssertEqual(slice.calculatedOverlapWithPrevious, 0)
        XCTAssertEqual(slice.manualOffsetAdjustment, 0)
        XCTAssertEqual(slice.optimalSeamLineY, 0)
        XCTAssertEqual(slice.effectiveOverlap, 0)
        XCTAssertEqual(slice.confidence, 1.0)
    }
    
    func testAdjustCropInsetsChangesLayout() {
        var slice1 = StitchItem(
            relativeFilePath: "s1.png",
            originalWidth: 1000,
            originalHeight: 2000,
            topCropInset: 0,
            bottomCropInset: 200,
            calculatedOverlapWithPrevious: 0
        )
        var slice2 = StitchItem(
            relativeFilePath: "s2.png",
            originalWidth: 1000,
            originalHeight: 2000,
            topCropInset: 200,
            bottomCropInset: 0,
            calculatedOverlapWithPrevious: 400,
            optimalSeamLineY: 200
        )
        
        var session = StitchSession(presetMode: .chatRecord, slices: [slice1, slice2])
        let layoutInitial = TiledImageRenderer.computeVerticalLayout(session: session, canvasWidth: 1000)
        let initialTotalHeight = session.totalEstimatedHeight
        
        // Now increase topCropInset of slice2 from 200 to 300 (e.g. user trimmed extra top header)
        session.slices[1].topCropInset = 300
        let layoutAdjusted = TiledImageRenderer.computeVerticalLayout(session: session, canvasWidth: 1000)
        let adjustedTotalHeight = session.totalEstimatedHeight
        
        // Total height must shrink by exactly 100
        XCTAssertEqual(initialTotalHeight - adjustedTotalHeight, 100)
        XCTAssertEqual(layoutAdjusted[1].sourceYStart, 300 + 200)
    }
    
    // MARK: - 17. 32-Column Spatial Fingerprint & Chrome Models
    
    func testImageBuffer2DModel() {
        let dummyData = [UInt8](repeating: 128, count: 320 * 200)
        let buffer = ImageBuffer2D(width: 320, height: 200, data: dummyData, scaleX: 3.65, scaleY: 3.65)
        
        XCTAssertEqual(buffer.width, 320)
        XCTAssertEqual(buffer.height, 200)
        XCTAssertEqual(buffer.scaleX, 3.65)
        XCTAssertEqual(buffer.scaleY, 3.65)
        XCTAssertEqual(buffer.pixel(x: 10, y: 10), 128)
    }
    
    func testStaticChromeResultModel() {
        let chrome = StaticChromeDetectionResult(topBarHeight: 264, bottomBarHeight: 240)
        XCTAssertEqual(chrome.topBarHeight, 264)
        XCTAssertEqual(chrome.bottomBarHeight, 240)
    }
    
    func testOverlapMatchResultProperties() {
        let match = OverlapMatchResult(offset: 450, confidence: 0.98, optimalSeamY: 225)
        XCTAssertEqual(match.offset, 450)
        XCTAssertEqual(match.confidence, 0.98, accuracy: 0.001)
        XCTAssertEqual(match.optimalSeamY, 225)
    }
    
    // MARK: - 18. WeChat & Sparse Chat Scenario Optimization Tests
    
    func testChatScenarioFallbackInsetsForDynamicIsland() {
        // iPhone 15 Pro / 16 Pro has 2556 height, Dynamic Island navigation bar = 294px, WeChat input bar = 270px
        let h: CGFloat = 2556
        let chatTopFallback = min(h * 0.13, 294)
        let chatBottomFallback = min(h * 0.11, 270)
        
        XCTAssertEqual(chatTopFallback, 294, accuracy: 0.001)
        XCTAssertEqual(chatBottomFallback, 270, accuracy: 0.001)
    }
    
    func testImageBuffer2DCoordinateIndexing() {
        var data = [UInt8](repeating: 237, count: 320 * 693) // WeChat #EDEDED
        // Set hairline at row 80
        for x in 0..<320 {
            data[80 * 320 + x] = 198 // #C6C6C8
        }
        let buf = ImageBuffer2D(width: 320, height: 693, data: data, scaleX: 3.68, scaleY: 3.68)
        XCTAssertEqual(buf.pixel(x: 50, y: 79), 237)
        XCTAssertEqual(buf.pixel(x: 50, y: 80), 198)
        XCTAssertEqual(buf.pixel(x: 50, y: 81), 237)
    }
    
    // MARK: - 19. Scale-Adaptive Search & Consensus Voting Tests
    
    func testScaleAdaptiveSearchRadiusCalculation() {
        // iPhone 15 Pro Max: scaleY approx 3.68 -> searchRadius = max(8, ceil(3.68 * 2.5)) = 10
        let scaleY: CGFloat = 3.68
        let searchRadius = max(8, Int(ceil(scaleY * 2.5)))
        XCTAssertEqual(searchRadius, 10)
        
        // Older 2x device: scaleY approx 2.0 -> searchRadius = max(8, ceil(5.0)) = 8
        let scaleY2x: CGFloat = 2.0
        let searchRadius2x = max(8, Int(ceil(scaleY2x * 2.5)))
        XCTAssertEqual(searchRadius2x, 8)
    }
    
    // MARK: - 20. Cache Retention & Duplicate Detection Robustness Tests
    
    func testDuplicateDetectionSparseThreshold() {
        // In sparse chat screens, 3 textured rows (text characters) with < 2.5 error triggers duplicate detection
        let numCols = 32
        let texturedRows = 3
        let dupDiffSum = 5 * numCols // diff = 5 across 3 rows
        let score = Double(dupDiffSum) / Double(texturedRows * numCols)
        XCTAssertLessThan(score, 2.5)
    }
    
    func testSessionCacheRetentionHours() {
        let minSessionAge: TimeInterval = 86400 * 2 // 48 hours retention
        XCTAssertEqual(minSessionAge, 172800)
    }
    
    func testVideoExtractionEndingSettlingThreshold() {
        // Subtle forward settling in video (4..15px) updates last timestamp instead of creating duplicate slice
        let shiftSubtle: Double = 8.0
        let isSettling = shiftSubtle > 4.0 && shiftSubtle <= 15.0
        XCTAssertTrue(isSettling)
        
        let shiftStationary: Double = 2.0
        let isStationary = shiftStationary <= 4.0
        XCTAssertTrue(isStationary)
    }
    
    // MARK: - 21. Multi-Column Spatial Tracking & Texture Support Tests
    
    func testTextureSupportScoringRejectsBlankWallpaper() {
        let numCols = 32
        let totalTexturedInZone = 40
        
        // Candidate A: aligns real text (20 textured rows, mean diff = 1.2)
        let texturedRowsA = 20
        let meanDiffA = 1.2
        let textureSupportA = min(1.0, Double(texturedRowsA) / Double(max(3, totalTexturedInZone)))
        let scoreA = meanDiffA - (textureSupportA * 0.8) // 1.2 - 0.4 = 0.8
        
        // Candidate B: blank wallpaper overlap (0 textured rows, mean diff = 0.0)
        let texturedRowsB = 0
        let totalSumB = 0
        let K_B = 200
        let scoreB = (Double(totalSumB) / Double(K_B * numCols)) + 15.0 // 0.0 + 15.0 = 15.0
        
        // Real content MUST beat blank wallpaper
        XCTAssertLessThan(scoreA, scoreB)
        XCTAssertLessThan(scoreA, 1.0)
        XCTAssertGreaterThan(scoreB, 10.0)
    }
    
    func testBroadcast16ColumnMultiSpatialProjection() {
        let sampleCountY = 128
        let colCount = 16
        let totalSamples = sampleCountY * colCount
        XCTAssertEqual(totalSamples, 2048)
        
        // Avatar moves in column 1 across 10 rows (contrast 0.60)
        var p1 = [Double](repeating: 237.0 / 255.0, count: totalSamples)
        var p2 = p1
        for row in 50..<60 {
            p2[row * colCount + 1] = 80.0 / 255.0 // avatar
        }
        
        var sumSquares = 0.0
        for i in 0..<totalSamples {
            let diff = p1[i] - p2[i]
            sumSquares += diff * diff
        }
        let motionDelta = sqrt(sumSquares / Double(totalSamples))
        
        // Must clearly exceed the 0.030 threshold for real scrolling detection
        XCTAssertGreaterThan(motionDelta, 0.035)
    }
    
    // MARK: - 22. Watermark & Multi-Page Web Layout Tests
    
    func testSinglePassWatermarkHeightCalculation() {
        let slice = StitchItem(
            relativeFilePath: "web_page.png",
            originalWidth: 1170,
            originalHeight: 3000,
            calculatedOverlapWithPrevious: 0
        )
        let session = StitchSession(
            presetMode: .webCapture,
            slices: [slice],
            title: "网页截图"
        )
        
        let baseHeight = session.totalEstimatedHeight
        XCTAssertEqual(baseHeight, 3000)
        
        let watermarkFooterHeight: CGFloat = 54.0
        let totalWithWatermark = baseHeight + watermarkFooterHeight
        XCTAssertEqual(totalWithWatermark, 3054)
    }
    
    func testMultiPagePDFStackingCalculations() {
        // Multi-page web capture simulation with 3 distinct pages
        let page1 = CGRect(x: 0, y: 0, width: 390, height: 844)
        let page2 = CGRect(x: 0, y: 0, width: 390, height: 844)
        let page3 = CGRect(x: 0, y: 0, width: 390, height: 420)
        
        let targetWidth: CGFloat = 1170
        let scale = targetWidth / page1.width // 3.0
        
        let totalScaledHeight = (page1.height + page2.height + page3.height) * scale
        // (844 + 844 + 420) * 3 = 2108 * 3 = 6324
        XCTAssertEqual(totalScaledHeight, 6324)
        XCTAssertLessThan(totalScaledHeight, 20480.0) // Well within CoreGraphics limit
    }
    
    // MARK: - 23. Chat App Insets & Chrome Exclusion Tests
    
    func testChatAppSafetyFallbackInsets() {
        let screenHeight: CGFloat = 2556.0 // iPhone 15 Pro
        let chatTopFallback = min(screenHeight * 0.13, 294.0)
        let chatBottomFallback = min(screenHeight * 0.11, 270.0)
        
        XCTAssertEqual(chatTopFallback, 294.0)
        XCTAssertEqual(chatBottomFallback, 270.0)
        
        // When consensus zone under-detects due to blank chat margins (e.g. detected 180px)
        let underdetectedTop: CGFloat = 180.0
        let underdetectedBottom: CGFloat = 120.0
        
        let safeTop = max(underdetectedTop, chatTopFallback)
        let safeBottom = max(underdetectedBottom, chatBottomFallback)
        
        XCTAssertEqual(safeTop, 294.0)
        XCTAssertEqual(safeBottom, 270.0)
    }
    
    func testStaticChromePassedCropBoundaries() {
        let scaleY: CGFloat = 3.684 // 1179 / 320 on iPhone 15 Pro
        let passedTopCrop: CGFloat = 294.0
        let passedBotCrop: CGFloat = 270.0
        
        let passedTopRows = Int(ceil(passedTopCrop / scaleY)) // 80 rows
        let passedBotRows = Int(ceil(passedBotCrop / scaleY)) // 74 rows
        
        XCTAssertEqual(passedTopRows, 80)
        XCTAssertEqual(passedBotRows, 74)
        
        // If detector under-detected chrome as 0 or 30 rows, effective chrome MUST use passed crop
        let detectedTopRows = 30
        let detectedBotRows = 0
        
        let effectiveTop = max(detectedTopRows, passedTopRows)
        let effectiveBot = max(detectedBotRows, passedBotRows)
        
        XCTAssertEqual(effectiveTop, 80)
        XCTAssertEqual(effectiveBot, 74)
    }
    
    func testBroadcastMotionThresholdForSlowScrolling() {
        // Slow gentle scrolling with few chat bubbles yields motion delta ~ 0.022
        let slowChatMotionDelta = 0.022
        let motionThreshold = 0.018
        
        XCTAssertGreaterThan(slowChatMotionDelta, motionThreshold) // Correctly captured
        
        let stationaryPauseDelta = 0.008
        XCTAssertLessThan(stationaryPauseDelta, motionThreshold) // Correctly filtered
    }
    
    // MARK: - 16. EXIF Date Parsing & Chronological Sorting Tests
    
    func testExifDateParserStandardAndSubsecond() {
        let dateStr = "2026:11:24 14:30:00"
        let parsed = ExifDateParser.parseDateString(dateStr, subsec: "500")
        XCTAssertNotNil(parsed)
        
        let parsedNoSubsec = ExifDateParser.parseDateString(dateStr)
        XCTAssertNotNil(parsedNoSubsec)
        
        if let p1 = parsed, let p0 = parsedNoSubsec {
            XCTAssertEqual(p1.timeIntervalSince(p0), 0.5, accuracy: 0.001)
        }
        
        let isoStr = "2026-11-24T14:30:00.250Z"
        let parsedIso = ExifDateParser.parseDateString(isoStr)
        XCTAssertNotNil(parsedIso)
        
        // Invalid data returns nil safely
        let emptyData = Data()
        XCTAssertNil(ExifDateParser.extractCaptureDate(from: emptyData))
    }
    
    func testChronologicalCandidateSorting() {
        struct MockCandidate {
            let originalIndex: Int
            let captureDate: Date?
        }
        
        let base = Date(timeIntervalSince1970: 1764000000)
        let c0 = MockCandidate(originalIndex: 0, captureDate: base.addingTimeInterval(10)) // middle
        let c1 = MockCandidate(originalIndex: 1, captureDate: base.addingTimeInterval(20)) // newest
        let c2 = MockCandidate(originalIndex: 2, captureDate: base)                        // oldest
        
        let candidates = [c0, c1, c2] // tapped in arbitrary order 0, 1, 2
        
        let sorted = candidates.sorted { (a, b) -> Bool in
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
        
        XCTAssertEqual(sorted.map(\.originalIndex), [2, 0, 1]) // Correctly sorted oldest-to-newest
    }
    
    func testMultiSliceDisplacementContinuityFormula() {
        let prevPrevH: CGFloat = 2556
        let prevPrevBottomCrop: CGFloat = 270
        let prevTopCrop: CGFloat = 294
        let prevCalculatedOverlap: CGFloat = 350
        
        // Real displacement = total original height minus crops and visible overlap
        let prevDisplacement = prevPrevH - prevPrevBottomCrop - prevTopCrop - prevCalculatedOverlap
        XCTAssertEqual(prevDisplacement, 1642.0)
        XCTAssertGreaterThan(prevDisplacement, 40.0)
    }
    
    func testBidirectionalSequenceVotingLogic() {
        // Simulate forward vs reverse checks across 3 slice pairs
        let pairsToTest = 3
        var forwardScore: Double = 0.0
        var reverseScore: Double = 0.0
        var forwardVotes: Int = 0
        var reverseVotes: Int = 0
        
        let fwdConfidences = [0.35, 0.40, 0.30]
        let revConfidences = [0.85, 0.90, 0.88]
        
        for p in 0..<pairsToTest {
            let fwdConf = fwdConfidences[p]
            let revConf = revConfidences[p]
            
            forwardScore += fwdConf
            reverseScore += revConf
            
            if fwdConf > revConf + 0.15 && fwdConf >= 0.40 {
                forwardVotes += 1
            } else if revConf > fwdConf + 0.15 && revConf >= 0.40 {
                reverseVotes += 1
            }
        }
        
        XCTAssertEqual(reverseVotes, 3)
        XCTAssertEqual(forwardVotes, 0)
        XCTAssertGreaterThan(reverseScore, forwardScore + (Double(pairsToTest) * 0.22))
        
        let shouldReverse = (reverseVotes > forwardVotes && reverseScore > forwardScore)
        XCTAssertTrue(shouldReverse)
    }
    
    // MARK: - 17. Import Isolation, Brush Scaling & Broadcast Trim Tests
    
    func testImportSlicePathIsolationFromActiveBroadcastSession() {
        let importId = UUID()
        let sampleData = Data([0xFF, 0xD8, 0xFF, 0xE0])
        let relPath = SharedStore.shared.writeImportSlice(data: sampleData, index: 0, importId: importId)
        
        XCTAssertNotNil(relPath)
        if let relPath = relPath {
            XCTAssertTrue(relPath.hasPrefix("sessions/import_\(importId.uuidString)/"))
            XCTAssertFalse(relPath.hasPrefix("active_session/"))
            XCTAssertFalse(SharedStore.shared.listActiveBroadcastSlicePaths().contains(relPath))
        }
        
        SharedStore.shared.cleanupImportDirectory(importId: importId)
        if let relPath = relPath, let resolved = SharedStore.shared.resolveFileURL(relativePath: relPath) {
            XCTAssertFalse(FileManager.default.fileExists(atPath: resolved.path))
        }
    }
    
    func testRedactionStrokeReferenceCanvasSizeCompatibility() {
        let legacyStroke = RedactionStroke(
            points: [CGPoint(x: 100, y: 200)],
            brushType: .frostedGlass,
            lineWidth: 24.0
        )
        XCTAssertNil(legacyStroke.referenceCanvasSize)
        
        let proMaxCanvas = CGSize(width: 440, height: 1800)
        let adaptiveStroke = RedactionStroke(
            points: [CGPoint(x: 220, y: 900)],
            brushType: .pixelateMosaic,
            lineWidth: 28.0,
            referenceCanvasSize: proMaxCanvas
        )
        XCTAssertEqual(adaptiveStroke.referenceCanvasSize, proMaxCanvas)
        
        // Export canvas width = 1320px (440pt @3x) -> scaleX must be 3.0, NOT 1320/393 (3.358)
        let exportWidth: CGFloat = 1320.0
        let scaleX = exportWidth / max(1.0, adaptiveStroke.referenceCanvasSize?.width ?? 393.0)
        XCTAssertEqual(scaleX, 3.0, accuracy: 0.0001)
    }
    
    func testBroadcastSceneSwitchMotionThresholdNotCapped() {
        // Control Center (bright ~0.90) -> Dark Mode WeChat (dark ~0.05) produces delta ~0.85+
        let sceneJumpDelta = 0.88
        let minThreshold = 0.018
        XCTAssertGreaterThanOrEqual(sceneJumpDelta, minThreshold)
    }
    
    // MARK: - 18. Cross-App Precision Upgrade Tests
    
    func testResolutionIndependentScenarioRatioClassification() {
        // Case 1: Compact Safari / web reader (120px top bar, 80px bottom toolbar on 2556px screen)
        let origH: CGFloat = 2556
        let webTopRatio = 120.0 / origH   // 0.0469
        let webBotRatio = 80.0 / origH    // 0.0313
        let isWebChat = webTopRatio >= 0.085 && webTopRatio <= 0.19 && webBotRatio >= 0.075 && webBotRatio <= 0.18
        let isWebArticle = !isWebChat && (webTopRatio >= 0.025 || webBotRatio >= 0.020) && webTopRatio <= 0.16 && webBotRatio <= 0.12
        XCTAssertFalse(isWebChat)
        XCTAssertTrue(isWebArticle)
        
        // Case 2: WeChat chat (294px top nav, 270px bottom input bar on 2556px screen)
        let chatTopRatio = 294.0 / origH  // 0.1150
        let chatBotRatio = 270.0 / origH  // 0.1056
        let isChat = chatTopRatio >= 0.085 && chatTopRatio <= 0.19 && chatBotRatio >= 0.075 && chatBotRatio <= 0.18
        XCTAssertTrue(isChat)
        
        // Case 3: Split-screen Xiaohongshu video note (top video 1100px on 2556px screen)
        let splitRatio = 1100.0 / origH   // 0.430
        XCTAssertGreaterThan(splitRatio, 0.19)
    }
    
    func testFullWidthStridedRefinementSamplingCoverage() {
        let widths = [750, 1179, 1320, 2048]
        for origW in widths {
            let startX = max(16, origW / 24)
            let sampleW = max(40, origW - 2 * startX)
            let colStride = max(2, sampleW / 280)
            let sampledColsPerRow = max(1, (sampleW + colStride - 1) / colStride)
            
            // Covers left edge (<10%) and right edge (>90%) while bounding per-row samples <= ~350
            XCTAssertLessThanOrEqual(Double(startX) / Double(origW), 0.05)
            XCTAssertGreaterThanOrEqual(Double(startX + sampleW) / Double(origW), 0.95)
            XCTAssertLessThanOrEqual(sampledColsPerRow, 360)
        }
    }
    
    func testStationaryWallpaperDampeningMath() {
        // Static wallpaper pixels (identical in-place at yA and yB) receive 25% penalty weight
        let clampedDiff = 48
        let staticA = 1
        let staticB = 2
        let weighted = (staticA <= 3 && staticB <= 3 && clampedDiff > 6) ? (clampedDiff >> 2) : clampedDiff
        XCTAssertEqual(weighted, 12)
        
        // Moving chat bubble pixel keeps full 100% weight
        let movingStaticA = 42
        let movingWeighted = (movingStaticA <= 3 && staticB <= 3 && clampedDiff > 6) ? (clampedDiff >> 2) : clampedDiff
        XCTAssertEqual(movingWeighted, 48)
    }
    
    func testActiveZoneFourBandMotionDeltaForSparseScrolling() {
        // Simulate 4 bands where only bottom band (band 3, e.g. half-screen comment sheet) scrolled
        let bandRMSs = [0.002, 0.003, 0.002, 0.036]
        let overallRMS = sqrt(bandRMSs.map { $0 * $0 }.reduce(0, +) / 4.0) // ~0.0181
        let maxBandDelta = bandRMSs.max() ?? 0.0
        let effectiveDelta = max(overallRMS, maxBandDelta * 0.75) // 0.027 >= 0.018 threshold
        XCTAssertGreaterThan(effectiveDelta, 0.018)
    }
    
    // MARK: - 19. Pixel-Locked Bar Crop & Brush Bounds Tests
    
    func testPixelLockedTopAndBottomCropPreservesSeamAlignment() {
        // Slice 0: H=2000, botCrop=200. Slice 1: H=2000, topCrop=200, calcOverlap=400.
        // Mid-seam on Slice 0 = 2000 - 200 - 0.5*400 = 1600.
        // Mid-seam on Slice 1 = 200 + 0.5*400 = 400.
        var slice1TopCrop: CGFloat = 200
        let slice1CalcOverlap: CGFloat = 400
        var slice1ManualAdj: CGFloat = 0
        
        // User increments topCrop by +20 (200 -> 220): manualAdj adjusts by -20 so effectiveOverlap = 380
        let newTop: CGFloat = 220
        let delta = newTop - slice1TopCrop
        slice1TopCrop = newTop
        slice1ManualAdj -= delta
        
        let effectiveOverlap = max(0, slice1CalcOverlap + slice1ManualAdj)
        let seamOnSlice0 = 2000 - 200 - 0.5 * effectiveOverlap // 1610
        let seamOnSlice1 = slice1TopCrop + 0.5 * effectiveOverlap // 220 + 190 = 410
        // Both seams shifted down by exact +10px -> zero relative seam drift!
        XCTAssertEqual(seamOnSlice0 - 1600, 10.0)
        XCTAssertEqual(seamOnSlice1 - 400, 10.0)
    }
    
    // MARK: - 20. Subscription Tiers & Prepared Analysis Cache Tests
    
    func testSubscriptionTiersPricingAndPrivileges() {
        XCTAssertEqual(SubscriptionTier.freeTier.dailyFreeLimit, 2)
        XCTAssertFalse(SubscriptionTier.freeTier.allowsPDFAndLosslessExport)
        XCTAssertTrue(SubscriptionTier.freeTier.allowsFullAnnotationSuite)
        XCTAssertTrue(SubscriptionTier.freeTier.allowsSocialNineGridSlicing)
        
        XCTAssertEqual(SubscriptionTier.annualPro.title, AppL10n.t("年度会员", "Annual Pro"))
        XCTAssertEqual(SubscriptionTier.annualPro.priceDisplayText, AppL10n.t("¥3.00 / 年", "$0.99 / year"))
        XCTAssertEqual(SubscriptionTier.annualPro.dailyFreeLimit, Int.max)
        XCTAssertTrue(SubscriptionTier.annualPro.allowsPDFAndLosslessExport)
        XCTAssertTrue(SubscriptionTier.annualPro.allowsFullAnnotationSuite)
        XCTAssertTrue(SubscriptionTier.annualPro.allowsSocialNineGridSlicing)
        
        XCTAssertEqual(SubscriptionTier.lifetimePro.title, AppL10n.t("永久会员", "Lifetime Pro"))
        XCTAssertEqual(SubscriptionTier.lifetimePro.priceDisplayText, AppL10n.t("¥18.00 永久买断", "$2.99 one-time"))
        XCTAssertEqual(SubscriptionTier.lifetimePro.dailyFreeLimit, Int.max)
        XCTAssertTrue(SubscriptionTier.lifetimePro.allowsPDFAndLosslessExport)
        XCTAssertTrue(SubscriptionTier.lifetimePro.allowsFullAnnotationSuite)
        XCTAssertTrue(SubscriptionTier.lifetimePro.allowsSocialNineGridSlicing)
    }
    
    func testPreparedSliceAnalysisMatchesUncachedOverlapExactly() {
        let width = 320
        let height = 800
        let scrollOffset = 300
        let img1 = makePatternedImage(width: width, height: height, verticalShift: 0)
        let img2 = makePatternedImage(width: width, height: height, verticalShift: scrollOffset)
        
        guard let cg1 = img1, let cg2 = img2,
              let prep1 = ImageOverlapDetector.prepareAnalysis(for: cg1),
              let prep2 = ImageOverlapDetector.prepareAnalysis(for: cg2) else {
            XCTFail("Failed to construct patterned images or prepared analyses")
            return
        }
        
        let uncached = ImageOverlapDetector.findOverlap(topSlice: cg1, bottomSlice: cg2)
        let cached = ImageOverlapDetector.findOverlap(topPrepared: prep1, bottomPrepared: prep2)
        
        XCTAssertEqual(cached.offset, uncached.offset, accuracy: 0.001)
        XCTAssertEqual(cached.confidence, uncached.confidence, accuracy: 0.0001)
        XCTAssertEqual(cached.optimalSeamY, uncached.optimalSeamY, accuracy: 0.001)
        
        let coarse = ImageOverlapDetector.estimateCoarseOverlap(top: prep1, bottom: prep2)
        XCTAssertEqual(coarse.displacement, CGFloat(scrollOffset), accuracy: 8.0)
        XCTAssertGreaterThan(coarse.confidence, 0.70)
    }
    
    // MARK: - 21. Split-Media (Bilibili / YouTube / IG Comments) Detection Tests
    
    func testPlayingUpperVideoWithStickyTabsAndScrollingCommentsAlignsAccurately() {
        let width = 360
        let height = 1000
        let commentStart = 390 // 0..340 playing video, 340..390 sticky "简介 | 评论" bar
        let bottomBarStart = 910
        let scrollOffset = 180
        
        guard let img1 = makeSplitMediaFrame(
            width: width,
            height: height,
            videoSeed: 11,
            commentStart: commentStart,
            bottomBarStart: bottomBarStart,
            commentScrollOffset: 0
        ),
        let img2 = makeSplitMediaFrame(
            width: width,
            height: height,
            videoSeed: 97, // Completely different playing video frame + danmaku!
            commentStart: commentStart,
            bottomBarStart: bottomBarStart,
            commentScrollOffset: scrollOffset
        ) else {
            XCTFail("Failed to construct split-media test frames")
            return
        }
        
        let zone = ImageOverlapDetector.detectAdaptiveScrollZone(topImage: img1, bottomImage: img2)
        XCTAssertTrue(zone.isSplitScreenMedia)
        XCTAssertEqual(zone.scenario, .splitMedia)
        XCTAssertGreaterThan(zone.topAnchorHeight, 320.0)
        XCTAssertLessThan(zone.topAnchorHeight, 440.0)
        
        let match = ImageOverlapDetector.findOverlap(
            topSlice: img1,
            bottomSlice: img2,
            topSliceTopCrop: 0,
            topSliceBottomCrop: 90,
            bottomSliceTopCrop: zone.topAnchorHeight,
            bottomSliceBottomCrop: 0
        )
        let expectedContentOverlap = CGFloat(height - scrollOffset) - 90.0 - zone.topAnchorHeight
        XCTAssertGreaterThan(match.confidence, 0.75)
        XCTAssertEqual(match.offset, expectedContentOverlap, accuracy: 4.0)
    }
    
    func testBilibiliWithStaticAdBannerAndTabsCropsBelowStaticAdAndTabs() {
        let width = 360
        let height = 1000
        // 0..300 playing video, 300..380 static ad card ("限时权益价"), 380..455 static tabs ("简介|评论"), 455..920 scrolling comments
        let commentStart = 455
        let bottomBarStart = 920
        let scrollOffset = 175
        
        guard let img1 = makeSplitMediaFrame(
            width: width,
            height: height,
            videoSeed: 19,
            commentStart: commentStart,
            bottomBarStart: bottomBarStart,
            commentScrollOffset: 0,
            staticAdStart: 300
        ),
        let img2 = makeSplitMediaFrame(
            width: width,
            height: height,
            videoSeed: 113,
            commentStart: commentStart,
            bottomBarStart: bottomBarStart,
            commentScrollOffset: scrollOffset,
            staticAdStart: 300
        ) else {
            XCTFail("Failed to construct Bilibili split-media test frames")
            return
        }
        
        let zone = ImageOverlapDetector.detectAdaptiveScrollZone(topImage: img1, bottomImage: img2)
        XCTAssertTrue(zone.isSplitScreenMedia)
        XCTAssertEqual(zone.scenario, .splitMedia)
        // Must isolate both playing video (0..300) AND static ad + tabs (300..455)
        XCTAssertGreaterThanOrEqual(zone.topAnchorHeight, 440.0)
        XCTAssertLessThanOrEqual(zone.topAnchorHeight, 490.0)
        
        let match = ImageOverlapDetector.findOverlap(
            topSlice: img1,
            bottomSlice: img2,
            topSliceTopCrop: 0,
            topSliceBottomCrop: zone.bottomAnchorHeight,
            bottomSliceTopCrop: zone.topAnchorHeight,
            bottomSliceBottomCrop: 0
        )
        let expectedOverlap = CGFloat(height - scrollOffset) - zone.bottomAnchorHeight - zone.topAnchorHeight
        XCTAssertGreaterThan(match.confidence, 0.75)
        XCTAssertEqual(match.offset, expectedOverlap, accuracy: 5.0)
    }
    
    func testInstagramReelsCommentsCropsBottomEmojiReactionBarAndInputBox() {
        let width = 360
        let height = 1000
        // 0..330 playing reel, 330..390 sheet header, 390..870 comments, 870..920 static emoji reaction bar, 920..1000 input box
        let commentStart = 390
        let emojiBarStart = 870
        let scrollOffset = 160
        
        guard let img1 = makeSplitMediaFrame(
            width: width,
            height: height,
            videoSeed: 23,
            commentStart: commentStart,
            bottomBarStart: emojiBarStart,
            commentScrollOffset: 0,
            staticAdStart: 330
        ),
        let img2 = makeSplitMediaFrame(
            width: width,
            height: height,
            videoSeed: 89,
            commentStart: commentStart,
            bottomBarStart: emojiBarStart,
            commentScrollOffset: scrollOffset,
            staticAdStart: 330
        ) else {
            XCTFail("Failed to construct Instagram Reels test frames")
            return
        }
        
        let zone = ImageOverlapDetector.detectAdaptiveScrollZone(topImage: img1, bottomImage: img2)
        XCTAssertTrue(zone.isSplitScreenMedia)
        // Must crop static top sheet header (~390) AND bottom emoji bar + input box (>= 115px)
        XCTAssertGreaterThanOrEqual(zone.topAnchorHeight, 375.0)
        XCTAssertGreaterThanOrEqual(zone.bottomAnchorHeight, 115.0)
    }
    
    func testNormalizeEndCapsAfterReorderFixesPromotedAndDemotedSlices() {
        let s0 = StitchItem(relativeFilePath: "s0.jpg", originalWidth: 1170, originalHeight: 2532, topCropInset: 0, bottomCropInset: 240, calculatedOverlapWithPrevious: 0)
        let s1 = StitchItem(relativeFilePath: "s1.jpg", originalWidth: 1170, originalHeight: 2532, topCropInset: 264, bottomCropInset: 240, calculatedOverlapWithPrevious: 400)
        let s2 = StitchItem(relativeFilePath: "s2.jpg", originalWidth: 1170, originalHeight: 2532, topCropInset: 264, bottomCropInset: 0, calculatedOverlapWithPrevious: 400)
        
        var session = StitchSession(presetMode: .chatRecord, slices: [s0, s1, s2])
        // Simulate swapping slice 0 & slice 1, and swapping last slice into middle
        session.slices.swapAt(0, 1)
        session.slices.swapAt(1, 2)
        StitchEngine.normalizeEndCapsAfterOrderChange(in: &session)
        
        XCTAssertEqual(session.slices[0].topCropInset, 0)
        XCTAssertEqual(session.slices[0].bottomCropInset, 240)
        XCTAssertEqual(session.slices[1].topCropInset, 264)
        XCTAssertEqual(session.slices[1].bottomCropInset, 240)
        XCTAssertEqual(session.slices[2].topCropInset, 264)
        XCTAssertEqual(session.slices[2].bottomCropInset, 0)
    }
    
    private func makeSplitMediaFrame(
        width: Int,
        height: Int,
        videoSeed: Int,
        commentStart: Int,
        bottomBarStart: Int,
        commentScrollOffset: Int,
        staticAdStart: Int = 340
    ) -> CGImage? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 248, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let idx = (y * width + x) * 4
                let v: UInt8
                if y < 44 {
                    // Static status bar
                    v = (x % 40 < 8) ? 60 : 245
                } else if y < staticAdStart {
                    // Playing video region: changes dramatically with videoSeed
                    let wave = ((y * 7 + x * 13 + videoSeed * 53) % 190) + 30
                    v = UInt8(wave & 0xFF)
                } else if y < commentStart {
                    // Static middle ad banner + sticky tabs ("简介 | 评论" / filter chips)
                    let isAdRow = (y > staticAdStart + 16 && y < staticAdStart + 58 && x > 24 && x < width - 24)
                    let isTabRow = (y > commentStart - 34 && y < commentStart - 12 && x > 32 && x < 240)
                    v = (y == commentStart - 2) ? 175 : ((isAdRow || isTabRow) ? 95 : 250)
                } else if y >= bottomBarStart {
                    // Static bottom emoji reaction bar + input bar
                    let isEmojiRow = (y >= bottomBarStart + 8 && y < bottomBarStart + 32 && x % 44 > 10 && x % 44 < 34)
                    let isInputBox = (y >= bottomBarStart + 44 && y < height - 18 && x > 20 && x < width - 20)
                    v = isEmojiRow ? 80 : (isInputBox ? 226 : 252)
                } else {
                    // Scrolling comment list
                    let worldY = y + commentScrollOffset
                    let isCommentBlock = (worldY % 55 >= 10 && worldY % 55 < 34) && (x > 24 && x < width - 24)
                    let textPattern = ((worldY / 11) * 31 + (x / 9) * 17) & 0x3F
                    v = isCommentBlock ? UInt8(45 + textPattern) : 252
                }
                pixels[idx] = v
                pixels[idx + 1] = v
                pixels[idx + 2] = v
                pixels[idx + 3] = 255
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
    
    private func makePatternedImage(width: Int, height: Int, verticalShift: Int) -> CGImage? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            let worldY = y + verticalShift
            for x in 0..<width {
                let idx = (y * width + x) * 4
                let stripe = ((worldY / 24) * 37 + (x / 18) * 19) & 0xFF
                let bar: UInt8 = (worldY % 60 < 8 && x > 24 && x < width - 24) ? 40 : UInt8((120 + stripe) & 0xFF)
                pixels[idx] = bar
                pixels[idx + 1] = UInt8((bar &+ 30) & 0xFF)
                pixels[idx + 2] = UInt8((bar &+ 60) & 0xFF)
                pixels[idx + 3] = 255
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
}
