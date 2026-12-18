import Foundation
import SwiftUI
import Testing
@testable import Linda

/// Plugin icons in the chat bar's tools menu, from where Open WebUI 0.14.1 keeps them, cached by URL, with the
/// symbol kept when there's none or it doesn't load.
@MainActor
struct PluginIconTests {
    private let api = APIClient(baseURL: URL(string: "https://owui.example")!, token: "t")

    private func tool(_ meta: JSONValue?) -> ToolItem { ToolItem(id: "t", name: "T", meta: meta) }

    @Test func aToolsIconIsItsProfileImageThenItsManifestIcon() {
        // A server path, as the web app prefixes it with the server's address.
        #expect(tool(.object(["profile_image_url": .string("/api/v1/files/x/content")])).iconURL(api)?.absoluteString
                == "https://owui.example/api/v1/files/x/content")
        #expect(tool(.object(["profile_image_url": .string("https://cdn.example/i.png"),
                              "manifest": .object(["icon_url": .string("https://other/i.png")])])).iconURL(api)?.absoluteString
                == "https://cdn.example/i.png")
        #expect(tool(.object(["manifest": .object(["icon_url": .string("data:image/svg+xml;base64,PHN2Zy8+")])])).iconURL(api)?
                .absoluteString == "data:image/svg+xml;base64,PHN2Zy8+")
        // None, or blank: the wrench stays.
        #expect(tool(nil).iconURL(api) == nil)
        #expect(tool(.object(["profile_image_url": .string("  ")])).iconURL(api) == nil)
    }

    @Test func iconsThatArentImagesKeepTheSymbol() {
        #expect(PluginIconCache.decode(Data()) == nil)
        #expect(PluginIconCache.decode(Data("<html>Not found</html>".utf8)) == nil)
        let svg = Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"><rect width="16" height="16"/></svg>"#.utf8)
        #expect(PluginIconCache.decode(svg) != nil)
    }

    @Test func iconsAreCachedOnDiskByURL() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "PluginIconTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = PluginIconCache(directory: directory)
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8"><rect width="8" height="8"/></svg>"#
        let link = "data:image/svg+xml;base64," + Data(svg.utf8).base64EncodedString()
        #expect(await cache.image(for: link, api: api) != nil)
        let file = directory.appending(path: PluginIconCache.fileName(for: link))
        #expect(FileManager.default.fileExists(atPath: file.path()))
        #expect(PluginIconCache.fileName(for: link) == PluginIconCache.fileName(for: link))
        #expect(PluginIconCache.fileName(for: link) != PluginIconCache.fileName(for: link + "x"))
        // A new cache (a later launch) reads it from disk without the server.
        #expect(await PluginIconCache(directory: directory).image(for: link, api: nil) != nil)
        // One that doesn't load: nil (the symbol), and nothing written.
        #expect(await cache.image(for: "data:image/png;base64,AAAA", api: api) == nil)
        #expect(await cache.image(for: "https://owui.example/missing.png", api: nil) == nil)
    }
}
