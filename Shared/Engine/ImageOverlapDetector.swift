import Foundation
import CoreGraphics
#if canImport(Accelerate)
import Accelerate
#endif

public struct OverlapMatchResult {
    public let offset: CGFloat
    public let confidence: Double
    public let optimalSeamY: CGFloat
    
    public init(offset: CGFloat, confidence: Double, optimalSeamY: CGFloat) {
        self.offset = offset
        self.confidence = confidence
        self.optimalSeamY = optimalSeamY
    }
}

public struct StaticChromeDetectionResult {
    public let topBarHeight: CGFloat
    public let bottomBarHeight: CGFloat
    
    public init(topBarHeight: CGFloat, bottomBarHeight: CGFloat) {
        self.topBarHeight = topBarHeight
        self.bottomBarHeight = bottomBarHeight
    }
}

public struct ScrollZoneDetectionResult {
    public let topAnchorHeight: CGFloat
    public let bottomAnchorHeight: CGFloat
    public let isSplitScreenMedia: Bool
    public let isChatAppDetected: Bool
    public let isCardFeedDetected: Bool
    public let isWebArticleDetected: Bool
    public let scrollVelocityEstimate: CGFloat
    public let confidence: Double
    public let scenario: AppLayoutScenario
    
    public init(
        topAnchorHeight: CGFloat,
        bottomAnchorHeight: CGFloat,
        isSplitScreenMedia: Bool,
        isChatAppDetected: Bool = false,
        isCardFeedDetected: Bool = false,
        isWebArticleDetected: Bool = false,
        scrollVelocityEstimate: CGFloat,
        confidence: Double,
        scenario: AppLayoutScenario = .generalScroll
    ) {
        self.topAnchorHeight = topAnchorHeight
        self.bottomAnchorHeight = bottomAnchorHeight
        self.isSplitScreenMedia = isSplitScreenMedia
        self.isChatAppDetected = isChatAppDetected
        self.isCardFeedDetected = isCardFeedDetected
        self.isWebArticleDetected = isWebArticleDetected
        self.scrollVelocityEstimate = scrollVelocityEstimate
        self.confidence = confidence
        self.scenario = scenario
    }
}

public struct ImageBuffer2D {
    public let width: Int
    public let height: Int
    public let data: [UInt8]
    public let scaleX: CGFloat
    public let scaleY: CGFloat
    
    public init(width: Int, height: Int, data: [UInt8], scaleX: CGFloat, scaleY: CGFloat) {
        self.width = width
        self.height = height
        self.data = data
        self.scaleX = scaleX
        self.scaleY = scaleY
    }
    
    @inline(__always)
    public func pixel(x: Int, y: Int) -> UInt8 {
        return data[y * width + x]
    }
}

public struct ImageProfile1D {
    public let luminance: [Double]
    public let horizontalEdgeEnergy: [Double]
    public let combinedFeature: [Double]
    
    public init(luminance: [Double], horizontalEdgeEnergy: [Double], combinedFeature: [Double]? = nil) {
        self.luminance = luminance
        self.horizontalEdgeEnergy = horizontalEdgeEnergy
        if let combined = combinedFeature {
            self.combinedFeature = combined
        } else {
            var combined = [Double](repeating: 0.0, count: luminance.count)
            for i in 0..<luminance.count {
                let lum = luminance[i]
                let edge = i < horizontalEdgeEnergy.count ? horizontalEdgeEnergy[i] : 0.0
                combined[i] = lum * 0.35 + edge * 0.65
            }
            self.combinedFeature = combined
        }
    }
}

public struct PreparedSliceAnalysis {
    public let image: CGImage
    public let width: Int
    public let height: Int
    public let buffer: ImageBuffer2D
    let fingerprint: ImageOverlapDetector.ColumnFingerprintData
}

public final class ImageOverlapDetector {
    
    // MARK: - Column Fingerprint Data Structure
    
    struct ColumnFingerprintData {
        let sampleWidth: Int
        let height: Int
        let numCols: Int
        let samples: [UInt8]
        let rowVariance: [Double]
    }
    
    /// Precomputes the 480px grayscale buffer and 32-column structural fingerprint once per slice
    /// so trimming, sequence ordering, deduplication, and final alignment share the exact same features.
    public static func prepareAnalysis(for image: CGImage) -> PreparedSliceAnalysis? {
        guard image.width > 0, image.height > 100,
              let buffer = createGrayscaleBuffer(from: image, targetWidth: 480) else {
            return nil
        }
        let fingerprint = extractFingerprint(buffer: buffer)
        return PreparedSliceAnalysis(
            image: image,
            width: image.width,
            height: image.height,
            buffer: buffer,
            fingerprint: fingerprint
        )
    }
    
    /// Fast coarse-only overlap check reusing precomputed buffers (no subpixel or seam carving pass).
    /// Used for transition trimming and sequence order voting without affecting final alignment precision.
    public static func estimateCoarseOverlap(
        top: PreparedSliceAnalysis,
        bottom: PreparedSliceAnalysis
    ) -> (offset: CGFloat, confidence: Double, displacement: CGFloat) {
        let origW = min(top.width, bottom.width)
        guard origW > 0, top.height > 100, bottom.height > 100 else {
            return (0, 0, 0)
        }
        
        let chrome = analyzeStaticChrome(topFP: top.fingerprint, botFP: bottom.fingerprint)
        let resolved = resolveDisplacementWithSplitMediaSupport(
            topFP: top.fingerprint,
            botFP: bottom.fingerprint,
            baseTopChrome: chrome.topChromeRows,
            baseBotChrome: chrome.botChromeRows
        )
        
        let displacementPx = resolved.displacement * top.buffer.scaleY
        let overlap = max(0.0, CGFloat(top.height) - displacementPx)
        guard resolved.confidence > 0.20, resolved.displacement > 2.0, overlap > 10 else {
            return (0, resolved.confidence, displacementPx)
        }
        return (overlap, resolved.confidence, displacementPx)
    }
    
    // MARK: - 2D Grayscale Bitmap Downsampler
    
