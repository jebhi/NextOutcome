import Foundation
import OrderbookDomain
#if canImport(zlib)
import zlib
#endif

enum USBitcoinRoundWire {
    typealias Fields = USBitcoinRoundPrices.Fields
    static let maximumFrameSize = 1_048_576

    /// Both RPCs carry the same connection ID and subscriptions. Only Stream adds a Connect envelope.
    static func subscription(connection: String, event: String, market: String) -> Data {
        func field(_ tag: UInt8, _ bytes: Data) -> Data {
            var value = Data([tag])
            var size = bytes.count
            while size >= 128 {
                value.append(UInt8(size & 127) | 128)
                size >>= 7
            }
            value.append(UInt8(size))
            value.append(bytes)
            return value
        }
        func text(_ tag: UInt8, _ value: String) -> Data { field(tag, Data(value.utf8)) }
        func topic(_ prefix: String, _ kind: UInt8, _ id: String) -> Data {
            field(18, field(10, text(10, prefix + id)) + Data([16, kind]) + text(26, id))
        }
        return field(10, text(10, connection)) + topic("event-", 5, event)
            + topic("market-", 9, market) + Data([24, 2])
    }

    static func envelope(_ body: Data) -> Data {
        var length = UInt32(body.count).bigEndian
        return Data([0]) + withUnsafeBytes(of: &length) { Data($0) } + body
    }

    static func acknowledges(_ body: Data, connection: String, event: String) throws -> Bool {
        let ack = try Fields(body)
        guard let id = ack.repeated(1).last, try Fields(id).string(1) == connection else { return false }
        for bytes in ack.repeated(2) {
            let topic = try Fields(bytes)
            if topic.number(2) == 5, topic.string(3) == event,
               let key = topic.repeated(1).last, try Fields(key).string(1) == "event-" + event { return true }
        }
        return false
    }

    static func tick(_ body: Data, event: String) throws -> CryptoSpotPricePoint? {
        let packet = try Fields(body)
        guard let updateBytes = packet.repeated(4).last else { return nil }
        let update = try Fields(updateBytes)
        guard update.number(1) == 6, let anyBytes = update.repeated(2).last else { return nil }
        let any = try Fields(anyBytes)
        guard any.string(1) == "type.googleapis.com/unified.domain.event.v1.EventUpdate",
              let eventBytes = any.repeated(2).last else { return nil }
        let message = try Fields(eventBytes)
        guard let id = message.repeated(1).last, try Fields(id).string(1) == event,
              let tickBytes = message.repeated(3).last else { return nil }
        let tick = try Fields(tickBytes)
        guard let assetBytes = tick.repeated(1).last, let amountBytes = tick.repeated(2).last,
              let timeBytes = tick.repeated(3).last else { return nil }
        let asset = try Fields(assetBytes), amount = try Fields(amountBytes), time = try Fields(timeBytes)
        guard asset.number(1) == 1, asset.string(2) == "btc", amount.string(1) == "USD",
              let seconds = time.number(1), (1...253_402_300_799).contains(seconds) else { return nil }
        let units = Int64(bitPattern: amount.number(2) ?? 0)
        let nanos = amount.number(3) ?? 0
        let fraction = time.number(2) ?? 0
        guard units >= 0, nanos < 1_000_000_000, fraction < 1_000_000_000 else { return nil }
        let price = Decimal(units) + Decimal(nanos) / 1_000_000_000
        guard price > 0 else { return nil }
        return CryptoSpotPricePoint(date: Date(timeIntervalSince1970: Double(seconds) + Double(fraction) / 1e9), price: price)
    }

    static func gunzip(_ data: Data) throws -> Data {
        #if canImport(zlib)
        guard data.count >= 18 else { throw URLError(.cannotDecodeContentData) }
        // ISIZE is little-endian. Bound the allocation and let inflate validate CRC/size.
        let size = data.suffix(4).reversed().reduce(0) { ($0 << 8) | Int($1) }
        guard size > 0, size <= maximumFrameSize else { throw URLError(.cannotDecodeContentData) }
        var stream = z_stream()
        guard inflateInit2_(&stream, 31, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw URLError(.cannotDecodeContentData)
        }
        defer { inflateEnd(&stream) }
        var output = Data(count: size)
        let status = output.withUnsafeMutableBytes { (dest: UnsafeMutableRawBufferPointer) in
            data.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                stream.next_in = UnsafeMutablePointer(mutating: src.bindMemory(to: UInt8.self).baseAddress)
                stream.avail_in = uInt(src.count)
                stream.next_out = dest.bindMemory(to: UInt8.self).baseAddress
                stream.avail_out = uInt(dest.count)
                return inflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END, stream.total_out == size, stream.avail_in == 0 else {
            throw URLError(.cannotDecodeContentData)
        }
        return output
        #else
        throw URLError(.cannotDecodeContentData)
        #endif
    }
}
