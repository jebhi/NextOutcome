import Foundation
import CryptoKit
import ImageIO
import SwiftUI
#if canImport(os)
import os
#endif
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

private struct ThumbnailRequest: Hashable {
    let url: URL
    let pixels: Int

    static let sizes = [64, 128, 256, 512, 1024]

    init(url: URL, pixels: CGFloat) {
        self.url = url
        self.pixels = Self.sizes.first { CGFloat($0) >= pixels } ?? 1024
    }

    func key(for size: Int) -> NSString { "\(size):\(url.absoluteString)" as NSString }
}

/// Persistent disk-backed cache under `Library/Caches/NextOutcomeImageCache` so remote
/// artwork survives app restarts and memory pressure without re-downloading over proxy.
private struct LowDataModeKey: EnvironmentKey {
    static let defaultValue = false
}

public extension EnvironmentValues {
    var isLowDataMode: Bool {
        get { self[LowDataModeKey.self] }
        set { self[LowDataModeKey.self] = newValue }
    }
}

public actor RemoteImageDiskCache {
    public static let shared = RemoteImageDiskCache()
    #if canImport(os)
    private static let lowDataProviderLock = OSAllocatedUnfairLock<@Sendable () -> Bool>(initialState: { false })
    public static func setLowDataModeProvider(_ provider: @escaping @Sendable () -> Bool) {
        lowDataProviderLock.withLock { $0 = provider }
    }
    private static var isLowDataModeEnabled: Bool {
        lowDataProviderLock.withLock { $0() }
    }
    #else
    public static func setLowDataModeProvider(_ provider: @escaping @Sendable () -> Bool) { _ = provider }
    private static var isLowDataModeEnabled: Bool { false }
    #endif

    private let directory: URL
    private let maxDiskBytes: Int = 150 * 1024 * 1024
    private var writesSinceTrim = 0
    private var inFlightRaw: [URL: Task<Data?, Never>] = [:]
    private let session: URLSession

    private init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("NextOutcomeImageCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.directory = dir

        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.urlCache = URLCache(memoryCapacity: 16 * 1024 * 1024, diskCapacity: 64 * 1024 * 1024)
        config.httpMaximumConnectionsPerHost = 6
        self.session = URLSession(configuration: config)
    }

    private func fileURL(for key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(hex)
    }

    fileprivate func readThumbnail(for request: ThumbnailRequest) -> Data? {
        for size in ThumbnailRequest.sizes where size >= request.pixels {
            let path = fileURL(for: "thumb:\(size):\(request.url.absoluteString)")
            if let data = try? Data(contentsOf: path), !data.isEmpty {
                try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: path.path)
                return data
            }
        }
        if Self.isLowDataModeEnabled {
            for size in ThumbnailRequest.sizes.reversed() where size < request.pixels {
                let path = fileURL(for: "thumb:\(size):\(request.url.absoluteString)")
                if let data = try? Data(contentsOf: path), !data.isEmpty {
                    try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: path.path)
                    return data
                }
            }
        }
        return nil
    }

    fileprivate func writeThumbnail(_ image: CGImage, for request: ThumbnailRequest) {
        let path = fileURL(for: "thumb:\(request.pixels):\(request.url.absoluteString)")
        guard !FileManager.default.fileExists(atPath: path.path) else { return }
        guard let encoded = Self.encodeThumbnail(image) else { return }
        try? encoded.write(to: path, options: .atomic)
        writesSinceTrim += 1
        if writesSinceTrim >= 40 {
            writesSinceTrim = 0
            trimIfNeeded()
        }
    }

    /// Returns persistent disk-cached bytes for `url`, downloading once if absent.
    /// Useful for SVGs, Live Activity team logos, and other non-thumbnail remote assets.
    public func cachedData(for url: URL) async -> Data? {
        let path = fileURL(for: "raw:\(url.absoluteString)")
        if let existing = try? Data(contentsOf: path), !existing.isEmpty {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: path.path)
            return existing
        }
        if let loading = inFlightRaw[url] { return await loading.value }
        let task = Task<Data?, Never> { [session] in
            var req = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 15)
            req.httpShouldHandleCookies = false
            guard let (data, response) = try? await session.data(for: req),
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  !data.isEmpty else { return nil }
            return data
        }
        inFlightRaw[url] = task
        let data = await task.value
        inFlightRaw[url] = nil
        if let data, data.count <= 4 * 1024 * 1024 {
            try? data.write(to: path, options: .atomic)
            writesSinceTrim += 1
            if writesSinceTrim >= 40 {
                writesSinceTrim = 0
                trimIfNeeded()
            }
        }
        return data
    }

    func fetchRawForThumbnail(for url: URL) async -> Data? {
        let rawPath = fileURL(for: "raw:\(url.absoluteString)")
        if let existing = try? Data(contentsOf: rawPath), !existing.isEmpty {
            return existing
        }
        if let loading = inFlightRaw[url] { return await loading.value }
        let task = Task<Data?, Never> { [session] in
            var req = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 15)
            req.httpShouldHandleCookies = false
            guard let (data, response) = try? await session.data(for: req),
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  !data.isEmpty else { return nil }
            return data
        }
        inFlightRaw[url] = task
        let data = await task.value
        inFlightRaw[url] = nil
        // Cache small raw originals directly (< 128 KB); larger originals are persisted as
        // compact downsampled thumbnails via `writeThumbnail` to keep disk usage modest.
        if let data, data.count <= 128 * 1024 {
            try? data.write(to: rawPath, options: .atomic)
        }
        return data
    }

    private static func encodeThumbnail(_ image: CGImage) -> Data? {
        let mutable = NSMutableData()
        let hasAlpha: Bool = {
            switch image.alphaInfo {
            case .first, .last, .premultipliedFirst, .premultipliedLast: return true
            default: return false
            }
        }()
        let typeID: CFString
        #if canImport(UniformTypeIdentifiers)
        typeID = (hasAlpha ? UTType.png.identifier : UTType.jpeg.identifier) as CFString
        #else
        typeID = (hasAlpha ? "public.png" : "public.jpeg") as CFString
        #endif
        guard let dest = CGImageDestinationCreateWithData(mutable, typeID, 1, nil) else { return nil }
        let options: [CFString: Any] = hasAlpha ? [:] : [kCGImageDestinationLossyCompressionQuality: 0.82]
        CGImageDestinationAddImage(dest, image, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return mutable as Data
    }

    private func trimIfNeeded() {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: .skipsHiddenFiles
        ) else { return }
        var entries: [(url: URL, size: Int, date: Date)] = []
        var total = 0
        for file in urls {
            guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let size = values.fileSize else { continue }
            total += size
            entries.append((file, size, values.contentModificationDate ?? .distantPast))
        }
        guard total > maxDiskBytes else { return }
        let target = Int(Double(maxDiskBytes) * 0.75)
        for entry in entries.sorted(by: { $0.date < $1.date }) {
            guard total > target else { break }
            try? fm.removeItem(at: entry.url)
            total -= entry.size
        }
    }
}

