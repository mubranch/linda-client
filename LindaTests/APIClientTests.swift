import Foundation
import Testing
@testable import Linda

/// Chat exports, the files list shape and list paging.
struct APIClientTests {
    private func decode(_ data: Data) throws -> [JSONValue] {
        try #require(try JSONDecoder().decode(JSONValue.self, from: data).array)
    }

    @Test func arrayExportPassesThrough() throws {
        let data = Data(#"[{"id":"a"},{"id":"b"}]"#.utf8)
        #expect(try APIClient.normalizedChatExport(data) == data)
    }

    @Test func ndjsonExportBecomesAnArray() throws {
        let data = Data("{\"id\":\"a\",\"chat\":{\"title\":\"One\"}}\n\n{\"id\":\"b\"}\r\n".utf8)
        let list = try decode(try APIClient.normalizedChatExport(data))
        #expect(list.map { $0["id"]?.string } == ["a", "b"])
        #expect(list[0]["chat"]?["title"]?.string == "One")
    }

    @Test func singleLineExportBecomesAnArray() throws {
        let list = try decode(try APIClient.normalizedChatExport(Data(#"{"id":"a"}"#.utf8)))
        #expect(list.count == 1)
    }

    @Test func emptyExportIsAnEmptyArray() throws {
        #expect(try decode(try APIClient.normalizedChatExport(Data())).isEmpty)
    }

    @Test func garbageExportThrows() {
        #expect(throws: (any Error).self) { try APIClient.normalizedChatExport(Data("not json\n{".utf8)) }
    }

    @Test func filesDecodeFromPageOrArray() throws {
        let file = #"{"id":"f1","user_id":"u","filename":"a.txt","created_at":1}"#
        let page = try JSONDecoder().decode(ItemsOrArray<ServerFile>.self, from: Data(#"{"items":[\#(file)],"total":1}"#.utf8))
        let bare = try JSONDecoder().decode(ItemsOrArray<ServerFile>.self, from: Data("[\(file)]".utf8))
        #expect(page.items.map(\.id) == ["f1"])
        #expect(bare.items.map(\.id) == ["f1"])
    }

    @Test func pagingStopsAtAShortPage() async throws {
        var requested: [Int] = []
        let all = try await APIClient.collectPages(pageSize: 3, id: { (n: Int) in n }) { page in
            requested.append(page)
            return page < 3 ? Array((page - 1) * 3 ..< page * 3) : [6]
        }
        #expect(all == Array(0...6))
        #expect(requested == [1, 2, 3])
    }

    @Test func pagingStopsAtAnEmptyPage() async throws {
        var requested: [Int] = []
        let all = try await APIClient.collectPages(pageSize: nil, id: { (n: Int) in n }) { page in
            requested.append(page)
            return page <= 2 ? [page * 10, page * 10 + 1] : []
        }
        #expect(all == [10, 11, 20, 21])
        #expect(requested == [1, 2, 3])
    }

    @Test func pagingStopsWhenTheServerIgnoresThePage() async throws {
        var requested = 0
        let all = try await APIClient.collectPages(pageSize: 2, id: { (n: Int) in n }) { _ in
            requested += 1
            return [1, 2]
        }
        #expect(all == [1, 2])
        #expect(requested == 2)
    }

    @Test func pagingIsCapped() async throws {
        var requested = 0
        let all = try await APIClient.collectPages(pageSize: 1, maxPages: 5, id: { (n: Int) in n }) { page in
            requested += 1
            return [page]
        }
        #expect(all == [1, 2, 3, 4, 5])
        #expect(requested == 5)
    }
}
