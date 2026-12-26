import SwiftUI

/// How a page of items is ordered: by one of its fields, and which way. Each page keeps its own choice.
/// Names run A to Z as Finder orders them (case ignored, numbers by value) and dates newest first, unless
/// reversed; an item without the date comes last either way.
enum PageSort {
    enum Value {
        case name(String)
        case date(Date?)
    }

    static func sorted<T>(_ items: [T], reversed: Bool, by value: (T) -> Value) -> [T] {
        // The position breaks ties, so equal items keep the order they came in.
        items.enumerated().sorted { a, b in
            switch (value(a.element), value(b.element)) {
            case let (.name(x), .name(y)):
                let order = x.localizedStandardCompare(y)
                if order != .orderedSame { return (order == .orderedAscending) != reversed }
            case let (.date(x), .date(y)):
                switch (x, y) {
                case let (x?, y?) where x != y: return (x > y) != reversed
                case (_?, nil): return true
                case (nil, _?): return false
                default: break
                }
            default: break
            }
            return a.offset < b.offset
        }.map(\.element)
    }
}

/// The toolbar's sort menu: the fields to order by, then the direction, with a checkmark on each choice.
struct SortMenu: View {
    struct Field: Identifiable {
        let id: String
        let title: String
        var isDate = false
    }

    let fields: [Field]
    @Binding var field: String
    @Binding var reversed: Bool
    var testID: String

    var body: some View {
        Menu {
            Picker("Sort By", selection: $field) {
                ForEach(fields) { Text($0.title).tag($0.id) }
            }
            .pickerStyle(.inline)
            Picker("Order", selection: $reversed) {
                Text(isDate ? "Newest First" : "A to Z").tag(false)
                Text(isDate ? "Oldest First" : "Z to A").tag(true)
            }
            .pickerStyle(.inline)
        } label: {
            Label("Sort", systemImage: "line.3.horizontal.decrease")
        }
        .menuIndicator(.hidden)
        .help("Change sort order")
        .uiTestID(testID)
    }

    private var isDate: Bool { fields.first { $0.id == field }?.isDate ?? false }
}
