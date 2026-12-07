//
//  ClockGriddedSeries.swift
//  NextOutcome
//

import Foundation

/// A recurring market series whose event slugs are a Unix timestamp snapped to a fixed grid,
/// e.g. `btc-updown-5m-1785764400` for the 5-minute window starting at that instant.
///
/// Used to advance a detail screen within its own timestamp-based series. The hub discovers
/// live series through Gamma's time-bounded event query.
public struct ClockGriddedSeries: Sendable, Equatable {
    /// The slug text preceding the timestamp, e.g. `"btc-updown-5m"`.
    public let slugPrefix: String
    /// The window length in seconds, which is also the grid spacing, e.g. `300`.
    public let windowSeconds: Int
    private var anchorOffset = 0

    /// Creates a series descriptor.
    /// - Parameters:
    ///   - slugPrefix: The slug text before the timestamp.
    ///   - windowSeconds: The window length and grid spacing, in seconds. Must be positive.
    public init(slugPrefix: String, windowSeconds: Int) {
        self.slugPrefix = slugPrefix
        self.windowSeconds = max(1, windowSeconds)
    }

    /// Recovers the series from one of its windows, e.g. `"btc-updown-5m-1787069400"` at
    /// 300s ⇒ the `btc-updown-5m` series.
    ///
    /// This is how a screen showing a single window asks for whichever window of the *same*
    /// series is live now: the alternative — naming a series up front — pins every caller to
    /// `bitcoinUpDown5m`, so an ETH daily window would advance into a BTC 5-minute one.
    ///
    /// `nil` when the slug isn't a window slug: the trailing `-<epoch>` must be present and
    /// must leave a prefix behind once removed.
    /// - Parameters:
    ///   - windowSlug: A single window's slug, as Gamma serves it.
    ///   - windowSeconds: The window length, which the caller already knows from the
    ///     event's cadence — it isn't recoverable from the slug alone.
    public init?(windowSlug: String, windowSeconds: Int) {
        guard let separator = windowSlug.lastIndex(of: "-") else { return nil }
        let epoch = windowSlug[windowSlug.index(after: separator)...]
        guard !epoch.isEmpty, epoch.allSatisfy(\.isNumber), let start = Int(epoch) else { return nil }
        let prefix = String(windowSlug[windowSlug.startIndex..<separator])
        guard !prefix.isEmpty else { return nil }
        self.init(slugPrefix: prefix, windowSeconds: windowSeconds)
        // Four-hour and daily windows can be anchored to an Eastern Time boundary.
        anchorOffset = start % self.windowSeconds
    }

    /// Bitcoin's 5-minute Up/Down series — the card `polymarket.com/crypto` leads with.
    public static let bitcoinUpDown5m = ClockGriddedSeries(slugPrefix: "btc-updown-5m", windowSeconds: 300)

    /// The start of the window containing `date`, snapped down to the grid.
    ///
    /// Uses floored division so instants before the epoch snap backwards too, rather than
    /// truncating toward zero and landing in the following window.
    public func windowStart(at date: Date) -> Date {
        let seconds = Int(date.timeIntervalSince1970.rounded(.down))
        let grid = Int((Double(seconds - anchorOffset) / Double(windowSeconds)).rounded(.down)) * windowSeconds + anchorOffset
        return Date(timeIntervalSince1970: TimeInterval(grid))
    }

    /// The slug of the window containing `date` — the live one when `date` is now.
    public func slug(at date: Date) -> String {
        "\(slugPrefix)-\(Int(windowStart(at: date).timeIntervalSince1970))"
    }

    /// When the window containing `date` closes and the next one becomes live.
    ///
    /// A refresh scheduled on this instant lands on the boundary rather than drifting, which
    /// a fixed-interval timer would do.
    public func nextBoundary(after date: Date) -> Date {
        windowStart(at: date).addingTimeInterval(TimeInterval(windowSeconds))
    }
}
