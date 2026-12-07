import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

protocol RTDSConnection: AnyObject, Sendable {
    func send(_ text: String) async throws
    func receive() async throws -> Data
    func close()
}

final class URLSessionRTDSConnection: RTDSConnection, @unchecked Sendable {
    private let session: URLSession
    private let socket: URLSessionWebSocketTask

    init(url: URL) {
        let session = URLSession(configuration: .default)
        self.session = session
        socket = session.webSocketTask(with: url)
        socket.resume()
    }

    func send(_ text: String) async throws {
        try Task.checkCancellation()
        let completion = AsyncThrowingStream<Void, Error>.makeStream()
        defer { completion.continuation.finish() }
        socket.send(.string(text)) { error in
            if let error { completion.continuation.finish(throwing: error) }
            else {
                completion.continuation.yield(())
                completion.continuation.finish()
            }
        }
        for try await _ in completion.stream { break }
        try Task.checkCancellation()
    }

    func receive() async throws -> Data {
        try Task.checkCancellation()
        // Iterating the stream responds to cancellation even when URLSession has
        // not called its completion yet. The closed connection cannot retain a
        // suspended reader task throughout subsequent reconnect attempts.
        let completion = AsyncThrowingStream<Data, Error>.makeStream()
        defer { completion.continuation.finish() }
        socket.receive { result in
            switch result {
            case .success(let message):
                let data: Data
                switch message {
                case .data(let payload): data = payload
                case .string(let text): data = Data(text.utf8)
                @unknown default: data = Data()
                }
                completion.continuation.yield(data)
                completion.continuation.finish()
            case .failure(let error): completion.continuation.finish(throwing: error)
            }
        }
        for try await data in completion.stream {
            try Task.checkCancellation()
            return data
        }
        throw CancellationError()
    }

    func close() {
        socket.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
    }
}
