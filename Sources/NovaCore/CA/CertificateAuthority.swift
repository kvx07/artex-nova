import Foundation

#if canImport(Security)
import Security
import CryptoKit

/// A local certificate authority: ECDSA P-256, self-signed root, per-host leaf
/// certificates with SAN. This is the prerequisite for a built-in MITM proxy —
/// deliberately kept independent of any TLS stack so it can be verified on its own.
public struct TLSMaterial: @unchecked Sendable {
    public let identity: SecIdentity
    public let keychain: SecKeychain
    public let keychainPath: String
    public let certificateDER: Data
}

public actor CertificateAuthority {
    public struct Identity: Sendable {
        public var host: String
        public var certificateDER: Data
        public var notAfter: Date
        public var fingerprintSHA256: String
    }

    public enum CAError: Error, LocalizedError {
        case keyGeneration(String)
        case signature(String)
        case invalidCertificate
        case trustFailed(String)

        public var errorDescription: String? {
            switch self {
            case .keyGeneration(let message): return "密钥生成失败：\(message)"
            case .signature(let message): return "签名失败：\(message)"
            case .invalidCertificate: return "证书编码无效"
            case .trustFailed(let message): return "信任链校验失败：\(message)"
            }
        }
    }

    private let directory: URL
    private let commonName = "ARTEX Nova CA"
    private var caKey: SecKey?
    private var caCertDER: Data?
    private var leafCache: [String: (cert: Data, key: SecKey, notAfter: Date)] = [:]
    private var identityCache: [String: TLSMaterial] = [:]

    public init(directory: URL? = nil) {
        self.directory = directory ?? Paths.appSupport().appendingPathComponent("ca", isDirectory: true)
    }

    // MARK: Public API

    @discardableResult
    public func ensureCA() throws -> Identity {
        try loadIfPresent()
        if let caCertDER, let caKey {
            _ = caKey
            return Identity(
                host: commonName,
                certificateDER: caCertDER,
                notAfter: expiry(of: caCertDER) ?? Date(),
                fingerprintSHA256: fingerprint(caCertDER)
            )
        }
        let (key, certDER) = try generateRoot()
        try persist(certDER: certDER, key: key)
        self.caKey = key
        self.caCertDER = certDER
        return Identity(
            host: commonName,
            certificateDER: certDER,
            notAfter: expiry(of: certDER) ?? Date(),
            fingerprintSHA256: fingerprint(certDER)
        )
    }

    public func caPEM() throws -> String {
        let identity = try ensureCA()
        return PEM.encode(identity.certificateDER, label: "CERTIFICATE")
    }

    public func leaf(for host: String) throws -> Identity {
        try ensureCA()
        let normalized = host.lowercased()
        if let cached = leafCache[normalized], cached.notAfter > Date().addingTimeInterval(86_400) {
            return Identity(
                host: normalized, certificateDER: cached.cert,
                notAfter: cached.notAfter, fingerprintSHA256: fingerprint(cached.cert)
            )
        }
        guard let caKey, let caCertDER else { throw CAError.invalidCertificate }

        let key = try makeKey()
        guard let publicKey = SecKeyCopyPublicKey(key) else { throw CAError.keyGeneration("公钥不可用") }
        let notAfter = Date().addingTimeInterval(365 * 86_400)
        let certDER = try buildLeaf(host: normalized, publicKey: publicKey, notAfter: notAfter)

        try validateLeaf(certDER, issuerDER: caCertDER, host: normalized)
        leafCache[normalized] = (certDER, key, notAfter)
        try? persistLeaf(host: normalized, certDER: certDER, key: key)
        return Identity(
            host: normalized, certificateDER: certDER,
            notAfter: notAfter, fingerprintSHA256: fingerprint(certDER)
        )
    }

    public func leafPEM(for host: String) throws -> String {
        let identity = try leaf(for: host)
        return PEM.encode(identity.certificateDER, label: "CERTIFICATE")
    }

    /// Raw key material for the future TLS listener (SecIdentity import lives there).
    public func leafPrivateKey(for host: String) throws -> Data? {
        _ = try leaf(for: host)
        guard let entry = leafCache[host.lowercased()] else { return nil }
        return try? externalRepresentation(entry.key)
    }

    /// Build a leaf certificate for an externally-owned public key (keychain-backed).
    private func buildLeaf(host: String, publicKey: SecKey, notAfter: Date) throws -> Data {
        guard let caKey, let caCertDER else { throw CAError.invalidCertificate }
        let spki = X509.subjectPublicKeyInfo(publicKey: try externalRepresentation(publicKey))
        let serial = randomSerial()
        let now = Date()
        let tbs = DER.sequence([
            DER.explicit(0, DER.integer(2)),
            DER.integer(bytes: serial),
            X509.algorithmIdentifier(),
            X509.name(commonName: commonName, organization: "ARTEX Nova"),
            DER.sequence([DER.utcTime(now.addingTimeInterval(-3_600)), DER.utcTime(notAfter)]),
            X509.name(commonName: host),
            spki,
            DER.explicit(3, DER.sequence([
                X509.extensionItem(oid: X509.oidBasicConstraints, critical: true, value: X509.basicConstraints(isCA: false)),
                X509.extensionItem(oid: X509.oidKeyUsage, critical: true, value: X509.keyUsage(isCA: false)),
                X509.extensionItem(oid: X509.oidSubjectAltName, critical: false, value: X509.subjectAltName(host: host)),
                X509.extensionItem(oid: X509.oidExtendedKeyUsage, critical: false, value: X509.extendedKeyUsageServerAuth()),
            ])),
        ])
        let signature = try sign(tbs, key: caKey)
        let certDER = DER.sequence([tbs, X509.algorithmIdentifier(), DER.bitString(signature)])
        try validateLeaf(certDER, issuerDER: caCertDER, host: host)
        return certDER
    }

    /// A SecIdentity for TLS termination: generates the key *inside* a throwaway
    /// keychain (in-memory keys cannot be persisted), then adds the leaf cert.
    public func makeIdentity(for host: String) throws -> TLSMaterial {
        try ensureCA()
        let normalized = host.lowercased()
        // One keychain per host: MITM reuses it for every connection.
        if let cached = identityCache[normalized] { return cached }
        let path = NSTemporaryDirectory() + "nova-identity-\(normalized)-\(UUID().uuidString).keychain"
        var keychain: SecKeychain?
        let password = "nova"
        let createStatus = password.withCString { pwd in
            SecKeychainCreate(path, UInt32(password.utf8.count), pwd, false, nil, &keychain)
        }
        guard createStatus == errSecSuccess, let keychain else {
            throw CAError.keyGeneration("临时 keychain 创建失败 (\(createStatus))")
        }

        var keyError: Unmanaged<CFError>?
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecUseKeychain as String: keychain,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrLabel as String: "nova-leaf-\(normalized)",
            ] as [String: Any],
        ]
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &keyError) else {
            throw CAError.keyGeneration("\(keyError?.takeRetainedValue().localizedDescription ?? "unknown")")
        }
        guard let publicKey = SecKeyCopyPublicKey(key) else {
            throw CAError.keyGeneration("公钥不可用")
        }
        let certDER = try buildLeaf(host: normalized, publicKey: publicKey, notAfter: Date().addingTimeInterval(365 * 86_400))
        guard let cert = SecCertificateCreateWithData(nil, certDER as CFData) else {
            throw CAError.invalidCertificate
        }
        let addStatus = SecItemAdd([
            kSecClass as String: kSecClassCertificate,
            kSecValueRef as String: cert,
            kSecUseKeychain as String: keychain,
            kSecAttrLabel as String: "nova-leaf-\(normalized)",
        ] as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw CAError.keyGeneration("证书写入 keychain 失败 (\(addStatus))")
        }
        var identity: SecIdentity?
        let identityStatus = SecIdentityCreateWithCertificate(keychain, cert, &identity)
        guard identityStatus == errSecSuccess, let identity else {
            throw CAError.keyGeneration("SecIdentity 构造失败 (\(identityStatus))")
        }
        let material = TLSMaterial(identity: identity, keychain: keychain, keychainPath: path, certificateDER: certDER)
        identityCache[normalized] = material
        return material
    }

    // MARK: Root generation

    private func generateRoot() throws -> (SecKey, Data) {
        let key = try makeKey()
        guard let publicKey = SecKeyCopyPublicKey(key) else { throw CAError.keyGeneration("公钥不可用") }
        let spki = X509.subjectPublicKeyInfo(publicKey: try externalRepresentation(publicKey))
        let serial = randomSerial()
        let now = Date()

        let tbs = DER.sequence([
            DER.explicit(0, DER.integer(2)),
            DER.integer(bytes: serial),
            X509.algorithmIdentifier(),
            X509.name(commonName: commonName, organization: "ARTEX Nova"),
            DER.sequence([DER.utcTime(now.addingTimeInterval(-3_600)), DER.utcTime(now.addingTimeInterval(10 * 365 * 86_400))]),
            X509.name(commonName: commonName, organization: "ARTEX Nova"),
            spki,
            DER.explicit(3, DER.sequence([
                X509.extensionItem(oid: X509.oidBasicConstraints, critical: true, value: X509.basicConstraints(isCA: true)),
                X509.extensionItem(oid: X509.oidKeyUsage, critical: true, value: X509.keyUsage(isCA: true)),
            ])),
        ])
        let signature = try sign(tbs, key: key)
        let certDER = DER.sequence([tbs, X509.algorithmIdentifier(), DER.bitString(signature)])
        guard SecCertificateCreateWithData(nil, certDER as CFData) != nil else {
            throw CAError.invalidCertificate
        }
        return (key, certDER)
    }

    // MARK: Security helpers

    private func makeKey() throws -> SecKey {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecPrivateKeyAttrs as String: [kSecAttrIsPermanent as String: false],
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            throw CAError.keyGeneration("\(error?.takeRetainedValue().localizedDescription ?? "unknown")")
        }
        return key
    }

    private func externalRepresentation(_ key: SecKey) throws -> Data {
        var error: Unmanaged<CFError>?
        guard let data = SecKeyCopyExternalRepresentation(key, &error) as Data? else {
            throw CAError.keyGeneration("\(error?.takeRetainedValue().localizedDescription ?? "no representation")")
        }
        return data
    }

    private func sign(_ data: Data, key: SecKey) throws -> Data {
        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, data as CFData, &error) as Data? else {
            throw CAError.signature("\(error?.takeRetainedValue().localizedDescription ?? "unknown")")
        }
        return signature
    }

    private func validateLeaf(_ certDER: Data, issuerDER: Data, host: String) throws {
        guard let leaf = SecCertificateCreateWithData(nil, certDER as CFData),
              let issuer = SecCertificateCreateWithData(nil, issuerDER as CFData) else {
            throw CAError.invalidCertificate
        }
        let policy = SecPolicyCreateSSL(true, host as CFString)
        var trust: SecTrust?
        guard SecTrustCreateWithCertificates([leaf, issuer] as CFArray, policy, &trust) == errSecSuccess,
              let trust else {
            throw CAError.trustFailed("无法创建信任对象")
        }
        SecTrustSetAnchorCertificates(trust, [issuer] as CFArray)
        SecTrustSetAnchorCertificatesOnly(trust, true)
        var error: CFError?
        guard SecTrustEvaluateWithError(trust, &error) else {
            throw CAError.trustFailed("\(error?.localizedDescription ?? "unknown")")
        }
    }

    private func randomSerial() -> Data {
        var bytes = [UInt8](repeating: 0, count: 16)
        for index in bytes.indices {
            bytes[index] = UInt8.random(in: 0...255)
        }
        bytes[0] &= 0x7f
        if bytes[0] == 0 { bytes[0] = 1 }
        return Data(bytes)
    }

    private func fingerprint(_ der: Data) -> String {
        SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
    }

    private func expiry(of der: Data) -> Date? {
        guard let cert = SecCertificateCreateWithData(nil, der as CFData) else { return nil }
        guard let values = SecCertificateCopyValues(cert, [kSecOIDX509V1ValidityNotAfter] as CFArray, nil) as? [String: Any],
              let entry = values[kSecOIDX509V1ValidityNotAfter as String] as? [String: Any],
              let seconds = (entry[kSecPropertyKeyValue as String] as? NSNumber)?.doubleValue else {
            return nil
        }
        return Date(timeIntervalSinceReferenceDate: seconds)
    }

    // MARK: Persistence

    private func loadIfPresent() throws {
        guard caKey == nil, caCertDER == nil else { return }
        let certURL = directory.appendingPathComponent("ca-cert.der")
        let keyURL = directory.appendingPathComponent("ca-key.der")
        guard let cert = try? Data(contentsOf: certURL), let keyData = try? Data(contentsOf: keyURL) else { return }
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(keyData as CFData, attributes as CFDictionary, &error) else { return }
        caCertDER = cert
        caKey = key
    }

    private func persist(certDER: Data, key: SecKey) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let certURL = directory.appendingPathComponent("ca-cert.der")
        let keyURL = directory.appendingPathComponent("ca-key.der")
        try certDER.write(to: certURL)
        let keyData = try externalRepresentation(key)
        try keyData.write(to: keyURL)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
        try PEM.encode(certDER, label: "CERTIFICATE")
            .write(to: directory.appendingPathComponent("ca-cert.pem"), atomically: true, encoding: .utf8)
    }

    private func persistLeaf(host: String, certDER: Data, key: SecKey) throws {
        let leaves = directory.appendingPathComponent("leaves", isDirectory: true)
        try FileManager.default.createDirectory(at: leaves, withIntermediateDirectories: true)
        try certDER.write(to: leaves.appendingPathComponent("\(host).der"))
        if let keyData = try? externalRepresentation(key) {
            let url = leaves.appendingPathComponent("\(host).key")
            try keyData.write(to: url)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }
}

