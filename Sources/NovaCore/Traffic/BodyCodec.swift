import Foundation

/// Turns captured bodies into the text a quote is actually about.
/// Stored bytes stay untouched (digests keep matching the original capture).
/// Gzip and deflate are inflated only for search, proof-of-evidence, and previews.
/// A decode that fails, or that would expand past 4 MB, falls back to the raw bytes.
public enum BodyCodec {
    public static let maxOutput = 4_000_000

    public static func text(body: Data, headers: [String: String]) -> String {
        String(decoding: decoded(body, headers: headers), as: UTF8.self)
    }

    public static func decoded(_ body: Data, headers: [String: String]) -> Data {
        guard !body.isEmpty else { return body }
        let encoding = header(headers, "content-encoding")
        if encoding.contains("gzip") || body.starts(with: [0x1f, 0x8b]) {
            if let inflated = Gzip.decompress(body) { return inflated }
        } else if encoding.contains("deflate") {
            if let inflated = Zlib.decompress(body) { return inflated }
        }
        return body
    }

    private static func header(_ headers: [String: String], _ name: String) -> String {
        headers.first { $0.key.lowercased() == name }?.value.lowercased() ?? ""
    }
}

// MARK: - Gzip / zlib wrappers

enum Gzip {
    static func decompress(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count >= 18, bytes[0] == 0x1f, bytes[1] == 0x8b, bytes[2] == 8 else { return nil }
        let flags = bytes[3]
        var index = 10
        if flags & 0x04 != 0 {
            guard index + 2 <= bytes.count else { return nil }
            let extra = Int(bytes[index]) | (Int(bytes[index + 1]) << 8)
            index += 2 + extra
        }
        if flags & 0x08 != 0 { guard skipCString(&index, bytes) else { return nil } }
        if flags & 0x10 != 0 { guard skipCString(&index, bytes) else { return nil } }
        if flags & 0x02 != 0 { index += 2 }
        guard index < bytes.count else { return nil }

        guard let inflated = Inflate.decompress(Array(bytes[index...]), maxOutput: BodyCodec.maxOutput) else { return nil }
        let consumed = index + inflated.consumed
        guard consumed + 8 <= bytes.count else { return nil }
        let crc = UInt32(bytes[consumed])
            | (UInt32(bytes[consumed + 1]) << 8)
            | (UInt32(bytes[consumed + 2]) << 16)
            | (UInt32(bytes[consumed + 3]) << 24)
        let size = UInt32(bytes[consumed + 4])
            | (UInt32(bytes[consumed + 5]) << 8)
            | (UInt32(bytes[consumed + 6]) << 16)
            | (UInt32(bytes[consumed + 7]) << 24)
        guard crc == CRC32.hash(inflated.output), size == UInt32(truncatingIfNeeded: inflated.output.count) else { return nil }
        return Data(inflated.output)
    }

    private static func skipCString(_ index: inout Int, _ bytes: [UInt8]) -> Bool {
        while index < bytes.count {
            let byte = bytes[index]
            index += 1
            if byte == 0 { return true }
        }
        return false
    }
}

enum Zlib {
    /// Content-Encoding: deflate. Tries a zlib wrapper first, then a raw stream.
    static func decompress(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        if bytes.count >= 6 {
            let cmf = Int(bytes[0])
            let flg = Int(bytes[1])
            if cmf & 0x0f == 8, (cmf * 256 + flg) % 31 == 0, flg & 0x20 == 0 {
                if let inflated = Inflate.decompress(Array(bytes[2...]), maxOutput: BodyCodec.maxOutput) {
                    let consumed = 2 + inflated.consumed
                    if consumed + 4 <= bytes.count {
                        let adler = (UInt32(bytes[consumed]) << 24)
                            | (UInt32(bytes[consumed + 1]) << 16)
                            | (UInt32(bytes[consumed + 2]) << 8)
                            | UInt32(bytes[consumed + 3])
                        if adler == Adler32.hash(inflated.output) {
                            return Data(inflated.output)
                        }
                    }
                }
            }
        }
        guard let raw = Inflate.decompress(bytes, maxOutput: BodyCodec.maxOutput) else { return nil }
        return Data(raw.output)
    }
}

