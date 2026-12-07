//
//  RecurringWindowCollapse.swift
//  NextOutcome
//

import Foundation
import MarketsDomain

/// Collapses a recurring cadence series down to the one window worth showing.
///
/// Gamma pre-creates roughly 24 hours of windows ahead for each cadence series, so the Crypto
/// tag returns ~127 five-minute windows across just 7 series (one per asset). Listing all of
/// them is why our timeframe chips read `5 Min 132` where the web reads `5 Min 7` — the web
/// shows one card per *series*, not per window. Collapsing here fixes the list and the counts
/// together, since both derive from the same classified set.
///
enum RecurringWindowCollapse {
    /// An event can accept orders hours before its pricing window begins.
    static func isCurrentUpDown(_ event: Event, at date: Date) -> Bool {
        guard event.hasOpenTrading, let market = event.markets.first,
              let end = market.endDate ?? event.endDate else { return false }
        let seconds = market.cryptoMarketConfig?.duration ?? RecurrenceCadence(seriesSlug: event.recurrence)?.windowSeconds
        guard let start = market.eventStartTime ?? seconds.map({ end.addingTimeInterval(-$0) }) else { return false }
        return start <= date && date < end
    }

    /// Whether a series slug denotes a recurring window series.
    ///
    /// `RecurrenceCadence` matches on the slug's suffix, which is what makes this safe:
    /// `Event.recurrence` is `series[0].slug`, and for esports that's a category series
    /// (`league-of-legends`) rather than a repeating window — collapsing on the mere
    /// presence of a series would erase the Esports hub.
    static func isCadenceSeries(_ slug: String?) -> Bool {
        RecurrenceCadence(seriesSlug: slug) != nil
    }

    /// Keeps one window per cadence series — the earliest that hasn't closed at `now` —
    /// and passes everything else through untouched, preserving the original order.
    /// - Parameters:
    ///   - items: The classified events.
    ///   - now: The instant to judge windows against.
    /// - Returns: The collapsed list.
    static func collapse(
        _ items: [(event: Event, kind: CryptoMarketKind)],
        asOf now: Date
    ) -> [(event: Event, kind: CryptoMarketKind)] {
        // The id to keep for each cadence series.
        var keep: [String: String] = [:]
        var best: [String: Date] = [:]
        for item in items {
            guard let series = item.event.recurrence, isCadenceSeries(series) else { continue }
            // A window with no end date can't be ordered; it's kept unconditionally below.
            guard let end = item.event.endDate, end > now else { continue }
            if best[series] == nil || end < best[series]! {
                best[series] = end
                keep[series] = item.event.id
            }
        }
        return items.filter { item in
            guard let series = item.event.recurrence, isCadenceSeries(series) else { return true }
            // No end date means we can't judge it — keep it rather than silently drop it.
            guard item.event.endDate != nil else { return true }
            return keep[series] == item.event.id
        }
    }
}
