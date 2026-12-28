import Foundation
import Testing
@testable import ArtelCore

private func tempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("artel-\(UUID().uuidString.prefix(8))")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

@Suite struct TaskFileFormat {
    let pid = UUID()
    let dir = URL(fileURLWithPath: "/tmp/x")

    @Test func roundTrip() throws {
        let t = ArtelTask(projectID: pid, directory: dir, taskID: "ARTEL-12", title: "Форма логина: \"v2\"",
                         status: .inProgress, model: "opus", branch: "artel/ARTEL-12-forma",
                         worktree: "/Users/me/.artel/worktrees/p/ARTEL-12", sessions: ["s1"],
                         created: Date(timeIntervalSince1970: 1_700_000_000), updated: Date(timeIntervalSince1970: 1_700_000_100),
                         body: "\n## Что сделать\nФорму.\n", extraFrontmatter: ["custom: 1"])
        let portable = TaskFile.serialize(t, projectName: "artel")
        #expect(portable.hasPrefix("---\nid: ARTEL-12\n"))
        #expect(portable.contains("project: artel\n"))
        #expect(!portable.contains("worktree:") && !portable.contains("sessions:") && !portable.contains("branch:"))
        let parsedPortable = try #require(TaskFile.parse(portable, projectID: pid, directory: dir))
        #expect(parsedPortable.taskID == t.taskID && parsedPortable.title == t.title && parsedPortable.body == t.body)
        #expect(parsedPortable.worktree == nil && parsedPortable.branch == nil && parsedPortable.sessions.isEmpty)
        #expect(!portable.contains("priority") && !portable.contains("review") && !portable.contains("iteration"))

        let withRuntime = TaskFile.serialize(t, projectName: "artel", includeRuntime: true)
        let back = try #require(TaskFile.parse(withRuntime, projectID: pid, directory: dir))
        #expect(back == t)
    }

    @Test func mergePreservesLocalRuntimeWhenDiskOmitsIt() {
        let base = ArtelTask(projectID: pid, directory: dir, taskID: "ADEL-1", title: "Old",
                             branch: "artel/ADEL-1-old", worktree: "/wt/1", sessions: ["s1"], body: "a")
        var local = base
        local.status = .inProgress
        var disk = ArtelTask(projectID: pid, directory: dir, taskID: "ADEL-1", title: "New", body: "edited externally")
        disk.updated = base.updated.addingTimeInterval(10)
        let merged = ArtelTask.merged(local: local, base: base, disk: disk)
        #expect(merged.title == "New" && merged.body == "edited externally")
        #expect(merged.status == .inProgress)
        #expect(merged.worktree == "/wt/1" && merged.branch == "artel/ADEL-1-old" && merged.sessions == ["s1"])

        var cleared = base
        cleared.worktree = nil
        cleared.branch = nil
        let mergedCleared = ArtelTask.merged(local: cleared, base: base, disk: disk)
        #expect(mergedCleared.worktree == nil && mergedCleared.branch == nil)
    }

