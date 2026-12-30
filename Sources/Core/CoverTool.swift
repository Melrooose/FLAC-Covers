import CryptoKit
import Darwin
import Foundation

enum FileState {
    case needsCover
    case done
    case noCover
    case foreignTag
    case failed(Error)
}

enum CoverTool {
    static func findFLACs(in folder: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey]
        guard let items = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        var result: [URL] = []
        for case let url as URL in items where url.pathExtension.lowercased() == "flac" {
            if (try? url.resourceValues(forKeys: Set(keys)))?.isRegularFile == true { result.append(url) }
        }
        return result.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    static func state(of url: URL) -> FileState {
        do {
            try checkSafeToOpen(url)
            let info = try FLACReader.read(url)
            switch info.leadingTag {
            case .foreign: return .foreignTag
            case .ours(let fingerprint) where fingerprint == info.fingerprint: return .done
            case .ours, .none: return info.cover == nil ? .noCover : .needsCover
            }
        } catch {
            return .failed(error)
        }
    }

    /// Adds or refreshes the tag. Returns false if there was nothing to do.
    @Sendable static func addCover(to url: URL) throws -> Bool {
        try checkSafeToOpen(url)
        let info = try FLACReader.read(url)
        if info.leadingTag == .foreign || info.leadingTag == .ours(fingerprint: info.fingerprint) || info.cover == nil {
            return false
        }
        try rewrite(url, prefix: try ID3Tag.make(from: info), keepingFrom: info.flacOffset)
        return true
    }

    /// Removes only a tag written by this app, which restores the original bytes.
    @Sendable static func removeCover(from url: URL) throws -> Bool {
        try checkSafeToOpen(url)
        let info = try FLACReader.read(url)
        guard case .ours = info.leadingTag else { return false }
        try rewrite(url, prefix: Data(), keepingFrom: info.flacOffset)
        return true
    }

    private static func checkSafeToOpen(_ url: URL) throws {
        let status = try fileStatus(url)
        // Opening a cloud placeholder would silently download it.
        if status.st_flags & UInt32(SF_DATALESS) != 0 { throw CoverError.notDownloaded }
        // Replacing a hard-linked file would split it into two different files.
        if status.st_nlink > 1 { throw CoverError.hardLinked }
    }

    /// Writes prefix + the FLAC data to a temporary file next to the original, reads it back
    /// to check it, and only then swaps it in. An interruption leaves the original intact.
    private static func rewrite(_ url: URL, prefix: Data, keepingFrom offset: UInt64) throws {
        let before = try fileStatus(url)
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".flaccovers-\(UUID().uuidString).tmp")
        guard FileManager.default.createFile(atPath: temporary.path, contents: nil) else { throw systemError() }
        var finished = false
        defer { if !finished { unlink(temporary.path) } }

        let source = try FileHandle(forReadingFrom: url)
        defer { try? source.close() }
        let target = try FileHandle(forUpdating: temporary)
        defer { try? target.close() }

        try target.write(contentsOf: prefix)
        try source.seek(toOffset: offset)
        let written = try hashRemaining(of: source) { try target.write(contentsOf: $0) }
        try target.synchronize()
        try target.seek(toOffset: UInt64(prefix.count))
        guard try hashRemaining(of: target, using: { _ in }) == written else { throw CoverError.verificationFailed }

        guard copyfile(url.path, temporary.path, nil, copyfile_flags_t(COPYFILE_METADATA)) == 0 else { throw systemError() }
        var attributes: [FileAttributeKey: Any] = [.modificationDate: Date()]
        attributes[.creationDate] = try FileManager.default.attributesOfItem(atPath: url.path)[.creationDate]
        try FileManager.default.setAttributes(attributes, ofItemAtPath: temporary.path)

        let after = try fileStatus(url)
        guard before.st_ino == after.st_ino, before.st_size == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else { throw CoverError.changedDuringWork }
        guard rename(temporary.path, url.path) == 0 else { throw systemError() }
        finished = true
    }

    private static func hashRemaining(of file: FileHandle, using body: (Data) throws -> Void) throws -> SHA256.Digest {
        var hash = SHA256()
        while try autoreleasepool(invoking: {
            guard let chunk = try file.read(upToCount: 4 << 20), !chunk.isEmpty else { return false }
            hash.update(data: chunk)
            try body(chunk)
            return true
        }) {}
        return hash.finalize()
    }

    private static func fileStatus(_ url: URL) throws -> stat {
        var status = stat()
        guard lstat(url.path, &status) == 0 else { throw systemError() }
        return status
    }

    private static func systemError() -> CoverError {
        .system(String(cString: strerror(errno)))
    }
}
