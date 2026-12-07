import AVFoundation
import AppKit
import CryptoKit

/// Reads tags and artwork from audio files using AVFoundation.
enum MetadataReader {
    static let audioExtensions: Set<String> = [
        "mp3", "m4a", "aac", "alac", "wav", "aif", "aiff", "aifc", "flac", "caf", "m4b"
    ]

    /// Recursively finds audio files in the given files/folders. Synchronous on purpose
    /// (FileManager's enumerator isn't meant for async contexts); call it off the main thread.
    static func collectAudioFiles(in urls: [URL]) -> [URL] {
        let fm = FileManager.default
        var result: [URL] = []
        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                guard let e = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]
                ) else { continue }
                while let file = e.nextObject() as? URL {
                    if audioExtensions.contains(file.pathExtension.lowercased()) { result.append(file) }
                }
            } else if audioExtensions.contains(url.pathExtension.lowercased()) {
                result.append(url)
            }
        }
        return result.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    static func read(_ url: URL) async -> Track? {
        let asset = AVURLAsset(url: url)
        guard (try? await asset.load(.isPlayable)) == true else { return nil }

        var title: String?
        var artist: String?
        var album: String?
        var artData: Data?
        var trackNumber = 0

        let seconds = (try? await asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 0

        if let items = try? await asset.load(.commonMetadata) {
            for item in items {
                guard let key = item.commonKey else { continue }
                switch key {
                case .commonKeyTitle: title = try? await item.load(.stringValue)
                case .commonKeyArtist: artist = try? await item.load(.stringValue)
                case .commonKeyAlbumName: album = try? await item.load(.stringValue)
                case .commonKeyArtwork:
                    if artData == nil { artData = try? await item.load(.dataValue) }
                default: break
                }
            }
        }

        if let items = try? await asset.load(.metadata) {
            for item in items {
                if item.identifier == .id3MetadataTrackNumber,
                   let s = try? await item.load(.stringValue) {
                    trackNumber = Int(s.split(separator: "/").first ?? "") ?? 0
                } else if item.identifier == .iTunesMetadataTrackNumber,
                          let d = try? await item.load(.dataValue), d.count >= 4 {
                    let b = Array(d)
                    trackNumber = Int(b[2]) << 8 | Int(b[3])
                }
            }
        }

        let fileName = url.deletingPathExtension().lastPathComponent
        if trackNumber == 0 {
            trackNumber = Int(fileName.prefix(while: { $0.isNumber })) ?? 0
        }

        func clean(_ s: String?) -> String? {
            guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
            return t
        }

        let finalAlbum = clean(album) ?? "Unknown Album"
        let finalArtist = clean(artist) ?? "Unknown Artist"
        var artKey: String?
        if let artData {
            // Unknown albums get per-file art so unrelated songs don't share a cover.
            let id = finalAlbum == "Unknown Album" ? url.path : "\(finalArtist)|\(finalAlbum)"
            artKey = ArtworkCache.store(artData, id: id)
        }

        return Track(
            url: url,
            title: clean(title) ?? fileName,
            artist: finalArtist,
            album: finalAlbum,
            trackNumber: trackNumber,
            duration: seconds.isFinite ? seconds : 0,
            artworkKey: artKey
        )
    }
}

/// Album art lives on disk in Application Support and is cached in memory.
final class ArtworkCache {
    static let shared = ArtworkCache()
    private let cache = NSCache<NSString, NSImage>()

    func image(for key: String?) -> NSImage? {
        guard let key else { return nil }
        if let img = cache.object(forKey: key as NSString) { return img }
        guard let img = NSImage(contentsOf: AppPaths.artwork.appendingPathComponent(key)) else { return nil }
        cache.setObject(img, forKey: key as NSString)
        return img
    }

    private let colorCache = NSCache<NSString, NSColor>()

    /// The average colour of a cover, used for tinted backgrounds.
    func averageColor(for key: String?) -> NSColor? {
        guard let key else { return nil }
        if let color = colorCache.object(forKey: key as NSString) { return color }
        guard let image = image(for: key),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        let drew: Bool = pixel.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(
                data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard drew else { return nil }
        let color = NSColor(
            srgbRed: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255,
            blue: CGFloat(pixel[2]) / 255, alpha: 1
        )
        colorCache.setObject(color, forKey: key as NSString)
        return color
    }

    static func store(_ data: Data, id: String) -> String? {
        let key = Insecure.MD5.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        let url = AppPaths.artwork.appendingPathComponent(key)
        if !FileManager.default.fileExists(atPath: url.path) {
            do { try data.write(to: url) } catch { return nil }
        }
        return key
    }
}
