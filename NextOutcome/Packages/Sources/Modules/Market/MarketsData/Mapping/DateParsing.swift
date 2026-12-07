//
//  DateParsing.swift
//  NextOutcome
//
//  Created by Sok Pich on 30/06/2026.
//

import Foundation

/// Parses the several date formats Gamma sends, in one place so callers don't each have to
/// juggle formatters.
enum DateParsing {
    private static let standardFormatter = ISO8601DateFormatter()
    private static let cache: NSCache<NSString, NSDate> = {
        let cache = NSCache<NSString, NSDate>()
        cache.countLimit = 2048
        return cache
    }()
    /// ISO8601 formatter that also accepts fractional seconds.
    private static let fractionalFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    /// Formatter for Gamma's space-separated `gameStartTime` form.
    private static let spaceSeparatedFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd HH:mm:ssZZZZZ"
        return f
    }()

    /// Parses standard ISO8601 timestamps, falling back to a fractional-seconds variant
    /// (e.g. Gamma comment `createdAt` values like `"2026-07-02T16:05:05.93448Z"`) and to
    /// the space-separated form Gamma uses for `gameStartTime` (`"2026-06-11 19:00:00+00"`).
    static func parse(_ string: String?) -> Date? {
        guard let string else { return nil }
        let key = string as NSString
        if let cached = cache.object(forKey: key) { return cached as Date }
        let date = standardFormatter.date(from: string)
            ?? fractionalFormatter.date(from: string)
            ?? spaceSeparatedFormatter.date(from: string)
        if let date { cache.setObject(date as NSDate, forKey: key) }
        return date
    }
}
