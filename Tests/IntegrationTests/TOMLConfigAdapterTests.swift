import Testing
import Foundation
@testable import WindowManagerAdapters
@testable import WindowManagerDomain

@Suite("TOMLConfigAdapter")
struct TOMLConfigAdapterTests {

    private func repoConfigPath() -> String {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("config.toml")
            .path
    }

    @Test func loadValidConfig() throws {
        let adapter = TOMLConfigAdapter(configPath: repoConfigPath())
        let config = try adapter.loadConfig()

        #expect(!config.bindings.isEmpty)
        #expect(config.bindings.count == 15)

        let leftHalf = config.bindings.first { $0.action == .leftHalf }
        #expect(leftHalf != nil)
        #expect(leftHalf?.modifiers == [.control, .option])
        #expect(leftHalf?.keyCode == 0x7B)
    }

    @Test func missingFileReturnsDefaults() throws {
        let adapter = TOMLConfigAdapter(configPath: "/nonexistent/path/config.toml")
        let config = try adapter.loadConfig()
        #expect(config.bindings.count == 15)
    }

    @Test func configGeneralSettings() throws {
        let adapter = TOMLConfigAdapter(configPath: repoConfigPath())
        let config = try adapter.loadConfig()

        #expect(config.general.padding == 0)
        #expect(config.general.animationDuration == 0)
    }

    @Test func nextDisplayBinding() throws {
        let adapter = TOMLConfigAdapter(configPath: repoConfigPath())
        let config = try adapter.loadConfig()

        let nextDisplay = config.bindings.first { $0.action == .nextDisplay }
        #expect(nextDisplay != nil)
        #expect(nextDisplay?.modifiers == [.control, .option, .command])
    }

    @Test func retileBindingIsInTheRepoConfigAndTheDefaults() throws {
        let fromFile = try TOMLConfigAdapter(configPath: repoConfigPath()).loadConfig()
        let expected = HotkeyBinding(modifiers: [.control, .option], keyCode: 0x0F, action: .retile)

        #expect(fromFile.bindings.contains(expected))
        #expect(TOMLConfigAdapter.defaultConfig.bindings.contains(expected))
    }

    @Test func highlightRetiledIsOffUnlessConfigured() throws {
        let config = try TOMLConfigAdapter(configPath: repoConfigPath()).loadConfig()

        #expect(config.general.highlightRetiled == false)
    }

    @Test func highlightRetiledIsReadFromGeneralSection() throws {
        let path = NSTemporaryDirectory() + "windowmanager-highlight-\(UUID().uuidString).toml"
        try "[general]\nhighlight_retiled = true\n".write(toFile: path, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(atPath: path) }

        let config = try TOMLConfigAdapter(configPath: path).loadConfig()

        #expect(config.general.highlightRetiled == true)
    }
}
