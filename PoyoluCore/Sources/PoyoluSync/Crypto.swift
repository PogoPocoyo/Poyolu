import Crypto
import _CryptoExtras
import Foundation

public enum SyncCryptoError: Error, Equatable, CustomStringConvertible {
    case invalidBase64
    case invalidKey
    case hmacMismatch
    case decryptionFailed
    case malformed(String)

    public var description: String {
        switch self {
        case .invalidBase64, .malformed: return "Sync data was in an unexpected format."
        case .invalidKey, .hmacMismatch, .decryptionFailed: return "Sync data couldn't be decrypted with this account's key."
        }
    }
}

// MARK: - Encoding helpers

public enum Base64URL {
    public static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func decode(_ string: String) -> Data? {
        var base64 = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64.append("=") }
        return Data(base64Encoded: base64)
    }
}

extension Data {
    public var hexString: String { map { String(format: "%02x", $0) }.joined() }

    public static func random(count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) })
    }

    public init?(hex: String) {
        guard hex.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        self.init(bytes)
    }
}

func hmacSHA256(key: Data, _ message: Data) -> Data {
    Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: key)))
}

func sha256(_ data: Data) -> Data {
    Data(SHA256.hash(data: data))
}

// MARK: - Sync record encryption (AES-256-CBC + HMAC-SHA256)

/// A pair of 32-byte keys used to encrypt Sync records.
public struct SyncKeyBundle: Equatable, Sendable {
    public let encryptionKey: Data
    public let hmacKey: Data

    public init(encryptionKey: Data, hmacKey: Data) throws {
        guard encryptionKey.count == 32, hmacKey.count == 32 else { throw SyncCryptoError.invalidKey }
        self.encryptionKey = encryptionKey
        self.hmacKey = hmacKey
    }

    /// The bundle derived from the account's 64-byte "oldsync" scoped key.
    public init(scopedKey: Data) throws {
        guard scopedKey.count == 64 else { throw SyncCryptoError.invalidKey }
        try self.init(encryptionKey: scopedKey.prefix(32), hmacKey: scopedKey.suffix(32))
    }

    /// From the base64 pair stored in crypto/keys.
    public init(base64Pair: [String]) throws {
        guard base64Pair.count == 2,
              let enc = Data(base64Encoded: base64Pair[0]),
              let mac = Data(base64Encoded: base64Pair[1]) else { throw SyncCryptoError.invalidKey }
        try self.init(encryptionKey: enc, hmacKey: mac)
    }

    public var base64Pair: [String] { [encryptionKey.base64EncodedString(), hmacKey.base64EncodedString()] }

    public static func random() -> SyncKeyBundle {
        try! SyncKeyBundle(encryptionKey: .random(count: 32), hmacKey: .random(count: 32))
    }
}

/// The encrypted payload of a Sync record (a BSO's "payload" JSON).
public struct EncryptedPayload: Codable, Equatable, Sendable {
    public var ciphertext: String
    public var IV: String
    public var hmac: String

    public init(ciphertext: String, IV: String, hmac: String) {
        self.ciphertext = ciphertext
        self.IV = IV
        self.hmac = hmac
    }

    public static func encrypt(_ cleartext: Data, with keys: SyncKeyBundle, iv: Data = .random(count: 16)) throws -> EncryptedPayload {
        let ciphertext = try AES._CBC.encrypt(cleartext, using: SymmetricKey(data: keys.encryptionKey), iv: AES._CBC.IV(ivBytes: iv))
        let ciphertextB64 = ciphertext.base64EncodedString()
        let mac = hmacSHA256(key: keys.hmacKey, Data(ciphertextB64.utf8)).hexString
        return EncryptedPayload(ciphertext: ciphertextB64, IV: iv.base64EncodedString(), hmac: mac)
    }

