import Foundation
import LiveStatsDomain
import os

/// One Polymarket sports connection shared by all visible fixtures and details.
/// The server broadcasts every game. Subscribers filter by game ID locally.
public struct SportsSocket: SportsStateStreaming {
    private let connection: SportsConnection

    public init(
        url: URL = URL(string: "wss://sports-api.polymarket.com/ws")!,
        decoder: JSONDecoder = JSONDecoder()
    ) {
        self.connection = SportsConnection(url: url, decoder: decoder)
    }

    public func states(gameID: String) -> AsyncThrowingStream<MatchState, Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let id = UUID()
            let registration = Task { await connection.attach(id, gameID: gameID, continuation: continuation) }
            continuation.onTermination = { _ in
                Task {
                    await registration.value
                    await connection.detach(id, gameID: gameID)
                }
            }
        }
    }
}

private actor SportsConnection {
    typealias Continuation = AsyncThrowingStream<MatchState, Error>.Continuation

    private struct Feed {
        var subscribers: [UUID: Continuation] = [:]
        var latest: MatchState?
    }

    private let url: URL
    private let decoder: JSONDecoder
    private let logger = Logger(subsystem: "com.nextoutcome.networking", category: "SportsSocket")
    private var feeds: [String: Feed] = [:]
    private var worker: Task<Void, Never>?

    init(url: URL, decoder: JSONDecoder) {
        self.url = url
        self.decoder = decoder
    }

    func attach(_ id: UUID, gameID: String, continuation: Continuation) {
        var feed = feeds[gameID] ?? Feed()
        feed.subscribers[id] = continuation
        feeds[gameID] = feed
        if let latest = feed.latest { continuation.yield(latest) }
        if worker == nil { worker = Task { await run() } }
    }

    func detach(_ id: UUID, gameID: String) {
        guard var feed = feeds[gameID] else { return }
        feed.subscribers.removeValue(forKey: id)
        feeds[gameID] = feed.subscribers.isEmpty ? nil : feed
        if feeds.isEmpty {
            worker?.cancel()
            worker = nil
        }
    }

    private func run() async {
        let session = URLSession(configuration: .default)
        defer { session.invalidateAndCancel() }
        var attempt = 0

        while !Task.isCancelled {
            let socket = session.webSocketTask(with: url)
            socket.resume()
            var receivedTraffic = false
            do {
                try await withTaskCancellationHandler {
                    try await receive(socket, receivedTraffic: &receivedTraffic)
                } onCancel: {
                    socket.cancel(with: .goingAway, reason: nil)
                }
            } catch {
                if !Task.isCancelled {
                    logger.error("Sports socket dropped: \(String(describing: error), privacy: .public)")
                }
            }
            socket.cancel(with: .goingAway, reason: nil)
            guard !Task.isCancelled else { return }

            attempt = receivedTraffic ? 1 : min(attempt + 1, 8)
            let delay = min(30, 0.5 * pow(2, Double(attempt - 1))) * Double.random(in: 0.8...1.2)
            try? await Task.sleep(for: .seconds(delay))
        }
    }

    private func receive(_ socket: URLSessionWebSocketTask, receivedTraffic: inout Bool) async throws {
        while !Task.isCancelled {
            let message = try await socket.receive()
            try Task.checkCancellation()
            switch message {
            case .data(let data):
                receivedTraffic = true
                publish(data)
            case .string(let text):
                receivedTraffic = true
                if text.caseInsensitiveCompare("ping") == .orderedSame {
                    try await socket.send(.string("pong"))
                } else {
                    publish(Data(text.utf8))
                }
            @unknown default:
                break
            }
        }
    }

    private func publish(_ data: Data) {
        guard let frame = try? decoder.decode(SportsFrameDTO.self, from: data) else { return }
        for gameID in frame.identifiers {
            guard var feed = feeds[gameID], let next = frame.toMatchState(previous: feed.latest) else { continue }
            var snapshot = next
            snapshot.gameID = gameID
            guard snapshot != feed.latest else { continue }
            feed.latest = snapshot
            feeds[gameID] = feed
            for subscriber in feed.subscribers.values { subscriber.yield(snapshot) }
        }
    }
}
