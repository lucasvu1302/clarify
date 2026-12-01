import Darwin
import Foundation

/// Reads Mach-O universal ("fat") headers to measure the code an app carries for other processors than this Mac's,
/// which Clean cuts out (ADR-CLARIFY-2026-10-30-004, spec 30-012, D3).
enum UniversalBinaries {
    /// A processor as Mach-O names it (`cpu_type_t`).
    typealias Processor = Int32

    static let arm64: Processor = 0x0100_000C
    static let x86_64: Processor = 0x0100_0007

    /// The processor this Mac runs apps on: Apple silicon's even while Clarify itself runs translated by Rosetta.
    static var thisMac: Processor {
        #if arch(arm64)
            return arm64
        #else
            var translated: Int32 = 0
            var size = MemoryLayout<Int32>.size
            let isTranslated =
                sysctlbyname("sysctl.proc_translated", &translated, &size, nil, 0) == 0 && translated == 1
            return isTranslated ? arm64 : x86_64
        #endif
    }

    /// The bytes of the slices of `file` for other processors than `processor`. Nothing when the file is not universal,
    /// holds no slice for `processor`, or has a header that does not fit it, as a Java class file, which starts with the
    /// same magic number, does not.
    static func otherProcessorBytes(in file: URL, keeping processor: Processor) -> Int64 {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return 0 }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 8), head.count == 8 else { return 0 }
        let magic = UInt32(bigEndian: head.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
        let is64 = magic == 0xCAFE_BABF
        guard magic == 0xCAFE_BABE || is64 else { return 0 }
        let count = Int(
            UInt32(bigEndian: head.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) }))
        guard (1...16).contains(count) else { return 0 }
        let entrySize = is64 ? 32 : 20
        guard let table = try? handle.read(upToCount: count * entrySize), table.count == count * entrySize,
            let length = try? handle.seekToEnd()
        else { return 0 }

        var other: Int64 = 0
        var keepsOne = false
        for index in 0..<count {
            let base = index * entrySize
            let cpu = Int32(bitPattern: field32(table, base))
            let offset = is64 ? field64(table, base + 8) : UInt64(field32(table, base + 8))
            let size = is64 ? field64(table, base + 16) : UInt64(field32(table, base + 12))
            let (end, overflow) = offset.addingReportingOverflow(size)
            guard !overflow, end <= length else { return 0 }
            if cpu == processor {
                keepsOne = true
            } else {
                other += Int64(clamping: size)
            }
        }
        return keepsOne ? other : 0
    }

    /// The bytes of the slices for other processors than `processor` in `app`'s universal files, and how many of its
    /// files have such slices. Links are not followed, so a framework's `Versions/Current` counts once; a cancelled scan
    /// stops with what it measured. Nil for an app a copy made as the user could not keep as it is: one holding an entry
    /// another user owns, or a file with its setuid or setgid bit, which a copy loses while its signature still holds.
    static func measure(app: URL, keeping processor: Processor) -> (bytes: Int64, files: Int)? {
        let keys: [URLResourceKey] = [.isRegularFileKey]
        guard let files = FileManager.default.enumerator(at: app, includingPropertiesForKeys: keys) else {
            return (0, 0)
        }
        let user = getuid()
        var bytes: Int64 = 0
        var count = 0
        while let file = files.nextObject() as? URL {
            if Task.isCancelled { break }
            var info = stat()
            guard lstat(file.path, &info) == 0 else { continue }
            if info.st_uid != user || info.st_mode & mode_t(S_ISUID | S_ISGID) != 0 {
                return nil
            }
            guard (try? file.resourceValues(forKeys: Set(keys)).isRegularFile) == true else { continue }
            let other = otherProcessorBytes(in: file, keeping: processor)
            if other > 0 {
                bytes += other
                count += 1
            }
        }
        return (bytes, count)
    }

    private static func field32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(bigEndian: data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) })
    }

    private static func field64(_ data: Data, _ offset: Int) -> UInt64 {
        UInt64(bigEndian: data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self) })
    }
}