// MARK: - DEFLATE (RFC 1951), used only to recover evidence text

enum Inflate {
    struct Result {
        var output: [UInt8]
        var consumed: Int
    }

    static func decompress(_ input: [UInt8], maxOutput: Int) -> Result? {
        var bits = BitReader(data: input)
        var output: [UInt8] = []
        output.reserveCapacity(min(maxOutput, max(64, input.count * 4)))
        var final = false
        while !final {
            final = bits.pull(1) == 1
            if bits.exhausted { return nil }
            switch bits.pull(2) {
            case 0:
                guard stored(&bits, into: &output, maxOutput: maxOutput) else { return nil }
            case 1:
                guard codes(fixed: true, &bits, into: &output, maxOutput: maxOutput) else { return nil }
            case 2:
                guard codes(fixed: false, &bits, into: &output, maxOutput: maxOutput) else { return nil }
            default:
                return nil
            }
        }
        bits.align()
        return Result(output: output, consumed: bits.index)
    }

    private static func stored(_ bits: inout BitReader, into output: inout [UInt8], maxOutput: Int) -> Bool {
        bits.align()
        let length = bits.pull(16)
        let negated = bits.pull(16)
        guard !bits.exhausted, length == (~negated & 0xffff) else { return false }
        guard output.count + length <= maxOutput else { return false }
        for _ in 0..<length {
            let byte = bits.pull(8)
            if bits.exhausted { return false }
            output.append(UInt8(truncatingIfNeeded: byte))
        }
        return true
    }

    private static func codes(fixed: Bool, _ bits: inout BitReader, into output: inout [UInt8], maxOutput: Int) -> Bool {
        let literal: Huffman
        let distance: Huffman
        if fixed {
            guard let lit = Huffman.fixedLiteral, let dist = Huffman.fixedDistance else { return false }
            literal = lit
            distance = dist
        } else {
            guard let built = dynamic(&bits) else { return false }
            literal = built.0
            distance = built.1
        }
        let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
        let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
        let distBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
        let distExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]

        while true {
            let symbol = literal.decode(&bits)
            if symbol < 0 || bits.exhausted { return false }
            if symbol < 256 {
                guard output.count < maxOutput else { return false }
                output.append(UInt8(symbol))
                continue
            }
            if symbol == 256 { return true }
            let lengthIndex = symbol - 257
            guard lengthIndex >= 0, lengthIndex < lengthBase.count else { return false }
            let length = lengthBase[lengthIndex] + bits.pull(lengthExtra[lengthIndex])
            let distSymbol = distance.decode(&bits)
            guard distSymbol >= 0, distSymbol < distBase.count, !bits.exhausted else { return false }
            let distanceValue = distBase[distSymbol] + bits.pull(distExtra[distSymbol])
            guard distanceValue > 0, distanceValue <= output.count else { return false }
            guard output.count + length <= maxOutput else { return false }
            for _ in 0..<length {
                output.append(output[output.count - distanceValue])
            }
        }
    }

    private static func dynamic(_ bits: inout BitReader) -> (Huffman, Huffman)? {
        let literalCount = bits.pull(5) + 257
        let distanceCount = bits.pull(5) + 1
        let codeCount = bits.pull(4) + 4
        guard !bits.exhausted, literalCount <= 286, distanceCount <= 32, codeCount <= 19 else { return nil }
        let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
        var codeLengths = [Int](repeating: 0, count: 19)
        for index in 0..<codeCount {
            codeLengths[order[index]] = bits.pull(3)
        }
        guard let coder = Huffman(lengths: codeLengths) else { return nil }
        var lengths: [Int] = []
        lengths.reserveCapacity(literalCount + distanceCount)
        while lengths.count < literalCount + distanceCount {
            let symbol = coder.decode(&bits)
            if symbol < 0 || bits.exhausted { return nil }
            if symbol < 16 {
                lengths.append(symbol)
            } else if symbol == 16 {
                guard let previous = lengths.last else { return nil }
                let times = 3 + bits.pull(2)
                lengths.append(contentsOf: Array(repeating: previous, count: times))
            } else if symbol == 17 {
                lengths.append(contentsOf: Array(repeating: 0, count: 3 + bits.pull(3)))
            } else if symbol == 18 {
                lengths.append(contentsOf: Array(repeating: 0, count: 11 + bits.pull(7)))
            } else {
                return nil
            }
        }
        guard lengths.count == literalCount + distanceCount else { return nil }
        guard let literal = Huffman(lengths: Array(lengths[0..<literalCount])),
              let distance = Huffman(lengths: Array(lengths[literalCount...])) else { return nil }
        return (literal, distance)
    }
}