    @Test func legacyWorkflowFieldsAreDroppedAndStatusesMapped() throws {
        let text = """
        ---
        id: ARTEL-3
        title: Старая
        status: plan-review
        priority: high
        depends_on: [ARTEL-1]
        review: auto
        testing: [autotests]
        iteration: 4
        awaiting_agent: true
        merge_conflict: true
        ---
        Тело
        """
        let t = try #require(TaskFile.parse(text, projectID: pid, directory: dir))
        #expect(t.status == .inProgress)
        #expect(t.extraFrontmatter.isEmpty)
        let rewritten = TaskFile.serialize(t, projectName: "p")
        for key in ["priority", "depends_on", "review:", "testing", "iteration", "awaiting_agent", "merge_conflict"] {
            #expect(!rewritten.contains(key))
        }
        for (raw, status) in [("new", TaskStatus.new), ("plan", .inProgress), ("review", .inProgress),
                              ("testing", .inProgress), ("done", .done), ("cancelled", .done)] {
            #expect(TaskStatus(stored: raw) == status)
        }
        #expect(TaskStatus(stored: "whatever") == nil)
        let entry = try JSONDecoder().decode(TaskStatus.self, from: Data(#""plan-review""#.utf8))
        #expect(entry == .inProgress)
    }

    @Test func toleratesHandEditedFiles() throws {
        let text = """
        ---
        id: OPS-3
        title: 'Починить деплой'
        status: in-progress   # the agent is working
        owner: me
        ---
        Тело
        """
        let t = try #require(TaskFile.parse(text, projectID: pid, directory: dir))
        #expect(t.title == "Починить деплой")
        #expect(t.status == .inProgress)
        #expect(t.extraFrontmatter == ["owner: me"])
        #expect(t.body == "Тело")
    }

    @Test func rejectsFilesWithoutFrontmatterOrID() {
        #expect(TaskFile.parse("# просто текст", projectID: pid, directory: dir) == nil)
        #expect(TaskFile.parse("---\ntitle: x\n---\n", projectID: pid, directory: dir) == nil)
    }

    @Test func fractionalSecondDatesAndPortableEquality() throws {
        let text = """
        ---
        id: ADEL-7
        title: Timestamps
        status: new
        created: 2026-12-27T18:00:00.250Z
        updated: 2026-12-27T18:05:00.500Z
        ---
        Body
        """
        let parsed = try #require(TaskFile.parse(text, projectID: pid, directory: dir))
        #expect(abs(parsed.created.timeIntervalSince1970 - 1_798_394_400.25) < 0.01)
        #expect(abs(parsed.updated.timeIntervalSince1970 - 1_798_394_700.50) < 0.01)
        #expect(TaskFile.parseDate("2026-12-27T21:00:00+03:00") == Date(timeIntervalSince1970: 1_798_394_400))
        #expect(TaskFile.parseDate("2026-02-29T10:00:00Z") == nil)
        #expect(TaskFile.formatDate(Date(timeIntervalSince1970: 1_798_394_400)) == "2026-12-27T18:00:00Z")

        var withRuntime = parsed
        withRuntime.branch = "artel/ADEL-7-timestamps"
        withRuntime.worktree = "/tmp/wt"
        withRuntime.sessions = ["s1"]
        #expect(parsed.portableEqual(to: withRuntime))

        var edited = parsed
        edited.model = "opus"
        #expect(!parsed.portableEqual(to: edited))
    }
}

@Suite struct TaskStoreTests {
    @Test func existingProjectsKeepTheirPrefix() throws {
        let project = Project(name: "p", path: "/p", taskPrefix: "OPS")
        let data = try JSONEncoder().encode(project)
        #expect(try JSONDecoder().decode(Project.self, from: data).taskPrefix == "OPS")

        var old = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        old.removeValue(forKey: "taskPrefix")
        let legacy = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(legacy.taskPrefix == "ARTEL")
    }

    @Test func slugs() {
        #expect(TaskStore.slug("Форма логина") == "forma-logina")
        #expect(TaskStore.slug("  Fix: API v2!! ") == "fix-api-v2")
        #expect(TaskStore.slug("???") == "task")
        #expect(TaskStore.slug(String(repeating: "очень длинное ", count: 10)).count <= 40)
    }

    @Test func createLoadAndNumbering() throws {
        let root = try tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        var project = Project(name: "p", path: root.path)
        let a = try TaskStore.create(project: project, title: "Первая", existing: [])
        #expect(a.taskID == "ADEL-1")
        #expect(a.directory.lastPathComponent == "ADEL-1-pervaa" || a.directory.lastPathComponent.hasPrefix("ADEL-1-"))
        project.taskPrefix = "OPS"
        let b = try TaskStore.create(project: project, title: "Вторая", existing: [a])
        #expect(b.taskID == "OPS-2")
        let loaded = TaskStore.load(project).sorted { $0.taskID < $1.taskID }
        #expect(loaded.map(\.taskID) == ["ADEL-1", "OPS-2"])
        #expect(loaded[0].body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        #expect(ArtelTask.structuredBodyTemplate.contains("## Acceptance criteria"))
        let defaultIgnore = try String(contentsOf: root.appendingPathComponent(".artel/.gitignore"), encoding: .utf8)
        #expect(defaultIgnore == "*\n")
        project.storeArtelInGit = true
        try TaskStore.syncArtelGitignore(project)
        let trackedIgnore = try String(contentsOf: root.appendingPathComponent(".artel/.gitignore"), encoding: .utf8)
        #expect(trackedIgnore.contains("tasks/*/logs/"))
        #expect(trackedIgnore.contains("no-task/"))
        #expect(!trackedIgnore.split(whereSeparator: \.isNewline).contains("*"))
        #expect(TaskStore.fingerprint(project).count == 2)
    }

    @Test func referencesForDroppedFilesAndPastedImages() throws {
        let root = try tempDir()
        let outside = try tempDir()
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: outside) }
        let project = Project(name: "p", path: root.path)
        let task = try TaskStore.create(project: project, title: "T", existing: [])
        try FileManager.default.createDirectory(at: root.appendingPathComponent("src"), withIntermediateDirectories: true)
        let inProject = root.appendingPathComponent("src/main.swift")
        try "x".write(to: inProject, atomically: true, encoding: .utf8)
        #expect(try TaskStore.reference(for: inProject, project: project, task: task) == "@src/main.swift")

        let shot = outside.appendingPathComponent("shot.png")
        try Data([1, 2, 3]).write(to: shot)
        let ref1 = try TaskStore.reference(for: shot, project: project, task: task)
        let ref2 = try TaskStore.reference(for: shot, project: project, task: task)
        #expect(ref1 == "![shot.png](attachments/shot.png)")
        #expect(ref2 == "![shot-2.png](attachments/shot-2.png)")
        #expect(FileManager.default.fileExists(atPath: task.attachmentsDir.appendingPathComponent("shot-2.png").path))

        let pasted = try TaskStore.attachImage(Data([0x89, 0x50, 0x4E, 0x47]), name: "clip.png", to: task)
        #expect(pasted == "![clip.png](attachments/clip.png)")
        #expect(FileManager.default.fileExists(atPath: task.attachmentsDir.appendingPathComponent("clip.png").path))
    }

