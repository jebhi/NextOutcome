import Foundation
import Observation
import PortfolioDomain

@MainActor
@Observable
final class PublicProfileRequests {
    enum Positions: Equatable {
        case loading
        case failed
        case loaded([PublicProfilePosition], Paging)
    }

    enum Paging: Equatable {
        case idle, loading, failed
    }

    struct Subject: Equatable {
        let wallet: WalletAddress
        let access: PublicProfileAccess
    }

    private(set) var identity: PublicProfileIdentity?
    private(set) var identityLoading = false
    private(set) var identityFailed = false
    private(set) var positions: Positions = .loading
    private(set) var sort: PublicProfilePositionSort = .mostRecent
    private(set) var nextCursor: String?

    private var subject: Subject?
    @ObservationIgnored private var repository: (any PublicProfileRepository)?
    @ObservationIgnored private var consumedCursors: Set<String> = []
    @ObservationIgnored private var identityTask: Task<Void, Never>?
    @ObservationIgnored private var positionsTask: Task<Void, Never>?
    @ObservationIgnored private var identityGeneration = 0
    @ObservationIgnored private var positionsGeneration = 0

    func matches(_ subject: Subject) -> Bool { self.subject == subject }

    func start(_ subject: Subject?, repository: (any PublicProfileRepository)?) {
        stop()
        self.subject = subject
        self.repository = repository
        identity = nil
        identityLoading = false
        identityFailed = false
        nextCursor = nil
        positions = .loading
        guard subject?.access == .visible else { return }
        reloadIdentity()
        reloadPositions()
    }

    func stop() {
        subject = nil
        repository = nil
        identityGeneration += 1
        positionsGeneration += 1
        identityTask?.cancel()
        positionsTask?.cancel()
        identityTask = nil
        positionsTask = nil
    }

    func selectSort(_ sort: PublicProfilePositionSort) {
        guard self.sort != sort else { return }
        self.sort = sort
        reloadPositions()
    }

    func reloadIdentity() {
        guard let subject, subject.access == .visible else { return }
        identityGeneration += 1
        let generation = identityGeneration
        identityTask?.cancel()
        identityLoading = false
        identityFailed = false
        guard let repository else {
            identityFailed = true
            return
        }
        identityLoading = true
        identityTask = Task { [weak self] in
            let result = await Result(catching: {
                try await repository.publicIdentity(for: subject.wallet)
            })
            guard let self, !Task.isCancelled,
                  self.subject == subject, self.identityGeneration == generation else { return }
            identityLoading = false
            switch result {
            case .success(let identity): self.identity = identity
            case .failure: identityFailed = true
            }
        }
    }

    func reloadPositions() {
        guard subject?.access == .visible else { return }
        nextCursor = nil
        consumedCursors.removeAll()
        positions = .loading
        requestPositions(cursor: nil, existing: [])
    }

    func loadNextPage(after id: String? = nil) {
        guard let cursor = nextCursor, !consumedCursors.contains(cursor),
              case .loaded(let rows, let paging) = positions, paging != .loading else { return }
        if let id {
            guard rows.last?.id == id, paging == .idle else { return }
        }
        positions = .loaded(rows, .loading)
        requestPositions(cursor: cursor, existing: rows)
    }

    private func requestPositions(cursor: String?, existing: [PublicProfilePosition]) {
        guard let subject, subject.access == .visible else { return }
        positionsGeneration += 1
        let generation = positionsGeneration
        let sort = self.sort
        positionsTask?.cancel()
        guard let repository else {
            positions = cursor == nil ? .failed : .loaded(existing, .failed)
            return
        }

        positionsTask = Task { [weak self] in
            let result = await Result(catching: {
                try await repository.publicPositions(for: subject.wallet, sort: sort, cursor: cursor)
            })
            guard let self, !Task.isCancelled, self.subject == subject,
                  self.positionsGeneration == generation, self.sort == sort else { return }

            switch result {
            case .success(let page):
                if let cursor { consumedCursors.insert(cursor) }
                var ids = Set(existing.map(\.id))
                let newRows = page.positions.filter { ids.insert($0.id).inserted }
                nextCursor = page.nextCursor.flatMap { candidate in
                    candidate.isEmpty || self.consumedCursors.contains(candidate) ? nil : candidate
                }
                positions = .loaded(existing + newRows, .idle)
            case .failure:
                positions = cursor == nil ? .failed : .loaded(existing, .failed)
            }
        }
    }
}

private extension Result where Failure == Error {
    init(catching operation: () async throws -> Success) async {
        do { self = .success(try await operation()) }
        catch { self = .failure(error) }
    }
}
