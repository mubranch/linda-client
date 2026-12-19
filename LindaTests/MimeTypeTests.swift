import Foundation
import ImageIO
import UniformTypeIdentifiers
import Testing
@testable import Linda

/// Every extension uploaded as an image gets an image content type, so the server treats it as a picture.
struct MimeTypeTests {
    @Test func imagesHaveImageTypes() {
        for ext in ["png", "jpg", "jpeg", "heic", "gif", "webp", "tiff", "tif", "bmp"] {
            let url = URL(fileURLWithPath: "/tmp/picture.\(ext)")
            #expect(APIClient.isImage(url))
            #expect(APIClient.mimeType(for: url).hasPrefix("image/"), "\(ext)")
        }
        #expect(APIClient.mimeType(for: URL(fileURLWithPath: "/tmp/a.TIFF")) == "image/tiff")
        #expect(APIClient.mimeType(for: URL(fileURLWithPath: "/tmp/a.bmp")) == "image/bmp")
    }

    /// Audio and video go up with their own type, as a browser sends them: the server transcribes a file only
    /// when its content type is audio (or video/webm), so application/octet-stream left song.mp3 unread.
    @Test func audioAndVideoHaveTheirTypes() {
        for ext in ["mp3", "flac", "aac", "ogg"] {
            #expect(APIClient.mimeType(for: URL(fileURLWithPath: "/tmp/song.\(ext)")).hasPrefix("audio/"), "\(ext)")
        }
        for ext in ["mp4", "mov"] {
            #expect(APIClient.mimeType(for: URL(fileURLWithPath: "/tmp/clip.\(ext)")).hasPrefix("video/"), "\(ext)")
        }
        #expect(APIClient.mimeType(for: URL(fileURLWithPath: "/tmp/notes.unknownext")) == "application/octet-stream")
    }

    /// The admin's upload limits (config file.max_size in MB, file.max_count) are kept before uploading, as the web
    /// app keeps them: the server doesn't check the count, and a too-large file failed only after it was all sent.
    @Test func uploadLimitsAreKept() throws {
        let config = try JSONDecoder().decode(ServerConfig.self, from: Data(#"{"file":{"max_size":10,"max_count":2}}"#.utf8))
        #expect(config.uploadRefusal(size: 11 * 1024 * 1024, attached: 0) == "File size should not exceed 10 MB.")
        #expect(config.uploadRefusal(size: 1024, attached: 2) == "You can only chat with a maximum of 2 file(s) at a time.")
        #expect(config.uploadRefusal(size: 1024, attached: 1) == nil)
        let open = try JSONDecoder().decode(ServerConfig.self, from: Data("{}".utf8))
        #expect(open.uploadRefusal(size: 1 << 40, attached: 99) == nil)
    }

    /// A picture isn't attached when none of the asked models can see images, as the web app refuses it.
    @Test func picturesNeedAModelThatSees() {
        var blind = AIModel(id: "b", name: "B"); blind.vision = false
        let seeing = AIModel(id: "s", name: "S")
        #expect(AIModel.imageRefusal([blind]) == "Selected model(s) do not support image inputs")
        #expect(AIModel.imageRefusal([blind, seeing]) == nil)
        #expect(AIModel.imageRefusal([]) == nil)
    }

    /// An iPhone photo (HEIC/HEIF) goes up as a JPEG, as the web app converts it: models reject image/heic.
    @Test func heicPhotosGoUpAsJPEG() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let heic = dir.appending(path: "IMG_1.HEIC")
        let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let destination = try #require(CGImageDestinationCreateWithURL(heic as CFURL, UTType.heic.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(destination))
        #expect(APIClient.isImage(dir.appending(path: "a.heif")))
        let sent = try #require(await APIClient.uploadableImage(heic))
        #expect(sent.pathExtension == "jpg")
        #expect(sent.deletingPathExtension().lastPathComponent == "IMG_1")
        #expect(APIClient.mimeType(for: sent) == "image/jpeg")
        let source = try #require(CGImageSourceCreateWithURL(sent as CFURL, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
        #expect(await APIClient.uploadableImage(dir.appending(path: "photo.png")) == nil)
    }
}