    public func decrypt(with keys: SyncKeyBundle) throws -> Data {
        let expected = hmacSHA256(key: keys.hmacKey, Data(ciphertext.utf8))
        guard let given = Data(hex: hmac), given.count == expected.count else { throw SyncCryptoError.hmacMismatch }
        // Constant-time comparison.
        guard zip(given, expected).reduce(0, { $0 | ($1.0 ^ $1.1) }) == 0 else { throw SyncCryptoError.hmacMismatch }
        guard let data = Data(base64Encoded: ciphertext), let iv = Data(base64Encoded: IV), iv.count == 16 else {
            throw SyncCryptoError.invalidBase64
        }
        do {
            return try AES._CBC.decrypt(data, using: SymmetricKey(data: keys.encryptionKey), iv: AES._CBC.IV(ivBytes: iv))
        } catch {
            throw SyncCryptoError.decryptionFailed
        }
    }

    public static func decode(_ payloadJSON: String) throws -> EncryptedPayload {
        guard let data = payloadJSON.data(using: .utf8),
              let payload = try? JSONDecoder().decode(EncryptedPayload.self, from: data) else {
            throw SyncCryptoError.malformed("payload")
        }
        return payload
    }

    public func jsonString() -> String {
        let data = (try? JSONEncoder().encode(self)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - P-256 helpers

public enum P256Coding {
    public static func publicKey(x963 data: Data) throws -> P256.KeyAgreement.PublicKey {
        do { return try P256.KeyAgreement.PublicKey(x963Representation: data) } catch { throw SyncCryptoError.invalidKey }
    }

    public static func publicKey(jwkX x: String, y: String) throws -> P256.KeyAgreement.PublicKey {
        guard let xData = Base64URL.decode(x), let yData = Base64URL.decode(y), xData.count == 32, yData.count == 32 else {
            throw SyncCryptoError.invalidKey
        }
        return try publicKey(x963: Data([0x04]) + xData + yData)
    }

    public static func privateKey(raw d: Data) throws -> P256.KeyAgreement.PrivateKey {
        do { return try P256.KeyAgreement.PrivateKey(rawRepresentation: d) } catch { throw SyncCryptoError.invalidKey }
    }

    /// The public key as a JWK dictionary ({kty, crv, x, y}).
    public static func jwk(_ key: P256.KeyAgreement.PublicKey) -> [String: String] {
        let raw = key.x963Representation
        return ["kty": "EC", "crv": "P-256",
                "x": Base64URL.encode(raw.subdata(in: 1..<33)),
                "y": Base64URL.encode(raw.subdata(in: 33..<65))]
    }

    static func sharedSecret(_ privateKey: P256.KeyAgreement.PrivateKey, _ publicKey: P256.KeyAgreement.PublicKey) throws -> Data {
        let secret = try privateKey.sharedSecretFromKeyAgreement(with: publicKey)
        return secret.withUnsafeBytes { Data($0) }
    }
}

// MARK: - JWE (ECDH-ES + AES-GCM), used for OAuth scoped keys

public enum JWE {
    /// NIST SP 800-56A Concat KDF with SHA-256, as JWA defines it for ECDH-ES.
    public static func concatKDF(sharedSecret z: Data, algorithm: String, keyBits: Int,
                                 partyU: Data = Data(), partyV: Data = Data()) -> Data {
        func lengthPrefixed(_ data: Data) -> Data { bigEndian32(UInt32(data.count)) + data }
        var otherInfo = lengthPrefixed(Data(algorithm.utf8))
        otherInfo += lengthPrefixed(partyU)
        otherInfo += lengthPrefixed(partyV)
        otherInfo += bigEndian32(UInt32(keyBits))
        var output = Data()
        var counter: UInt32 = 1
        while output.count * 8 < keyBits {
            output += sha256(bigEndian32(counter) + z + otherInfo)
            counter += 1
        }
        return output.prefix(keyBits / 8)
    }

    /// Decrypts a compact-serialised JWE using direct ECDH-ES key agreement.
    public static func decrypt(_ compact: String, with privateKey: P256.KeyAgreement.PrivateKey) throws -> Data {
        let parts = compact.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 5,
              let headerData = Base64URL.decode(parts[0]),
              let header = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any],
              header["alg"] as? String == "ECDH-ES",
              let enc = header["enc"] as? String, ["A256GCM", "A128GCM"].contains(enc),
              let epk = header["epk"] as? [String: Any],
              let x = epk["x"] as? String, let y = epk["y"] as? String,
              parts[1].isEmpty,
              let iv = Base64URL.decode(parts[2]),
              let ciphertext = Base64URL.decode(parts[3]),
              let tag = Base64URL.decode(parts[4])
        else { throw SyncCryptoError.malformed("JWE") }
        let ephemeral = try P256Coding.publicKey(jwkX: x, y: y)
        let z = try P256Coding.sharedSecret(privateKey, ephemeral)
        let apu = (header["apu"] as? String).flatMap(Base64URL.decode) ?? Data()
        let apv = (header["apv"] as? String).flatMap(Base64URL.decode) ?? Data()
        let key = concatKDF(sharedSecret: z, algorithm: enc, keyBits: enc == "A256GCM" ? 256 : 128, partyU: apu, partyV: apv)
        do {
            let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: iv), ciphertext: ciphertext, tag: tag)
            return try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: Data(parts[0].utf8))
        } catch {
            throw SyncCryptoError.decryptionFailed
        }
    }

    /// Encrypts to a P-256 public key (used by tests and by key wrapping).
    public static func encrypt(_ plaintext: Data, to recipient: P256.KeyAgreement.PublicKey) throws -> String {
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let header: [String: Any] = ["alg": "ECDH-ES", "enc": "A256GCM", "epk": P256Coding.jwk(ephemeral.publicKey)]
        let headerB64 = Base64URL.encode(try JSONSerialization.data(withJSONObject: header, options: [.sortedKeys]))
        let z = try P256Coding.sharedSecret(ephemeral, recipient)
        let key = concatKDF(sharedSecret: z, algorithm: "A256GCM", keyBits: 256)
        let box = try AES.GCM.seal(plaintext, using: SymmetricKey(data: key), authenticating: Data(headerB64.utf8))
        return [headerB64, "", Base64URL.encode(Data(box.nonce)), Base64URL.encode(box.ciphertext), Base64URL.encode(box.tag)]
            .joined(separator: ".")
    }
}

