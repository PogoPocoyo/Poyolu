import Crypto
import XCTest
@testable import PoyoluSync

final class CryptoTests: XCTestCase {
    func testHawkSpecVectors() {
        // Test vectors from the Hawk specification.
        let credentials = HawkCredentials(id: "dh37fgj492je", key: "werxhqb98rpaxn39848xrunpaw3489ruxnpa98w4rxn")
        let url = URL(string: "http://example.com:8000/resource/1?b=1&a=2")!
        let get = Hawk.header(credentials: credentials, method: "GET", url: url, timestamp: 1353832234,
                              nonce: "j4h3g2", ext: "some-app-ext-data")
        XCTAssertTrue(get.contains(#"mac="6R4rV5iE+NPoym+WwjeHzjAGXUtLNIxmo1vpMofpLAE=""#), get)

        let hash = Hawk.payloadHash(contentType: "text/plain", body: Data("Thank you for flying Hawk".utf8))
        XCTAssertEqual(hash, "Yi9LfIIFRtBEPt74PVmbTF/xVAwPn7ub15ePICfgnuY=")
        let post = Hawk.header(credentials: credentials, method: "POST", url: url, timestamp: 1353832234,
                               nonce: "j4h3g2", payloadHash: hash, ext: "some-app-ext-data")
        XCTAssertTrue(post.contains(#"mac="aSe1DERmZuRl3pI36/9BdZmnErTw3sNzOOAUlfeKjVw=""#), post)
    }

    func testRFC8291WebPushVector() throws {
        // RFC 8291 Appendix A.
        let receiverPrivate = try P256Coding.privateKey(raw: Base64URL.decode("q1dXpw3UpT5VOmu_cf_v6ih07Aems3njxI-JWgLcM94")!)
        XCTAssertEqual(Base64URL.encode(receiverPrivate.publicKey.x963Representation),
                       "BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4")
        let auth = Base64URL.decode("BTBZMqHH6r4Tts7J_aSIgg")!
        let message = Base64URL.decode("DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPTpK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN")!
        let plaintext = try WebPushCrypto.decrypt(message, privateKey: receiverPrivate, authSecret: auth)
        XCTAssertEqual(String(decoding: plaintext, as: UTF8.self), "When I grow up, I want to be a watermelon")

        // Encrypting with the RFC's sender key and salt reproduces the message.
        let senderPrivate = try P256Coding.privateKey(raw: Base64URL.decode("yfWPiYE-n46HLnH0KqZOF1fJJU3MYrct3AELtAQ-oRw")!)
        let encrypted = try WebPushCrypto.encrypt(plaintext, receiverPublic: receiverPrivate.publicKey.x963Representation,
                                                  authSecret: auth, senderKey: senderPrivate,
                                                  salt: Base64URL.decode("DGv6ra1nlYgDCS1FRnbzlw")!)
        XCTAssertEqual(encrypted.subdata(in: 21..<encrypted.count), message.subdata(in: 21..<message.count))
    }

    func testWebPushRoundTripAndTamper() throws {
        let receiver = P256.KeyAgreement.PrivateKey()
        let auth = Data.random(count: 16)
        let encrypted = try WebPushCrypto.encrypt(Data("hello".utf8), receiverPublic: receiver.publicKey.x963Representation, authSecret: auth)
        XCTAssertEqual(try WebPushCrypto.decrypt(encrypted, privateKey: receiver, authSecret: auth), Data("hello".utf8))
        var tampered = encrypted
        tampered[tampered.count - 1] ^= 1
        XCTAssertThrowsError(try WebPushCrypto.decrypt(tampered, privateKey: receiver, authSecret: auth))
        XCTAssertThrowsError(try WebPushCrypto.decrypt(encrypted, privateKey: receiver, authSecret: .random(count: 16)))
    }

    func testConcatKDFMatchesRFC7518Example() throws {
        // RFC 7518 Appendix C: ECDH-ES key agreement producing an A128GCM key.
        let bob = try P256Coding.privateKey(raw: Base64URL.decode("VEmDZpDXXK8p8N0Cndsxs924q6nS1RXFASRl6BfUqdw")!)
        let alicePublic = try P256Coding.publicKey(jwkX: "gI0GAILBdu7T53akrFmMyGcsF3n5dO7MmwNBHKW5SV0",
                                                   y: "SLW_xSffzlPWrHEVI30DHM_4egVwt3NQqeUD7nMFpps")
        let z = try P256Coding.sharedSecret(bob, alicePublic)
        let key = JWE.concatKDF(sharedSecret: z, algorithm: "A128GCM", keyBits: 128,
                                partyU: Data("Alice".utf8), partyV: Data("Bob".utf8))
        XCTAssertEqual(Base64URL.encode(key), "VqqN6vgjbSBcIijNcacQGg")
    }

    func testJWERoundTrip() throws {
        let recipient = P256.KeyAgreement.PrivateKey()
        let secret = Data(#"{"https://identity.mozilla.com/apps/oldsync":{"k":"abc"}}"#.utf8)
        let compact = try JWE.encrypt(secret, to: recipient.publicKey)
        XCTAssertEqual(try JWE.decrypt(compact, with: recipient), secret)
        XCTAssertThrowsError(try JWE.decrypt(compact, with: P256.KeyAgreement.PrivateKey()))
        XCTAssertThrowsError(try JWE.decrypt("a.b.c", with: recipient))
    }

    func testSyncRecordEncryption() throws {
        let keys = try SyncKeyBundle(scopedKey: .random(count: 64))
        let cleartext = Data(#"{"id":"abc","hostname":"https://example.com"}"#.utf8)
        let payload = try EncryptedPayload.encrypt(cleartext, with: keys)
        XCTAssertEqual(payload.hmac.count, 64)
        XCTAssertEqual(try payload.decrypt(with: keys), cleartext)
        let decoded = try EncryptedPayload.decode(payload.jsonString())
        XCTAssertEqual(decoded, payload)

        var tampered = payload
        tampered.ciphertext = Data(repeating: 1, count: 32).base64EncodedString()
        XCTAssertThrowsError(try tampered.decrypt(with: keys)) { XCTAssertEqual($0 as? SyncCryptoError, .hmacMismatch) }
        XCTAssertThrowsError(try payload.decrypt(with: .random())) { XCTAssertEqual($0 as? SyncCryptoError, .hmacMismatch) }
    }

    func testKnownCBCVector() throws {
        // NIST SP 800-38A F.2.5 (CBC-AES256), first block, wrapped by our HMAC layer.
        let key = Data(hex: "603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4")!
        let iv = Data(hex: "000102030405060708090a0b0c0d0e0f")!
        let block = Data(hex: "6bc1bee22e409f96e93d7e117393172a")!
        let keys = try SyncKeyBundle(encryptionKey: key, hmacKey: Data(repeating: 7, count: 32))
        let payload = try EncryptedPayload.encrypt(block, with: keys, iv: iv)
        let ciphertext = Data(base64Encoded: payload.ciphertext)!
        XCTAssertEqual(ciphertext.prefix(16).hexString, "f58c4c04d6e5f1ba779eabfb5f7bfbd6")
        XCTAssertEqual(try payload.decrypt(with: keys), block)
    }

    func testPKCE() {
        // RFC 7636 Appendix B.
        let pkce = PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        XCTAssertEqual(pkce.challenge, "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }
}
