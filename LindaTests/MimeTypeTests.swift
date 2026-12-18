import Foundation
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
}