    @Test func readsEventsLogFilesAndTrashesTask() throws {
        let root = try tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = Project(name: "p", path: root.path)
        let task = try TaskStore.create(project: project, title: "Inspect logs", existing: [])
        let logs = task.directory.appendingPathComponent("logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let event = HookEvent(artelSessionID: "s1", timestamp: Date(timeIntervalSince1970: 2_000),
                              name: "Stop", lastAssistantMessage: "Done!")
        var data = try JSONEncoder.artel.encode(event)
        data.append(0x0A)
        try data.write(to: logs.appendingPathComponent("s1-events.jsonl"))
        try "transcript".write(to: logs.appendingPathComponent("s1-transcript.log"), atomically: true, encoding: .utf8)

        #expect(TaskStore.events(for: task).map(\.lastAssistantMessage) == ["Done!"])
        #expect(TaskStore.logFiles(for: task).map(\.lastPathComponent) == ["s1-events.jsonl", "s1-transcript.log"])

        try TaskStore.trash(task)
        #expect(!FileManager.default.fileExists(atPath: task.directory.path))
    }

    @Test func captureLogsClonesAndUpdatesAtomically() throws {
        let root = try tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("transcript.jsonl")
        let taskDir = root.appendingPathComponent("task", isDirectory: true)
        try FileManager.default.createDirectory(at: taskDir, withIntermediateDirectories: true)
        try "line1\nline2\n".write(to: source, atomically: true, encoding: .utf8)

        try TaskStore.captureLogs(sessionID: "s1", in: taskDir, transcript: source)
        let target = taskDir.appendingPathComponent("logs/s1-transcript.log")
        #expect(try String(contentsOf: target, encoding: .utf8) == "line1\nline2\n")

        try TaskStore.captureLogs(sessionID: "s1", in: taskDir, transcript: source)
        try "line1\nline2\nline3\n".write(to: source, atomically: true, encoding: .utf8)
        try TaskStore.captureLogs(sessionID: "s1", in: taskDir, transcript: source)
        #expect(try String(contentsOf: target, encoding: .utf8) == "line1\nline2\nline3\n")
    }

    @Test func hyphenatedPrefixNumbering() throws {
        let root = try tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = Project(name: "p", path: root.path, taskPrefix: "MY-APP")
        let first = try TaskStore.create(project: project, title: "Init", existing: [])
        #expect(first.taskID == "MY-APP-1")
        let second = try TaskStore.create(project: project, title: "Next", existing: [first])
        #expect(second.taskID == "MY-APP-2")
        #expect(TaskStore.nextTaskID(project, existing: []) == "MY-APP-3")
    }

