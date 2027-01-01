import Foundation

#if canImport(CryptoKit)
    import CommonCrypto
    import CryptoKit
#else
    import Crypto
#endif

/// How the locked memos are encrypted. The web does the same, so that each can read what the other has locked.
enum VaultCrypto {
    enum Failure: Error { case unreadable }

    /// The hub takes no less.
    private static let minIterations = 600_000
    private static let maxIterations = 2_000_000
    private static let iterationStep = 100_000
    /// How long opening may take on the device that makes the vault.
    private static let derivationSeconds = 0.5
    private static let saltBytes = 16
    private static let recoveryBytes = 20
    private static let recoveryGroup = 4
    private static let bitsPerLetter = 5
    private static let recoveryInfo = Data("memo-recovery-key".utf8)
    /// Without letters that look like a digit.
    private static let recoveryLetters = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    private static let recoveryCount = recoveryBytes * 8 / bitsPerLetter

    /// Encrypts something so that it can only be read with the same key and for the same `context`, such as the id of a memo.
    static func seal(_ content: Data, with key: SymmetricKey, for context: String) throws -> Data {
        guard let sealed = try AES.GCM.seal(content, using: key, authenticating: Data(context.utf8)).combined else { throw Failure.unreadable }
        return sealed
    }

    /// Fails when the key is another one, or when anything was changed.
    static func unseal(_ sealed: Data, with key: SymmetricKey, for context: String) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: key, authenticating: Data(context.utf8))
    }

    static func wrap(_ key: SymmetricKey, with wrappingKey: SymmetricKey, for context: String) throws -> String {
        try seal(key.withUnsafeBytes { Data($0) }, with: wrappingKey, for: context).base64EncodedString()
    }

    static func unwrap(_ wrapped: String, with wrappingKey: SymmetricKey, for context: String) throws -> SymmetricKey {
        guard let sealed = Data(base64Encoded: wrapped) else { throw Failure.unreadable }
        return SymmetricKey(data: try unseal(sealed, with: wrappingKey, for: context))
    }

    /// The same letters can be typed in two ways, as Korean often is, so they are made one first. It takes a while, by intention.
    @concurrent static func passwordKey(_ password: String, _ derivation: Derivation) async throws -> SymmetricKey {
        guard let salt = Data(base64Encoded: derivation.salt), derivation.iterations > 0 else { throw Failure.unreadable }
        return derive(Data(password.precomposedStringWithCanonicalMapping.utf8), salt: salt, iterations: derivation.iterations)
    }

    private static func derive(_ password: Data, salt: Data, iterations: Int) -> SymmetricKey {
        #if canImport(CommonCrypto)
            var bytes = [UInt8](repeating: 0, count: 32)
            let letters = password.map { CChar(bitPattern: $0) }
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2), letters, letters.count, Array(salt), salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                UInt32(iterations), &bytes, bytes.count)
            return SymmetricKey(data: bytes)
        #else
            let key = SymmetricKey(data: password)
            var block = Data(HMAC<SHA256>.authenticationCode(for: salt + [0, 0, 0, 1], using: key))
            var result = [UInt8](block)
            for _ in 1..<iterations {
                block = Data(HMAC<SHA256>.authenticationCode(for: block, using: key))
                for (index, byte) in block.enumerated() { result[index] ^= byte }
            }
            return SymmetricKey(data: result)
        #endif
    }

    /// As many iterations as this device does in half a second, within what other devices can bear.
    @concurrent static func makeDerivation() async -> Derivation {
        let salt = SymmetricKey(size: .init(bitCount: saltBytes * 8)).withUnsafeBytes { Data($0) }
        #if canImport(CommonCrypto)
            let start = ContinuousClock.now
            _ = derive(Data(), salt: salt, iterations: iterationStep)
            let seconds = max(0.001, (ContinuousClock.now - start) / .seconds(1))
            let possible = Int(Double(iterationStep) * derivationSeconds / seconds) / iterationStep * iterationStep
        #else
            let possible = minIterations
        #endif
        return Derivation(iterations: min(maxIterations, max(minIterations, possible)), salt: salt.base64EncodedString())
    }

    private static func group(_ letters: [Character]) -> String {
        stride(from: 0, to: letters.count, by: recoveryGroup).map { String(letters[$0..<min($0 + recoveryGroup, letters.count)]) }.joined(separator: "-")
    }

    /// What the user writes down for the day when the password is forgotten.
    static func makeRecoveryCode() -> String {
        let bits = SymmetricKey(size: .init(bitCount: recoveryBytes * 8)).withUnsafeBytes { bytes in
            bytes.flatMap { byte in (0..<8).reversed().map { byte >> $0 & 1 } }
        }
        return group(
            stride(from: 0, to: bits.count, by: bitsPerLetter).map { start in
                recoveryLetters[bits[start..<start + bitsPerLetter].reduce(0) { $0 << 1 | Int($1) }]
            })
    }

    /// Reads a code as people write it, with small letters, spaces, or an O for a zero. `nil` for what cannot be one.
    static func readRecoveryCode(_ text: String) -> String? {
        let letters = text.uppercased().compactMap { letter -> Character? in
            switch letter {
            case "O": "0"
            case "I", "L": "1"
            case "-": nil
            default: letter.isWhitespace ? nil : letter
            }
        }
        return letters.count == recoveryCount && letters.allSatisfy(recoveryLetters.contains) ? group(letters) : nil
    }

    /// The code is as hard to guess as a key, so it needs no iterations.
    static func recoveryKey(_ code: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(code.utf8)), salt: Data(), info: recoveryInfo, outputByteCount: 32)
    }
}
