//
//  FileKind.swift
//  Linda
//
//  Created by Mustafa on 12/15/26.
//

import Foundation
import ImageIO

/// What a whole file is, for the source panel (and the Library, which opens files there).
enum FileKind {
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "jpe", "gif", "webp", "heic", "heif", "heics",
                                                "avif", "tif", "tiff", "bmp", "ico", "icns", "apng", "svg", "svgz"]
    static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn", "mdx"]

    /// From the name and type alone, before the file is downloaded.
    static func isImage(name: String, mime: String?) -> Bool {
        mime?.hasPrefix("image/") == true || imageExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    static func isImage(name: String, mime: String?, data: Data) -> Bool {
        if isImage(name: name, mime: mime) { return true }
        // A file without a telling name: ask ImageIO whether it reads it.
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceGetType(source) != nil && CGImageSourceGetCount(source) > 0
    }

    static func isSVG(name: String, mime: String?) -> Bool {
        mime?.contains("svg") == true || ["svg", "svgz"].contains((name as NSString).pathExtension.lowercased())
    }

    static func isMarkdown(name: String, mime: String?) -> Bool {
        mime?.contains("markdown") == true || markdownExtensions.contains((name as NSString).pathExtension.lowercased())
    }
}