/// NSCache supports concurrent reads, so a new view can use a decoded preview on its first frame.
private final class DecodedThumbnails: @unchecked Sendable {
    static let shared = DecodedThumbnails()
    private let images = NSCache<NSString, CGImage>()

    private init() { images.totalCostLimit = 48 * 1024 * 1024 }

    func image(for request: ThumbnailRequest, allowingPreview: Bool = false) -> CGImage? {
        for size in ThumbnailRequest.sizes where size >= request.pixels {
            if let image = images.object(forKey: request.key(for: size)) { return image }
        }
        if allowingPreview {
            for size in ThumbnailRequest.sizes.reversed() where size < request.pixels {
                if let image = images.object(forKey: request.key(for: size)) { return image }
            }
        }
        return nil
    }

    func insert(_ image: CGImage, for request: ThumbnailRequest) {
        images.setObject(image, forKey: request.key(for: request.pixels), cost: image.bytesPerRow * image.height)
    }
}

private actor RemoteThumbnails {
    static let shared = RemoteThumbnails()
    private let sources = NSCache<NSURL, NSData>()
    private var downloads: [URL: Task<Data?, Never>] = [:]
    private var decodes: [ThumbnailRequest: Task<CGImage?, Never>] = [:]

    private init() { sources.totalCostLimit = 16 * 1024 * 1024 }

    private func data(for url: URL) async -> Data? {
        if let existing = sources.object(forKey: url as NSURL) { return existing as Data }
        if let loading = downloads[url] { return await loading.value }
        let task = Task<Data?, Never> {
            await RemoteImageDiskCache.shared.fetchRawForThumbnail(for: url)
        }
        downloads[url] = task
        let data = await task.value
        if let data { sources.setObject(data as NSData, forKey: url as NSURL, cost: data.count) }
        downloads[url] = nil
        return data
    }

    func image(for request: ThumbnailRequest) async -> CGImage? {
        if let image = DecodedThumbnails.shared.image(for: request) { return image }
        if let existing = decodes[request] { return await existing.value }
        let task = Task.detached(priority: .userInitiated) { [self] () -> CGImage? in
            // 1. Check persistent disk thumbnail cache first (zero network traffic).
            if let diskData = await RemoteImageDiskCache.shared.readThumbnail(for: request),
               let source = CGImageSourceCreateWithData(diskData as CFData, nil) {
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: request.pixels,
                    kCGImageSourceShouldCacheImmediately: true
                ]
                if let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                    DecodedThumbnails.shared.insert(image, for: request)
                    return image
                }
            }
            // 2. Fallback to memory/network raw fetch, downsample, and persist thumbnail to disk.
            guard let data = await self.data(for: request.url),
                  let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: request.pixels,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            DecodedThumbnails.shared.insert(image, for: request)
            Task.detached(priority: .utility) {
                await RemoteImageDiskCache.shared.writeThumbnail(image, for: request)
            }
            return image
        }
        decodes[request] = task
        let image = await task.value
        decodes[request] = nil
        return image
    }
}

public struct CachedRemoteImage<Content: View, Placeholder: View>: View {
    private let url: URL?
    private let maxPointSize: CGFloat
    private let content: (Image) -> Content
    private let placeholder: () -> Placeholder
    @Environment(\.displayScale) private var scale
    @Environment(\.isLowDataMode) private var isLowDataMode
    @State private var loaded: (request: ThumbnailRequest, image: CGImage)?

    public init(url: URL?, maxPointSize: CGFloat, @ViewBuilder content: @escaping (Image) -> Content,
                @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.url = url
        self.maxPointSize = maxPointSize
        self.content = content
        self.placeholder = placeholder
    }

    public var body: some View {
        let effectivePixels = isLowDataMode ? min(maxPointSize * min(scale, 1.5), 256) : (maxPointSize * scale)
        let request = url.map { ThumbnailRequest(url: $0, pixels: effectivePixels) }
        let image = loaded?.request == request ? loaded?.image : nil
        Group {
            if let image = image ?? request.flatMap({ DecodedThumbnails.shared.image(for: $0, allowingPreview: true) }) {
                content(Image(decorative: image, scale: scale))
            } else {
                placeholder()
            }
        }
        .task(id: request) {
            guard let request else { loaded = nil; return }
            guard let image = await RemoteThumbnails.shared.image(for: request), !Task.isCancelled else { return }
            loaded = (request, image)
        }
    }
}