func bigEndian32(_ value: UInt32) -> Data {
    withUnsafeBytes(of: value.bigEndian) { Data($0) }
}

// MARK: - Web Push message encryption (RFC 8291 + RFC 8188 aes128gcm), used by Send Tab

public enum WebPushCrypto {
    /// Decrypts an aes128gcm message addressed to the receiver's key pair.
    public static func decrypt(_ message: Data, privateKey: P256.KeyAgreement.PrivateKey, authSecret: Data) throws -> Data {
        guard message.count > 21 else { throw SyncCryptoError.malformed("ECE header") }
        let bytes = [UInt8](message)
        let salt = Data(bytes[0..<16])
        let recordSize = Int(bytes[16]) << 24 | Int(bytes[17]) << 16 | Int(bytes[18]) << 8 | Int(bytes[19])
        let idLength = Int(bytes[20])
        guard message.count >= 21 + idLength, idLength == 65 else { throw SyncCryptoError.malformed("ECE key id") }
        let senderPublic = Data(bytes[21..<(21 + idLength)])
        let body = Data(bytes[(21 + idLength)...])
        guard recordSize >= 18, body.count <= recordSize else { throw SyncCryptoError.malformed("ECE record size") }

        let sender = try P256Coding.publicKey(x963: senderPublic)
        let (key, nonce) = try deriveKeyAndNonce(salt: salt, authSecret: authSecret,
                                                 ecdhSecret: P256Coding.sharedSecret(privateKey, sender),
                                                 receiverPublic: privateKey.publicKey.x963Representation,
                                                 senderPublic: senderPublic)
        guard body.count > 16 else { throw SyncCryptoError.malformed("ECE body") }
        let box: AES.GCM.SealedBox
        do {
            box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: nonce), ciphertext: body.dropLast(16), tag: body.suffix(16))
        } catch { throw SyncCryptoError.malformed("ECE body") }
        let padded: Data
        do { padded = try AES.GCM.open(box, using: SymmetricKey(data: key)) } catch { throw SyncCryptoError.decryptionFailed }
        // Strip padding: the last non-zero byte must be the 0x02 last-record delimiter.
        guard let delimiter = padded.lastIndex(where: { $0 != 0 }), padded[delimiter] == 0x02 else {
            throw SyncCryptoError.malformed("ECE padding")
        }
        return padded.subdata(in: padded.startIndex..<delimiter)
    }

    /// Encrypts a message to a receiver's public key and auth secret.
    public static func encrypt(_ plaintext: Data, receiverPublic: Data, authSecret: Data,
                               senderKey: P256.KeyAgreement.PrivateKey = P256.KeyAgreement.PrivateKey(),
                               salt: Data = .random(count: 16)) throws -> Data {
        let receiver = try P256Coding.publicKey(x963: receiverPublic)
        let senderPublic = senderKey.publicKey.x963Representation
        let (key, nonce) = try deriveKeyAndNonce(salt: salt, authSecret: authSecret,
                                                 ecdhSecret: P256Coding.sharedSecret(senderKey, receiver),
                                                 receiverPublic: receiverPublic, senderPublic: senderPublic)
        let padded = plaintext + Data([0x02])
        let box = try AES.GCM.seal(padded, using: SymmetricKey(data: key), nonce: AES.GCM.Nonce(data: nonce))
        let recordSize = UInt32(4096)
        var header = salt
        header += bigEndian32(recordSize)
        header.append(UInt8(senderPublic.count))
        header += senderPublic
        return header + box.ciphertext + box.tag
    }

    static func deriveKeyAndNonce(salt: Data, authSecret: Data, ecdhSecret: Data,
                                  receiverPublic: Data, senderPublic: Data) throws -> (Data, Data) {
        // RFC 8291 §3.4
        let prkKey = hmacSHA256(key: authSecret, ecdhSecret)
        let keyInfo = Data("WebPush: info".utf8) + Data([0]) + receiverPublic + senderPublic
        let ikm = hmacSHA256(key: prkKey, keyInfo + Data([1]))
        // RFC 8188 §2.2–2.3
        let prk = hmacSHA256(key: salt, ikm)
        let cek = hmacSHA256(key: prk, Data("Content-Encoding: aes128gcm".utf8) + Data([0, 1])).prefix(16)
        let nonce = hmacSHA256(key: prk, Data("Content-Encoding: nonce".utf8) + Data([0, 1])).prefix(12)
        return (Data(cek), Data(nonce))
    }
}

