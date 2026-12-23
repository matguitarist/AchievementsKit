import CryptoKit
import Foundation

/// How retroachievements.org recognises a game: a hash of the ROM, worked out per console as rcheevos
/// does. Includes whole-file MD5 (Game Boy, Game Boy Color, Game Boy Advance, etc.) as well as
/// console-specific header-skipping and byte-order normalization (NES/FDS, SNES, N64).
public enum ROMHash {
    private static let chunkSize = 1 << 20

    // MARK: - Whole-file MD5

    /// MD5 of the whole ROM, lower-case hex.
    public static func md5(_ data: Data) -> String {
        hashData(data)
    }

    /// MD5 of a whole file, read in pieces so a big ROM never sits in memory at once. It blocks while it reads:
    /// from the main actor, use `md5(contentsOf:)`.
    public static func md5(file url: URL) throws -> String {
        try hashFile(url: url, beforeEachChunk: {})
    }

    /// MD5 of a whole file, read off the main actor on a background thread; throws `CancellationError` when
    /// the task is cancelled. What a view or a main-actor model calls.
    public static func md5(contentsOf url: URL) async throws -> String {
        try await offMain {
            try hashFile(url: url, beforeEachChunk: { try Task.checkCancellation() })
        }
    }

    // MARK: - NES / FDS

    /// rcheevos-compatible MD5 for an NES or FDS ROM: skips the 16-byte iNES (`NES\x1A`) or fwNES (`FDS\x1A`)
    /// header when present.
    public static func nes(_ data: Data) -> String {
        let skip = nesSkipOffset(header: data.prefix(4))
        return hashData(data.dropFirst(min(skip, data.count)))
    }

    /// Blocking rcheevos-compatible NES/FDS ROM hash from disk. From the main actor, use `nes(contentsOf:)`.
    public static func nes(file url: URL) throws -> String {
        try hashNESFile(url: url, beforeEachChunk: {})
    }

    /// Off-main rcheevos-compatible NES/FDS ROM hash; honours task cancellation.
    public static func nes(contentsOf url: URL) async throws -> String {
        try await offMain {
            try hashNESFile(url: url, beforeEachChunk: { try Task.checkCancellation() })
        }
    }

    // MARK: - SNES

    /// rcheevos-compatible MD5 for an SNES ROM: skips the 512-byte copier header when `count % 1024 == 512`.
    public static func snes(_ data: Data) -> String {
        let skip = snesSkipOffset(byteCount: UInt64(data.count))
        return hashData(data.dropFirst(min(skip, data.count)))
    }

    /// Blocking rcheevos-compatible SNES ROM hash from disk. From the main actor, use `snes(contentsOf:)`.
    public static func snes(file url: URL) throws -> String {
        try hashSNESFile(url: url, beforeEachChunk: {})
    }

    /// Off-main rcheevos-compatible SNES ROM hash; honours task cancellation.
    public static func snes(contentsOf url: URL) async throws -> String {
        try await offMain {
            try hashSNESFile(url: url, beforeEachChunk: { try Task.checkCancellation() })
        }
    }

    // MARK: - N64

    /// rcheevos-compatible MD5 for an N64 ROM: normalizes `.v64` (16-bit byte-swapped) and `.n64` (32-bit
    /// little-endian) to canonical `.z64` big-endian byte order before hashing.
    public static func n64(_ data: Data) -> String {
        let order = n64ByteOrder(header: data.prefix(4))
        guard order != .z64 else { return hashData(data) }
        var bytes = [UInt8](data)
        normalizeN64Bytes(&bytes, count: bytes.count, order: order)
        return hashData(bytes)
    }

    /// Blocking rcheevos-compatible N64 ROM hash from disk. From the main actor, use `n64(contentsOf:)`.
    public static func n64(file url: URL) throws -> String {
        try hashN64File(url: url, beforeEachChunk: {})
    }

    /// Off-main rcheevos-compatible N64 ROM hash; honours task cancellation.
    public static func n64(contentsOf url: URL) async throws -> String {
        try await offMain {
            try hashN64File(url: url, beforeEachChunk: { try Task.checkCancellation() })
        }
    }

    // MARK: - Helpers

    private enum N64ByteOrder {
        case z64 // 80 37 12 40 (big-endian, canonical)
        case v64 // 37 80 40 12 (16-bit byte-swapped)
        case n64 // 40 12 37 80 (32-bit little-endian)
    }