    /// Downscales a high-resolution screenshot into a standardized 2D grayscale analysis buffer (width ~320).
    public static func createGrayscaleBuffer(from cgImage: CGImage, targetWidth: Int = 320) -> ImageBuffer2D? {
        let origW = cgImage.width
        let origH = cgImage.height
        guard origW > 0, origH > 0 else { return nil }
        
        let tW = min(targetWidth, origW)
        let tH = max(1, Int(round(CGFloat(origH) * CGFloat(tW) / CGFloat(origW))))
        
        var bytes = [UInt8](repeating: 0, count: tW * tH)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &bytes,
            width: tW,
            height: tH,
            bitsPerComponent: 8,
            bytesPerRow: tW,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }
        
        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: tW, height: tH))
        
        let sX = CGFloat(origW) / CGFloat(tW)
        let sY = CGFloat(origH) / CGFloat(tH)
        return ImageBuffer2D(width: tW, height: tH, data: bytes, scaleX: sX, scaleY: sY)
    }
    
    // MARK: - Spatial Column Fingerprint Extraction
    
    /// Extracts a 32-column vertical spatial fingerprint and row variances across the screen.
    private static func extractFingerprint(buffer: ImageBuffer2D, numCols: Int = 32) -> ColumnFingerprintData {
        let W = buffer.width
        let H = buffer.height
        let marginX = max(8, Int(Double(W) * 0.05))
        let activeWidth = max(20, W - 2 * marginX)
        
        var colX = [Int](repeating: 0, count: numCols)
        for m in 0..<numCols {
            colX[m] = marginX + Int(round(Double(m) * Double(activeWidth - 1) / Double(numCols - 1)))
        }
        
        var samples = [UInt8](repeating: 0, count: H * numCols)
        var variances = [Double](repeating: 0.0, count: H)
        
        buffer.data.withUnsafeBufferPointer { bufPtr in
            guard let base = bufPtr.baseAddress else { return }
            for y in 0..<H {
                let rowOffset = y * W
                let outOffset = y * numCols
                var sumVal: Int = 0
                var sumSqVal: Int = 0
                for m in 0..<numCols {
                    let v = Int(base[rowOffset + colX[m]])
                    samples[outOffset + m] = UInt8(v)
                    sumVal += v
                    sumSqVal += v * v
                }
                let mean = Double(sumVal) / Double(numCols)
                variances[y] = max(0.0, (Double(sumSqVal) / Double(numCols)) - (mean * mean))
            }
        }
        
        return ColumnFingerprintData(
            sampleWidth: W,
            height: H,
            numCols: numCols,
            samples: samples,
            rowVariance: variances
        )
    }
    
    // MARK: - Static Chrome Isolation
    
    /// Detects repeating static top navigation bars and bottom tab/input bars
    /// by comparing the 32-column fingerprints of identical row positions.
    private static func analyzeStaticChrome(
        topFP: ColumnFingerprintData,
        botFP: ColumnFingerprintData
    ) -> (topChromeRows: Int, botChromeRows: Int) {
        let H = min(topFP.height, botFP.height)
        let numCols = topFP.numCols
        
        var staticDiff = [Double](repeating: 0.0, count: H)
        for y in 0..<H {
            let off = y * numCols
            var diffSum: Int = 0
            for m in 0..<numCols {
                diffSum += abs(Int(topFP.samples[off + m]) - Int(botFP.samples[off + m]))
            }
            staticDiff[y] = Double(diffSum) / Double(numCols)
        }
        
        let minTailReserve = max(80, H / 9)
        
        // Scan from top downward for moving content
        var movingStartTop = 0
        let maxTopScan = min(Int(Double(H) * 0.65), max(1, H - minTailReserve))
        var consecutiveMoving = 0
        for y in 0..<maxTopScan {
            let isMoving = (staticDiff[y] > 11.0) && (topFP.rowVariance[y] > 3.0 || botFP.rowVariance[y] > 3.0)
            if isMoving {
                consecutiveMoving += 1
                if consecutiveMoving >= 3 {
                    movingStartTop = max(0, y - 2)
                    break
                }
            } else {
                consecutiveMoving = 0
            }
        }
        
        // Covers standard iOS navigation bar plus search/tab headers (~19% height ceiling)
        let maxStandardNavScan = max(60, min(Int(Double(H) * 0.19), max(60, H - minTailReserve)))
        let mediaThreshold = max(25, Int(Double(H) * 0.042))
        
        // Extended static media verification (e.g. video player in Xiaohongshu video notes)
        var hasExtendedMedia = false
        if movingStartTop > maxStandardNavScan {
            var mediaTexturedCount = 0
            for y in maxStandardNavScan..<movingStartTop {
                if staticDiff[y] < 8.0 && (topFP.rowVariance[y] > 10.0 || botFP.rowVariance[y] > 10.0) {
                    mediaTexturedCount += 1
                }
            }
            if mediaTexturedCount >= mediaThreshold {
                hasExtendedMedia = true
            }
        }
        
        // Hairline separator snap for standard iOS navigation bar (starts below status bar)
        let topHairlineScanMin = max(24, Int(Double(H) * 0.048))
        var bestTopHairline = 0
        let hairlineScanEnd = (movingStartTop > topHairlineScanMin && movingStartTop <= maxStandardNavScan + 5) ? movingStartTop : maxStandardNavScan
        if hairlineScanEnd >= topHairlineScanMin {
            for y in stride(from: hairlineScanEnd, through: topHairlineScanMin, by: -1) {
                guard y > 0, y < H else { continue }
                if staticDiff[y] < 8.0 && staticDiff[y - 1] < 8.0 {
                    let off0 = (y - 1) * numCols
                    let off1 = y * numCols
                    var transitionCols = 0
                    var edgeSum = 0
                    for m in 0..<numCols {
                        let diff = abs(Int(topFP.samples[off1 + m]) - Int(topFP.samples[off0 + m]))
                        edgeSum += diff
                        if diff > 14 {
                            transitionCols += 1
                        }
                    }
                    let edgeMean = Double(edgeSum) / Double(numCols)
                    if transitionCols >= Int(Double(numCols) * 0.65) && edgeMean > 12.0 {
                        bestTopHairline = y
                        break
                    }
                }
            }
        }
        
        // Find deepest static feature row in top navigation zone (Dynamic Island, time/battery, back button, title text)
        var lastStaticFeatureTop = 0
        var confirmedTopCount = 0
        for y in 0..<maxStandardNavScan {
            if staticDiff[y] < 8.0 && (topFP.rowVariance[y] > 2.0 || botFP.rowVariance[y] > 2.0) {
                lastStaticFeatureTop = y
                confirmedTopCount += 1
            }
        }
        
        let minNavFallback = max(60, Int(Double(H) * 0.112))
        let topFeaturePad = max(4, Int(Double(H) * 0.005))
        var topChrome = 0
        if hasExtendedMedia {
            topChrome = movingStartTop
        } else if bestTopHairline > 0 {
            topChrome = bestTopHairline
        } else if movingStartTop > 0 && movingStartTop <= maxStandardNavScan {
            topChrome = movingStartTop
        } else if confirmedTopCount >= 2 {
            // Whitespace below title text (e.g. WeChat chat background): navigation bar ends after title text features
            topChrome = min(maxStandardNavScan, max(minNavFallback, lastStaticFeatureTop + topFeaturePad))
        } else {
            topChrome = 0
        }
        
        // Scan from bottom upward for moving content
        var movingStartBot = 0
        let maxBotScan = min(Int(Double(H) * 0.35), max(1, H - minTailReserve))
        consecutiveMoving = 0
        for i in 0..<maxBotScan {
            let y = H - 1 - i
            guard y >= 0 else { break }
            let isMoving = (staticDiff[y] > 11.0) && (topFP.rowVariance[y] > 3.0 || botFP.rowVariance[y] > 3.0)
            if isMoving {
                consecutiveMoving += 1
                if consecutiveMoving >= 3 {
                    movingStartBot = max(0, i - 2)
                    break
                }
            } else {
                consecutiveMoving = 0
            }
        }
        
        let maxStandardBotScan = max(50, min(Int(Double(H) * 0.145), max(50, H - minTailReserve)))
        let botHairlineScanMin = max(16, Int(Double(H) * 0.030))
        
        // Hairline separator snap for standard bottom bar (e.g. WeChat chat input bar separator)
        var bestBotHairline = 0
        let botHairlineScanEnd = (movingStartBot > botHairlineScanMin && movingStartBot <= maxStandardBotScan + 5) ? movingStartBot : maxStandardBotScan
        if botHairlineScanEnd >= botHairlineScanMin {
            for i in stride(from: botHairlineScanEnd, through: botHairlineScanMin, by: -1) {
                let y = H - 1 - i
                guard y > 0, y < H else { continue }
                if staticDiff[y] < 8.0 && staticDiff[y - 1] < 8.0 {
                    let off0 = (y - 1) * numCols
                    let off1 = y * numCols
                    var transitionCols = 0
                    var edgeSum = 0
                    for m in 0..<numCols {
                        let diff = abs(Int(topFP.samples[off1 + m]) - Int(topFP.samples[off0 + m]))
                        edgeSum += diff
                        if diff > 14 {
                            transitionCols += 1
                        }
                    }
                    let edgeMean = Double(edgeSum) / Double(numCols)
                    if transitionCols >= Int(Double(numCols) * 0.65) && edgeMean > 12.0 {
                        bestBotHairline = i
                        break
                    }
                }
            }
        }
        
        // Find highest static feature row in bottom bar zone (input box, voice icon, plus button, home indicator)
        var lastStaticFeatureBot = 0
        var confirmedBotCount = 0
        for i in 0..<maxStandardBotScan {
            let y = H - 1 - i
            guard y >= 0 else { break }
            if staticDiff[y] < 8.0 && (topFP.rowVariance[y] > 2.0 || botFP.rowVariance[y] > 2.0) {
                lastStaticFeatureBot = i
                confirmedBotCount += 1
            }
        }
        
        let minBotFallback = max(54, Int(Double(H) * 0.105))
        var botChrome = 0
        if bestBotHairline > 0 {
            botChrome = bestBotHairline
        } else if movingStartBot > 0 && movingStartBot <= maxStandardBotScan {
            botChrome = movingStartBot
        } else if confirmedBotCount >= 2 {
            // Whitespace above bottom bar (e.g. WeChat chat background): bottom bar ends before input bar features
            botChrome = min(maxStandardBotScan, max(minBotFallback, lastStaticFeatureBot + topFeaturePad))
        } else {
            botChrome = 0
        }
        
        return (topChrome, botChrome)
    }
    
    // MARK: - Global Spatial Displacement Search
    
    /// Evaluates stationary duplicate check and 1D SAD displacement correlation inside [yTop ..< yBot].
    private static func findDisplacementCandidate(
        topFP: ColumnFingerprintData,
        botFP: ColumnFingerprintData,
        topChrome: Int,
        botChrome: Int,
        expectedDisplacement: CGFloat? = nil
    ) -> (displacement: CGFloat, confidence: Double, meanScore: Double) {
        let H = min(topFP.height, botFP.height)
        let numCols = topFP.numCols
        
        let minSpan = max(30, Int(Double(H) * 0.04))
        let yTop = topChrome
        let yBot = H - botChrome
        guard yBot > yTop + minSpan else {
            return (0, 0, .greatestFiniteMagnitude)
        }
        
        let minD = max(4, H / 170)
        let minOverlapRows = max(15, Int(Double(H) * 0.022))
        let maxD = max(minD, yBot - yTop - minOverlapRows)
        
        // Precompute per-row static difference, duplicate check, and per-cell static flags in O(H * numCols)
        var rowStaticDiff = [Double](repeating: 0.0, count: H)
        var staticPixelFlags = [UInt8](repeating: 0, count: H * numCols)
        var dupDiffSum = 0
        var dupTexturedRows = 0
        var totalTexturedInZone = 0
        var totalMovingTexturedInZone = 0
        var isTexturedRow = [UInt8](repeating: 0, count: H)
        var isMovingRow = [UInt8](repeating: 0, count: H)
        
        for y in 0..<H {
            let off = y * numCols
            let textured = (topFP.rowVariance[y] > 3.5 || botFP.rowVariance[y] > 3.5)
            if textured { isTexturedRow[y] = 1 }
            
            var sSum = 0
            var rowDupClamped = 0
            for m in 0..<numCols {
                let d = abs(Int(topFP.samples[off + m]) - Int(botFP.samples[off + m]))
                sSum += d
                if d <= 3 { staticPixelFlags[off + m] = 1 }
                if textured { rowDupClamped += (d < 60 ? d : 60) }
            }
            let rDiff = Double(sSum) / Double(numCols)
            rowStaticDiff[y] = rDiff
            if rDiff > 4.5 { isMovingRow[y] = 1 }
            
            if y >= yTop && y < yBot && textured {
                dupDiffSum += rowDupClamped
                dupTexturedRows += 1
                totalTexturedInZone += 1
                if rDiff > 4.5 {
                    totalMovingTexturedInZone += 1
                }
            }
        }
        if dupTexturedRows >= 3 {
            let dupScore = Double(dupDiffSum) / Double(dupTexturedRows * numCols)
            if dupScore < 2.5 {
                return (0, 1.0, dupScore)
            }
        }
        
        var bestD = 0
        var minScore = Double.greatestFiniteMagnitude
        
        // Stage 1: Coarse sweep (stride 2) collecting top candidate valleys
        var topValleys: [(d: Int, score: Double)] = []
        var d = minD
        while d <= maxD {
            let score = scoreDisplacementCandidate(
                d: d,
                yTop: yTop,
                yBot: yBot,
                numCols: numCols,
                minOverlapRows: minOverlapRows,
                totalTexturedInZone: totalTexturedInZone,
                totalMovingTexturedInZone: totalMovingTexturedInZone,
                topSamples: topFP.samples,
                botSamples: botFP.samples,
                staticPixelFlags: staticPixelFlags,
                isTexturedRow: isTexturedRow,
                isMovingRow: isMovingRow,
                expectedDisplacement: expectedDisplacement
            )
            if score < minScore {
                minScore = score
                bestD = d
            }
            if score.isFinite {
                if let existingIdx = topValleys.firstIndex(where: { abs($0.d - d) <= 4 }) {
                    if score < topValleys[existingIdx].score {
                        topValleys[existingIdx] = (d, score)
                    }
                } else if topValleys.count < 4 {
                    topValleys.append((d, score))
                } else if let worstIdx = topValleys.indices.max(by: { topValleys[$0].score < topValleys[$1].score }),
                          score < topValleys[worstIdx].score {
                    topValleys[worstIdx] = (d, score)
                }
            }
            d += 2
        }
        
        var refineCenters: [Int] = topValleys.map(\.d)
        if (maxD - minD) % 2 != 0 {
            refineCenters.append(maxD)
        }
        if let expected = expectedDisplacement {
            refineCenters.append(max(minD, min(maxD, Int(round(expected)))))
        }
        
        // Stage 2: Exact single-row refinement around top coarse valleys
        var evaluated = Set<Int>()
        for center in refineCenters {
            let lo = max(minD, center - 2)
            let hi = min(maxD, center + 2)
            for candD in lo...hi {
                guard evaluated.insert(candD).inserted else { continue }
                let score = scoreDisplacementCandidate(
                    d: candD,
                    yTop: yTop,
                    yBot: yBot,
                    numCols: numCols,
                    minOverlapRows: minOverlapRows,
                    totalTexturedInZone: totalTexturedInZone,
                    totalMovingTexturedInZone: totalMovingTexturedInZone,
                    topSamples: topFP.samples,
                    botSamples: botFP.samples,
                    staticPixelFlags: staticPixelFlags,
                    isTexturedRow: isTexturedRow,
                    isMovingRow: isMovingRow,
                    expectedDisplacement: expectedDisplacement
                )
                if score < minScore {
                    minScore = score
                    bestD = candD
                }
            }
        }
        
        let forwardConfidence: Double
        if minScore < 30.0 {
            forwardConfidence = max(0.50, min(1.0, 1.0 - (minScore / 32.0)))
        } else {
            forwardConfidence = 0.0
        }
        
        return (CGFloat(bestD), forwardConfidence, minScore)
    }
    
    /// Evaluates a single candidate row displacement `d` using unsafe buffer pointers for high speed in Debug & Release builds.
    @inline(__always)
    private static func scoreDisplacementCandidate(
        d: Int,
        yTop: Int,
        yBot: Int,
        numCols: Int,
        minOverlapRows: Int,
        totalTexturedInZone: Int,
        totalMovingTexturedInZone: Int,
        topSamples: [UInt8],
        botSamples: [UInt8],
        staticPixelFlags: [UInt8],
        isTexturedRow: [UInt8],
        isMovingRow: [UInt8],
        expectedDisplacement: CGFloat?
    ) -> Double {
        let K = yBot - yTop - d
        guard K >= minOverlapRows else { return .greatestFiniteMagnitude }
        
        var movingTexturedSum: Int = 0
        var movingTexturedRows: Int = 0
        var texturedSum: Int = 0
        var texturedRows: Int = 0
        var totalSum: Int = 0
        let needAllRows = (totalTexturedInZone < 3)
        
        topSamples.withUnsafeBufferPointer { topPtr in
            botSamples.withUnsafeBufferPointer { botPtr in
                staticPixelFlags.withUnsafeBufferPointer { staticPtr in
                    guard let tBase = topPtr.baseAddress,
                          let bBase = botPtr.baseAddress,
                          let sBase = staticPtr.baseAddress else { return }
                    for k in 0..<K {
                        let yA = yTop + d + k
                        let yB = yTop + k
                        let textured = (isTexturedRow[yA] != 0 || isTexturedRow[yB] != 0)
                        if !textured && !needAllRows { continue }
                        
                        let offA = yA * numCols
                        let offB = yB * numCols
                        let moving = (isMovingRow[yA] != 0 || isMovingRow[yB] != 0)
                        
                        var rowDiff: Int = 0
                        for m in 0..<numCols {
                            let diff = abs(Int(tBase[offA + m]) - Int(bBase[offB + m]))
                            let clamped = diff < 60 ? diff : 60
                            if sBase[offB + m] != 0 && clamped > 6 {
                                rowDiff += (clamped >> 2)
                            } else {
                                rowDiff += clamped
                            }
                        }
                        
                        totalSum += rowDiff
                        if textured {
                            texturedSum += rowDiff
                            texturedRows += 1
                            if moving {
                                movingTexturedSum += rowDiff
                                movingTexturedRows += 1
                            }
                        }
                    }
                }
            }
        }
        
        let effectiveScore: Double
        if totalMovingTexturedInZone >= 3 && movingTexturedRows >= 3 {
            let meanDiff = Double(movingTexturedSum) / Double(movingTexturedRows * numCols)
            let textureSupport = min(1.0, Double(movingTexturedRows) / Double(max(3, totalMovingTexturedInZone)))
            effectiveScore = meanDiff - (textureSupport * 1.0)
        } else if texturedRows >= 3 {
            let meanDiff = Double(texturedSum) / Double(texturedRows * numCols)
            let textureSupport = min(1.0, Double(texturedRows) / Double(max(3, totalTexturedInZone)))
            effectiveScore = meanDiff - (textureSupport * 0.8)
        } else {
            effectiveScore = (Double(totalSum) / Double(K * numCols)) + 15.0
        }
        
        var velocityPenalty = 0.0
        if let expected = expectedDisplacement {
            let dist = abs(CGFloat(d) - expected)
            velocityPenalty = Double(dist / 50.0) * 0.15
        }
        return effectiveScore + velocityPenalty
    }
    
    /// Computes average clamped row SAD between topFP[y + d] and botFP[y] over textured rows in [yStart ..< yEnd].
    private static func evaluateBandRowDiff(
        topFP: ColumnFingerprintData,
        botFP: ColumnFingerprintData,
        yStart: Int,
        yEnd: Int,
        d: Int
    ) -> (meanDiff: Double, texturedRows: Int) {
        let H = min(topFP.height, botFP.height)
        let numCols = topFP.numCols
        let clampedStart = max(0, yStart)
        let clampedEnd = min(yEnd, H - d)
        guard clampedEnd > clampedStart else { return (999.0, 0) }
        
        var sumDiff = 0
        var count = 0
        for y in clampedStart..<clampedEnd {
            let yA = y + d
            guard yA >= 0, yA < H else { continue }
            guard topFP.rowVariance[yA] > 3.5 || botFP.rowVariance[y] > 3.5 else { continue }
            let offA = yA * numCols
            let offB = y * numCols
            var rowDiff = 0
            for m in 0..<numCols {
                rowDiff += min(abs(Int(topFP.samples[offA + m]) - Int(botFP.samples[offB + m])), 60)
            }
            sumDiff += rowDiff
            count += 1
        }
        guard count > 0 else { return (999.0, 0) }
        return (Double(sumDiff) / Double(count * numCols), count)
    }
    
    /// Resolves displacement while isolating playing or animated upper-half video players
    /// (Bilibili, YouTube, Instagram Reels comments, Douyin, Xiaohongshu video notes) without affecting normal full-screen feeds.
    private static func resolveDisplacementWithSplitMediaSupport(
        topFP: ColumnFingerprintData,
        botFP: ColumnFingerprintData,
        baseTopChrome: Int,
        baseBotChrome: Int,
        expectedDisplacement: CGFloat? = nil
    ) -> (displacement: CGFloat, confidence: Double, effectiveTopChrome: Int, effectiveBotChrome: Int, isSplitMedia: Bool) {
        let H = min(topFP.height, botFP.height)
        let numCols = topFP.numCols
        let baseMatch = findDisplacementCandidate(
            topFP: topFP,
            botFP: botFP,
            topChrome: baseTopChrome,
            botChrome: baseBotChrome,
            expectedDisplacement: expectedDisplacement
        )
        
        // Fast path: static chrome already isolated split-media (>19% H), OR full-screen match is crisp & upper band agrees cleanly
        if baseMatch.confidence >= 0.72 {
            if baseTopChrome > Int(Double(H) * 0.19) {
                return (baseMatch.displacement, baseMatch.confidence, baseTopChrome, baseBotChrome, true)
            }
            let baseDInt = max(0, Int(round(baseMatch.displacement)))
            let upperBand = evaluateBandRowDiff(
                topFP: topFP,
                botFP: botFP,
                yStart: max(baseTopChrome, Int(Double(H) * 0.06)),
                yEnd: Int(Double(H) * 0.34),
                d: baseDInt
            )
            let upperMaxDiff = baseDInt == 0 ? 8.0 : 12.0
            if upperBand.texturedRows < 3 || upperBand.meanDiff <= upperMaxDiff {
                return (baseMatch.displacement, baseMatch.confidence, baseTopChrome, baseBotChrome, false)
            }
        }
        
        // Check lower scrollable comment core [48%..86%] / [40%..86%] whenever an upper video player,
        // middle static ad card, or sheet header/tabs disrupted full-screen matching.
        let splitSearchBot = max(baseBotChrome, Int(Double(H) * 0.14))
        let minSplitZoneH = max(45, Int(Double(H) * 0.14))
        let candidateTops = [Int(Double(H) * 0.48), Int(Double(H) * 0.40)]
        
        var bestSplitMatch: (displacement: CGFloat, confidence: Double, meanScore: Double, seedTop: Int)? = nil
        for seedTop in candidateTops {
            let effTop = max(baseTopChrome, seedTop)
            guard H - effTop - splitSearchBot >= minSplitZoneH else { continue }
            let m = findDisplacementCandidate(
                topFP: topFP,
                botFP: botFP,
                topChrome: effTop,
                botChrome: splitSearchBot,
                expectedDisplacement: expectedDisplacement
            )
            if m.confidence > (bestSplitMatch?.confidence ?? 0.0)
                || (m.confidence == bestSplitMatch?.confidence && m.meanScore < (bestSplitMatch?.meanScore ?? .greatestFiniteMagnitude)) {
                bestSplitMatch = (m.displacement, m.confidence, m.meanScore, effTop)
            }
        }
        
        guard let split = bestSplitMatch, split.confidence >= 0.62 else {
            let alreadySplit = baseTopChrome > Int(Double(H) * 0.19)
            return (baseMatch.displacement, baseMatch.confidence, baseTopChrome, baseBotChrome, alreadySplit)
        }
        
        let splitDInt = Int(round(split.displacement))
        let exactSplitBot = detectSplitBottomChrome(topFP: topFP, botFP: botFP, baseBotChrome: baseBotChrome, minTopGuard: split.seedTop)
        
        // Special case: lower comment area is completely stationary (d == 0, confidence == 1.0)
        // while upper video kept playing (causing baseMatch to fail duplicate check).
        if splitDInt == 0 {
            let upperAtZero = evaluateBandRowDiff(
                topFP: topFP,
                botFP: botFP,
                yStart: max(baseTopChrome, Int(Double(H) * 0.06)),
                yEnd: Int(Double(H) * 0.34),
                d: 0
            )
            if upperAtZero.texturedRows >= 3 && upperAtZero.meanDiff > 8.0 {
                return (0, 1.0, split.seedTop, exactSplitBot, true)
            }
        }
        
        guard split.displacement > 2.0 else {
            let alreadySplit = baseTopChrome > Int(Double(H) * 0.19)
            return (baseMatch.displacement, baseMatch.confidence, baseTopChrome, baseBotChrome, alreadySplit)
        }
        
        // Verify genuine split-media geometry:
        // 1. Lower band aligns crisply at splitD
        let lowerBandEnd = H - splitSearchBot
        let lowerWithSplit = evaluateBandRowDiff(topFP: topFP, botFP: botFP, yStart: split.seedTop, yEnd: lowerBandEnd, d: splitDInt)
        let upperCheckEnd = min(split.seedTop, Int(Double(H) * 0.36))
        let upperWithSplit = evaluateBandRowDiff(topFP: topFP, botFP: botFP, yStart: max(baseTopChrome, Int(Double(H) * 0.06)), yEnd: upperCheckEnd, d: splitDInt)
        
        let lowerDiffWithBase = evaluateBandRowDiff(
            topFP: topFP,
            botFP: botFP,
            yStart: split.seedTop,
            yEnd: lowerBandEnd,
            d: max(0, Int(round(baseMatch.displacement)))
        )
        
        let isSplitFasterCleaner = (baseMatch.confidence < 0.72)
            || (lowerWithSplit.meanDiff + 2.5 < lowerDiffWithBase.meanDiff)
            || (abs(split.displacement - baseMatch.displacement) > 3.0 && upperWithSplit.meanDiff > max(12.0, lowerWithSplit.meanDiff * 1.8))
        let upperNotTranslating = upperWithSplit.texturedRows >= 3 && upperWithSplit.meanDiff > max(11.0, lowerWithSplit.meanDiff * 1.8)
        
        guard isSplitFasterCleaner && upperNotTranslating else {
            let alreadySplit = baseTopChrome > Int(Double(H) * 0.19)
            return (baseMatch.displacement, baseMatch.confidence, baseTopChrome, baseBotChrome, alreadySplit)
        }
        
        // Locate a verified scrolling comment anchor first so upward tracing never starts inside a static tab bar.
        let matchThresh = max(12.0, lowerWithSplit.meanDiff * 2.4 + 5.0)
        var verifiedAnchorY = split.seedTop
        let anchorScanEnd = min(lowerBandEnd - 1, Int(Double(H) * 0.65))
        if anchorScanEnd > split.seedTop {
            for y in split.seedTop...anchorScanEnd {
                let yA = y + splitDInt
                guard yA < H else { break }
                guard topFP.rowVariance[yA] > 3.0 || botFP.rowVariance[y] > 3.0 else { continue }
                let offA = yA * numCols
                let offB = y * numCols
                var sDiff = 0
                var rDiff = 0
                for m in 0..<numCols {
                    sDiff += abs(Int(topFP.samples[offB + m]) - Int(botFP.samples[offB + m]))
                    rDiff += min(abs(Int(topFP.samples[offA + m]) - Int(botFP.samples[offB + m])), 60)
                }
                let meanS = Double(sDiff) / Double(numCols)
                let meanR = Double(rDiff) / Double(numCols)
                if meanS > 6.5 && meanR <= matchThresh {
                    verifiedAnchorY = y
                    break
                }
            }
        }
        
        // Trace upward from verifiedAnchorY to find where scrolling comments stop and static headers/tabs/ads begin.
        var exactTopBoundary = verifiedAnchorY
        var consecutiveMismatches = 0
        var staticBarrierCount = 0
        let scanFloor = max(baseTopChrome, Int(Double(H) * 0.16))
        if verifiedAnchorY > scanFloor {
            for y in stride(from: verifiedAnchorY, through: scanFloor, by: -1) {
                let yA = y + splitDInt
                guard yA >= 0, yA < H else { continue }
                let offA = yA * numCols
                let offB = y * numCols
                var rowDiff = 0
                var statDiff = 0
                for m in 0..<numCols {
                    rowDiff += min(abs(Int(topFP.samples[offA + m]) - Int(botFP.samples[offB + m])), 60)
                    statDiff += abs(Int(topFP.samples[offB + m]) - Int(botFP.samples[offB + m]))
                }
                let meanRowDiff = Double(rowDiff) / Double(numCols)
                let meanStatDiff = Double(statDiff) / Double(numCols)
                let isShiftTextured = (topFP.rowVariance[yA] > 3.0 || botFP.rowVariance[y] > 3.0)
                let isStaticRowTextured = (topFP.rowVariance[y] > 2.2 || botFP.rowVariance[y] > 2.2)
                
                // Static barrier check catches pinned ads, tab bars ("简介/评论"), filter chips, and sheet handles
                // even when they sit on sparse white backgrounds (only 2 textured rows needed to stop!).
                if isStaticRowTextured && meanStatDiff < 7.5 && (meanRowDiff > meanStatDiff + 4.0 || meanRowDiff > matchThresh) {
                    staticBarrierCount += 1
                    if staticBarrierCount >= 2 {
                        exactTopBoundary = min(verifiedAnchorY, max(exactTopBoundary, y + staticBarrierCount + 1))
                        break
                    }
                } else if isShiftTextured && meanRowDiff > matchThresh {
                    staticBarrierCount = 0
                    consecutiveMismatches += 1
                    if consecutiveMismatches >= 3 {
                        exactTopBoundary = min(verifiedAnchorY, y + 3)
                        break
                    }
                } else {
                    consecutiveMismatches = 0
                    if isShiftTextured {
                        staticBarrierCount = 0
                        exactTopBoundary = y
                    }
                }
            }
        }
        
        // Verify a sticky barrier exists between 17% H and exactTopBoundary (e.g. sticky "简介/评论" tabs, ad card, sheet header, or static letterbox).
        var stickyBarrierRows = 0
        let barrierStart = min(exactTopBoundary, Int(Double(H) * 0.17))
        if exactTopBoundary > barrierStart {
            for y in barrierStart..<exactTopBoundary {
                let off = y * numCols
                var sDiff = 0
                for m in 0..<numCols {
                    sDiff += abs(Int(topFP.samples[off + m]) - Int(botFP.samples[off + m]))
                }
                let meanSDiff = Double(sDiff) / Double(numCols)
                if meanSDiff < 9.5 && (topFP.rowVariance[y] > 2.2 || botFP.rowVariance[y] > 2.2) {
                    stickyBarrierRows += 1
                }
            }
        }
        
        let splitConfirmed = exactTopBoundary > Int(Double(H) * 0.19) && (stickyBarrierRows >= 2 || baseMatch.confidence < 0.55)
        guard splitConfirmed else {
            let alreadySplit = baseTopChrome > Int(Double(H) * 0.19)
            return (baseMatch.displacement, baseMatch.confidence, baseTopChrome, baseBotChrome, alreadySplit)
        }
        
        let reportSplitMedia = stickyBarrierRows >= 2 || exactTopBoundary > Int(Double(H) * 0.28)
        let resolvedTopChrome = reportSplitMedia ? exactTopBoundary : baseTopChrome
        return (split.displacement, split.confidence, resolvedTopChrome, exactSplitBot, reportSplitMedia)
    }
    
    /// Scans bottom 24% upward directly from staticDiff so tall bottom docks (like IG's emoji reaction bar + input box)
    /// are completely isolated without snapping prematurely onto an inner horizontal border line.
    private static func detectSplitBottomChrome(
        topFP: ColumnFingerprintData,
        botFP: ColumnFingerprintData,
        baseBotChrome: Int,
        minTopGuard: Int
    ) -> Int {
        let H = min(topFP.height, botFP.height)
        let numCols = topFP.numCols
        let maxBotScan = min(Int(Double(H) * 0.24), max(0, H - minTopGuard - 24))
        guard maxBotScan > 8 else { return baseBotChrome }
        
        var consecutiveMoving = 0
        var movingStartBot = 0
        for i in 0..<maxBotScan {
            let y = H - 1 - i
            let off = y * numCols
            var sDiff = 0
            for m in 0..<numCols {
                sDiff += abs(Int(topFP.samples[off + m]) - Int(botFP.samples[off + m]))
            }
            let meanS = Double(sDiff) / Double(numCols)
            let isMoving = meanS > 10.5 && (topFP.rowVariance[y] > 3.0 || botFP.rowVariance[y] > 3.0)
            if isMoving {
                consecutiveMoving += 1
                if consecutiveMoving >= 3 {
                    movingStartBot = max(0, i - 2)
                    break
                }
            } else {
                consecutiveMoving = 0
            }
        }
        return max(baseBotChrome, movingStartBot)
    }
    
    // MARK: - Full-Resolution 1-Pixel Subpixel Refinement
    
    /// Refines the coarse displacement to exact 1-pixel resolution using 3 distinct multi-band anchors
    /// inside the verified overlap region, followed by parabolic interpolation.
    private static func refineFullResolutionMultiBand(
        topImage: CGImage,
        bottomImage: CGImage,
        coarseDy: CGFloat,
        coarseConfidence: Double,
        scaleY: CGFloat,
        topCrop: CGFloat,
        botCrop: CGFloat,
        botRowVariances: [Double] = []
    ) -> (fineDisplacement: CGFloat, confidence: Double) {
        let origW = min(topImage.width, bottomImage.width)
        let origH = min(topImage.height, bottomImage.height)
        guard origW > 60, origH > 200 else {
            return (coarseDy * scaleY, coarseConfidence)
        }
        
        let targetDy = coarseDy * scaleY
        let rawOverlap = CGFloat(origH) - targetDy
        guard rawOverlap > 30 else {
            return (targetDy, coarseConfidence)
        }
        
        let startYB = topCrop + 10
        let endYB = min(CGFloat(origH) - botCrop - 20, rawOverlap - 10)
        guard endYB > startYB + 30 else {
            return (targetDy, coarseConfidence)
        }
        
        let patchH = 32
        // Full-width sampling (left avatars, center articles, 2-column feeds, and right replies)
        // with adaptive horizontal stride so per-row work stays O(280) pixels regardless of screen resolution.
        let startX = max(16, origW / 24)
        let sampleW = max(40, origW - 2 * startX)
        let colStride = max(2, sampleW / 280)
        let sampledColsPerRow = max(1, (sampleW + colStride - 1) / colStride)
        // Scale-adaptive search radius: guarantees capturing coarse estimation drift (up to 2.5 downscaled rows) on @3x displays
        let searchRadius = max(6, Int(ceil(scaleY * 2.5)))
        
        // 4-Zone dynamic peak anchor selection:
        // Divides the valid overlap into 4 zones and selects the peak-variance row in each zone
        // to ensure anchors land on actual chat bubbles and avatars rather than blank wallpaper.
        var targetYBs: [Int] = []
        if !botRowVariances.isEmpty && endYB > startYB + 40 {
            let minRow = Int(startYB / scaleY)
            let maxRow = Int(endYB / scaleY)
            let span = maxRow - minRow
            if span >= 8 {
                for z in 0..<4 {
                    let zStart = minRow + Int(Double(z) * Double(span) / 4.0)
                    let zEnd = minRow + Int(Double(z + 1) * Double(span) / 4.0)
                    var bestR = zStart + (zEnd - zStart) / 2
                    var bestVar = 0.0
                    for r in zStart..<min(zEnd, botRowVariances.count) {
                        if botRowVariances[r] > bestVar {
                            bestVar = botRowVariances[r]
                            bestR = r
                        }
                    }
                    let candidateYB = Int(round(CGFloat(bestR) * scaleY))
                    if candidateYB + patchH < origH {
                        targetYBs.append(candidateYB)
                    }
                }
            }
        }
        
        if targetYBs.isEmpty {
            let anchorRatios: [CGFloat] = [0.20, 0.40, 0.60, 0.80]
            for ratio in anchorRatios {
                let yB = Int(startYB + (endYB - startYB) * ratio)
                if yB + patchH < origH {
                    targetYBs.append(yB)
                }
            }
        }
        
        var refinedVotes: [CGFloat] = []
        var bestErrors: [Double] = []
        let colorSpace = CGColorSpaceCreateDeviceGray()
        
        for yB in targetYBs {
            guard yB + patchH < origH else { continue }
            
            var patchB = [UInt8](repeating: 0, count: sampleW * patchH)
            guard let ctxB = CGContext(
                data: &patchB,
                width: sampleW,
                height: patchH,
                bitsPerComponent: 8,
                bytesPerRow: sampleW,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { continue }
            ctxB.interpolationQuality = .none
            ctxB.draw(bottomImage, in: CGRect(x: -startX, y: -yB, width: origW, height: origH))
            
            var sumVal = 0
            var sumSqVal = 0
            let totalPix = sampleW * patchH
            for b in patchB {
                let v = Int(b)
                sumVal += v
                sumSqVal += v * v
            }
            let mean = Double(sumVal) / Double(totalPix)
            let variance = (Double(sumSqVal) / Double(totalPix)) - (mean * mean)
            guard variance > 2.5 else { continue }
            
            let baseYA = yB + Int(round(targetDy))
            let searchMinYA = baseYA - searchRadius
            let searchMaxYA = baseYA + searchRadius
            guard searchMinYA >= 0, searchMaxYA + patchH <= origH else { continue }
            
            let stripH = (searchMaxYA - searchMinYA) + patchH
            var stripA = [UInt8](repeating: 0, count: sampleW * stripH)
            guard let ctxA = CGContext(
                data: &stripA,
                width: sampleW,
                height: stripH,
                bitsPerComponent: 8,
                bytesPerRow: sampleW,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { continue }
            ctxA.interpolationQuality = .none
            ctxA.draw(topImage, in: CGRect(x: -startX, y: -searchMinYA, width: origW, height: origH))
            
            var bestDelta = 0
            var minMAD = Double.greatestFiniteMagnitude
            var errorMap: [Int: Double] = [:]
            
            for delta in (-searchRadius)...searchRadius {
                let offA = (delta + searchRadius) * sampleW
                var diffSum = 0
                for r in 0..<patchH {
                    let rA = offA + r * sampleW
                    let rB = r * sampleW
                    for c in stride(from: 0, to: sampleW, by: colStride) {
                        let diff = abs(Int(stripA[rA + c]) - Int(patchB[rB + c]))
                        diffSum += min(diff, 60) // Huber robust penalty against local avatars/badges
                    }
                }
                let mad = Double(diffSum) / Double(sampledColsPerRow * patchH)
                errorMap[delta] = mad
                if mad < minMAD {
                    minMAD = mad
                    bestDelta = delta
                }
            }
            
            if minMAD < 28.0 {
                var subDelta = CGFloat(bestDelta)
                if let e0 = errorMap[bestDelta],
                   let eM1 = errorMap[bestDelta - 1],
                   let eP1 = errorMap[bestDelta + 1] {
                    let denom = 2.0 * (eM1 + eP1 - 2.0 * e0)
                    if abs(denom) > 0.0001 {
                        let shift = (eM1 - eP1) / denom
                        if abs(shift) <= 0.5 {
                            subDelta += CGFloat(shift)
                        }
                    }
                }
                let fineDy = round(targetDy) + subDelta
                refinedVotes.append(fineDy)
                bestErrors.append(minMAD)
            }
        }
        
        guard !refinedVotes.isEmpty else {
            // Preserve honest confidence when subpixel patches fail so weak/bad seams are never disguised as 0.8
            let fallbackConf = coarseConfidence < 0.65 ? min(coarseConfidence, 0.45) : coarseConfidence * 0.90
            return (targetDy, fallbackConf)
        }
        
        // Robust consensus clustering: reject outlier votes from live reaction animations,
        // typing indicator dots, or dynamically updating relative timestamp badges ("刚刚").
        let finalDy: CGFloat
        if refinedVotes.count == 1 {
            finalDy = refinedVotes[0]
        } else if refinedVotes.count == 2 {
            if abs(refinedVotes[0] - refinedVotes[1]) <= 2.5 {
                finalDy = (refinedVotes[0] + refinedVotes[1]) / 2.0
            } else {
                finalDy = bestErrors[0] <= bestErrors[1] ? refinedVotes[0] : refinedVotes[1]
            }
        } else {
            var pairs: [(dist: CGFloat, i: Int, j: Int)] = []
            for i in 0..<refinedVotes.count {
                for j in (i + 1)..<refinedVotes.count {
                    pairs.append((abs(refinedVotes[i] - refinedVotes[j]), i, j))
                }
            }
            pairs.sort(by: { $0.dist < $1.dist })
            
            if let bestPair = pairs.first, bestPair.dist <= 2.5 {
                var cluster = [refinedVotes[bestPair.i], refinedVotes[bestPair.j]]
                let mid = (refinedVotes[bestPair.i] + refinedVotes[bestPair.j]) / 2.0
                for k in 0..<refinedVotes.count {
                    if k != bestPair.i && k != bestPair.j {
                        if abs(refinedVotes[k] - mid) <= 2.5 {
                            cluster.append(refinedVotes[k])
                        }
                    }
                }
                finalDy = cluster.reduce(0.0, +) / CGFloat(cluster.count)
            } else {
                // Outlier-resistant median fallback
                let sorted = refinedVotes.sorted()
                finalDy = sorted[sorted.count / 2]
            }
        }
        
        let avgErr = bestErrors.reduce(0.0, +) / Double(bestErrors.count)
        let rawRefineConf = max(0.55, min(1.0, 1.0 - (avgErr / 30.0)))
        let conf = refinedVotes.count == 1 ? (rawRefineConf * 0.6 + coarseConfidence * 0.4) : rawRefineConf
        return (finalDy, conf)
    }
    
    // MARK: - Core 2D Overlap Detection Entry Point
    
    public static func findOverlap(
        topPrepared: PreparedSliceAnalysis,
        bottomPrepared: PreparedSliceAnalysis,
        topSliceTopCrop: CGFloat = 0,
        topSliceBottomCrop: CGFloat = 0,
        bottomSliceTopCrop: CGFloat = 0,
        bottomSliceBottomCrop: CGFloat = 0,
        templateHeightPt: CGFloat = 120,
        minOverlapRatio: CGFloat = 0.05,
        maxOverlapRatio: CGFloat = 0.95,
        expectedDisplacement: CGFloat? = nil,
        scenario: AppLayoutScenario = .generalScroll
    ) -> OverlapMatchResult {
        return performFindOverlap(
            topSlice: topPrepared.image,
            bottomSlice: bottomPrepared.image,
            topBuf: topPrepared.buffer,
            botBuf: bottomPrepared.buffer,
            topFP: topPrepared.fingerprint,
            botFP: bottomPrepared.fingerprint,
            topSliceTopCrop: topSliceTopCrop,
            topSliceBottomCrop: topSliceBottomCrop,
            bottomSliceTopCrop: bottomSliceTopCrop,
            bottomSliceBottomCrop: bottomSliceBottomCrop,
            expectedDisplacement: expectedDisplacement,
            scenario: scenario
        )
    }
    
    /// Calculates optimal vertical overlap using 32-column spatial fingerprint cross-correlation,
    /// 3-band full-resolution 1-pixel subpixel refinement, and scenario-adaptive minimal energy seam carving.
    public static func findOverlap(
        topSlice: CGImage,
        bottomSlice: CGImage,
        topSliceTopCrop: CGFloat = 0,
        topSliceBottomCrop: CGFloat = 0,
        bottomSliceTopCrop: CGFloat = 0,
        bottomSliceBottomCrop: CGFloat = 0,
        templateHeightPt: CGFloat = 120,
        minOverlapRatio: CGFloat = 0.05,
        maxOverlapRatio: CGFloat = 0.95,
        expectedDisplacement: CGFloat? = nil,
        scenario: AppLayoutScenario = .generalScroll
    ) -> OverlapMatchResult {
        let origW = min(topSlice.width, bottomSlice.width)
        let topH = topSlice.height
        let botH = bottomSlice.height
        guard origW > 0, topH > 100, botH > 100 else {
            return OverlapMatchResult(offset: 0, confidence: 0, optimalSeamY: 0)
        }
        
        guard let topBuf = createGrayscaleBuffer(from: topSlice, targetWidth: 480),
              let botBuf = createGrayscaleBuffer(from: bottomSlice, targetWidth: 480) else {
            return OverlapMatchResult(offset: 0, confidence: 0, optimalSeamY: 0)
        }
        
        let topFP = extractFingerprint(buffer: topBuf)
        let botFP = extractFingerprint(buffer: botBuf)
        
        return performFindOverlap(
            topSlice: topSlice,
            bottomSlice: bottomSlice,
            topBuf: topBuf,
            botBuf: botBuf,
            topFP: topFP,
            botFP: botFP,
            topSliceTopCrop: topSliceTopCrop,
            topSliceBottomCrop: topSliceBottomCrop,
            bottomSliceTopCrop: bottomSliceTopCrop,
            bottomSliceBottomCrop: bottomSliceBottomCrop,
            expectedDisplacement: expectedDisplacement,
            scenario: scenario
        )
    }
    
    private static func performFindOverlap(
        topSlice: CGImage,
        bottomSlice: CGImage,
        topBuf: ImageBuffer2D,
        botBuf: ImageBuffer2D,
        topFP: ColumnFingerprintData,
        botFP: ColumnFingerprintData,
        topSliceTopCrop: CGFloat,
        topSliceBottomCrop: CGFloat,
        bottomSliceTopCrop: CGFloat,
        bottomSliceBottomCrop: CGFloat,
        expectedDisplacement: CGFloat?,
        scenario: AppLayoutScenario
    ) -> OverlapMatchResult {
        let origW = min(topSlice.width, bottomSlice.width)
        let topH = topSlice.height
        let botH = bottomSlice.height
        guard origW > 0, topH > 100, botH > 100 else {
            return OverlapMatchResult(offset: 0, confidence: 0, optimalSeamY: 0)
        }
        
        // Step 1: Detect static chrome rows
        let chrome = analyzeStaticChrome(topFP: topFP, botFP: botFP)
        
        // Pass caller-provided crop boundaries (from consensus zone or preset scenario)
        // to guarantee that known static chrome is strictly excluded from displacement correlation
        let passedTopCropRows = Int(ceil(max(topSliceTopCrop, bottomSliceTopCrop) / topBuf.scaleY))
        let passedBotCropRows = Int(ceil(max(topSliceBottomCrop, bottomSliceBottomCrop) / topBuf.scaleY))
        
        let baseTopChrome = max(chrome.topChromeRows, passedTopCropRows)
        let baseBotChrome = max(chrome.botChromeRows, passedBotCropRows)
        
        // Step 2: Global spatial displacement search (with dynamic split-media comment fallback for playing upper video)
        let resolved = resolveDisplacementWithSplitMediaSupport(
            topFP: topFP,
            botFP: botFP,
            baseTopChrome: baseTopChrome,
            baseBotChrome: baseBotChrome,
            expectedDisplacement: expectedDisplacement.map { $0 / topBuf.scaleY }
        )
        
        guard resolved.confidence > 0.20 && resolved.displacement > 2.0 else {
            return OverlapMatchResult(offset: 0, confidence: resolved.confidence, optimalSeamY: 0)
        }
        
        // Exclude both caller crops and any newly detected split-media top player / sticky tabs
        // so full-res refinement anchors NEVER land on a playing video above the comments.
        let effectiveTopCropPx = max(bottomSliceTopCrop, CGFloat(resolved.effectiveTopChrome) * topBuf.scaleY)
        let effectiveBotCropPx = max(topSliceBottomCrop, CGFloat(resolved.effectiveBotChrome) * topBuf.scaleY)
        
        // Step 3: Full-Resolution 1-Pixel Subpixel Refinement
        let refined = refineFullResolutionMultiBand(
            topImage: topSlice,
            bottomImage: bottomSlice,
            coarseDy: resolved.displacement,
            coarseConfidence: resolved.confidence,
            scaleY: topBuf.scaleY,
            topCrop: effectiveTopCropPx,
            botCrop: effectiveBotCropPx,
            botRowVariances: botFP.rowVariance
        )
        
        let displacement = refined.fineDisplacement
        let rawFullOverlap = CGFloat(topH) - displacement
        guard rawFullOverlap > 10 else {
            return OverlapMatchResult(offset: 0, confidence: refined.confidence, optimalSeamY: 0)
        }
        
        // Effective overlap of the visible cropped content
        let contentOverlap = max(0.0, rawFullOverlap - topSliceBottomCrop - bottomSliceTopCrop)
        guard contentOverlap > 5 else {
            return OverlapMatchResult(offset: 0, confidence: max(0.2, refined.confidence - 0.3), optimalSeamY: 0)
        }
        
        // Step 4: Scenario-Adaptive Minimal Energy Seam Carving
        let topBaseRow = Int(CGFloat(topH) - topSliceBottomCrop - contentOverlap)
        let botBaseRow = Int(bottomSliceTopCrop)
        let maxK = Int(contentOverlap)
        
        let optimalK = findMinimalEnergySeamOffset(
            topBuf: topBuf,
            botBuf: botBuf,
            topBaseRow: topBaseRow,
            bottomBaseRow: botBaseRow,
            spanK: maxK,
            scenario: scenario
        )
        
        return OverlapMatchResult(
            offset: contentOverlap,
            confidence: refined.confidence,
            optimalSeamY: CGFloat(optimalK)
        )
    }
    
    /// Backward-compatible overload
    public static func findOverlap(
        topSlice: CGImage,
        bottomSlice: CGImage,
        topCropInset: CGFloat = 0,
        bottomCropInset: CGFloat = 0,
        templateHeightPt: CGFloat = 120,
        minOverlapRatio: CGFloat = 0.05,
        maxOverlapRatio: CGFloat = 0.95,
        expectedDisplacement: CGFloat? = nil,
        scenario: AppLayoutScenario = .generalScroll
    ) -> OverlapMatchResult {
        return findOverlap(
            topSlice: topSlice,
            bottomSlice: bottomSlice,
            topSliceTopCrop: 0,
            topSliceBottomCrop: bottomCropInset,
            bottomSliceTopCrop: topCropInset,
            bottomSliceBottomCrop: 0,
            templateHeightPt: templateHeightPt,
            minOverlapRatio: minOverlapRatio,
            maxOverlapRatio: maxOverlapRatio,
            expectedDisplacement: expectedDisplacement,
            scenario: scenario
        )
    }
    
    // MARK: - Scenario & Scroll Zone Detection Entry Point
    
    /// Fast displacement estimate for redundant-frame filtering using known static chrome bounds.
    /// Avoids re-running full chrome detection or split-media searches on normal frames.
    public static func estimateActiveDisplacement(
        topPrepared: PreparedSliceAnalysis,
        bottomPrepared: PreparedSliceAnalysis,
        topChromePx: CGFloat,
        bottomChromePx: CGFloat
    ) -> (displacementPx: CGFloat, confidence: Double) {
        let H = min(topPrepared.fingerprint.height, bottomPrepared.fingerprint.height)
        guard H > 40 else { return (0, 0) }
        let topRows = max(0, min(H / 2, Int(ceil(topChromePx / topPrepared.buffer.scaleY))))
        let botRows = max(0, min(H / 3, Int(ceil(bottomChromePx / topPrepared.buffer.scaleY))))
        let match = findDisplacementCandidate(
            topFP: topPrepared.fingerprint,
            botFP: bottomPrepared.fingerprint,
            topChrome: topRows,
            botChrome: botRows
        )
        return (match.displacement * topPrepared.buffer.scaleY, match.confidence)
    }
    
    /// Detects top navigation bars, split-screen video note players, and bottom input/tab bars using prepared buffers
    public static func detectAdaptiveScrollZone(
        topPrepared: PreparedSliceAnalysis,
        bottomPrepared: PreparedSliceAnalysis
    ) -> ScrollZoneDetectionResult {
        let origW = min(topPrepared.width, bottomPrepared.width)
        let origH = min(topPrepared.height, bottomPrepared.height)
        guard origW > 0, origH > 200 else {
            return ScrollZoneDetectionResult(
                topAnchorHeight: 0,
                bottomAnchorHeight: 0,
                isSplitScreenMedia: false,
                isChatAppDetected: false,
                scrollVelocityEstimate: 0,
                confidence: 0
            )
        }
        
        return performDetectAdaptiveScrollZone(
            origH: origH,
            topBuf: topPrepared.buffer,
            topFP: topPrepared.fingerprint,
            botFP: bottomPrepared.fingerprint
        )
    }
    
    /// Detects top navigation bars, split-screen video note players, and bottom input/tab bars
    public static func detectAdaptiveScrollZone(
        topImage: CGImage,
        bottomImage: CGImage
    ) -> ScrollZoneDetectionResult {
        let origW = min(topImage.width, bottomImage.width)
        let origH = min(topImage.height, bottomImage.height)
        guard origW > 0, origH > 200 else {
            return ScrollZoneDetectionResult(
                topAnchorHeight: 0,
                bottomAnchorHeight: 0,
                isSplitScreenMedia: false,
                isChatAppDetected: false,
                scrollVelocityEstimate: 0,
                confidence: 0
            )
        }
        
        guard let topBuf = createGrayscaleBuffer(from: topImage, targetWidth: 480),
              let botBuf = createGrayscaleBuffer(from: bottomImage, targetWidth: 480) else {
            return ScrollZoneDetectionResult(
                topAnchorHeight: 0,
                bottomAnchorHeight: 0,
                isSplitScreenMedia: false,
                isChatAppDetected: false,
                scrollVelocityEstimate: 0,
                confidence: 0
            )
        }
        
        let topFP = extractFingerprint(buffer: topBuf)
        let botFP = extractFingerprint(buffer: botBuf)
        return performDetectAdaptiveScrollZone(origH: origH, topBuf: topBuf, topFP: topFP, botFP: botFP)
    }
    
    private static func performDetectAdaptiveScrollZone(
        origH: Int,
        topBuf: ImageBuffer2D,
        topFP: ColumnFingerprintData,
        botFP: ColumnFingerprintData
    ) -> ScrollZoneDetectionResult {
        let chrome = analyzeStaticChrome(topFP: topFP, botFP: botFP)
        let resolved = resolveDisplacementWithSplitMediaSupport(
            topFP: topFP,
            botFP: botFP,
            baseTopChrome: chrome.topChromeRows,
            baseBotChrome: chrome.botChromeRows
        )
        
        let fullTopAnchor = CGFloat(resolved.effectiveTopChrome) * topBuf.scaleY
        let fullBottomAnchor = CGFloat(resolved.effectiveBotChrome) * topBuf.scaleY
        let topRatio = fullTopAnchor / CGFloat(origH)
        let botRatio = fullBottomAnchor / CGFloat(origH)
        
        let isSplitMedia = resolved.isSplitMedia || topRatio > 0.19
        let isChatApp = !isSplitMedia && topRatio >= 0.085 && topRatio <= 0.19 && botRatio >= 0.075 && botRatio <= 0.18
        let isWebArticle = !isSplitMedia && !isChatApp && (topRatio >= 0.025 || botRatio >= 0.020) && topRatio <= 0.16 && botRatio <= 0.12
        
        let scenario: AppLayoutScenario
        if isSplitMedia {
            scenario = .splitMedia
        } else if isChatApp {
            scenario = .chatApp
        } else if isWebArticle {
            scenario = .webArticle
        } else {
            scenario = .generalScroll
        }
        
        return ScrollZoneDetectionResult(
            topAnchorHeight: fullTopAnchor,
            bottomAnchorHeight: fullBottomAnchor,
            isSplitScreenMedia: isSplitMedia,
            isChatAppDetected: isChatApp,
            isCardFeedDetected: false,
            isWebArticleDetected: isWebArticle,
            scrollVelocityEstimate: resolved.displacement * topBuf.scaleY,
            confidence: resolved.confidence > 0 ? resolved.confidence : 0.0,
            scenario: scenario
        )
    }
    
    /// Multi-Slice Spatial Consensus Voting reusing prepared analysis buffers
    public static func detectConsensusScrollZone(
        preparedSlices: [PreparedSliceAnalysis]
    ) -> ScrollZoneDetectionResult {
        guard preparedSlices.count >= 2 else {
            return ScrollZoneDetectionResult(
                topAnchorHeight: 0,
                bottomAnchorHeight: 0,
                isSplitScreenMedia: false,
                isChatAppDetected: false,
                scrollVelocityEstimate: 0,
                confidence: 0
            )
        }
        
        var detectedTops: [CGFloat] = []
        var splitMediaTops: [CGFloat] = []
        var splitMediaBottoms: [CGFloat] = []
        var detectedBottoms: [CGFloat] = []
        var splitMediaVotes = 0
        var chatAppVotes = 0
        var webArticleVotes = 0
        var scenarioVotes: [AppLayoutScenario: Int] = [:]
        var maxConfidence = 0.0
        var velocities: [CGFloat] = []
        
        var pairIndices = Array(0..<min(preparedSlices.count - 1, 4))
        if preparedSlices.count > 6 {
            let mid = (preparedSlices.count - 1) / 2
            if !pairIndices.contains(mid) { pairIndices.append(mid) }
            let late = preparedSlices.count - 2
            if !pairIndices.contains(late) { pairIndices.append(late) }
        }
        
        for i in pairIndices {
            let res = detectAdaptiveScrollZone(
                topPrepared: preparedSlices[i],
                bottomPrepared: preparedSlices[i + 1]
            )
            if res.confidence > 0.40 {
                detectedTops.append(res.topAnchorHeight)
                detectedBottoms.append(res.bottomAnchorHeight)
                if res.isSplitScreenMedia {
                    splitMediaVotes += 1
                    splitMediaTops.append(res.topAnchorHeight)
                    splitMediaBottoms.append(res.bottomAnchorHeight)
                }
                if res.isChatAppDetected { chatAppVotes += 1 }
                if res.isWebArticleDetected { webArticleVotes += 1 }
                scenarioVotes[res.scenario, default: 0] += 1
                maxConfidence = max(maxConfidence, res.confidence)
                velocities.append(res.scrollVelocityEstimate)
            }
        }
        
        let useSplitConsensus = splitMediaVotes > 0 && !splitMediaTops.isEmpty
        let finalTop: CGFloat
        let finalBottom: CGFloat
        if useSplitConsensus {
            finalTop = splitMediaTops.sorted()[splitMediaTops.count / 2]
            finalBottom = splitMediaBottoms.isEmpty
                ? (detectedBottoms.isEmpty ? 0 : detectedBottoms.sorted()[detectedBottoms.count / 2])
                : splitMediaBottoms.sorted()[splitMediaBottoms.count / 2]
        } else {
            finalTop = detectedTops.isEmpty ? 0 : detectedTops.sorted()[detectedTops.count / 2]
            finalBottom = detectedBottoms.isEmpty ? 0 : detectedBottoms.sorted()[detectedBottoms.count / 2]
        }
        let finalVelocity = velocities.isEmpty ? 0 : velocities.sorted()[velocities.count / 2]
        let consensusScenario = useSplitConsensus
            ? .splitMedia
            : (scenarioVotes.max(by: { $0.value < $1.value })?.key ?? .generalScroll)
        
        return ScrollZoneDetectionResult(
            topAnchorHeight: finalTop,
            bottomAnchorHeight: finalBottom,
            isSplitScreenMedia: splitMediaVotes > 0,
            isChatAppDetected: chatAppVotes > 0,
            isCardFeedDetected: false,
            isWebArticleDetected: webArticleVotes > 0,
            scrollVelocityEstimate: finalVelocity,
            confidence: max(0.5, maxConfidence),
            scenario: consensusScenario
        )
    }
    
    /// Multi-Slice Spatial Consensus Voting across all adjacent slice pairs
    public static func detectConsensusScrollZone(
        slices: [CGImage]
    ) -> ScrollZoneDetectionResult {
        guard slices.count >= 2 else {
            return ScrollZoneDetectionResult(
                topAnchorHeight: 0,
                bottomAnchorHeight: 0,
                isSplitScreenMedia: false,
                isChatAppDetected: false,
                scrollVelocityEstimate: 0,
                confidence: 0
            )
        }
        
        let neededCount = min(slices.count, 5)
        let prepared = (0..<neededCount).compactMap { prepareAnalysis(for: slices[$0]) }
        return detectConsensusScrollZone(preparedSlices: prepared)
    }
    
    /// Detects repeating static top navigation bars and bottom bars
    public static func detectStaticChromeRegions(
        topImage: CGImage,
        bottomImage: CGImage
    ) -> StaticChromeDetectionResult {
        let zone = detectAdaptiveScrollZone(topImage: topImage, bottomImage: bottomImage)
        return StaticChromeDetectionResult(
            topBarHeight: zone.topAnchorHeight,
            bottomBarHeight: zone.bottomAnchorHeight
        )
    }
    
    // MARK: - Minimal Energy Seam Line Search
    
    /// Evaluates edge energy and cross-slice similarity within the content overlap window [0 ... spanK]
    /// directly from pre-existing 2D grayscale buffers with zero additional bitmap allocations.
    private static func findMinimalEnergySeamOffset(
        topBuf: ImageBuffer2D,
        botBuf: ImageBuffer2D,
        topBaseRow: Int,
        bottomBaseRow: Int,
        spanK: Int,
        scenario: AppLayoutScenario
    ) -> Int {
        guard spanK > 6 else {
            return max(0, spanK / 2)
        }
        
        let scaleY = topBuf.scaleY
        let W = topBuf.width
        let downTopBase = Int(CGFloat(topBaseRow) / scaleY)
        let downBotBase = Int(CGFloat(bottomBaseRow) / scaleY)
        let downSpanK = Int(CGFloat(spanK) / scaleY)
        
        let midK = downSpanK / 2
        guard downSpanK > 6 else {
            return spanK / 2
        }
        
        var minEnergy = Double.greatestFiniteMagnitude
        var bestK = midK
        
        let scanStart = 2
        let scanEnd = max(scanStart, downSpanK - 2)
        let windowLen = max(1.0, Double(downSpanK))
        
        for k in scanStart...scanEnd {
            let yA = downTopBase + k
            let yB = downBotBase + k
            guard yA > 0, yA < topBuf.height - 1, yB >= 0, yB < botBuf.height else { continue }
            
            var edgeSum = 0
            var diffSum = 0
            let rowOffA = yA * W
            let rowOffB = yB * W
            
            for x in 1..<W {
                let pA0 = Int(topBuf.data[rowOffA + x - 1])
                let pA1 = Int(topBuf.data[rowOffA + x])
                edgeSum += abs(pA1 - pA0)
                
                let pB = Int(botBuf.data[rowOffB + x])
                diffSum += abs(pA1 - pB)
            }
            
            let edgeEnergy = Double(edgeSum) / (Double(W) * 255.0)
            let diffEnergy = Double(diffSum) / (Double(W) * 255.0)
            
            var scenarioBonus = 0.0
            switch scenario {
            case .chatApp:
                if edgeEnergy < 0.025 { scenarioBonus = -0.08 }
            case .cardFeed:
                if edgeEnergy < 0.035 { scenarioBonus = -0.10 }
            case .webArticle:
                if edgeEnergy < 0.030 { scenarioBonus = -0.07 }
            case .splitMedia, .generalScroll:
                if edgeEnergy < 0.028 { scenarioBonus = -0.05 }
            }
            
            let centerDistPenalty = (abs(Double(k - midK)) / windowLen) * 0.04
            let totalE = edgeEnergy + (diffEnergy * 1.5) + scenarioBonus + centerDistPenalty
            
            if totalE < minEnergy {
                minEnergy = totalE
                bestK = k
            }
        }
        
        let nativeK = Int(round(CGFloat(bestK) * scaleY))
        return min(spanK, max(0, nativeK))
    }

    /// Backward-compatible overload accepting CGImage
    private static func findMinimalEnergySeamOffset(
        topSlice: CGImage,
        topBaseRow: Int,
        bottomBaseRow: Int,
        spanK: Int,
        scenario: AppLayoutScenario
    ) -> Int {
        guard spanK > 6 else {
            return max(0, spanK / 2)
        }
        
        let profile = calculateVerticalProfile(cgImage: topSlice)
        let luminance = profile.luminance
        let horizontalEnergy = profile.horizontalEdgeEnergy
        
        let midK = spanK / 2
        let windowLen = max(1.0, Double(spanK))
        
        var minSmoothedEnergy = Double.greatestFiniteMagnitude
        var bestK = midK
        
        let scanStart = 4
        let scanEnd = max(scanStart, spanK - 4)
        guard scanStart <= scanEnd else {
            return midK
        }
        
        for k in scanStart...scanEnd {
            let y = topBaseRow + k
            guard y >= 2, y < luminance.count - 3 else { continue }
            
            let hE_m1 = horizontalEnergy[y - 1]
            let hE_0  = horizontalEnergy[y]
            let hE_p1 = horizontalEnergy[y + 1]
            let hE_m2 = horizontalEnergy[y - 2]
            let hE_p2 = horizontalEnergy[y + 2]
            
            let vE_m1 = abs(luminance[y] - luminance[y - 1])
            let vE_0  = abs(luminance[y + 1] - luminance[y - 1]) * 0.5
            let vE_p1 = abs(luminance[y + 1] - luminance[y])
            
            let lumContext = (luminance[y] + luminance[y - 1] + luminance[y + 1]) / 3.0
            let edgeWeight: Double = lumContext < 0.35 ? 0.85 : 0.70
            let vertWeight: Double = lumContext < 0.35 ? 0.30 : 0.25
            
            let e_m1 = hE_m1 * edgeWeight + vE_m1 * vertWeight
            let e_0  = hE_0  * edgeWeight + vE_0  * vertWeight
            let e_p1 = hE_p1 * edgeWeight + vE_p1 * vertWeight
            let avgE = e_0 * 0.50 + (e_m1 + e_p1) * 0.25
            
            let maxNearbyEdge = max(hE_m2, max(hE_m1, max(hE_p1, hE_p2)))
            var edgePenalty = 0.0
            var scenarioBonus = 0.0
            
            switch scenario {
            case .chatApp:
                if maxNearbyEdge > 0.06 {
                    edgePenalty = 0.10
                }
                if avgE < 0.025 {
                    scenarioBonus = -0.08
                }
            case .cardFeed:
                let isDividerPeak = hE_0 > 0.07 && hE_0 >= hE_m1 && hE_0 >= hE_p1
                if isDividerPeak {
                    scenarioBonus = -0.12
                } else if maxNearbyEdge > 0.08 {
                    edgePenalty = 0.06
                }
            case .webArticle:
                if maxNearbyEdge > 0.07 {
                    edgePenalty = 0.07
                }
                if avgE < 0.035 && hE_0 < 0.03 {
                    scenarioBonus = -0.06
                }
            case .splitMedia:
                if maxNearbyEdge > 0.07 {
                    edgePenalty = 0.06
                }
                if avgE < 0.03 {
                    scenarioBonus = -0.05
                }
            case .generalScroll:
                if maxNearbyEdge > 0.08 {
                    edgePenalty = 0.05
                }
            }
            
            let centerDistPenalty = (abs(Double(k - midK)) / windowLen) * 0.03
            let totalE = avgE + edgePenalty + scenarioBonus + centerDistPenalty
            
            if totalE < minSmoothedEnergy {
                minSmoothedEnergy = totalE
                bestK = k
            }
        }
        return bestK
    }
    
    // MARK: - 1D Vertical Luminance & Edge Profiling (Backward-Compatible)
    
    public static func calculateVerticalProfile(cgImage: CGImage) -> ImageProfile1D {
        let sampleWidth = 128
        let height = cgImage.height
        var luminance = [Double](repeating: 0.0, count: height)
        var edgeEnergy = [Double](repeating: 0.0, count: height)
        var combinedFeature = [Double](repeating: 0.0, count: height)
        
        let bytesPerRow = sampleWidth
        var rawData = [UInt8](repeating: 0, count: height * bytesPerRow)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        
        guard let context = CGContext(
            data: &rawData,
            width: sampleWidth,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return ImageProfile1D(luminance: luminance, horizontalEdgeEnergy: edgeEnergy, combinedFeature: combinedFeature)
        }
        
        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleWidth, height: height))
        
        let safeLeft = max(2, Int(Double(sampleWidth) * 0.04))
        let safeRight = min(sampleWidth - 2, Int(Double(sampleWidth) * 0.92))
        let safeSpan = max(1, safeRight - safeLeft)
        let invScale = 1.0 / (Double(safeSpan) * 255.0)
        let invGradScale = 1.0 / (Double(max(1, safeSpan - 1)) * 255.0)
        
        for y in 0..<height {
            let rowOffset = y * bytesPerRow
            var sumLum = Double(rawData[rowOffset + safeLeft])
            var sumGrad: Double = 0.0
            var prevVal = sumLum
            
            for x in (safeLeft + 1)..<safeRight {
                let val = Double(rawData[rowOffset + x])
                let diff = abs(val - prevVal)
                sumLum += val
                sumGrad += diff
                prevVal = val
            }
            
            luminance[y] = sumLum * invScale
            edgeEnergy[y] = sumGrad * invGradScale
        }
        
        for y in 0..<height {
            let vertDiff = (y > 0) ? abs(luminance[y] - luminance[y - 1]) : 0.0
            combinedFeature[y] = luminance[y] * 0.25 + edgeEnergy[y] * 0.55 + vertDiff * 0.20
        }
        return ImageProfile1D(luminance: luminance, horizontalEdgeEnergy: edgeEnergy, combinedFeature: combinedFeature)
    }
    
    public static func calculateVerticalLuminanceProfile(cgImage: CGImage) -> [Double] {
        return calculateVerticalProfile(cgImage: cgImage).luminance
    }
}
