import Foundation
import Testing
@testable import ArtelCore

@Suite struct TaskDraftTests {
    let a = Project(name: "a", path: "/tmp/a", defaultModel: "opus")
    let b = Project(name: "b", path: "/tmp/b", defaultModel: "sonnet", taskPrefix: "B")

    @Test func startsWithProjectDefaultsAndDerivesTitleFromBody() {
        let empty = TaskDraft(project: a, title: "  ", body: "  \n ")
        #expect(empty.projectID == a.id)
        #expect(empty.model == "opus")
        #expect(!empty.canCreate)

        let bodyOnly = TaskDraft(project: a, title: "  ", body: "\nFix context meter\nDetails here")
        #expect(bodyOnly.canCreate)
        #expect(bodyOnly.effectiveTitle == "Fix context meter")
    }

    @Test func titleIsTrimmedAndPreferredOverBody() {
        var d = TaskDraft(project: a, body: "First line")
        d.title = "  Форма логина \n"
        #expect(d.canCreate)
        #expect(d.trimmedTitle == "Форма логина")
        #expect(d.effectiveTitle == "Форма логина")
    }

    @Test func stagedAttachmentsAreCopiedOnCreate() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("artel-stage-\(UUID().uuidString.prefix(8))")
        let staged = root.appendingPathComponent("staged/attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data([1, 2, 3]).write(to: staged.appendingPathComponent("bug.png"))

        let project = Project(name: "p", path: root.path)
        let draft = TaskDraft(project: project, body: "Fix layout\n![bug.png](attachments/bug.png)",
                              stagedAttachmentsDir: staged)
        let task = try TaskStore.create(draft, project: project, existing: [])
        #expect(task.title == "Fix layout")
        #expect(FileManager.default.fileExists(atPath: task.attachmentsDir.appendingPathComponent("bug.png").path))
    }

    @Test func switchingProjectFollowsDefaultsUnlessChanged() {
        var d = TaskDraft(project: a)
        d.switchProject(to: b, from: a)
        #expect(d.projectID == b.id)
        #expect(d.model == "sonnet")

        var e = TaskDraft(project: a)
        e.model = "haiku"
        e.switchProject(to: b, from: a)
        #expect(e.projectID == b.id)
        #expect(e.model == "haiku")
    }

    @Test func switchingToSameProjectChangesNothing() {
        var d = TaskDraft(project: a)
        d.model = "haiku"
        d.switchProject(to: a, from: a)
        #expect(d.model == "haiku")
    }

    @Test func createsTaskInChosenProject() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("artel-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = Project(name: "p", path: root.path, taskPrefix: "OPS")
        var d = TaskDraft(project: a, title: " Починить деплой ", body: "## Что сделать\nДеплой.\n")
        d.switchProject(to: project, from: a)
        d.model = "opus"
        let t = try TaskStore.create(d, project: project, existing: [])
        #expect(t.taskID == "OPS-1" && t.projectID == project.id)
        #expect(t.title == "Починить деплой" && t.model == "opus" && t.status == .new)
        let loaded = try #require(TaskStore.load(project).first)
        #expect(loaded.title == "Починить деплой")
        #expect(loaded.body.contains("Деплой."))
        #expect(loaded.model == "opus" && loaded.worktree == nil)
    }
}
