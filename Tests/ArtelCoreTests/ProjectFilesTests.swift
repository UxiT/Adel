import Foundation
import Testing
@testable import ArtelCore

@Suite struct ProjectFilesTests {
    @Test func treePutsFoldersFirstInFinderOrder() {
        let nodes = ProjectFiles.tree(["b.txt", "docs/arch.md", "a.txt", "docs/sub/api.md", "file10", "file2", "docs/arch.md"])
        #expect(nodes.map(\.name) == ["docs", "a.txt", "b.txt", "file2", "file10"])
        let docs = nodes[0]
        #expect(docs.isDirectory && docs.path == "docs")
        #expect(docs.children?.map(\.path) == ["docs/sub", "docs/arch.md"])
        #expect(docs.children?[0].children?.map(\.path) == ["docs/sub/api.md"])
        #expect(nodes[1].children == nil)
    }

    @Test func treeSkipsTraversal() {
        #expect(ProjectFiles.tree(["../x", "a/./b", "ok"]).map(\.name) == ["ok"])
    }

    @Test func ancestors() {
        #expect(ProjectFiles.ancestors(of: "a/b/c.md") == ["a", "a/b"])
        #expect(ProjectFiles.ancestors(of: "c.md") == [])
    }

    @Test func listHonoursGitignore() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("files-\(UUID().uuidString)")
        try fm.createDirectory(at: root.appendingPathComponent("node_modules/x"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("src"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        for f in ["src/main.swift", "node_modules/x/i.js", "README.md"] {
            try "x".write(to: root.appendingPathComponent(f), atomically: true, encoding: .utf8)
        }
        try "node_modules/\n".write(to: root.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        #expect(Set(ProjectFiles.list(root: root, git: nil)) == [".gitignore", "README.md", "src/main.swift"])
        _ = try Shell.run("/usr/bin/git", ["-C", root.path, "init", "-q"])
        #expect(Set(ProjectFiles.list(root: root, git: "/usr/bin/git")) == [".gitignore", "README.md", "src/main.swift"])
    }

    @Test func scanKeepsSymlinkLocation() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("scan-\(UUID().uuidString)")
        try fm.createDirectory(at: root.appendingPathComponent("docs"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("notes"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try "x".write(to: root.appendingPathComponent("docs/real.md"), atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: root.appendingPathComponent("notes/link.md"),
                                  withDestinationURL: root.appendingPathComponent("docs/real.md"))
        #expect(Set(ProjectFiles.scan(root: root)) == ["docs/real.md", "notes/link.md"])
    }

    @Test func listExcludesDeletedTrackedFilesAndSubmoduleGitlinks() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("files-del-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let env = ProcessInfo.processInfo.environment.merging([
            "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@t", "GIT_COMMITTER_NAME": "t", "GIT_COMMITTER_EMAIL": "t@t",
        ]) { $1 }
        _ = try Shell.run("/usr/bin/git", ["-C", root.path, "init", "-q"], environment: env)
        try "a".write(to: root.appendingPathComponent("keep.txt"), atomically: true, encoding: .utf8)
        try "b".write(to: root.appendingPathComponent("gone.txt"), atomically: true, encoding: .utf8)
        _ = try Shell.run("/usr/bin/git", ["-C", root.path, "add", "-A"], environment: env)
        _ = try Shell.run("/usr/bin/git", ["-C", root.path, "commit", "-qm", "init"], environment: env)
        try fm.removeItem(at: root.appendingPathComponent("gone.txt"))
        #expect(Set(ProjectFiles.list(root: root, git: "/usr/bin/git")) == ["keep.txt"])

        let head = try Shell.run("/usr/bin/git", ["-C", root.path, "rev-parse", "HEAD"], environment: env)
            .stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        try fm.createDirectory(at: root.appendingPathComponent("vendor"), withIntermediateDirectories: true)
        try "[submodule \"vendor\"]\n\tpath = vendor\n\turl = https://example.com/v.git\n"
            .write(to: root.appendingPathComponent(".gitmodules"), atomically: true, encoding: .utf8)
        _ = try Shell.run("/usr/bin/git", ["-C", root.path, "update-index", "--add", "--cacheinfo", "160000,\(head),vendor"],
                          environment: env)
        let listed = Set(ProjectFiles.list(root: root, git: "/usr/bin/git"))
        #expect(listed == ["keep.txt", ".gitmodules"])
        #expect(!listed.contains("vendor"))
    }

    @Test func fileCompletionDetectsAtQueriesAndRanksMatches() throws {
        let q1 = try #require(FileCompletion.query(in: "Check @src/App", caret: 14))
        #expect(q1.text == "src/App" && q1.range == NSRange(location: 6, length: 8))
        let q2 = try #require(FileCompletion.query(in: "@", caret: 1))
        #expect(q2.text == "" && q2.range == NSRange(location: 0, length: 1))
        #expect(FileCompletion.query(in: "mail user@example.com", caret: 21) == nil)

        let files = [".artel/tasks/ADEL-1/task.md", "Sources/AppModel.swift", "Sources/Views/TaskApp.swift", "docs/app-guide.md"]
        let hits = FileCompletion.candidates(FileCompletion.Query(text: "app", range: NSRange(location: 0, length: 4)), files: files)
        #expect(!hits.contains { $0.path.hasPrefix(".artel/") })
        #expect(hits.first?.path == "docs/app-guide.md" || hits.first?.path == "Sources/AppModel.swift")
        #expect(hits.allSatisfy { $0.insertion == "@\($0.path)" })
    }

    @Test func fileCompletionHandlesSpecialCharsAndRanksBuckets() throws {
        let bracketed = try #require(FileCompletion.query(in: "Edit @src/app/[id]/page.tsx", caret: 27))
        #expect(bracketed.text == "src/app/[id]/page.tsx")
        let scoped = try #require(FileCompletion.query(in: "(@packages/@org/a+b.ts", caret: 22))
        #expect(scoped.text == "packages/@org/a+b.ts" && scoped.range == NSRange(location: 1, length: 21))

        let files = [
            "features/login/index.ts",
            "src/my-login.swift",
            "src/login.swift",
            "src/login-view.swift",
        ]
        let query = FileCompletion.Query(text: "login", range: NSRange(location: 0, length: 6))
        let top = FileCompletion.candidates(query, files: files, limit: 3)
        #expect(top.map(\.path) == ["src/login.swift", "src/login-view.swift", "src/my-login.swift"])
        let all = FileCompletion.candidates(query, files: files, limit: 10)
        #expect(all.last?.path == "features/login/index.ts")
    }
}
