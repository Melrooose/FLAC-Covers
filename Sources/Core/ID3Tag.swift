import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Builds the ID3v2.4 tag that macOS reads instead of the FLAC metadata.
///
/// Once an ID3 tag is present, macOS ignores the FLAC comments completely,
/// so the title, artist and so on are copied along with the cover.
enum ID3Tag {
    private static let marker = "FLACCovers"
    private static let largestOriginalCover = 1_000_000
    private static let resizedCoverPixels = 1024

    static func make(from info: FLACInfo) throws -> Data {
        guard let cover = info.cover else { throw CoverError.unreadableImage }
        let image = try prepareCover(cover)

        // The marker must stay first: fingerprint(inFrames:) looks for it there.
        var frames = frame("TXXX", Data([3]) + Data("\(marker)\0\(info.fingerprint)".utf8))
        for (id, text) in textFrames(info.comments) {
            frames += frame(id, Data([3]) + Data(text.utf8))
        }
        for (key, id) in [("COMMENT", "COMM"), ("DESCRIPTION", "COMM"), ("LYRICS", "USLT"), ("UNSYNCEDLYRICS", "USLT")] {
            if let text = info.comments.first(where: { $0.key == key })?.value {
                frames += frame(id, Data([3]) + Data("und\0\(text)".utf8))
            }
        }
        frames += frame("APIC", Data([0]) + Data("\(image.mime)\0".utf8) + Data([3, 0]) + image.data)
        return Data("ID3".utf8) + Data([4, 0, 0]) + syncsafe(frames.count) + frames
    }

    /// Returns the stored fingerprint if the tag was written by this app.
    static func fingerprint(inFrames data: Data) -> String? {
        var reader = ByteReader(data)
        guard let id = try? reader.take(4), id.elementsEqual("TXXX".utf8),
              let size = try? reader.take(4).reduce(0, { $0 << 7 | Int($1 & 0x7F) }),
              (try? reader.take(2)) != nil,
              let body = try? reader.take(size), body.first == 3 else { return nil }
        let parts = String(decoding: body.dropFirst(), as: UTF8.self).components(separatedBy: "\0")
        return parts.count == 2 && parts[0] == marker ? parts[1] : nil
    }

    private static func textFrames(_ comments: [(key: String, value: String)]) -> [(String, String)] {
        func all(_ key: String) -> String? {
            let values = comments.filter { $0.key == key }.map(\.value)
            return values.isEmpty ? nil : values.joined(separator: "; ")
        }
        func first(_ keys: String...) -> String? {
            keys.lazy.compactMap { key in comments.first { $0.key == key }?.value }.first
        }
        func numbered(_ number: String?, of total: String?) -> String? {
            guard let number else { return nil }
            guard let total, !number.contains("/") else { return number }
            return "\(number)/\(total)"
        }
        let date = first("DATE", "YEAR").flatMap { text in
            text.range(of: #"\d{4}(-\d{2}(-\d{2})?)?"#, options: .regularExpression).map { String(text[$0]) }
        }
        let frames: [(String, String?)] = [
            ("TIT2", all("TITLE")),
            ("TPE1", all("ARTIST")),
            ("TALB", all("ALBUM")),
            ("TPE2", all("ALBUMARTIST") ?? all("ALBUM ARTIST")),
            ("TCON", all("GENRE")),
            ("TCOM", all("COMPOSER")),
            ("TDRC", date),
            ("TRCK", numbered(first("TRACKNUMBER"), of: first("TRACKTOTAL", "TOTALTRACKS"))),
            ("TPOS", numbered(first("DISCNUMBER"), of: first("DISCTOTAL", "TOTALDISCS"))),
            ("TBPM", first("BPM")),
            ("TCOP", first("COPYRIGHT")),
            ("TSRC", first("ISRC")),
        ]
        return frames.compactMap { id, text in text.map { (id, $0) } }
    }

    /// Small JPEG and PNG covers are copied unchanged. Large or unusual ones become
    /// a JPEG of at most 1024 px, which is as big as Finder ever shows them.
    private static func prepareCover(_ data: Data) throws -> (data: Data, mime: String) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              CGImageSourceGetCount(source) > 0 else { throw CoverError.unreadableImage }
        if data.count <= largestOriginalCover {
            if type == UTType.jpeg.identifier { return (data, "image/jpeg") }
            if type == UTType.png.identifier { return (data, "image/png") }
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: resizedCoverPixels,
        ]
        let output = NSMutableData()
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw CoverError.unreadableImage }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CoverError.unreadableImage }
        return (output as Data, "image/jpeg")
    }

    private static func frame(_ id: String, _ body: Data) -> Data {
        Data(id.utf8) + syncsafe(body.count) + Data([0, 0]) + body
    }

    private static func syncsafe(_ value: Int) -> Data {
        Data([21, 14, 7, 0].map { UInt8(value >> $0 & 0x7F) })
    }
}