// MARK: - PEM

public enum PEM {
    public static func encode(_ der: Data, label: String) -> String {
        let base64 = der.base64EncodedString(options: [.lineLength64Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
            .replacingOccurrences(of: "\r\n", with: "\n")
        return "-----BEGIN \(label)-----\n\(base64)\n-----END \(label)-----\n"
    }
}

#else

// MARK: - Non-Apple platforms
//
// Security.framework and CryptoKit are unavailable; certificate issuance is
// disabled at runtime while the rest of the engine keeps working.

public struct TLSMaterial: Sendable {
    public let certificateDER: Data
    public let keychainPath: String
}

public actor CertificateAuthority {
    public struct Identity: Sendable {
        public var host: String
        public var certificateDER: Data
        public var notAfter: Date
        public var fingerprintSHA256: String
    }

    public enum CAError: Error, LocalizedError {
        case unsupported

        public var errorDescription: String? {
            "当前平台没有 Security.framework，证书签发不可用"
        }
    }

    public init(directory: URL? = nil) {}

    @discardableResult
    public func ensureCA() throws -> Identity { throw CAError.unsupported }
    public func caPEM() throws -> String { throw CAError.unsupported }
    public func leaf(for host: String) throws -> Identity { throw CAError.unsupported }
    public func leafPEM(for host: String) throws -> String { throw CAError.unsupported }
    public func leafPrivateKey(for host: String) throws -> Data? { throw CAError.unsupported }
    public func makeIdentity(for host: String) throws -> TLSMaterial { throw CAError.unsupported }
}

#endif
