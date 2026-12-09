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

    /// MD5 of a whole file, read in pieces so a big ROM never sits in memory at once. It blocks while it reads:
    /// from the main actor, use `md5(contentsOf:)`.
    public static func md5(file url: URL) throws -> String {
        try md5(file: url, beforeEachChunk: {})
    }

    /// MD5 of a whole file, read off the main actor on a background thread; throws `CancellationError` when
    /// the task is cancelled. What a view or a main-actor model calls.
    @concurrent
    public static func md5(contentsOf url: URL) async throws -> String {
        try md5(file: url, beforeEachChunk: { try Task.checkCancellation() })
    }

    private static func md5(file url: URL, beforeEachChunk: () throws -> Void) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = Insecure.MD5()
        while true {
            try beforeEachChunk()
            guard let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
