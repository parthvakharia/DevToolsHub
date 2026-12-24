import CryptoKit
import Foundation
import Security
import Testing
@testable import DevTools

@Suite struct UUIDTests {
    @Test func version4IsUniqueAndWellFormed() {
        var generator = UUIDGenerator()
        generator.count = 500
        let values = generator.generate()
        #expect(Set(values).count == 500)
        #expect(values.allSatisfy { UUID(uuidString: $0)?.uuidString.dropFirst(14).first == "4" })
    }

    @Test func version7HoldsTheTimeAndStaysInOrder() {
        var generator = UUIDGenerator()
        generator.version = .v7
        generator.count = 1000
        let values = generator.generate(now: Date(timeIntervalSince1970: 1_645_557_742))
        #expect(values.allSatisfy { $0.hasPrefix("017f22e2-79b0-7") }) // Time from RFC 9562's example.
        #expect(values == values.sorted())
        #expect(values.allSatisfy { "89ab".contains(Array($0)[19]) })
    }

    @Test func appliesFormatOptions() {
        var generator = UUIDGenerator()
        generator.uppercase = true
        generator.hyphens = false
        let value = generator.generate()[0]
        #expect(value.count == 32)
        #expect(value == value.uppercased())
    }
}

@Suite struct PasswordTests {
    @Test func includesEveryChosenKind() {
        var generator = PasswordGenerator()
        generator.length = 4
        for _ in 0..<100 {
            let password = generator.generate()!
            #expect(password.count == 4)
            #expect(generator.characterSets.allSatisfy { set in password.contains { set.contains($0) } })
        }
    }

    @Test func avoidsLookalikesAndHandlesNoChoices() {
        var generator = PasswordGenerator()
        generator.length = 128
        generator.avoidsLookalikes = true
        #expect(!generator.generate()!.contains { "O0oIl1|".contains($0) })
        generator.lowercase = false
        generator.uppercase = false
        generator.digits = false
        generator.symbols = false
        #expect(generator.generate() == nil)
        #expect(generator.entropy == 0)
    }

    @Test func entropyCountsPossiblePasswords() {
        var generator = PasswordGenerator()
        generator.uppercase = false
        generator.digits = false
        generator.symbols = false
        generator.length = 10
        #expect(abs(generator.entropy - 10 * log2(26)) < 0.0001)
    }
}

@Suite struct Base64Tests {
    @Test func encodesBothAlphabets() {
        let data = Data([0xFB, 0xFF, 0xFE, 0xFF])
        #expect(Base64Codec.encode(data) == "+//+/w==")
        #expect(Base64Codec.encode(data, urlSafe: true) == "-__-_w")
    }

    @Test(arguments: ["aGk=", "aGk", " aG\nk= ", "data:text/plain;base64,aGk="])
    func decodesCommonForms(_ text: String) throws {
        #expect(try Base64Codec.decode(text) == Data("hi".utf8))
    }

    @Test(arguments: ["a", "aGk==", "a=Gk", "aG!k", "data:text/plain,hi"])
    func rejectsBadInput(_ text: String) {
        #expect(throws: ToolError.self) { try Base64Codec.decode(text) }
    }
}

