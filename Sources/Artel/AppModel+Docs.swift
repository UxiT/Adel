import ArtelCore
import AppKit
import Foundation

struct MarkdownDraft: Equatable {
    var saved: String
    var text: String
    var dirty: Bool { saved != text }
}

enum DocumentKey {
    case projectFile(UUID, String)
    case task(String)

    var raw: String {
        switch self {
        case .projectFile(let id, let path): "file|\(id.uuidString)|\(path)"
        case .task(let id): "task|\(id)"
        }
    }

    init?(raw: String) {
        let parts = raw.split(separator: "|", maxSplits: 2).map(String.init)
        switch parts.first {
        case "file" where parts.count == 3:
            guard let id = UUID(uuidString: parts[1]) else { return nil }
            self = .projectFile(id, parts[2])
        case "task" where parts.count == 2:
            self = .task(parts[1])
        default:
            return nil
        }
    }
}

struct DocsAgentRequest: Identifiable {
    let id = UUID()
    var projectID: UUID
    var page: String?
    var fragment: DocsPrompt.Fragment?
}

extension AppModel {

    func docsFolder(for project: Project) -> String? {
        if let chosen = project.docsFolder { return chosen }
        return DocsSite.detect(root: project.url)
    }

    func setDocsFolder(_ folder: String?, for projectID: UUID) {
        guard var p = project(projectID) else { return }
        p.docsFolder = folder
        updateProject(p)
    }

    @discardableResult
    func createDocs(project: Project, folder: String) -> String? {
        let dir = folder.isEmpty ? project.url : project.url.appendingPathComponent(folder, isDirectory: true)
        let index = (folder.isEmpty ? "" : folder + "/") + "index.md"
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = project.url.appendingPathComponent(index)
            if !FileManager.default.fileExists(atPath: url.path) {
                try DocsSite.welcomePage(projectName: project.name).write(to: url, atomically: true, encoding: .utf8)
            }
        } catch {
            errorMessage = "Couldn't create documentation: \(error.localizedDescription)"
            return nil
        }
        setDocsFolder(folder, for: project.id)
        docsPath = index
        return index
    }

    func isEditing(_ key: DocumentKey) -> Bool { markdownDrafts[key.raw] != nil }
    func isDirty(_ key: DocumentKey) -> Bool { dirtyDocuments.contains(key.raw) }

    func beginEditing(_ key: DocumentKey, saved: String, text: String? = nil) {
        if markdownDrafts[key.raw] == nil {
            markdownDrafts[key.raw] = MarkdownDraft(saved: saved, text: text ?? saved)
        }
        refreshDirty(key.raw)
    }

    func draftText(_ key: DocumentKey) -> String? { markdownDrafts[key.raw]?.text }

    func updateDraft(_ key: DocumentKey, text: String) {
        guard var d = markdownDrafts[key.raw], d.text != text else { return }
        d.text = text
        markdownDrafts[key.raw] = d
        refreshDirty(key.raw)
    }

    func reloadDraft(_ key: DocumentKey, saved: String) {
        guard var d = markdownDrafts[key.raw], !d.dirty, d.saved != saved else { return }
        d.saved = saved
        d.text = saved
        markdownDrafts[key.raw] = d
    }

    private func refreshDirty(_ raw: String) {
        let dirty = markdownDrafts[raw]?.dirty ?? false
        if dirty != dirtyDocuments.contains(raw) {
            if dirty { dirtyDocuments.insert(raw) } else { dirtyDocuments.remove(raw) }
        }
    }

    @discardableResult
    func saveDraft(_ key: DocumentKey) -> Bool {
        guard var d = markdownDrafts[key.raw] else { return true }
        guard d.dirty else { return true }
        switch key {
        case .projectFile(let projectID, let path):
            guard let project = project(projectID), let url = ProjectDocs.url(path, root: project.url) else { return false }
            if path == ProjectDocs.claudeMD && !ProjectValidator.hasDescription(d.text) {
                errorMessage = "CLAUDE.md needs a filled-in “## Description” section — the file can't be saved without it."
                return false
            }
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try d.text.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                errorMessage = "Couldn't save \(path): \(error.localizedDescription)"
                return false
            }
        case .task(let id):
            guard var t = task(id) else { return false }
            t.body = d.text
            updateTask(t, debounce: false)
        }
        d.saved = d.text
        markdownDrafts[key.raw] = d
        refreshDirty(key.raw)
        docsVersion += 1
        return true
    }

    func finishEditing(_ key: DocumentKey) {
        guard saveDraft(key) else { return }
        markdownDrafts[key.raw] = nil
        refreshDirty(key.raw)
    }

    func discardDraft(_ key: DocumentKey) {
        markdownDrafts[key.raw] = nil
        refreshDirty(key.raw)
    }

    func saveAllDrafts() -> Bool {
        var ok = true
        for raw in dirtyDocuments {
            if let key = DocumentKey(raw: raw), !saveDraft(key) { ok = false }
        }
        return ok
    }

    func dirtyDocuments(projectID: UUID, under path: String) -> [String] {
        dirtyDocuments.compactMap { raw in
            guard case .projectFile(let id, let p)? = DocumentKey(raw: raw), id == projectID,
                  p == path || p.hasPrefix(path + "/") else { return nil }
            return p
        }
    }

    func moveDrafts(projectID: UUID, from: String, to: String?) {
        for raw in Array(markdownDrafts.keys) {
            guard case .projectFile(let id, let p)? = DocumentKey(raw: raw), id == projectID,
                  let moved = DocsLinks.moved(p, from: from, to: to ?? from) else { continue }
            let draft = markdownDrafts.removeValue(forKey: raw)
            dirtyDocuments.remove(raw)
            if to != nil, let draft {
                let newKey = DocumentKey.projectFile(id, moved).raw
                markdownDrafts[newKey] = draft
                if draft.dirty { dirtyDocuments.insert(newKey) }
            }
        }
        if let current = docsPath, let moved = DocsLinks.moved(current, from: from, to: to ?? from) {
            docsPath = to == nil ? nil : moved
        }
    }

    func startDocsAgent(_ request: DocsAgentRequest, instruction: String, agentID: String) {
        guard let project = project(request.projectID) else { return }
        if let page = request.page {
            let key = DocumentKey.projectFile(project.id, page)
            if isEditing(key) {
                guard saveDraft(key) else { return }
                discardDraft(key)
            }
        }
        let agent = self.agent(forID: agentID, projectID: project.id)
        let permission = agent.permissionMode(for: agent.defaultPermissionMode ?? project.permissionMode)
        let prompt = DocsPrompt.make(instruction: instruction, docsFolder: docsFolder(for: project) ?? DocsSite.defaultFolder,
                                     page: request.page, fragment: request.fragment)
        guard let id = startSession(project: project, name: DocsPrompt.sessionName(page: request.page, fragment: request.fragment != nil),
                                    model: project.defaultModel(for: agentID) ?? defaultModel(for: agentID, projectID: project.id),
                                    permissionMode: permission, prompt: prompt, agentID: agentID) else { return }
        docsAgentSessions[DocumentKey.projectFile(project.id, request.page ?? "").raw] = id
    }

    func docsAgentSession(projectID: UUID, page: String?) -> SessionRecord? {
        docsAgentSessions[DocumentKey.projectFile(projectID, page ?? "").raw].flatMap { record($0) }
    }
}
