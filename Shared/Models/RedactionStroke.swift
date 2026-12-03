import Foundation
import CoreGraphics

public enum CanvasInteractionMode: String, CaseIterable, Identifiable, Sendable {
    case draw = "绘制"
    case browse = "浏览与调整"
    
    public var id: String { rawValue }
    
    public var displayTitle: String {
        switch self {
        case .draw: return AppL10n.t("绘制", "Draw")
        case .browse: return AppL10n.t("浏览与调整", "Pan & Select")
        }
    }
}

public enum RedactionShapeMode: String, CaseIterable, Identifiable, Sendable {
    case brush = "画笔"
    case box = "框选"
    
    public var id: String { rawValue }
    
    public var displayTitle: String {
        switch self {
        case .brush: return AppL10n.t("画笔", "Brush")
        case .box: return AppL10n.t("框选", "Box")
        }
    }
    
    public var iconName: String {
        switch self {
        case .brush: return "paintbrush.pointed"
        case .box: return "square.dashed"
        }
    }
}

public enum RedactionBrushType: String, Codable, CaseIterable, Identifiable, Sendable {
    case frostedGlass = "模糊"
    case pixelateMosaic = "马赛克"
    case confidentialInk = "涂黑"
    
    public var id: String { rawValue }
    
    public var displayTitle: String {
        switch self {
        case .frostedGlass: return AppL10n.t("模糊", "Blur")
        case .pixelateMosaic: return AppL10n.t("马赛克", "Mosaic")
        case .confidentialInk: return AppL10n.t("涂黑", "Blackout")
        }
    }
    
    public var iconName: String {
        switch self {
        case .frostedGlass: return "drop.fill"
        case .pixelateMosaic: return "square.grid.2x2"
        case .confidentialInk: return "pencil.tip"
        }
    }
}

public enum RedactionStyleChoice: String, CaseIterable, Identifiable, Sendable {
    case mosaic = "马赛克"
    case blur = "模糊"
    case blackout = "涂黑"
    
    public var id: String { rawValue }
    
    public var displayTitle: String {
        switch self {
        case .mosaic: return AppL10n.t("马赛克", "Mosaic")
        case .blur: return AppL10n.t("模糊", "Blur")
        case .blackout: return AppL10n.t("涂黑", "Blackout")
        }
    }
    
    public var iconName: String {
        switch self {
        case .mosaic: return "square.grid.2x2"
        case .blur: return "drop.fill"
        case .blackout: return "pencil.tip"
        }
    }
    
    public var regionStyle: RedactionRegion.RedactionStyle {
        switch self {
        case .mosaic: return .pixelatedMosaic
        case .blur: return .frostedBlur
        case .blackout: return .blackout
        }
    }
    
    public var brushType: RedactionBrushType {
        switch self {
        case .mosaic: return .pixelateMosaic
        case .blur: return .frostedGlass
        case .blackout: return .confidentialInk
        }
    }
}

public struct RedactionStroke: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var points: [CGPoint]
    public var brushType: RedactionBrushType
    public var lineWidth: CGFloat
    public var referenceCanvasSize: CGSize?
    
    public init(
        id: UUID = UUID(),
        points: [CGPoint] = [],
        brushType: RedactionBrushType = .frostedGlass,
        lineWidth: CGFloat = 24.0,
        referenceCanvasSize: CGSize? = nil
    ) {
        self.id = id
        self.points = points
        self.brushType = brushType
        self.lineWidth = lineWidth
        self.referenceCanvasSize = referenceCanvasSize
    }
}

