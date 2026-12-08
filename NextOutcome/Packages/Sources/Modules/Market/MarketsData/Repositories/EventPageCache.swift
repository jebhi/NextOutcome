import Foundation
import MarketsDomain
import SharedDomain

/// Keeps recent first-page event queries ready for fast category revisits.
///
/// In-flight requests are shared by query key. A caller leaving a page does not cancel the
/// shared request, so its successful response can still serve the next visit.
actor EventPageCache {
    private struct Entry {
        let page: Page<Event>
        let storedAt: Date
    }

    private struct Flight {
        let id: UUID
        let task: Task<Page<Event>, Error>
    }

    private var entries: [String: Entry] = [:]
    private var flights: [String: Flight] = [:]
    private let ttl: TimeInterval
    private let now: @Sendable () -> Date
    private let capacity = 64

    init(ttl: TimeInterval = 30, now: @escaping @Sendable () -> Date = { Date() }) {
        self.ttl = ttl
        self.now = now
    }

    func page(
        for key: String,
        load: @escaping @Sendable () async throws -> Page<Event>
    ) async throws -> Page<Event> {
        if let cached = cachedPage(for: key) { return cached }

        let flight: Flight
        if let existing = flights[key] {
            flight = existing
        } else {
            let request = Task { try await load() }
            flight = Flight(id: UUID(), task: request)
            flights[key] = flight
        }

        return try await resolve(flight, for: key)
    }

    func refresh(
        for key: String,
        load: @escaping @Sendable () async throws -> Page<Event>
    ) async throws -> Page<Event> {
        let request = Task { try await load() }
        let flight = Flight(id: UUID(), task: request)
        flights[key] = flight
        return try await resolve(flight, for: key)
    }

    private func cachedPage(for key: String) -> Page<Event>? {
        guard let entry = entries[key] else { return nil }
        let effectiveTTL = max(ttl, LowDataPolicy.eventPageCacheTTL)
        guard now().timeIntervalSince(entry.storedAt) < effectiveTTL else {
            entries.removeValue(forKey: key)
            return nil
        }
        return entry.page
    }

    private func resolve(_ flight: Flight, for key: String) async throws -> Page<Event> {
        do {
            let page = try await flight.task.value
            guard flights[key]?.id == flight.id else { return page }

            flights.removeValue(forKey: key)
            entries[key] = Entry(page: page, storedAt: now())
            evictOldestEntryIfNeeded()
            return page
        } catch {
            if flights[key]?.id == flight.id {
                flights.removeValue(forKey: key)
            }
            throw error
        }
    }

    private func evictOldestEntryIfNeeded() {
        guard entries.count > capacity,
              let oldestKey = entries.min(by: { $0.value.storedAt < $1.value.storedAt })?.key
        else { return }
        entries.removeValue(forKey: oldestKey)
    }
}
