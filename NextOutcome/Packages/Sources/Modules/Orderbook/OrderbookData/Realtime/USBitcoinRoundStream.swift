import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum USBitcoinRoundStream {
    private static let service = URL(string: "https://unified-api.polymarket.us/unified.domain.realtime.v1.RealtimeUnifiedService")!
    private enum Failure: Error { case denied, missingEvent }

    static func follow(eventSlug: String, start: Int64, end: Int64, series: USBitcoinRoundSeries) async {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 12
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        if Date().timeIntervalSince1970 < Double(start) {
            do { try await Task.sleep(for: .seconds(Double(start) - Date().timeIntervalSince1970)) } catch { return }
        }
        let market = "cpc-" + eventSlug
        var eventID: String?
        var delay = 1
        while !Task.isCancelled, Date().timeIntervalSince1970 < Double(end) {
            do {
                if eventID == nil {
                    eventID = try await resolveEvent(eventSlug, market: market, session: session)
                }
                guard let eventID else { throw Failure.missingEvent }
                let connection = UUID().uuidString.lowercased()
                let body = USBitcoinRoundWire.subscription(connection: connection, event: eventID, market: market)
                let (ack, response) = try await session.data(for: request("Subscribe", body: body))
                try check(response, mime: "application/proto")
                guard ack.count <= USBitcoinRoundWire.maximumFrameSize,
                      try USBitcoinRoundWire.acknowledges(ack, connection: connection, event: eventID) else {
                    throw URLError(.badServerResponse)
                }
                let streamRequest = request("Stream", body: USBitcoinRoundWire.envelope(body))
                // The session owns the HTTP body until the server closes it or this observer is cancelled.
                let (bytes, headers) = try await session.bytes(for: streamRequest)
                defer { bytes.task.cancel() }
                try check(headers, mime: "application/connect+proto")
                let encoding = (headers as? HTTPURLResponse)?.value(forHTTPHeaderField: "Connect-Content-Encoding")
                var frame = USBitcoinRoundFrame()
                let clock = ContinuousClock()
                var lastTick = clock.now
                for try await byte in bytes {
                    try Task.checkCancellation()
                    guard let packet = try frame.accept(byte) else { continue }
                    if packet.flag & 2 != 0 { break }
                    var payload = packet.body
                    if packet.flag & 1 != 0 {
                        guard encoding?.lowercased() == "gzip" else { throw URLError(.cannotDecodeContentData) }
                        payload = try USBitcoinRoundWire.gunzip(payload)
                    }
                    if let point = try USBitcoinRoundWire.tick(payload, event: eventID),
                       point.date.timeIntervalSince1970 >= Double(start),
                       point.date.timeIntervalSince1970 < Double(end) {
                        await series.receiveLive(point)
                        delay = 1
                        lastTick = clock.now
                    }
                    if Date().timeIntervalSince1970 >= Double(end) { return }
                    if lastTick.duration(to: clock.now) >= .seconds(15) { break }
                }
            } catch Failure.denied {
                return
            } catch {
                if Task.isCancelled { return }
            }
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            delay = min(delay * 2, 16)
        }
    }

    private static func request(_ method: String, body: Data) -> URLRequest {
        let stream = method == "Stream"
        let type = stream ? "application/connect+proto" : "application/proto"
        var request = URLRequest(url: service.appendingPathComponent(method))
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue(type, forHTTPHeaderField: "Content-Type")
        request.setValue(type, forHTTPHeaderField: "Accept")
        request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        if stream {
            #if canImport(zlib)
            request.setValue("gzip", forHTTPHeaderField: "Connect-Accept-Encoding")
            #endif
        }
        return request
    }

    private static func check(_ response: URLResponse, mime: String) throws {
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode == 401 || http.statusCode == 403 { throw Failure.denied }
        guard http.statusCode == 200, http.mimeType == mime else { throw URLError(.badServerResponse) }
    }

    private static func resolveEvent(_ slug: String, market: String, session: URLSession) async throws -> String {
        struct Payload: Decodable {
            struct Event: Decodable {
                struct Market: Decodable { let slug: String }
                let id: String
                let slug: String
                let markets: [Market]
            }
            let event: Event
        }
        let url = URL(string: "https://gateway.polymarket.us/v1/events/slug/")!.appendingPathComponent(slug)
        let (data, response) = try await session.data(from: url)
        try check(response, mime: "application/json")
        let event = try JSONDecoder().decode(Payload.self, from: data).event
        guard event.slug == slug, event.markets.contains(where: { $0.slug == market }),
              !event.id.isEmpty else { throw Failure.missingEvent }
        return event.id
    }
}

/// One Connect envelope can span multiple URLSession network reads.
struct USBitcoinRoundFrame {
    private var header: [UInt8] = []
    private var length = 0
    private var body = Data()

    mutating func accept(_ byte: UInt8) throws -> (flag: UInt8, body: Data)? {
        if header.count < 5 {
            header.append(byte)
            guard header.count == 5 else { return nil }
            length = header.dropFirst().reduce(0) { ($0 << 8) | Int($1) }
            guard header[0] <= 3, length <= USBitcoinRoundWire.maximumFrameSize else {
                throw URLError(.cannotDecodeContentData)
            }
            body.reserveCapacity(length)
        } else {
            body.append(byte)
        }
        guard body.count == length else { return nil }
        let packet = (header[0], body)
        self = Self()
        return packet
    }
}