// MARK: - Hawk request signing (used by the Sync storage server)

public struct HawkCredentials: Codable, Equatable, Sendable {
    public var id: String
    public var key: String

    public init(id: String, key: String) {
        self.id = id
        self.key = key
    }
}

public enum Hawk {
    public static func payloadHash(contentType: String, body: Data) -> String {
        let mime = contentType.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
        var normalized = Data("hawk.1.payload\n\(mime)\n".utf8)
        normalized += body
        normalized += Data("\n".utf8)
        return sha256(normalized).base64EncodedString()
    }

    /// The value of the Authorization header for a request.
    public static func header(credentials: HawkCredentials, method: String, url: URL,
                              timestamp: Int = Int(Date().timeIntervalSince1970),
                              nonce: String = Base64URL.encode(.random(count: 6)),
                              payloadHash hash: String? = nil, ext: String? = nil) -> String {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var resource = components?.percentEncodedPath ?? "/"
        if resource.isEmpty { resource = "/" }
        if let query = components?.percentEncodedQuery { resource += "?" + query }
        let host = (url.host ?? "").lowercased()
        let port = url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80)
        let normalized = "hawk.1.header\n\(timestamp)\n\(nonce)\n\(method.uppercased())\n\(resource)\n\(host)\n\(port)\n\(hash ?? "")\n\(ext ?? "")\n"
        let mac = hmacSHA256(key: Data(credentials.key.utf8), Data(normalized.utf8)).base64EncodedString()
        var header = "Hawk id=\"\(credentials.id)\", ts=\"\(timestamp)\", nonce=\"\(nonce)\""
        if let hash { header += ", hash=\"\(hash)\"" }
        if let ext { header += ", ext=\"\(ext)\"" }
        header += ", mac=\"\(mac)\""
        return header
    }
}

// MARK: - PKCE

public struct PKCE: Sendable {
    public let verifier: String
    public var challenge: String { Base64URL.encode(sha256(Data(verifier.utf8))) }

    public init(verifier: String = Base64URL.encode(.random(count: 32))) {
        self.verifier = verifier
    }
}
