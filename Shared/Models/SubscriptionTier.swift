import Foundation

public enum SubscriptionTier: String, CaseIterable, Identifiable {
    case freeTier
    case annualPro
    case lifetimePro
    
    public var id: String { rawValue }
    
    public var title: String {
        switch self {
        case .freeTier:
            return "免费体验"
        case .annualPro:
            return "年度会员"
        case .lifetimePro:
            return "永久会员"
        }
    }
    
    public var priceDisplayText: String {
        switch self {
        case .freeTier:
            return "每天免费 2 次"
        case .annualPro:
            return "¥3.00 / 年"
        case .lifetimePro:
            return "¥18.00 永久买断"
        }
    }
    
    public var dailyFreeLimit: Int {
        switch self {
        case .freeTier:
            return 2
        case .annualPro, .lifetimePro:
            return Int.max
        }
    }
    
    public var allowsFullAnnotationSuite: Bool {
        true
    }
    
    public var allowsSocialNineGridSlicing: Bool {
        true
    }
    
    public var allowsPDFAndLosslessExport: Bool {
        switch self {
        case .freeTier:
            return false
        case .annualPro, .lifetimePro:
            return true
        }
    }
}
