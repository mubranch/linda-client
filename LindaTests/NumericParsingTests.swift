import Foundation
import Testing
@testable import Linda

/// Numbers from the server or typed by the person never trap, and odd input is kept or rejected, not lost.
struct NumericParsingTests {
    @Test func hugeNumbersDontTrap() {
        let big = JSONValue.number(1e30)
        #expect(big.int == nil)
        #expect(big.string == "1e+30")
        #expect(JSONValue.number(-1e19).int == nil)
        #expect(JSONValue.number(.infinity).int == nil)
        #expect(JSONValue.number(.infinity).string != nil)
        #expect(JSONValue.number(.nan).int == nil)
    }

    @Test func ordinaryNumbersReadAsBefore() {
        #expect(JSONValue.number(42).int == 42)
        #expect(JSONValue.number(42).string == "42")
        #expect(JSONValue.number(2.9).int == 2)
        #expect(JSONValue.number(-2.9).int == -2)
        #expect(JSONValue.number(0.5).string == "0.5")
    }

    @Test func foundationNumbersStayNumbersAndBooleansStayBooleans() throws {
        let data = Data(#"{"zero": 0, "one": 1, "t": true, "f": false, "x": 1.5}"#.utf8)
        let value = JSONValue.from(try JSONSerialization.jsonObject(with: data))
        #expect(value["zero"] == .number(0))
        #expect(value["one"] == .number(1))
        #expect(value["t"] == .bool(true))
        #expect(value["f"] == .bool(false))
        #expect(value["x"] == .number(1.5))
        #expect(JSONValue.from(true) == .bool(true))
        #expect(JSONValue.from(1) == .number(1))
        #expect(JSONValue.from(NSNumber(value: 0)) == .number(0))
    }

    @Test func contextWindowParseDoesntTrap() {
        #expect(ModelSettings.parse("128k") == 128_000)
        #expect(ModelSettings.parse("128Ki") == 131_072)
        #expect(ModelSettings.parse("1M") == 1_000_000)
        #expect(ModelSettings.parse("131072") == 131_072)
        #expect(ModelSettings.parse("99999999999999999999k") == nil)
        #expect(ModelSettings.parse("infk") == nil)
        #expect(ModelSettings.parse("nank") == nil)
        #expect(ModelSettings.parse("abc") == nil)
    }

    @Test func parameterValues() {
        #expect(ParameterSettings.value("0,7", integer: false) == .number(0.7))
        #expect(ParameterSettings.value("0.7", integer: false) == .number(0.7))
        #expect(ParameterSettings.value(" 2048 ", integer: true) == .number(2048))
        #expect(ParameterSettings.value("1.6", integer: true) == .number(2))
        // In a whole-number field a comma groups thousands: "4,096" is 4096 tokens, not 4.
        #expect(ParameterSettings.value("4,096", integer: true) == .number(4096))
        #expect(ParameterSettings.value("4 096", integer: true) == .number(4096))
        // Empty means "use the default"; text that isn't a number changes nothing.
        #expect(ParameterSettings.value("", integer: false) == .null)
        #expect(ParameterSettings.value("warm", integer: false) == nil)
        #expect(ParameterSettings.value("inf", integer: false) == nil)
        #expect(ParameterSettings.value("nan", integer: false) == nil)
    }
}
