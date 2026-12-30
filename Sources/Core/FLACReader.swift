import CryptoKit
import Foundation

enum CoverError: LocalizedError {
    case notFLAC
    case damaged
    case changedDuringWork
    case verificationFailed
    case hardLinked
    case notDownloaded
    case unreadableImage
    case system(String)

    var errorDescription: String? {
        switch self {
        case .notFLAC: "Not a valid FLAC file"
        case .damaged: "Damaged FLAC metadata"
        case .changedDuringWork: "The file changed during processing"
        case .verificationFailed: "The copy did not match, file left unchanged"
        case .hardLinked: "File has hard links, skipped"
        case .notDownloaded: "File is not downloaded from the cloud"
        case .unreadableImage: "The cover image cannot be read"
        case .system(let message): message
        }
    }
}

struct FLACInfo {
    enum LeadingTag: Equatable {
        case none
        /// Written by this app; the value is the fingerprint of the metadata it was made from.
        case ours(fingerprint: String)
        /// Written by some other program. Never modified or removed.
        case foreign
    }

    var leadingTag: LeadingTag
    /// Where the "fLaC" marker starts, i.e. the length of any ID3 tag before it.
    var flacOffset: UInt64
    var comments: [(key: String, value: String)]
    var cover: Data?
    var fingerprint: String
}

enum FLACReader {
    static func read(_ url: URL) throws -> FLACInfo {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }

        var leadingTag = FLACInfo.LeadingTag.none
        var offset: UInt64 = 0
        let head = try bytes(file, at: 0, count: 10)
        if head.count == 10, head.prefix(3).elementsEqual("ID3".utf8) {
            let size = head[6...9].reduce(0) { $0 << 7 | Int($1 & 0x7F) }
            let footer = head[5] & 0x10 != 0 ? 10 : 0
            offset = UInt64(10 + size + footer)
            let start = try bytes(file, at: 10, count: min(size, 256))
            leadingTag = ID3Tag.fingerprint(inFrames: start).map { .ours(fingerprint: $0) } ?? .foreign
        }
        guard try bytes(file, at: offset, count: 4).elementsEqual("fLaC".utf8) else { throw CoverError.notFLAC }

        var cursor = offset + 4
        var comments: [(key: String, value: String)] = []
        var cover: Data?
        var coverIsFront = false
        var hash = SHA256()
        while true {
            let header = try bytes(file, at: cursor, count: 4)
            guard header.count == 4 else { throw CoverError.damaged }
            let type = header[0] & 0x7F
            let length = Int(header[1]) << 16 | Int(header[2]) << 8 | Int(header[3])
            cursor += 4
            if type == 4 || type == 6 {
                let body = try bytes(file, at: cursor, count: length)
                guard body.count == length else { throw CoverError.damaged }
                hash.update(data: body)
                if type == 4 {
                    comments = try parseComments(body)
                } else if !coverIsFront, let picture = try parsePicture(body), cover == nil || picture.type == 3 {
                    cover = picture.data
                    coverIsFront = picture.type == 3
                }
            }
            cursor += UInt64(length)
            if header[0] & 0x80 != 0 { break }
        }
        let fingerprint = hash.finalize().prefix(12).map { String(format: "%02x", $0) }.joined()
        return FLACInfo(leadingTag: leadingTag, flacOffset: offset, comments: comments, cover: cover, fingerprint: fingerprint)
    }

    /// PICTURE block, RFC 9639 section 8.8. Returns nil for pictures that are only a link.
    private static func parsePicture(_ body: Data) throws -> (type: UInt32, data: Data)? {
        var reader = ByteReader(body)
        let type = try reader.uint32(bigEndian: true)
        let mime = try reader.take(Int(reader.uint32(bigEndian: true)))
        _ = try reader.take(Int(reader.uint32(bigEndian: true))) // description
        _ = try reader.take(16) // width, height, depth, colours: informational only
        let data = try reader.take(Int(reader.uint32(bigEndian: true)))
        if mime.elementsEqual("-->".utf8) || data.isEmpty { return nil }
        return (type, data)
    }

    /// Vorbis comment block, RFC 9639 section 8.6. Lengths here are little-endian.
    private static func parseComments(_ body: Data) throws -> [(key: String, value: String)] {
        var reader = ByteReader(body)
        _ = try reader.take(Int(reader.uint32(bigEndian: false))) // vendor
        let count = try reader.uint32(bigEndian: false)
        var result: [(key: String, value: String)] = []
        for _ in 0..<count {
            let field = String(decoding: try reader.take(Int(reader.uint32(bigEndian: false))), as: UTF8.self)
            guard let equals = field.firstIndex(of: "=") else { continue }
            let value = field[field.index(after: equals)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { result.append((field[..<equals].uppercased(), value)) }
        }
        return result
    }

    private static func bytes(_ file: FileHandle, at offset: UInt64, count: Int) throws -> Data {
        try file.seek(toOffset: offset)
        return try file.read(upToCount: count) ?? Data()
    }
}

struct ByteReader {
    private let data: Data
    private var position: Data.Index

    init(_ data: Data) {
        self.data = data
        position = data.startIndex
    }

    mutating func take(_ count: Int) throws -> Data {
        guard count >= 0, data.endIndex - position >= count else { throw CoverError.damaged }
        defer { position += count }
        return data.subdata(in: position..<position + count)
    }

    mutating func uint32(bigEndian: Bool) throws -> UInt32 {
        let raw = try take(4)
        let value = raw.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        return bigEndian ? value : value.byteSwapped
    }
}
