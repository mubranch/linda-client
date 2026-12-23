import Foundation
import Testing
@testable import Linda

/// Which model a new chat starts with, as Open WebUI's web app picks it.
struct DefaultModelTests {
    private let available = ["Qwen4-Fast", "NemoChonk", "Flash-Next"]

    @Test func serverDefaultWhenThePersonHasNone() {
        #expect(ServerConfig.defaultModel(personal: [], server: "NemoChonk", available: available) == "NemoChonk")
    }

    @Test func thePersonsOwnDefaultWins() {
        #expect(ServerConfig.defaultModel(personal: ["Flash-Next"], server: "NemoChonk", available: available) == "Flash-Next")
    }

    /// A default whose connection is down is passed over, not replaced.
    @Test func unlistedDefaultsArePassedOver() {
        #expect(ServerConfig.defaultModel(personal: ["Gone"], server: "Also-gone, NemoChonk", available: available) == "NemoChonk")
        #expect(ServerConfig.defaultModel(personal: [], server: nil, available: available) == "Qwen4-Fast")
        #expect(ServerConfig.defaultModel(personal: [], server: "", available: []) == nil)
    }

    @Test func decodesDefaultModelsFromConfig() throws {
        let config = try JSONDecoder().decode(ServerConfig.self, from: Data(#"{"default_models":"NemoChonk"}"#.utf8))
        #expect(config.defaultModels == "NemoChonk")
    }
}
