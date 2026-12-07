import Foundation
import LiveStatsDomain

/// Supplied team rows × supplied period/metric columns; nil is never converted into zero.
enum SportDetailsProjection {
    struct Column: Equatable, Identifiable {
        let id: String
        let title: String
    }
    struct Row: Equatable, Identifiable {
        let id: String
        let name: String
        let values: [Int?]
    }
    struct Table: Equatable {
        let columns: [Column]
        let rows: [Row]
    }

    static func periodScores(match: MatchState?, kind: SportKind) -> Table? {
        guard let match, let supplied = match.periodScores, !supplied.isEmpty else { return nil }
        // Preserve provider order, dropping only duplicate identities, never inventing periods.
        var seen: Set<String> = []
        let periods = supplied.filter { seen.insert($0.id).inserted }
        return Table(columns: periods.map { Column(id: $0.id, title: kind.periodTitle($0.id)) }, rows: [
            Row(id: "home", name: match.homeTeam ?? "Home", values: periods.map { nonnegative($0.home) }),
            Row(id: "away", name: match.awayTeam ?? "Away", values: periods.map { nonnegative($0.away) })
        ])
    }

    /// These metrics are aggregate. They are never repeated beneath a quarter/map selector.
    static func aggregate(match: MatchState?, kind: SportKind) -> Table? {
        guard let match else { return nil }
        let metrics = kind.metrics.filter { match.home.value(for: $0.id) != nil || match.away.value(for: $0.id) != nil }
        guard !metrics.isEmpty else { return nil }
        return Table(columns: metrics.map { Column(id: $0.id, title: $0.title) }, rows: [
            Row(id: "home", name: match.homeTeam ?? "Home", values: metrics.map { match.home.value(for: $0.id) }),
            Row(id: "away", name: match.awayTeam ?? "Away", values: metrics.map { match.away.value(for: $0.id) })
        ])
    }
    private static func nonnegative(_ value: Int?) -> Int? { value.flatMap { $0 >= 0 ? $0 : nil } }
}