    private static func nesSkipOffset<C: Collection>(header: C) -> Int where C.Element == UInt8 {
        guard header.count >= 4 else { return 0 }
        let bytes = Array(header.prefix(4))
        if bytes == [0x4E, 0x45, 0x53, 0x1A] || bytes == [0x46, 0x44, 0x53, 0x1A] {
            return 16
        }
        return 0
    }

    private static func snesSkipOffset(byteCount: UInt64) -> Int {
        (byteCount >= 512 && byteCount % 1024 == 512) ? 512 : 0
    }

    private static func n64ByteOrder<C: Collection>(header: C) -> N64ByteOrder where C.Element == UInt8 {
        guard header.count >= 4 else { return .z64 }
        let bytes: [UInt8] = Array(header.prefix(4))
        switch bytes {
        case [0x37, 0x80, 0x40, 0x12]: return .v64
        case [0x40, 0x12, 0x37, 0x80]: return .n64
        default: return .z64
        }
    }

    private static func normalizeN64Bytes(_ bytes: inout [UInt8], count: Int, order: N64ByteOrder) {
        switch order {
        case .z64:
            break
        case .v64:
            var i = 0
            while i + 1 < count {
                bytes.swapAt(i, i + 1)
                i += 2
            }
        case .n64:
            var i = 0
            while i + 3 < count {
                bytes.swapAt(i, i + 3)
                bytes.swapAt(i + 1, i + 2)
                i += 4
            }
        }
    }

    private static func hashNESFile(url: URL, beforeEachChunk: () throws -> Void) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let header = try handle.read(upToCount: 4) ?? Data()
        let skip = nesSkipOffset(header: header)
        return try hashFrom(handle: handle, offset: UInt64(skip), beforeEachChunk: beforeEachChunk)
    }

    private static func hashSNESFile(url: URL, beforeEachChunk: () throws -> Void) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let fileSize = try handle.seekToEnd()
        let skip = snesSkipOffset(byteCount: fileSize)
        return try hashFrom(handle: handle, offset: UInt64(skip), beforeEachChunk: beforeEachChunk)
    }

    private static func hashN64File(url: URL, beforeEachChunk: () throws -> Void) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let header = try handle.read(upToCount: 4) ?? Data()
        let order = n64ByteOrder(header: header)
        try handle.seek(toOffset: 0)
        guard order != .z64 else {
            return try hashOpenHandle(handle, beforeEachChunk: beforeEachChunk)
        }
        var hasher = Insecure.MD5()
        var pending: [UInt8] = []
        let alignment = order == .v64 ? 2 : 4
        while true {
            try beforeEachChunk()
            guard let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty else { break }
            var buffer = pending + chunk
            let alignedCount = buffer.count - (buffer.count % alignment)
            if alignedCount > 0 {
                normalizeN64Bytes(&buffer, count: alignedCount, order: order)
                hasher.update(data: buffer[0..<alignedCount])
            }
            pending = alignedCount < buffer.count ? Array(buffer[alignedCount...]) : []
        }
        if !pending.isEmpty {
            hasher.update(data: pending)
        }
        return formatDigest(hasher.finalize())
    }

    private static func hashFile(url: URL, beforeEachChunk: () throws -> Void) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try hashOpenHandle(handle, beforeEachChunk: beforeEachChunk)
    }

    private static func hashFrom(handle: FileHandle, offset: UInt64, beforeEachChunk: () throws -> Void) throws -> String {
        try handle.seek(toOffset: offset)
        return try hashOpenHandle(handle, beforeEachChunk: beforeEachChunk)
    }

    private static func hashOpenHandle(_ handle: FileHandle, beforeEachChunk: () throws -> Void) throws -> String {
        var hasher = Insecure.MD5()
        while true {
            try beforeEachChunk()
            guard let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return formatDigest(hasher.finalize())
    }

    private static func hashData<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
        var hasher = Insecure.MD5()
        if let contiguous = bytes as? Data {
            hasher.update(data: contiguous)
        } else if let array = bytes as? [UInt8] {
            hasher.update(data: array)
        } else {
            hasher.update(data: Data(bytes))
        }
        return formatDigest(hasher.finalize())
    }

    private static func formatDigest(_ digest: Insecure.MD5.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func offMain<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        let handle = Task.detached(operation: work)
        return try await withTaskCancellationHandler {
            try await handle.value
        } onCancel: {
            handle.cancel()
        }
    }
}
