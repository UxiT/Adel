import Testing
@testable import ArtelCore

@Suite struct TomlTests {
    @Test func parsesScalarsCommentsAndTables() throws {
        let input = """
        # Top-level comment
        id = "reviewer" # inline comment
        name = 'Code Reviewer'
        enabled = true
        retries = 1_000
        offset = -4

        [env]
        FOO = "bar\\nbaz"
        "QUOTED.KEY" = "value"

        [nested.sub]
        flag = false
        """

        let doc = try Toml.parse(input)
        #expect(doc["id"] == .string("reviewer"))
        #expect(doc["name"] == .string("Code Reviewer"))
        #expect(doc["enabled"] == .bool(true))
        #expect(doc["retries"] == .int(1000))
        #expect(doc["offset"] == .int(-4))
        #expect(doc["env"]?.tableValue?["FOO"] == .string("bar\nbaz"))
        #expect(doc["env"]?.tableValue?["QUOTED.KEY"] == .string("value"))
        #expect(doc["nested"]?.tableValue?["sub"]?.tableValue?["flag"] == .bool(false))
    }

    @Test func parsesMultilineStringsAndArrays() throws {
        let input = """
        prompt = \"\"\"
        Line 1
        Line "2"
        \"\"\"
        literal = '''
        raw\\npath
        '''
        args = [
          "--model", # comment inside array
          "{{model}}",
          "--strict",
        ]
        """

        let doc = try Toml.parse(input)
        #expect(doc["prompt"] == .string("Line 1\nLine \"2\"\n"))
        #expect(doc["literal"] == .string("raw\\npath\n"))
        #expect(doc["args"]?.stringArrayValue == ["--model", "{{model}}", "--strict"])
    }

    @Test func reportsLineNumbersOnSyntaxErrors() {
        let bad = """
        id = "ok"
        broken = [
          "one"
          "two"
        ]
        """
        #expect(throws: TomlError.self) {
            _ = try Toml.parse(bad)
        }
        do {
            _ = try Toml.parse(bad)
        } catch let error as TomlError {
            #expect(error.line == 4)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test func rejectsDuplicateKeysAndConflictingTables() {
        #expect(throws: TomlError.self) {
            _ = try Toml.parse("id = \"a\"\nid = \"b\"")
        }
        #expect(throws: TomlError.self) {
            _ = try Toml.parse("env = \"nope\"\n[env]\nA = \"1\"")
        }
    }

    @Test func serializationHelpersRoundTrip() throws {
        let multiline = "First line\nSecond line with \"quotes\" and \\slash"
        let text = """
        key = \(Toml.quoteString("a\"b\\c\nd"))
        prompt = \(Toml.multilineString(multiline))
        items = \(Toml.stringArray(["alpha", "beta \"2\""]))
        [env]
        \(Toml.formatKey("SIMPLE_KEY")) = \(Toml.quoteString("1"))
        \(Toml.formatKey("dot.key")) = \(Toml.quoteString("2"))
        """
        let doc = try Toml.parse(text)
        #expect(doc["key"]?.stringValue == "a\"b\\c\nd")
        #expect(doc["prompt"]?.stringValue == multiline + "\n")
        #expect(doc["items"]?.stringArrayValue == ["alpha", "beta \"2\""])
        #expect(doc["env"]?.tableValue?["SIMPLE_KEY"]?.stringValue == "1")
        #expect(doc["env"]?.tableValue?["dot.key"]?.stringValue == "2")
    }
}
