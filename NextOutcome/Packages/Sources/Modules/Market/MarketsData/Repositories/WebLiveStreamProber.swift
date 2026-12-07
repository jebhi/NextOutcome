//
//  WebLiveStreamProber.swift
//  NextOutcome
//
//  Created by Sok Pich on 15/07/2026.
//

import Foundation
import MarketsDomain

/// Keyless live-status probe: fetches the public Twitch/YouTube channel page and looks
/// for the server-rendered live markers, avoiding any API registration.
///
/// - Twitch renders an `isLiveBroadcast` LD+JSON block only while the channel is on air.
/// - YouTube's `/live` (and watch) pages carry the current/upcoming `videoId` plus an
///   `isLiveBroadcast`/`"isLive":true` marker only during a live broadcast.
///
/// Trade-off vs. the official Helix/Data APIs: no client id or secret to manage, at the
/// cost of relying on page markup that could change. Both parsers are pure and
/// fixture-tested so a breakage is caught by tests, and every failure degrades to
/// "not live" (artwork instead of a player) rather than an error.
private actor WebLiveStreamProbeCache {
    struct Entry {
        let stream: EsportsStream?
        let expiresAt: Date
    }
    private var entries: [String: Entry] = [:]
    private let ttl: TimeInterval = 180

    func get(_ key: String) -> (hit: Bool, value: EsportsStream?) {
        guard let entry = entries[key] else { return (false, nil) }
        if Date() >= entry.expiresAt {
            entries.removeValue(forKey: key)
            return (false, nil)
        }
        return (true, entry.stream)
    }

    func set(_ key: String, value: EsportsStream?) {
        entries[key] = Entry(stream: value, expiresAt: Date().addingTimeInterval(ttl))
    }
}

public struct WebLiveStreamProber: LiveStreamProbing {
    /// The HTTP session used for page fetches.
    private let session: URLSession
    private let cache = WebLiveStreamProbeCache()

    /// Creates the prober.
    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 8
            self.session = URLSession(configuration: config)
        }
    }

    public func liveStream(for resolutionSource: String) async -> EsportsStream? {
        let cached = await cache.get(resolutionSource)
        if cached.hit { return cached.value }
        let resolved = await probeUncached(for: resolutionSource)
        await cache.set(resolutionSource, value: resolved)
        return resolved
    }

    private func probeUncached(for resolutionSource: String) async -> EsportsStream? {
        guard let url = URL(string: resolutionSource), let host = url.host else { return nil }
        if host.contains("twitch.tv") {
            guard let channel = Self.twitchChannel(from: url),
                  let html = await fetch(url),
                  Self.isLive(html: html) else { return nil }
            return .twitch(channel: channel)
        }
        if host.contains("youtube.com") || host.contains("youtu.be") {
            guard let html = await fetch(url),
                  Self.isLive(html: html),
                  let videoID = Self.youTubeVideoID(html: html, url: url) else { return nil }
            return .youtube(videoID: videoID)
        }
        return nil
    }

    /// Fetches only the leading 64 KB of a channel page's HTML (enough for head/LD+JSON live markers)
    /// instead of downloading multi-MB full web pages repeatedly over proxy.
    private func fetch(_ url: URL) async -> String? {
        var request = URLRequest(url: url)
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue("bytes=0-65535", forHTTPHeaderField: "Range")
        guard let (data, response) = try? await session.data(for: request),
              let code = (response as? HTTPURLResponse)?.statusCode,
              (200..<300).contains(code) else { return nil }
        return String(data: data.prefix(65536), encoding: .utf8)
    }

    // MARK: - Pure parsers (fixture-tested)

    /// Both Twitch and YouTube server-render an `isLiveBroadcast` marker only while the
    /// broadcast is live; YouTube additionally emits `"isLive":true` in its player config.
    static func isLive(html: String) -> Bool {
        html.contains("isLiveBroadcast") || html.contains("\"isLive\":true")
    }

    /// The current broadcast's video id: preferring the canonical `watch?v=` URL, then the
    /// first player-config `"videoId":"…"`, then a `v=` query item on the request URL itself.
    static func youTubeVideoID(html: String, url: URL) -> String? {
        if let range = html.range(of: #""videoId":""#),
           let end = html[range.upperBound...].firstIndex(of: "\"") {
            let id = String(html[range.upperBound..<end])
            if !id.isEmpty { return id }
        }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "v" }?.value
    }

    /// The channel name from a `twitch.tv/<channel>` URL.
    static func twitchChannel(from url: URL) -> String? {
        let channel = url.pathComponents.first { $0 != "/" }
        return (channel?.isEmpty == false) ? channel : nil
    }
}
