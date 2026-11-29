import Foundation

/// Just enough DER to build X.509 v3 certificates without OpenSSL.
/// Tags follow X.690; the builder only emits definite-length, primitive or
/// constructed forms that a certificate needs.
enum DER {
    static func tlv(_ tag: UInt8, _ content: Data) -> Data {
        var out = Data([tag])
        out.append(lengthBytes(content.count))
        out.append(content)
        return out
    }

    static func lengthBytes(_ n: Int) -> Data {
        if n < 0x80 { return Data([UInt8(n)]) }
        var bytes: [UInt8] = []
        var value = n
        while value > 0 {
            bytes.insert(UInt8(value & 0xff), at: 0)
            value >>= 8
        }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }

    static func sequence(_ items: [Data]) -> Data {
        tlv(0x30, items.reduce(Data(), +))
    }

    static func set(_ items: [Data]) -> Data {
        tlv(0x31, items.reduce(Data(), +))
    }

    static func integer(_ value: Int) -> Data {
        var bytes: [UInt8] = []
        var v = value
        if v == 0 { bytes = [0] }
        while v > 0 {
            bytes.insert(UInt8(v & 0xff), at: 0)
            v >>= 8
        }
        if let first = bytes.first, first & 0x80 != 0 { bytes.insert(0, at: 0) }
        return tlv(0x02, Data(bytes))
    }

    /// Already-encoded positive integer bytes (leading zero added when needed).
    static func integer(bytes: Data) -> Data {
        var value = bytes
        if let first = value.first, first & 0x80 != 0 { value.insert(0, at: 0) }
        if value.isEmpty { value = Data([0]) }
        return tlv(0x02, value)
    }

    static func oid(_ dotted: String) -> Data {
        let parts = dotted.split(separator: ".").compactMap { UInt64($0) }
        guard parts.count >= 2 else { return tlv(0x06, Data()) }
        var bytes: [UInt8] = [UInt8(parts[0] &* 40 &+ parts[1])]
        for value in parts.dropFirst(2) {
            var v = value
            var chunk: [UInt8] = [UInt8(v & 0x7f)]
            v >>= 7
            while v > 0 {
                chunk.insert(UInt8(v & 0x7f) | 0x80, at: 0)
                v >>= 7
            }
            bytes.append(contentsOf: chunk)
        }
        return tlv(0x06, Data(bytes))
    }

    static func utf8(_ value: String) -> Data { tlv(0x0c, Data(value.utf8)) }
    static func printable(_ value: String) -> Data { tlv(0x13, Data(value.utf8)) }
    static func ia5(_ value: String) -> Data { tlv(0x16, Data(value.utf8)) }
    static func octetString(_ value: Data) -> Data { tlv(0x04, value) }
    static func boolean(_ value: Bool) -> Data { tlv(0x01, Data([value ? 0xff : 0x00])) }

    static func bitString(_ value: Data, unusedBits: UInt8 = 0) -> Data {
        tlv(0x03, Data([unusedBits]) + value)
    }

    static func utcTime(_ date: Date) -> Data {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyMMddHHmmss'Z'"
        return tlv(0x17, Data(formatter.string(from: date).utf8))
    }

    static func generalizedTime(_ date: Date) -> Data {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMddHHmmss'Z'"
        return tlv(0x18, Data(formatter.string(from: date).utf8))
    }

    /// [n] EXPLICIT
    static func explicit(_ number: UInt8, _ content: Data) -> Data {
        tlv(0xa0 | number, content)
    }

    /// [n] IMPLICIT primitive (e.g. GeneralName dNSName)
    static func contextPrimitive(_ number: UInt8, _ content: Data) -> Data {
        tlv(0x80 | number, content)
    }
}

// MARK: - X.509 value helpers

enum X509 {
    static let oidCommonName = "2.5.4.3"
    static let oidOrganization = "2.5.4.10"
    static let oidBasicConstraints = "2.5.29.19"
    static let oidKeyUsage = "2.5.29.15"
    static let oidSubjectAltName = "2.5.29.17"
    static let oidExtendedKeyUsage = "2.5.29.37"
    static let oidServerAuth = "1.3.6.1.5.5.7.3.1"
    static let oidEcPublicKey = "1.2.840.10045.2.1"
    static let oidPrime256v1 = "1.2.840.10045.3.1.7"
    static let oidEcdsaWithSHA256 = "1.2.840.10045.4.3.2"

    static func name(commonName: String, organization: String? = nil) -> Data {
        var attributes: [Data] = []
        if let organization {
            attributes.append(DER.sequence([DER.oid(oidOrganization), DER.utf8(organization)]))
        }
        attributes.append(DER.sequence([DER.oid(oidCommonName), DER.utf8(commonName)]))
        return DER.sequence([DER.set(attributes)])
    }

    static func algorithmIdentifier() -> Data {
        DER.sequence([DER.oid(oidEcdsaWithSHA256)])
    }

    static func subjectPublicKeyInfo(publicKey: Data) -> Data {
        let algorithm = DER.sequence([DER.oid(oidEcPublicKey), DER.oid(oidPrime256v1)])
        return DER.sequence([algorithm, DER.bitString(publicKey)])
    }

    static func extensionItem(oid: String, critical: Bool, value: Data) -> Data {
        var parts: [Data] = [DER.oid(oid)]
        if critical { parts.append(DER.boolean(true)) }
        parts.append(DER.octetString(value))
        return DER.sequence(parts)
    }

    // BasicConstraints ::= SEQUENCE { cA BOOLEAN DEFAULT FALSE }
    static func basicConstraints(isCA: Bool) -> Data {
        isCA ? DER.sequence([DER.boolean(true)]) : DER.sequence([])
    }

    // KeyUsage BIT STRING: keyCertSign(5) + cRLSign(6) → 0x06, or digitalSignature(0) → 0x80
    static func keyUsage(isCA: Bool) -> Data {
        isCA ? DER.bitString(Data([0x06]), unusedBits: 1) : DER.bitString(Data([0x80]), unusedBits: 7)
    }

    static func subjectAltName(host: String) -> Data {
        DER.sequence([DER.contextPrimitive(2, Data(host.utf8))])
    }

    static func extendedKeyUsageServerAuth() -> Data {
        DER.sequence([DER.oid(oidServerAuth)])
    }
}
