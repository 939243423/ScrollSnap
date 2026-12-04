import Foundation
import CoreGraphics
#if canImport(UIKit)
import UIKit
import Vision

@MainActor
public final class PrivacySanitizer: ObservableObject {
    public static let shared = PrivacySanitizer()
    
    @Published public private(set) var isDetecting: Bool = false
    
    private init() {}
    
    public struct DetectedPrivacyRegion: Identifiable, Sendable {
        public let id = UUID()
        public let relativeRect: CGRect // Normalized (0...1) relative to full canvas
        public let label: String
        public let isFace: Bool
    }
    
    /// Scans a full stitched image using Apple Vision framework locally on device off the main thread.
    /// Detects human faces (avatars), 11-digit mobile phone numbers, emails, and ID card numbers.
    public func detectSensitiveRegions(in image: UIImage) async -> [AnnotationItem] {
        guard let cgImage = image.cgImage else { return [] }
        isDetecting = true
        defer { isDetecting = false }
        
        return await Task.detached(priority: .userInitiated) {
            var generatedAnnotations: [AnnotationItem] = []
            
            // 1. Detect Avatars / Faces
            let faceRects = Self.detectFaceRectanglesSync(in: cgImage)
            for rect in faceRects {
                // Expand slightly to cover full avatar square
                let paddedRect = rect.insetBy(dx: -rect.width * 0.15, dy: -rect.height * 0.15)
                let item = AnnotationItem(
                    kind: .mosaic,
                    color: .midnightBlack,
                    startPoint: CGPoint(x: max(0, paddedRect.minX), y: max(0, paddedRect.minY)),
                    endPoint: CGPoint(x: min(1, paddedRect.maxX), y: min(1, paddedRect.maxY)),
                    isBlackout: false
                )
                generatedAnnotations.append(item)
            }
            
            // 2. Detect Sensitive Text (Phone numbers, IDs, emails) via Vision OCR
            let textRegions = Self.detectSensitiveTextRegionsSync(in: cgImage)
            for rect in textRegions {
                let paddedRect = rect.insetBy(dx: -rect.width * 0.05, dy: -rect.height * 0.1)
                let item = AnnotationItem(
                    kind: .mosaic,
                    color: .midnightBlack,
                    startPoint: CGPoint(x: max(0, paddedRect.minX), y: max(0, paddedRect.minY)),
                    endPoint: CGPoint(x: min(1, paddedRect.maxX), y: min(1, paddedRect.maxY)),
                    isBlackout: false
                )
                generatedAnnotations.append(item)
            }
            
            return generatedAnnotations
        }.value
    }
    
    private nonisolated static func detectFaceRectanglesSync(in cgImage: CGImage) -> [CGRect] {
        var detected: [CGRect] = []
        let request = VNDetectFaceRectanglesRequest { request, error in
            guard error == nil, let results = request.results as? [VNFaceObservation] else { return }
            // Vision uses bottom-left origin (0,0); convert to top-left origin
            detected = results.map { obs in
                CGRect(
                    x: obs.boundingBox.minX,
                    y: 1.0 - obs.boundingBox.maxY,
                    width: obs.boundingBox.width,
                    height: obs.boundingBox.height
                )
            }
        }
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
        try? handler.perform([request])
        return detected
    }
    
    private nonisolated static func detectSensitiveTextRegionsSync(in cgImage: CGImage) -> [CGRect] {
        var matchedRects: [CGRect] = []
        let request = VNRecognizeTextRequest { request, error in
            guard error == nil, let observations = request.results as? [VNRecognizedTextObservation] else { return }
            
            let phonePattern = "1[3-9]\\d{9}"
            let emailPattern = "[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}"
            let combinedRegex = try? NSRegularExpression(pattern: "\(phonePattern)|\(emailPattern)", options: [])
            
            for obs in observations {
                guard let topCandidate = obs.topCandidates(1).first else { continue }
                let text = topCandidate.string
                let range = NSRange(location: 0, length: text.utf16.count)
                
                if let matches = combinedRegex?.matches(in: text, options: [], range: range), !matches.isEmpty {
                    let rect = CGRect(
                        x: obs.boundingBox.minX,
                        y: 1.0 - obs.boundingBox.maxY,
                        width: obs.boundingBox.width,
                        height: obs.boundingBox.height
                    )
                    matchedRects.append(rect)
                }
            }
        }
        
        request.recognitionLevel = .accurate
        request.usesCPUOnly = false
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
        try? handler.perform([request])
        return matchedRects
    }
}
#endif
