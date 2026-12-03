import CryptoKit
import Foundation

/// How retroachievements.org recognises a game: a hash of the ROM, worked out per console as rcheevos
/// does. Only consoles hashed as the whole file are here so far (Game Boy, Game Boy Color, Game Boy
/// Advance, and others with no header to skip).
public enum ROMHash {
    /// MD5 of the whole ROM, lower-case hex.
    public static func md5(_ data: Data) -> String {
        Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// MD5 of a whole file, read in pieces so a big ROM never sits in memory at once.
    public static func md5(file url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = Insecure.MD5()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