    @Test func syncArtelGitignoreHandlesCRLFAndCustomLines() throws {
        let root = try tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        var project = Project(name: "p", path: root.path, storeArtelInGit: false)
        try TaskStore.ensureArtelDir(project)
        let ignore = root.appendingPathComponent(".artel/.gitignore")
        try "*\r\nlocal-cache/\r\n".write(to: ignore, atomically: true, encoding: .utf8)

        project.storeArtelInGit = true
        try TaskStore.syncArtelGitignore(project)
        let onLines = try String(contentsOf: ignore, encoding: .utf8)
            .split(whereSeparator: \.isNewline)
            .map(String.init)
        #expect(!onLines.contains("*"))
        #expect(onLines.contains("local-cache/"))
        #expect(onLines.contains("tasks/*/logs/"))
        #expect(onLines.contains("no-task/"))

        project.storeArtelInGit = false
        try TaskStore.syncArtelGitignore(project)
        let offLines = try String(contentsOf: ignore, encoding: .utf8)
            .split(whereSeparator: \.isNewline)
            .map(String.init)
        #expect(offLines == ["*", "local-cache/"])
    }

    @Test func encodedAttachmentLinksAndRemoval() throws {
        let root = try tempDir()
        let outside = try tempDir()
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: outside) }
        let project = Project(name: "p", path: root.path)
        let task = try TaskStore.create(project: project, title: "Links", existing: [])
        let img = outside.appendingPathComponent("my shot (1).png")
        let pdf = outside.appendingPathComponent("spec (v2).pdf")
        try Data([1, 2, 3]).write(to: img)
        try Data([4, 5, 6]).write(to: pdf)

        let imgLink = try TaskStore.attach(img, to: task)
        let pdfLink = try TaskStore.attach(pdf, to: task)
        #expect(imgLink == "![my shot (1).png](attachments/my%20shot%20%281%29.png)")
        #expect(pdfLink == "[spec (v2).pdf](attachments/spec%20%28v2%29.pdf)")

        let body = "Intro\n\n\(imgLink)\n\n[spec (v2).pdf](attachments/spec (v2).pdf)\n\nOutro"
        let afterImg = TaskStore.removeAttachmentLinks(named: "my shot (1).png", in: body)
        #expect(!afterImg.contains("my shot (1).png"))
        #expect(!afterImg.contains("\n\n\n"))
        let afterPdf = TaskStore.removeAttachmentLinks(named: "spec (v2).pdf", in: afterImg)
        #expect(!afterPdf.contains("spec (v2).pdf"))
        #expect(afterPdf.contains("Intro") && afterPdf.contains("Outro"))
    }

    @Test func referenceRespectsArtelBoundaryAndSymlinks() throws {
        let base = try tempDir()
        defer { try? FileManager.default.removeItem(at: base) }
        let fm = FileManager.default
        let realRoot = base.appendingPathComponent("real", isDirectory: true)
        let linkRoot = base.appendingPathComponent("link", isDirectory: true)
        try fm.createDirectory(at: realRoot.appendingPathComponent(".artel-docs"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: linkRoot, withDestinationURL: realRoot)
        let project = Project(name: "p", path: linkRoot.path)
        let task = try TaskStore.create(project: project, title: "Boundary", existing: [])

        let sibling = realRoot.appendingPathComponent(".artel-docs/guide.md")
        try "guide".write(to: sibling, atomically: true, encoding: .utf8)
        #expect(try TaskStore.reference(for: sibling, project: project, task: task) == "@.artel-docs/guide.md")

        let insideArtel = realRoot.appendingPathComponent(".artel/secret.txt")
        try "secret".write(to: insideArtel, atomically: true, encoding: .utf8)
        let ref = try TaskStore.reference(for: insideArtel, project: project, task: task)
        #expect(ref == "[secret.txt](attachments/secret.txt)")
    }

    @Test func eventsOrderIsDeterministicAcrossFilesAndTies() throws {
        let root = try tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = Project(name: "p", path: root.path)
        let task = try TaskStore.create(project: project, title: "Order", existing: [])
        let logs = task.directory.appendingPathComponent("logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)

        let ts = Date(timeIntervalSince1970: 5_000)
        func writeLines(_ events: [HookEvent], name: String) throws {
            var data = Data()
            for ev in events {
                data.append(try JSONEncoder.artel.encode(ev))
                data.append(0x0A)
            }
            try data.write(to: logs.appendingPathComponent(name))
        }
        try writeLines([
            HookEvent(artelSessionID: "b", timestamp: ts, name: "Stop", lastAssistantMessage: "b1"),
            HookEvent(artelSessionID: "b", timestamp: ts, name: "Stop", lastAssistantMessage: "b2"),
        ], name: "b-events.jsonl")
        try writeLines([
            HookEvent(artelSessionID: "a", timestamp: ts, name: "Stop", lastAssistantMessage: "a1"),
            HookEvent(artelSessionID: "a", timestamp: ts.addingTimeInterval(1), name: "Stop", lastAssistantMessage: "a2"),
        ], name: "a-events.jsonl")

        let messages = TaskStore.events(for: task).compactMap(\.lastAssistantMessage)
        #expect(messages == ["a1", "b1", "b2", "a2"])
    }
}

@Suite struct GitTests {
    let git = Git(executable: "/usr/bin/git", environment: ProcessInfo.processInfo.environment.merging([
        "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@t", "GIT_COMMITTER_NAME": "t", "GIT_COMMITTER_EMAIL": "t@t",
    ]) { $1 })

    func makeRepo() throws -> URL {
        let root = try tempDir()
        _ = try git.git(["init", "-q", "-b", "main"], in: root.path)
        try "code".write(to: root.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        _ = try git.git(["add", "-A"], in: root.path)
        _ = try git.git(["commit", "-qm", "init"], in: root.path)
        return root
    }

    @Test func worktreeExcludesArtelAndIsReusable() throws {
        let repo = try makeRepo()
        let wt = try tempDir().appendingPathComponent("wt/ARTEL-1")
        defer { try? FileManager.default.removeItem(at: repo) }
        let project = Project(name: "p", path: repo.path, storeArtelInGit: true)
        _ = try TaskStore.create(project: project, title: "T", existing: [])
        try git.commitArtel(repo: repo.path, taskDir: ".artel", message: "artel: tasks")
        #expect(git.hasTrackedFiles(in: ".artel", repo: repo.path))
        #expect(git.artelChanges(repo: repo.path, taskDir: ".artel").isEmpty)

        try git.ensureWorktree(repo: repo.path, path: wt.path, branch: "artel/ARTEL-1-t", base: "main", taskDir: ".artel")
        let fm = FileManager.default
        #expect(fm.fileExists(atPath: wt.appendingPathComponent("a.txt").path))
        #expect(!fm.fileExists(atPath: wt.appendingPathComponent(".artel").path))
        #expect(git.currentBranch(wt.path) == "artel/ARTEL-1-t")
        try git.ensureWorktree(repo: repo.path, path: wt.path, branch: "artel/ARTEL-1-t", base: "main", taskDir: ".artel")

        _ = try git.git(["worktree", "remove", "--force", wt.path], in: repo.path)
        try git.ensureWorktree(repo: repo.path, path: wt.path, branch: "artel/ARTEL-1-t", base: "main", taskDir: ".artel")
        #expect(git.currentBranch(wt.path) == "artel/ARTEL-1-t")
    }

    @Test func commitPreviewSeparatesSharedFolderFromScope() {
        let scope = LegacyAide.projectDirName
        let folder = "\(scope)/tasks/SHOP-1-demo"
        let changes = [" M \(folder)/history.jsonl", "MM \(folder)/task.md", "?? \"\(folder)/Release notes.md\""]
        let preview = TaskCommitPreview(taskDir: scope, changes: changes)
        #expect(preview.taskDir == scope)
        #expect(preview.directory == folder)
        #expect(preview.files.map(\.status) == ["M", "MM", "??"])
        #expect(preview.files.map { preview.displayPath($0.path) } == ["history.jsonl", "task.md", "Release notes.md"])
        #expect(preview.files.map(\.line) == changes)
    }

    @Test func commitPreviewKeepsBothSidesOfRename() throws {
        let preview = TaskCommitPreview(taskDir: ".artel", changes: [
            "RM .artel/tasks/SHOP-10/task.md -> .artel/tasks/SHOP-1/task.md",
            " D .artel/tasks/SHOP-1/history.jsonl"
        ])
        #expect(preview.directory == ".artel/tasks")
        let renamed = try #require(preview.files.first)
        let previous = try #require(renamed.previousPath)
        #expect(preview.displayPath(previous) == "SHOP-10/task.md")
        #expect(preview.displayPath(renamed.path) == "SHOP-1/task.md")
    }

    @Test func commitPreviewPreservesUnrelatedAndQuotedPaths() {
        let paths = [" M .artel/tasks/SHOP-1/task.md", "A  .artel/project.md", "?? \".artel/a -> b.md\""]
        let preview = TaskCommitPreview(taskDir: ".artel", changes: paths)
        #expect(preview.directory == ".artel")
        #expect(preview.files.map { preview.displayPath($0.path) } == ["tasks/SHOP-1/task.md", "project.md", "a -> b.md"])
        #expect(preview.files.allSatisfy { $0.previousPath == nil })
    }

    @Test func commitArtelLeavesOtherStagedChanges() throws {
        let repo = try makeRepo()
        defer { try? FileManager.default.removeItem(at: repo) }
        try "changed".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        _ = try git.git(["add", "a.txt"], in: repo.path)
        let project = Project(name: "p", path: repo.path, storeArtelInGit: true)
        _ = try TaskStore.create(project: project, title: "T", existing: [])
        #expect(!git.artelChanges(repo: repo.path, taskDir: ".artel").isEmpty)
        try git.commitArtel(repo: repo.path, taskDir: ".artel", message: "artel: ARTEL-1 created")
        #expect(git.artelChanges(repo: repo.path, taskDir: ".artel").isEmpty)
        let staged = try git.git(["diff", "--cached", "--name-only"], in: repo.path).stdout
        #expect(staged.trimmingCharacters(in: .whitespacesAndNewlines) == "a.txt")
    }

    @Test func defaultStoreArtelInGitFalseLeavesRepoClean() throws {
        let repo = try makeRepo()
        defer { try? FileManager.default.removeItem(at: repo) }
        let project = Project(name: "p", path: repo.path)
        #expect(!project.storeArtelInGit)
        _ = try TaskStore.create(project: project, title: "T", existing: [])
        let status = try git.git(["status", "--porcelain"], in: repo.path).stdout
        #expect(status.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        #expect(!git.hasTrackedFiles(in: ".artel", repo: repo.path))
    }

    @Test func emptyRepoGivesClearError() throws {
        let root = try tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try git.git(["init", "-q"], in: root.path)
        #expect(throws: ArtelError.self) {
            try git.ensureWorktree(repo: root.path, path: root.appendingPathComponent("wt").path, branch: "b", base: "main", taskDir: ".artel")
        }
    }

    @Test func gitignoreToggle() throws {
        let root = try tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = Project(name: "p", path: root.path)
        try "node_modules/\n".write(to: root.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        try ArtelGitignore.apply(storeInGit: false, project: project)
        try ArtelGitignore.apply(storeInGit: false, project: project)
        var text = try String(contentsOf: root.appendingPathComponent(".gitignore"), encoding: .utf8)
        #expect(text == "node_modules/\n/.artel/\n")
        try ArtelGitignore.apply(storeInGit: true, project: project)
        text = try String(contentsOf: root.appendingPathComponent(".gitignore"), encoding: .utf8)
        #expect(text == "node_modules/\n")
    }
}

@Suite struct PromptTests {
    @Test func promptHasTaskPathsAndBody() {
        let project = Project(name: "artel", path: "/p")
        var task = ArtelTask(projectID: project.id, directory: URL(fileURLWithPath: "/p/.artel/tasks/ARTEL-1-x"),
                            taskID: "ARTEL-1", title: "X", body: "\n## What to do\nA button.\n")
        let inProject = TaskPrompt.build(task: task, project: project, worktree: nil)
        #expect(inProject.hasPrefix("Task ARTEL-1 \"X\" of project artel."))
        #expect(inProject.contains("/p/.artel/tasks/ARTEL-1-x"))
        #expect(!inProject.contains("worktree"))
        #expect(!inProject.contains("mcp__aide"))
        #expect(inProject.hasSuffix("## What to do\nA button."))

        task.branch = "artel/ARTEL-1-x"
        let inWorktree = TaskPrompt.build(task: task, project: project, worktree: "/wt/ARTEL-1")
        #expect(inWorktree.contains("git worktree (/wt/ARTEL-1, branch artel/ARTEL-1-x)"))
    }

    @Test func obsoleteFramesAreDetected() {
        #expect(!PromptTemplate.isObsolete(PromptTemplate.defaultFrame))
        #expect(PromptTemplate.isObsolete("{{reason}}\n{{task_body}}"))
        #expect(PromptTemplate.isObsolete("Используй mcp__aide__set_status"))
        #expect(PromptTemplate.isObsolete("{{#stage}}x{{/stage}}"))
    }

    @Test func addDirsInCommand() {
        let spec = LaunchSpec(executable: "c", name: "n", model: nil, permissionMode: "auto", settingsFile: "s",
                              conversationID: "id", resume: false, initialPrompt: "p", addDirs: ["/t"])
        #expect(ClaudeCodeAgent().command(for: spec).contains(["--add-dir", "/t"]))
        #expect(ClaudeCodeAgent().command(for: spec).last == "p")
    }
}

@Suite struct DiffTests {
    let git = Git(executable: "/usr/bin/git", environment: ProcessInfo.processInfo.environment.merging([
        "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@t", "GIT_COMMITTER_NAME": "t", "GIT_COMMITTER_EMAIL": "t@t",
    ]) { $1 })

    func setUp() throws -> (repo: String, wt: String) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("artel-m-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let repo = root.appendingPathComponent("repo").path
        try FileManager.default.createDirectory(atPath: repo, withIntermediateDirectories: true)
        _ = try git.git(["init", "-q", "-b", "main"], in: repo)
        try "one\ntwo\nthree\n".write(toFile: repo + "/a.txt", atomically: true, encoding: .utf8)
        _ = try git.git(["add", "-A"], in: repo)
        _ = try git.git(["commit", "-qm", "init"], in: repo)
        let wt = root.appendingPathComponent("wt").path
        try git.ensureWorktree(repo: repo, path: wt, branch: "task", base: "main", taskDir: ".artel")
        return (repo, wt)
    }

    @Test func diffIncludesCommittedUncommittedAndUntracked() throws {
        let (_, wt) = try setUp()
        try "one\nTWO\nthree\n".write(toFile: wt + "/a.txt", atomically: true, encoding: .utf8)
        try "new\n".write(toFile: wt + "/b.txt", atomically: true, encoding: .utf8)
        var files = try git.taskDiff(worktree: wt, base: "main")
        #expect(files.map(\.path) == ["a.txt", "b.txt"])
        #expect(files[0].kind == .modified && files[0].additions == 1 && files[0].deletions == 1)
        #expect(files[1].kind == .added && files[1].additions == 1)
        _ = try git.git(["add", "-A"], in: wt)
        _ = try git.git(["commit", "-qm", "work"], in: wt)
        files = try git.taskDiff(worktree: wt, base: "main")
        #expect(files.map(\.path) == ["a.txt", "b.txt"])
    }

    @Test func removesWorktreeAndMergedBranch() throws {
        let (repo, wt) = try setUp()
        try git.removeWorktree(repo: repo, path: wt)
        #expect(!FileManager.default.fileExists(atPath: wt))
        try git.deleteBranch(repo: repo, branch: "task", force: false)
        #expect(!git.branchExists("task", repo: repo))
        try git.removeWorktree(repo: repo, path: wt)
    }

    @Test func parsesRenamesAndDeletes() {
        let text = """
        diff --git a/old.txt b/new.txt
        similarity index 90%
        rename from old.txt
        rename to new.txt
        diff --git a/gone.txt b/gone.txt
        deleted file mode 100644
        --- a/gone.txt
        +++ /dev/null
        @@ -1 +0,0 @@
        -bye
        """
        let files = Git.parseUnifiedDiff(text)
        #expect(files.map(\.kind) == [.renamed, .deleted])
        #expect(files[0].path == "new.txt" && files[1].path == "gone.txt" && files[1].deletions == 1)
    }

    @Test func workingDiffAndChangeSummary() throws {
        let (repo, _) = try setUp()
        try "one\nTWO\nthree\n".write(toFile: repo + "/a.txt", atomically: true, encoding: .utf8)
        try "brand new\n".write(toFile: repo + "/new.txt", atomically: true, encoding: .utf8)
        let files = try git.workingDiff(repo: repo)
        #expect(files.map(\.path) == ["a.txt", "new.txt"])
        let summary = ChangeSummary.from(files, commitsAhead: 2)
        #expect(summary.filesChanged == 2)
        #expect(summary.added == 1 && summary.modified == 1 && summary.deleted == 0 && summary.renamed == 0)
        #expect(summary.additions == 2 && summary.deletions == 1)
        #expect(summary.commitsAhead == 2)
        #expect(git.quickChangeCount(in: repo) == 2)
    }

    @Test func untrackedDiffHandlesBinaryEmptyLargeAndNoTrailingNewline() throws {
        let (repo, _) = try setUp()
        try "alpha\nbeta".write(toFile: repo + "/no-nl.txt", atomically: true, encoding: .utf8)
        try Data().write(to: URL(fileURLWithPath: repo + "/empty.txt"))
        try Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01, 0x02]).write(to: URL(fileURLWithPath: repo + "/pic.bin"))
        let big = String(repeating: "a", count: Git.maxUntrackedFileBytes + 2048)
        try big.write(toFile: repo + "/large.txt", atomically: true, encoding: .utf8)

        let files = try git.workingDiff(repo: repo)
        let byPath = Dictionary(uniqueKeysWithValues: files.map { ($0.path, $0) })

        let noNL = try #require(byPath["no-nl.txt"])
        #expect(noNL.kind == .added && noNL.additions == 2 && noNL.deletions == 0)
        #expect(noNL.patch.contains("@@ -0,0 +1,2 @@\n+alpha\n+beta\n\\ No newline at end of file"))

        let empty = try #require(byPath["empty.txt"])
        #expect(empty.kind == .added && empty.additions == 0 && empty.deletions == 0)

        let bin = try #require(byPath["pic.bin"])
        #expect(bin.kind == .added && bin.additions == 0)
        #expect(bin.patch.contains("Binary files /dev/null and b/pic.bin differ"))

        let large = try #require(byPath["large.txt"])
        #expect(large.kind == .added && large.additions == 0)
        #expect(large.patch.contains("File too large to preview"))
    }

    @Test func untrackedDiffCapsFileCount() throws {
        let (repo, _) = try setUp()
        for i in 0..<(Git.maxUntrackedFiles + 15) {
            try "x\n".write(toFile: repo + "/f-\(String(format: "%03d", i)).txt", atomically: true, encoding: .utf8)
        }
        let files = try git.workingDiff(repo: repo)
        #expect(files.count == Git.maxUntrackedFiles)
    }
}

