import SwiftUI
import UIKit

/// Uses the native header asset when bundled, otherwise the already shipped native
/// launch wordmark. That fallback is original artwork, not a claim of exact header art.
public struct PolymarketBrand: View {
    public init() {}
    public var body: some View {
        Group {
            if let image = ShellNativeArt.image(catalogName: "Header/Polymarket Wordmark",
                                                fileName: "LaunchWordmark", folder: "LaunchAssets/Brand",
                                                size: CGSize(width: 146, height: 26)) {
                Image(uiImage: image).resizable().renderingMode(.template).scaledToFit()
                    .frame(width: 146, height: 26)
            } else {
                // Explicit geometric/text fallback when original bundle art is unavailable.
                HStack(spacing: 8) {
                    PolymarketMark().fill(DSColor.accent, style: FillStyle(eoFill: true)).frame(width: 25, height: 30)
                    Text(verbatim: "Polymarket").font(.title3.weight(.bold)).tracking(-0.6)
                }
            }
        }
        .foregroundStyle(DSColor.textPrimary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Polymarket"))
        .accessibilityIdentifier("shell.brand")
    }
}

/// The shared top region keeps the wordmark separate from the sharp category rail.
public struct RootHeaderBrand: View {
    @Environment(\.rootHeaderScrollScope) private var scope
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public init() {}
    private var progress: Double {
        scope?.collapseProgress ?? 0
    }
    public var body: some View {
        PolymarketBrand()
            .opacity(1 - progress)
            .blur(radius: reduceMotion ? 0 : 7 * progress)
            .offset(y: reduceMotion ? 0 : -10 * progress)
            .accessibilityHidden(progress >= 1)
    }
}

/// Native PDF decoding is shared by shell wordmark/category art and cached once.
/// No new rendering dependency or asset-catalog-name claim is needed for the SF fallback.
@MainActor
enum ShellNativeArt {
    private static var images: [String: UIImage] = [:]
    private static var missing: Set<String> = []
    static func image(catalogName: String, fileName: String, folder: String, size: CGSize) -> UIImage? {
        let key = catalogName
        if let image = images[key] { return image }
        if missing.contains(key) { return nil }
        if let image = UIImage(named: catalogName) { images[key] = image; return image }
        for directory in [folder, "Resources/" + folder] {
            if let url = Bundle.main.url(forResource: fileName, withExtension: "pdf", subdirectory: directory),
               let document = CGPDFDocument(url as CFURL), let page = document.page(at: 1) {
                let box = page.getBoxRect(.mediaBox)
                guard box.width > 0, box.height > 0 else { continue }
                let scale = min(size.width / box.width, size.height / box.height)
                let image = UIGraphicsImageRenderer(size: size).image { context in
                    let cg = context.cgContext
                    cg.translateBy(x: (size.width - box.width * scale) / 2,
                                   y: (size.height + box.height * scale) / 2)
                    cg.scaleBy(x: scale, y: -scale)
                    cg.translateBy(x: -box.minX, y: -box.minY)
                    cg.drawPDFPage(page)
                }
                images[key] = image
                return image
            }
        }
        missing.insert(key)
        return nil
    }
}

public struct PolymarketMark: Shape {
    public init() {}
    public func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: 35.5))
        p.addLine(to: CGPoint(x: 136.3, y: 0))
        p.addLine(to: CGPoint(x: 136.3, y: 168))
        p.addLine(to: CGPoint(x: 0, y: 132.5))
        p.closeSubpath()
        let triangles: [[CGPoint]] = [
            [.init(x: 27.9, y: 122.2), .init(x: 121, y: 148.3), .init(x: 121, y: 96.1)],
            [.init(x: 15.2, y: 110.1), .init(x: 108.2, y: 84), .init(x: 15.2, y: 57.9)],
            [.init(x: 27.9, y: 45.8), .init(x: 121, y: 71.9), .init(x: 121, y: 19.7)]
        ]
        for points in triangles {
            p.move(to: points[0]); p.addLine(to: points[1]); p.addLine(to: points[2]); p.closeSubpath()
        }
        return p.applying(CGAffineTransform(scaleX: rect.width / 136.3, y: rect.height / 168))
            .applying(CGAffineTransform(translationX: rect.minX, y: rect.minY))
    }
}
