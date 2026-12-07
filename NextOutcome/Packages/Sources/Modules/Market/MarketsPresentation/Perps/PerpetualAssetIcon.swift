import SwiftUI
import WebKit
import MarketsDomain
import DesignSystem
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

@MainActor private enum OfficialPNGCache {
    #if canImport(UIKit)
    static let images: NSCache<NSString, UIImage> = { let cache = NSCache<NSString, UIImage>(); cache.countLimit = 40; return cache }()
    static func image(_ name: String) -> UIImage? {
        if let cached = images.object(forKey: name as NSString) { return cached }
        guard let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "PerpetualIcons"),
              let image = UIImage(contentsOfFile: url.path) else { return nil }
        images.setObject(image, forKey: name as NSString)
        return image
    }
    #else
    static func image(_ name: String) -> NSImage? {
        Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "PerpetualIcons").flatMap(NSImage.init(contentsOf:))
    }
    #endif
}
struct PerpetualAssetIcon: View {
    let instrumentID: Int
    let symbol: String
    var lightURL: URL? = nil
    var darkURL: URL? = nil
    var size: CGFloat = 34
    @Environment(\.colorScheme) private var colorScheme
    private var appearance: String { colorScheme == .dark ? "dark" : "light" }
    private var remoteURL: URL? {
        let url = colorScheme == .dark ? (darkURL ?? lightURL) : (lightURL ?? darkURL)
        guard let url, url.scheme == "https", url.host == "assets.perpetuals.polymarket.com", url.path.hasPrefix("/logos/") else { return nil }
        return url
    }
    var body: some View {
        Group {
            if let image = OfficialPNGCache.image("\(instrumentID)-\(appearance)") {
                #if canImport(UIKit)
                Image(uiImage: image).resizable().scaledToFit()
                #else
                Image(nsImage: image).resizable().scaledToFit()
                #endif
            } else if let url = remoteURL {
                if url.pathExtension.lowercased() == "svg" {
                    OfficialSVGIcon(url: url, fallback: PerpetualAssetIdentity.ticker(symbol))
                } else {
                    CachedRemoteImage(url: url, maxPointSize: size) { image in image.resizable().scaledToFit() } placeholder: { fallback }
                }
            } else { fallback }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
        .accessibilityHidden(true)
    }
    private var fallback: some View {
        Text(String(PerpetualAssetIdentity.ticker(symbol).prefix(3))).font(.caption.bold())
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(DSColor.surface)
    }
}

/// Newly listed assets use WebKit's real SVG renderer until the next bundled asset refresh.
private struct OfficialSVGIcon: View {
    let url: URL
    let fallback: String
    @State private var page: WebPage
    @State private var loaded = false
    init(url: URL, fallback: String) {
        self.url = url; self.fallback = fallback
        var configuration = WebPage.Configuration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultNavigationPreferences.allowsContentJavaScript = false
        configuration.loadsSubresources = false
        _page = State(initialValue: WebPage(configuration: configuration))
    }
    var body: some View {
        ZStack {
            WebView(page).webViewContentBackground(.hidden).opacity(loaded ? 1 : 0).allowsHitTesting(false)
            if !loaded { Text(String(fallback.prefix(3))).font(.caption.bold()) }
        }
        .task(id: url) {
            loaded = false
            do {
                guard let data = await RemoteImageDiskCache.shared.cachedData(for: url) else { return }
                guard !Task.isCancelled, let text = String(data: data, encoding: .utf8), let start = text.range(of: "<svg") else { return }
                let svg = String(text[start.lowerBound...])
                let html = "<html><head><meta name='viewport' content='width=device-width,initial-scale=1'><style>html,body{margin:0;width:100%;height:100%;overflow:hidden;background:transparent}svg{display:block;width:100%;height:100%;object-fit:contain}</style></head><body>\(svg)</body></html>"
                for try await event in page.load(html: html, baseURL: url) {
                    guard !Task.isCancelled else { return }
                    if event == .finished { loaded = true }
                }
            } catch { loaded = false }
        }
    }
}
struct PerpetualSummaryCard: View {
    let market: PerpetualMarket
    var showsBackground = true
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                PerpetualAssetIcon(instrumentID: market.id, symbol: market.symbol, lightURL: market.logoLightURL, darkURL: market.logoDarkURL)
                Text(PerpetualAssetIdentity.ticker(market.symbol)).font(.headline)
            }
            Text(market.markPrice?.formatted(.currency(code: "USD").precision(.fractionLength(2...6))) ?? "—")
                .font(.title3.weight(.semibold)).monospacedDigit()
            if let change = market.change24h {
                Text(change.formatted(.percent.precision(.fractionLength(2)))).font(.caption).foregroundStyle(change >= 0 ? DSColor.positive : DSColor.negative)
            }
        }.foregroundStyle(DSColor.textPrimary).frame(maxWidth: .infinity, alignment: .leading).padding(15)
            .background(showsBackground ? DSColor.surface : .clear, in: RoundedRectangle(cornerRadius: 16))
    }
}
