import Foundation

/// The detail header uses hysteresis. Home's continuous scroll policy is separate.
enum CryptoHeaderMotion {
    static func band(for offset: Double) -> Int {
        guard offset.isFinite else { return 0 }
        if offset >= 24 { return 1 }
        if offset <= 8 { return -1 }
        return 0
    }

    static func progress(_ value: Double) -> Double { min(1, max(0, value.isFinite ? value : 0)) }
    static func expandedOpacity(_ value: Double) -> Double { max(0, 1 - 2 * progress(value)) }
    static func compactOpacity(_ value: Double) -> Double { max(0, 2 * progress(value) - 1) }
    static func targetOpacity(_ value: Double) -> Double { max(0, 1 - progress(value) / 0.3) }
    static func priceTravel(_ value: Double) -> Double {
        let fraction = min(1, max(0, (progress(value) - 0.3) / 0.7))
        return fraction * fraction * (3 - 2 * fraction)
    }
}

/// Measured rows can stack when prices, status, and the icon cannot share a line.
enum CryptoPriceHeaderGeometry {
    static func resolve(width: CGFloat, progress: Double, hasIcon: Bool,
                        identity: CGSize, compactTitle: CGSize, target: CGSize,
                        current: CGSize, status: CGSize) -> (height: CGFloat, frames: [CGRect]) {
        let p = CGFloat(CryptoHeaderMotion.progress(progress))
        let gap: CGFloat = 8
        let iconWidth: CGFloat = hasIcon ? 56 : 0
        let compactIconWidth: CGFloat = hasIcon ? 44 : 0
        let rowY = max(identity.height, iconWidth) + 16
        let expandedStacksPrices = target.width + current.width + status.width + 2 * gap > width
        let currentX = expandedStacksPrices ? 0 : target.width + gap
        let currentY = expandedStacksPrices ? rowY + target.height + 10 : rowY
        let expandedStacksStatus = current.width + status.width + gap > width
        let expandedStatusY = expandedStacksStatus
            ? currentY + current.height + gap
            : currentY + max(0, current.height - status.height)
        let expandedHeight = max(rowY + target.height, max(currentY + current.height, expandedStatusY + status.height)) + 4

        let priceClearsIcon = !hasIcon || current.width + compactIconWidth + gap <= width
        let compactCurrentY = max(compactTitle.height + 6, priceClearsIcon ? 0 : compactIconWidth + gap)
        let compactRowWidth = width - (hasIcon && compactCurrentY < compactIconWidth ? compactIconWidth + gap : 0)
        let compactStacksStatus = current.width + status.width + gap > compactRowWidth
        let compactStatusX = compactStacksStatus ? 0 : current.width + gap
        let compactStatusY = compactStacksStatus
            ? compactCurrentY + current.height + gap
            : compactCurrentY + max(0, current.height - status.height)
        let compactHeight = max(64, max(compactCurrentY + current.height, compactStatusY + status.height) + 4)
        let travel = CGFloat(CryptoHeaderMotion.priceTravel(progress))
        let iconSize = iconWidth + (compactIconWidth - iconWidth) * p
        return (expandedHeight + (compactHeight - expandedHeight) * p, [
            CGRect(x: 0, y: -8 * p, width: max(1, width - (hasIcon ? iconWidth + 12 : 0)), height: identity.height),
            CGRect(x: 0, y: 0, width: max(1, width - (hasIcon ? compactIconWidth + 12 : 0)), height: compactTitle.height),
            CGRect(x: 0, y: rowY, width: target.width, height: target.height),
            CGRect(x: currentX * (1 - travel), y: currentY + (compactCurrentY - currentY) * p,
                   width: current.width, height: current.height),
            CGRect(x: width - status.width + (compactStatusX - (width - status.width)) * p,
                   y: expandedStatusY + (compactStatusY - expandedStatusY) * p,
                   width: status.width, height: status.height),
            CGRect(x: width - iconSize, y: 0, width: iconSize, height: iconSize)
        ])
    }
}