@Suite struct EditorChoice {
    func project(_ files: [String]) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("artel-ed-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for f in files { try "".write(to: dir.appendingPathComponent(f), atomically: true, encoding: .utf8) }
        return dir
    }

    let installed: Set<String> = ["com.jetbrains.goland", "com.jetbrains.rustrover", "com.jetbrains.WebStorm", "com.jetbrains.PhpStorm"]

    @Test func picksIDEByStack() throws {
        #expect(JetBrainsIDE.autoChoice(forProjectAt: try project(["go.mod"]), installed: installed) == "com.jetbrains.goland")
        #expect(JetBrainsIDE.autoChoice(forProjectAt: try project(["Cargo.toml"]), installed: installed) == "com.jetbrains.rustrover")
        #expect(JetBrainsIDE.autoChoice(forProjectAt: try project(["composer.json", "package.json"]), installed: installed) == "com.jetbrains.PhpStorm")
        #expect(JetBrainsIDE.autoChoice(forProjectAt: try project(["package.json"]), installed: installed) == "com.jetbrains.WebStorm")
    }

    @Test func asksWhenNothingFits() throws {
        #expect(JetBrainsIDE.autoChoice(forProjectAt: try project(["Package.swift"]), installed: installed) == nil)
        #expect(JetBrainsIDE.autoChoice(forProjectAt: try project(["requirements.txt"]), installed: installed) == nil)
        #expect(JetBrainsIDE.autoChoice(forProjectAt: try project(["Package.swift"]), installed: ["com.jetbrains.intellij"]) == "com.jetbrains.intellij")
    }

    @Test func nonEditorsAreExcluded() {
        #expect(!JetBrainsIDE.isCodeEditor("com.jetbrains.toolbox"))
        #expect(!JetBrainsIDE.isCodeEditor("com.jetbrains.datagrip"))
        #expect(JetBrainsIDE.isCodeEditor("com.jetbrains.goland"))
    }
}
