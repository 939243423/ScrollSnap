import Foundation

public enum SubscriptionTier: String, CaseIterable, Identifiable {
    case freeTier
    case annualPro
    case lifetimePro
    
    public var id: String { rawValue }
    
    public var title: String {
        switch self {
        case .freeTier:
            return AppL10n.t("免费体验", "Free")
        case .annualPro:
            return AppL10n.t("年度会员", "Annual Pro")
        case .lifetimePro:
            return AppL10n.t("永久会员", "Lifetime Pro")
        }
    }
    
    public var priceDisplayText: String {
        switch self {
        case .freeTier:
            return AppL10n.t("每天免费 2 次", "2 free per day")
        case .annualPro:
            return AppL10n.t("¥3.00 / 年", "$0.99 / year")
        case .lifetimePro:
            return AppL10n.t("¥18.00 永久买断", "$2.99 one-time")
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
