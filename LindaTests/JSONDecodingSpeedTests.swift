import Foundation
import Testing
@testable import Linda

/// JSONValue's faster decoder and the JSONSerialization path give the values the old decoder did.
struct JSONValueDecodingTests {
    private let sample = """
    {"s": "héllo \\u00e9 \\ud83d\\ude00 日本", "empty": "", "t": true, "f": false, "zero": 0, "one": 1,
     "int": 42, "neg": -7, "big": 1700000000123, "pi": 3.14159, "tiny": 1e-7, "exp": -2.5e10, "half": 0.5,
     "n": null, "arr": [1, "two", false, null, [], {}, [0, 1, true]],
     "obj": {"nested": {"deeper": [{"k": "v"}, 1.5]}, "1": "numeric key"}, "eobj": {}, "earr": []}
    """

    private var expected: JSONValue {
        [
            "s": "héllo é 😀 日本", "empty": "", "t": true, "f": false, "zero": .number(0), "one": .number(1),
            "int": 42, "neg": -7, "big": .number(1_700_000_000_123), "pi": .number(3.14159), "tiny": .number(1e-7),
            "exp": .number(-2.5e10), "half": .number(0.5), "n": nil,
            "arr": [1, "two", false, nil, [], [:], [.number(0), .number(1), true]],
            "obj": ["nested": ["deeper": [["k": "v"], .number(1.5)]], "1": "numeric key"], "eobj": [:], "earr": [],
        ]
    }

    @Test func decoderReadsEveryKind() throws {
        #expect(try JSONDecoder().decode(JSONValue.self, from: Data(sample.utf8)) == expected)
    }

    @Test func parseMatchesDecoder() throws {
        let data = Data(sample.utf8)
        #expect(try JSONValue.parse(data) == expected)
        #expect(try JSONValue.parse(data) == JSONDecoder().decode(JSONValue.self, from: data))
    }

    @Test func zeroAndOneStayNumbersAndBoolsStayBools() throws {
        for decode in [{ try JSONDecoder().decode(JSONValue.self, from: $0) }, { try JSONValue.parse($0) }] as [(Data) throws -> JSONValue] {
            #expect(try decode(Data("[0, 1, true, false]".utf8)) == [.number(0), .number(1), .bool(true), .bool(false)])
        }
    }

    @Test func fragments() throws {
        for (text, value) in [("null", JSONValue.null), ("true", .bool(true)), ("12", .number(12)), ("\"x\"", .string("x"))] {
            #expect(try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) == value)
            #expect(try JSONValue.parse(Data(text.utf8)) == value)
        }
    }

    @Test func roundTripsThroughEncoder() throws {
        let data = try JSONEncoder().encode(expected)
        #expect(try JSONDecoder().decode(JSONValue.self, from: data) == expected)
        #expect(try JSONValue.parse(data) == expected)
    }

    @Test func nestedInModels() throws {
        let file = try JSONDecoder().decode(UploadedFile.self, from: Data(#"{"id":"f","filename":"a.txt","meta":{"size":12,"name":"A"},"data":null}"#.utf8))
        #expect(file.size == 12)
        #expect(file.name == "A")
        #expect(file.data == nil) // decodeIfPresent reads null as absent
    }

    @Test func invalidJSONStillThrows() {
        #expect(throws: (any Error).self) { try JSONValue.parse(Data("{".utf8)) }
        #expect(throws: (any Error).self) { try JSONValue.parse(Data()) }
    }

    @Test func chatRecordFromJSONMatchesDecodable() throws {
        let text = #"{"id":"c1","title":"T","chat":{"history":{"messages":{}}},"pinned":null,"archived":false,"run_ids":["r1"]}"#
        let decoded = try JSONDecoder().decode(ChatRecord.self, from: Data(text.utf8))
        let built = try ChatRecord(json: JSONValue.parse(Data(text.utf8)))
        #expect(built.id == decoded.id && built.title == decoded.title && built.chat == decoded.chat)
        #expect(built.pinned == decoded.pinned && built.archived == decoded.archived && built.runIds == decoded.runIds)

        let minimal = try ChatRecord(json: ["id": "c", "title": "", "chat": nil, "archived": true])
        #expect(minimal.chat == .null && minimal.pinned == nil && minimal.runIds == nil && minimal.archived)
    }

    @Test func chatRecordRejectsWhatDecodableRejects() {
        let bad: [JSONValue] = [
            ["title": "T", "chat": [:], "archived": false],
            ["id": "c", "title": "T", "chat": [:]],
            ["id": 1, "title": "T", "chat": [:], "archived": false],
            ["id": "c", "title": "T", "chat": [:], "archived": false, "pinned": "yes"],
            ["id": "c", "title": "T", "archived": false],
            ["id": "c", "title": "T", "chat": [:], "archived": false, "run_ids": [1]],
            [1, 2],
        ]
        for json in bad {
            #expect(throws: (any Error).self) { try ChatRecord(json: json) }
            let data = try! JSONEncoder().encode(json)
            #expect(throws: (any Error).self) { try JSONDecoder().decode(ChatRecord.self, from: data) }
        }
    }

    @Test func multipartBodyCarriesFieldsAndFile() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "linda-multipart-\(UUID().uuidString).txt")
        try Data("file bytes".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let body = try await APIClient.multipartBody(fileURL: url, mimeType: "text/plain", fields: ["language": "en"], boundary: "B")
        let text = String(decoding: body, as: UTF8.self)
        #expect(text.contains("--B\r\nContent-Disposition: form-data; name=\"language\"\r\n\r\nen\r\n"))
        #expect(text.contains("filename=\"\(url.lastPathComponent)\"\r\nContent-Type: text/plain\r\n\r\nfile bytes\r\n--B--\r\n"))
    }
}

/// Large text sources are cut to their opening plus windows around cited passages.
struct SourceTextTests {
    @Test func shortTextIsShownWhole() {
        #expect(SourceText.excerpt("short text", needles: ["text"], limit: 100, window: 5) == "short text")
    }

    @Test func longTextKeepsOpeningAndPassageWindows() {
        let text = String(repeating: "a", count: 100) + "NEEDLE" + String(repeating: "b", count: 100) + "OTHER" + String(repeating: "c", count: 100)
        let excerpt = SourceText.excerpt(text, needles: ["NEEDLE", "OTHER", "missing"], limit: 50, window: 3)
        #expect(excerpt == String(repeating: "a", count: 50) + SourceText.gap + "aaaNEEDLEbbb" + SourceText.gap + "bbbOTHERccc" + SourceText.gap)
    }

    @Test func overlappingWindowsMergeAndOpeningPassagesAddNothing() {
        let text = "START" + String(repeating: "x", count: 100) + "ONE" + "y" + "TWO" + String(repeating: "z", count: 100)
        let excerpt = SourceText.excerpt(text, needles: ["START", "ONE", "TWO"], limit: 20, window: 2)
        #expect(excerpt == "START" + String(repeating: "x", count: 15) + SourceText.gap + "xxONEyTWOzz" + SourceText.gap)
    }

    @Test func needlesAreTrimmedAndShortOnesDropped() {
        #expect(SourceText.needles(["  abc ", "  abcd  ", String(repeating: "q", count: 500)]) == ["abcd", String(repeating: "q", count: 400)])
    }
}
