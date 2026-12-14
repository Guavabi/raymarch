import Foundation
import Testing
@testable import RaymarchCore

@Suite struct LuaCommandsTests {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("commands/lib"),
                                                withIntermediateDirectories: true)
        return root
    }

    @Test func discoveryAndRemoval() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let config = root.appendingPathComponent("config.toml")
        let file = root.appendingPathComponent("commands/demo.lua")
        try """
        --[[raymarch
        name = "Demo"
        argument = "Text"
        confirm = true
        timeout = 2
        output = "copy"
        ]]
        error("only when invoked")
        """.write(to: file, atomically: true, encoding: .utf8)
        try "--[[raymarch\noutput = \"oops\"\n]]".write(to: root.appendingPathComponent("commands/bad.lua"),
                                                       atomically: true, encoding: .utf8)
        let loaded = LuaCommands(configURL: config)
        #expect(loaded.errors.count == 1)
        #expect(loaded.scripts.count == 1)
        let script = try #require(loaded.scripts["lua:demo"])
        #expect(script.name == "Demo")
        #expect(script.confirm && script.timeout == 2 && script.output == .copy)
        #expect(script.argument == "Text")
        try FileManager.default.removeItem(at: file)
        #expect(LuaCommands(configURL: config).scripts.isEmpty)
        try FileManager.default.removeItem(at: root)
        try LuaCommands(configURL: config).validate()
    }

    @Test(.enabled(if: LuaCommands.interpreter != nil))
    func runAndCheck() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let config = root.appendingPathComponent("config.toml")
        let file = root.appendingPathComponent("commands/test.lua")
        try "return 'hello'".write(to: root.appendingPathComponent("commands/lib/message.lua"),
                                   atomically: true, encoding: .utf8)
        try """
        assert(raymarch.query ~= "")
        return {require("lib.message"), raymarch.query}
        """.write(to: file, atomically: true, encoding: .utf8)
        let loaded = LuaCommands(configURL: config)
        try loaded.validate()
        let script = try #require(loaded.scripts["lua:test"])
        try "invalid !".write(to: file, atomically: true, encoding: .utf8)
        let changed = LuaCommands(configURL: config)
        #expect(changed.scripts != loaded.scripts)
        #expect(throws: ConfigError.self) { try changed.validate() }
        let query = "🍋 $(echo hi) '\n\""
        let result = try await ScriptRunner.run(script, query: query).get()
        #expect(result == "hello\n" + query)
        guard case .failure(let failure) = await ScriptRunner.run(script, query: "") else {
            Issue.record("Expected Lua assertion failure")
            return
        }
        #expect(failure.stderr.contains("test.lua"))
    }
}
