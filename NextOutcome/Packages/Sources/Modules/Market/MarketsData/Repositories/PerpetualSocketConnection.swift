import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

protocol PerpetualSocketConnection: AnyObject, Sendable {
    func send(_ text: String) async throws
    func receive() async throws -> Data
    func ping() async throws
    func close()
}
final class URLSessionPerpetualConnection: PerpetualSocketConnection, @unchecked Sendable {
    private let lock = NSLock()
    private var closed = false
    private let session: URLSession
    private let task: URLSessionWebSocketTask
    init(url: URL) {
        let newSession = URLSession(configuration: .default)
        session = newSession
        task = newSession.webSocketTask(with: url)
        task.resume()
    }
    func send(_ text: String) async throws { try await task.send(.string(text)) }
    func receive() async throws -> Data {
        switch try await task.receive() {
        case .data(let data): return data
        case .string(let text): return Data(text.utf8)
        @unknown default: return Data()
        }
    }
    func ping() async throws {
        try await Self.awaitPong { task.sendPing(pongReceiveHandler: $0) }
    }

    /// URLSession can deliver both a pong and a teardown error. A stream's terminal
    /// event is idempotent across queues and cancellation also wakes the waiter.
    static func awaitPong(_ send: (@escaping @Sendable (Error?) -> Void) -> Void) async throws {
        try Task.checkCancellation()
        let (stream, completion) = AsyncThrowingStream<Void, Error>.makeStream()
        send { error in completion.finish(throwing: error) }
        var iterator = stream.makeAsyncIterator()
        _ = try await iterator.next()
        try Task.checkCancellation()
    }

    func close() {
        let shouldClose = lock.withLock {
            guard !closed else { return false }
            closed = true
            return true
        }
        guard shouldClose else { return }
        task.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
    }
}