@Suite struct JSONTextTests {
    @Test func keepsOrderNumbersAndStrings() throws {
        let source = #"{"z":12345678901234567890.10,"a":[],"b":{"s":"x, {y}: \"q\""},"c":[1,2]}"#
        let formatted = try JSONText.format(source)
        #expect(formatted == #"""
        {
          "z": 12345678901234567890.10,
          "a": [],
          "b": {
            "s": "x, {y}: \"q\""
          },
          "c": [
            1,
            2
          ]
        }
        """#)
        #expect(try JSONText.minify(formatted) == source)
    }

    @Test func rejectsInvalidJSON() {
        #expect(throws: ToolError.self) { try JSONText.format("{\"a\":}") }
    }
}

@Suite struct JWTTests {
    // Example from RFC 7515, appendix A.1.
    let token = "eyJ0eXAiOiJKV1QiLA0KICJhbGciOiJIUzI1NiJ9"
        + ".eyJpc3MiOiJqb2UiLA0KICJleHAiOjEzMDA4MTkzODAsDQogImh0dHA6Ly9leGFtcGxlLmNvbS9pc19yb290Ijp0cnVlfQ"
        + ".dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
    let key = JWTKey(
        text: "AyM1SysPpbyDfgZld3umj1qzKObwVMkoqQ-EstJQLr_T-1qS0gZH75aKtMN3Yj0iPS4hcgUuTwjAzZr1Z9CAow",
        secretIsBase64: true)

    @Test func decodesAndVerifiesTheStandardExample() throws {
        let jwt = try JWT("Bearer " + token)
        #expect(jwt.algorithm == .HS256)
        #expect(jwt.expires == Date(timeIntervalSince1970: 1_300_819_380))
        #expect(jwt.timeStatus() == .expired)
        #expect(jwt.timeStatus(at: Date(timeIntervalSince1970: 1_300_000_000)) == .active)
        #expect(try jwt.verify(key: key))
        #expect(try !jwt.verify(key: JWTKey(text: "wrong")))
    }

    @Test func refusesUnsignedTokensAndKeyConfusion() throws {
        let unsigned = Base64Codec.encode(Data(#"{"alg":"none"}"#.utf8), urlSafe: true) + ".e30."
        #expect(throws: ToolError.self) { try JWT(unsigned).verify(key: key) }
        let pem = P256.Signing.PrivateKey().publicKey.pemRepresentation
        #expect(throws: ToolError.self) { try JWT(token).verify(key: JWTKey(text: pem)) }
    }

    @Test(arguments: ["", "abc", "a.b", "e30.e30.!", "a.b.c.d.e"])
    func rejectsMalformedTokens(_ text: String) {
        #expect(throws: ToolError.self) { try JWT(text) }
    }

    @Test func payloadMustBeAnObject() {
        #expect(throws: ToolError.self) {
            try JWT.sign(payload: "[1]", algorithm: .HS256, key: JWTKey(text: "secret"))
        }
    }

    private func check(_ algorithm: JWTAlgorithm, signing: String, verifying: [String]) throws {
        let token = try JWT.sign(
            payload: #"{"sub":"1"}"#, algorithm: algorithm, key: JWTKey(text: signing), keyID: "k1")
        let jwt = try JWT(token)
        #expect(jwt.header.contains("\"kid\": \"k1\""))
        for key in verifying { #expect(try jwt.verify(key: JWTKey(text: key))) }
        let parts = token.split(separator: ".")
        let forged = "\(parts[0]).\(Base64Codec.encode(Data(#"{"sub":"2"}"#.utf8), urlSafe: true)).\(parts[2])"
        #expect(try !JWT(forged).verify(key: JWTKey(text: verifying[0])))
    }

    @Test func ellipticCurveRoundTrips() throws {
        let p256 = P256.Signing.PrivateKey()
        try check(.ES256, signing: p256.pemRepresentation,
                  verifying: [p256.publicKey.pemRepresentation, p256.pemRepresentation])
        let p384 = P384.Signing.PrivateKey()
        try check(.ES384, signing: p384.pemRepresentation, verifying: [p384.publicKey.pemRepresentation])
        let p521 = P521.Signing.PrivateKey()
        try check(.ES512, signing: p521.pemRepresentation, verifying: [p521.publicKey.pemRepresentation])
        #expect(throws: ToolError.self) {
            try check(.ES256, signing: p384.pemRepresentation, verifying: [p384.pemRepresentation])
        }
    }

    @Test(arguments: [JWTAlgorithm.RS256, .RS384, .RS512, .PS256, .PS384, .PS512])
    func rsaRoundTrips(_ algorithm: JWTAlgorithm) throws {
        let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary
        let key = try #require(SecKeyCreateRandomKey(attributes, nil))
        let privateBytes = try #require(SecKeyCopyExternalRepresentation(key, nil)) as Data
        let publicBytes = try #require(SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(key)!, nil)) as Data
        func pem(_ label: String, _ data: Data) -> String {
            "-----BEGIN \(label)-----\n\(data.base64EncodedString())\n-----END \(label)-----"
        }
        // The standard wrapper around a 2048-bit RSA public key.
        let wrapper = Data([0x30, 0x82, 0x01, 0x22, 0x30, 0x0D, 0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7,
                            0x0D, 0x01, 0x01, 0x01, 0x05, 0x00, 0x03, 0x82, 0x01, 0x0F, 0x00])
        try check(algorithm, signing: pem("RSA PRIVATE KEY", privateBytes), verifying: [
            pem("PUBLIC KEY", wrapper + publicBytes), pem("RSA PUBLIC KEY", publicBytes),
            pem("RSA PRIVATE KEY", privateBytes),
        ])
    }
}
