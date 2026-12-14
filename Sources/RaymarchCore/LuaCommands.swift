import Foundation

/// Only metadata is parsed during discovery. Keep the source with the command so
/// an open confirmation can never authorize a different file after an edit.
public struct LuaCommands: Sendable {
    public private(set) var scripts: [String: ScriptCommand] = [:]
    public private(set) var errors: [String] = []

    struct Module: Equatable, Sendable {
        let file: URL
        let source: Data
    }

    public init(configURL: URL) {
        let directory = configURL.deletingLastPathComponent().appendingPathComponent("commands")
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: directory,
                includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles)
        } catch CocoaError.fileReadNoSuchFile { return }
        catch { errors.append(error.localizedDescription); return }

        for file in files.sorted(by: { $0.path < $1.path }) where file.pathExtension == "lua" {
            do {
                guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
                let data = try Data(contentsOf: file)
                guard let source = String(data: data, encoding: .utf8) else { throw ConfigError("expected UTF-8") }
                var fields: [String: TOMLValue] = [:]
                let marker = "--[[raymarch"
                if source.hasPrefix(marker) {
                    let rest = source.dropFirst(marker.count)
                    guard let end = rest.range(of: "]]") else { throw ConfigError("missing closing ]]") }
                    fields = try TOMLParser.parse(String(rest[..<end.lowerBound]))
                }
                guard fields["run"] == nil else { throw ConfigError("the Lua file supplies run") }
                let id = file.deletingPathExtension().lastPathComponent
                fields["run"] = .string(file.path)
                if fields["output"] == nil { fields["output"] = .string("show") }
                var script = try ScriptCommand.parse(.table([id: .table(fields)]))[id]!
                script.lua = Module(file: file, source: data)
                scripts["lua:" + id] = script
            } catch { errors.append("\(file.lastPathComponent): \(error)") }
        }
    }

    /// Compile without running any command or loading its dependencies.
    public func validate() throws {
        var problems = errors
        for (id, script) in scripts.sorted(by: { $0.key < $1.key }) {
            if case .failure(let error) = ScriptRunner.execute(script, query: "", shell: "/bin/sh",
                    home: FileManager.default.homeDirectoryForCurrentUser, checkLua: true) {
                problems.append("\(id): \(error.message) \(error.stderr)")
            }
        }
        if !problems.isEmpty { throw ConfigError(problems.joined(separator: "\n")) }
    }

    static var interpreter: String? {
        ["/opt/homebrew/bin/lua", "/usr/local/bin/lua", "/opt/local/bin/lua"]
            .first(where: FileManager.default.isExecutableFile)
    }

    static let bootstrap = #"""
    local path = os.getenv("RAYMARCH_LUA_FILE")
    local dir = path:match("^(.*)/")
    package.path = dir .. "/?.lua;" .. dir .. "/?/init.lua;" .. package.path
    raymarch = { query = os.getenv("RAYMARCH_QUERY"), directory = dir }
    local run = assert(load(io.read("*a"), "@" .. path, "t", _ENV))
    if os.getenv("RAYMARCH_CHECK") == "1" then return end
    local result = run(raymarch)
    if type(result) == "table" and os.getenv("RAYMARCH_ITEMS") == "1" then
        local function quote(s)
            assert(type(s) == "string", "item fields must be strings")
            return '"' .. s:gsub('[%c"\\]', function(c)
                return string.format("\\u%04x", string.byte(c))
            end) .. '"'
        end
        local rows = {}
        for i, item in ipairs(result) do
            local fields = {}
            for _, key in ipairs({"title", "label", "detail", "url"}) do
                if item[key] then fields[#fields+1] = quote(key) .. ":" .. quote(item[key]) end
            end
            rows[i] = "{" .. table.concat(fields, ",") .. "}"
        end
        result = "[" .. table.concat(rows, ",") .. "]"
    end
    if type(result) == "table" then result = table.concat(result, "\n") end
    if result ~= nil then io.write(result) end
    """#
}