struct BitReader {
    var data: [UInt8]
    var index = 0
    var bit = 0
    var exhausted = false

    mutating func pull(_ count: Int) -> Int {
        var value = 0
        var placed = 0
        while placed < count {
            if index >= data.count {
                exhausted = true
                return value
            }
            let take = min(count - placed, 8 - bit)
            let chunk = (Int(data[index]) >> bit) & ((1 << take) - 1)
            value |= chunk << placed
            placed += take
            bit += take
            if bit == 8 {
                bit = 0
                index += 1
            }
        }
        return value
    }

    mutating func align() {
        if bit != 0 {
            bit = 0
            index += 1
        }
    }
}

struct Huffman {
    var counts: [Int]
    var symbols: [Int]

    static let fixedLiteral = Huffman(lengths: {
        var lengths = [Int](repeating: 0, count: 288)
        for index in 0...143 { lengths[index] = 8 }
        for index in 144...255 { lengths[index] = 9 }
        for index in 256...279 { lengths[index] = 7 }
        for index in 280...287 { lengths[index] = 8 }
        return lengths
    }())

    static let fixedDistance = Huffman(lengths: [Int](repeating: 5, count: 32))

    init?(lengths: [Int]) {
        var counts = [Int](repeating: 0, count: 16)
        for length in lengths where length > 0 {
            guard length < 16 else { return nil }
            counts[length] += 1
        }
        var left = 1
        for length in 1...15 {
            left <<= 1
            left -= counts[length]
            if left < 0 { return nil }
        }
        var offsets = [Int](repeating: 0, count: 16)
        for length in 1..<15 {
            offsets[length + 1] = offsets[length] + counts[length]
        }
        var symbols = [Int](repeating: 0, count: lengths.count)
        for (symbol, length) in lengths.enumerated() where length > 0 {
            let slot = offsets[length]
            guard slot < symbols.count else { return nil }
            symbols[slot] = symbol
            offsets[length] = slot + 1
        }
        self.counts = counts
        self.symbols = symbols
    }

    /// Canonical decode, matching the bit order used by zlib's puff.
    func decode(_ bits: inout BitReader) -> Int {
        var code = 0
        var first = 0
        var index = 0
        for length in 1...15 {
            code |= bits.pull(1)
            let count = counts[length]
            if code - count < first {
                let symbolIndex = index + (code - first)
                guard symbolIndex >= 0, symbolIndex < symbols.count else { return -1 }
                return symbols[symbolIndex]
            }
            index += count
            first += count
            first <<= 1
            code <<= 1
        }
        return -1
    }
}

enum CRC32 {
    static let table: [UInt32] = (0..<256).map { entry in
        var crc = UInt32(entry)
        for _ in 0..<8 {
            crc = (crc & 1) == 1 ? (0xEDB8_8320 ^ (crc >> 1)) : (crc >> 1)
        }
        return crc
    }

    static func hash(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in bytes {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }
}

enum Adler32 {
    static func hash(_ bytes: [UInt8]) -> UInt32 {
        var a = 1
        var b = 0
        for byte in bytes {
            a = (a + Int(byte)) % 65521
            b = (b + a) % 65521
        }
        return (UInt32(b) << 16) | UInt32(a)
    }
}
