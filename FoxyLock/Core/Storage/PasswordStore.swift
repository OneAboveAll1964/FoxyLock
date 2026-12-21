import CommonCrypto
import Foundation
import Security

/// Stores the optional FoxyLock password as a salted PBKDF2-SHA256 hash.
///
/// Only the hash is kept, in a private file in Application Support, so the
/// password itself can never be read back and no Keychain prompt appears when
/// the app is rebuilt.
final class PasswordStore {
    static let shared = PasswordStore()

    nonisolated private struct Record: Codable, Sendable {
        var version = 1
        var salt: Data
        var iterations: Int
        var hash: Data
    }

    private static let iterations = 310_000
    private static let minimumLength = 4

    private let fileURL: URL
    private var cached: Record?

    init(directory: URL = AppPaths.supportDirectory) {
        fileURL = directory.appendingPathComponent("password.json")
        cached = Self.read(fileURL)
    }

    var isSet: Bool { cached != nil }

    /// Saves a new password. Returns a message when the password can't be used.
    @discardableResult
    func setPassword(_ password: String) -> String? {
        guard password.count >= Self.minimumLength else {
            return "Use at least \(Self.minimumLength) characters."
        }
        let salt = Self.randomBytes(16)
        guard let hash = Self.derive(password, salt: salt, iterations: Self.iterations) else {
            return "The password couldn't be saved."
        }
        let record = Record(salt: salt, iterations: Self.iterations, hash: hash)
        do {
            let data = try JSONEncoder().encode(record)
            try data.write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            cached = record
            return nil
        } catch {
            Log.auth.error("Saving the password failed: \(error.localizedDescription, privacy: .public)")
            return "The password couldn't be saved."
        }
    }

    func removePassword() {
        try? FileManager.default.removeItem(at: fileURL)
        cached = nil
    }

    /// Checks a typed password. Runs the slow hash off the main thread.
    func verify(_ password: String) async -> Bool {
        guard let record = cached else { return false }
        return await Task.detached(priority: .userInitiated) {
            guard let hash = PasswordStore.derive(password, salt: record.salt, iterations: record.iterations) else {
                return false
            }
            return PasswordStore.constantTimeEqual(hash, record.hash)
        }.value
    }

    // MARK: Helpers

    private static func read(_ url: URL) -> Record? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Record.self, from: data)
    }

    nonisolated private static func derive(_ password: String, salt: Data, iterations: Int) -> Data? {
        let passwordData = Data(password.utf8)
        var derived = Data(count: Int(CC_SHA256_DIGEST_LENGTH))
        let status = derived.withUnsafeMutableBytes { derivedBytes in
            salt.withUnsafeBytes { saltBytes in
                passwordData.withUnsafeBytes { passwordBytes in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBytes.bindMemory(to: CChar.self).baseAddress,
                        passwordData.count,
                        saltBytes.bindMemory(to: UInt8.self).baseAddress,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(iterations),
                        derivedBytes.bindMemory(to: UInt8.self).baseAddress,
                        Int(CC_SHA256_DIGEST_LENGTH)
                    )
                }
            }
        }
        return status == kCCSuccess ? derived : nil
    }

    nonisolated private static func constantTimeEqual(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var difference: UInt8 = 0
        for (x, y) in zip(a, b) { difference |= x ^ y }
        return difference == 0
    }

    private static func randomBytes(_ count: Int) -> Data {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
        if status != errSecSuccess {
            data = Data((0..<count).map { _ in UInt8.random(in: 0...255) })
        }
        return data
    }
}
