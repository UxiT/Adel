import ArtelCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ProjectsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let id = model.docsProjectID, let project = model.project(id) {
                ProjectDocsView(project: project).id(project.id)
            } else {
                WindowEmptyState(title: model.state.projects.isEmpty ? "No Projects" : "Select a Project",
                                 symbol: "folder", detail: model.state.projects.isEmpty ? "Add a project folder or drag one in from Finder." : nil) {
                    if model.state.projects.isEmpty {
                        Button("Add Project…") { ProjectPicker.present(model) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            if model.docsProjectID.flatMap(model.project) == nil {
                model.docsProjectID = model.focusedOrSelectedProjectID ?? model.state.projects.first?.id
            }
        }
    }
}

private struct NewDocsItem: Identifiable {
    let id = UUID()
    var category: Bool
    var parent: String
    var diagram = false
}

private struct DocsSnapshot {
    var folder: String?
    var tree: [DocsNode] = []
    var homePage: String?
    var context: [ProjectDoc] = []
    var pages: [(path: String, title: String, text: String)] = []
    var pagesByPath: [String: (title: String, text: String)] = [:]
    var contextByPath: [String: ProjectDoc] = [:]

    var pageList: [(path: String, title: String)] { pages.map { ($0.path, $0.title) } }
    var categories: [DocsNode] { DocsSite.allCategories(tree) }

    func title(of path: String) -> String? {
        pagesByPath[path]?.title
    }

    func text(of path: String) -> String? {
        pagesByPath[path]?.text
    }

    func knownExists(_ path: String) -> Bool? {
        if let doc = contextByPath[path] { return doc.exists }
        if pagesByPath[path] != nil { return true }
        return nil
    }

    func contains(_ path: String) -> Bool {
        guard let folder else { return false }
        return folder.isEmpty || path == folder || path.hasPrefix(folder + "/")
    }
}

private struct ProjectDocsView: View {
    private struct DocsSearchKey: Equatable {
        var query: String
        var revision: Int
    }

    @Environment(AppModel.self) private var model
    let project: Project
    @State private var docs = DocsSnapshot()
    @State private var expandedCategories: Set<String> = []
    @State private var categoriesLoaded = false
    @AppStorage("docs.contextExpanded") private var contextExpanded = true
    @State private var newItem: NewDocsItem?
    @State private var renaming: DocsNode?
    @State private var deleting: DocsNode?
    @State private var creatingDocs = false
    @State private var newRule = false
    @FocusState private var searchFocused: Bool
    @State private var debouncedSearch = ""
    @State private var searchHits: [DocsSearch.Hit] = []
    @State private var docsRevision = 0
    @State private var lastReloadAt: Date?
    @State private var docIndex = DocIndex()
    @State private var listedPaths: [String] = []
    @State private var files: [FileNode] = []
    @State private var expandedFolders: Set<String> = []
    @State private var filesLoaded = false
    @State private var loadGeneration = 0
    @State private var docsLoadGeneration = 0
    @State private var pageTextCache: [String: (mtime: Date?, text: String)] = [:]
    @State private var treeSelection: String?

    private var currentPath: String? {
        model.docsPath ?? docs.homePage
    }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                if model.showsProjectFiles {
                    filesHeader
                    Divider()
                    fileTree
                } else {
                    docsSidebar
                }
            }
            .frame(minWidth: 220, idealWidth: 280, maxWidth: 420, maxHeight: .infinity)
            .background(ArtelTheme.sidebar)
            .ignoresSafeArea(.container, edges: .top)
            detail
                .frame(minWidth: 310, maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)
                .ignoresSafeArea(.container, edges: .top)
        }
        .onAppear {
            reload()
            treeSelection = model.docsPath
        }
        .onChange(of: model.docsPath) { _, path in if model.showsProjectFiles { reveal(path) } }
        .onChange(of: model.showsProjectFiles) { _, files in
            if files { reloadFiles(); treeSelection = currentPath; reveal(currentPath) }
        }
        .onChange(of: model.docsVersion) { _, _ in reloadDocs() }
        .onChange(of: model.state.projects) { _, _ in
            if model.project(project.id)?.docsFolder != project.docsFolder { reloadDocs() }
        }
        .onChange(of: model.focusRequest) { _, request in
            guard request == .docsSearch else { return }
            model.focusRequest = nil
            if model.showsProjectFiles { model.showsProjectFiles = false }
            DispatchQueue.main.async { searchFocused = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            reload(throttled: true)
        }
        .task(id: DocsSearchKey(query: model.docsSearch, revision: docsRevision)) {
            let query = model.docsSearch
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                debouncedSearch = ""
                searchHits = []
                return
            }
            if debouncedSearch != query {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
            }
            let pages = docs.pages
            let hits = await Task.detached(priority: .userInitiated) {
                DocsSearch.search(query, pages: pages)
            }.value
            guard !Task.isCancelled else { return }
            debouncedSearch = query
            searchHits = hits
        }
        .adelSheet(item: $newItem) { item in
            NewDocsItemSheet(project: project, docs: docs, item: item) { path, isCategory in
                reloadDocs()
                if isCategory { expandedCategories.insert(DocsLinks.directory(of: path)) }
                expandedCategories.formUnion(ProjectFiles.ancestors(of: path))
                model.docsPath = path
                model.docsReturnPath = nil
                if !DocsSite.isDiagram(path) || ExcalidrawAddon.shared.isInstalled {
                    model.beginEditing(.projectFile(project.id, path), saved: (try? String(contentsOf: project.url.appendingPathComponent(path), encoding: .utf8)) ?? "")
                }
            }
        }
        .adelSheet(item: $renaming) { node in
            RenameDocsSheet(project: project, node: node) { newPath, newLabel in
                move(node.path, to: newPath, categoryLabel: newLabel)
            }
        }
        .adelSheet(isPresented: $creatingDocs) {
            CreateDocsSheet(project: project) { reloadDocs() }
        }
        .adelSheet(isPresented: $newRule) {
            NewRuleSheet(project: project) { path in
                reloadDocs()
                model.docsPath = path
                model.beginEditing(.projectFile(project.id, path), saved: (try? String(contentsOf: project.url.appendingPathComponent(path), encoding: .utf8)) ?? "")
            }
        }
        .adelSheet(item: Binding(get: { model.docsAgentRequest.flatMap { $0.projectID == project.id ? $0 : nil } },
                             set: { model.docsAgentRequest = $0 })) { request in
            DocsAgentSheet(project: project, request: request, pageTitle: request.page.flatMap(docs.title(of:)))
        }
        .confirmationDialog("Delete “\(deleting?.title ?? "")”?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive) {
                if let node = deleting { delete(node) }
                deleting = nil
            }
        } message: {
            Text(deleting?.isCategory == true ? "The section and all its pages will be moved to the Trash. Links to them from other pages will stop working."
                                             : "The file will be moved to the Trash. Links to it from other pages will stop working.")
        }
    }

    private var docsSidebar: some View {
        @Bindable var model = model
        return VStack(spacing: 0) {
            HStack(spacing: 2) {
                SidebarSearchField(placeholder: "Search docs", text: $model.docsSearch, focus: $searchFocused)
                    .padding(.trailing, 4)
                Menu {
                    Button("New Page…") { newItem = NewDocsItem(category: false, parent: docs.folder ?? DocsSite.defaultFolder) }
                        .disabled(docs.folder == nil)
                    Button("New Excalidraw…") { newItem = NewDocsItem(category: false, parent: docs.folder ?? DocsSite.defaultFolder, diagram: true) }
                        .disabled(docs.folder == nil)
                    Button("New Section…") { newItem = NewDocsItem(category: true, parent: docs.folder ?? DocsSite.defaultFolder) }
                        .disabled(docs.folder == nil)
                    Divider()
                    Button("New Context Rule…") { newRule = true }
                    if docs.folder == nil {
                        Divider()
                        Button("Create Documentation…") { creatingDocs = true }
                    }
                } label: { Label("Create", systemImage: "plus").labelStyle(.iconOnly) }
                    .menuStyle(.button)
                    .buttonStyle(IconButtonStyle())
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("New page, section or context rule")
                Button { reload() } label: { Label("Reload", systemImage: "arrow.clockwise").labelStyle(.iconOnly) }
                    .buttonStyle(IconButtonStyle())
                    .help("Reload documentation from disk")
            }
            .windowToolbar()
            Divider()
            if !model.docsSearch.trimmingCharacters(in: .whitespaces).isEmpty {
                searchResults
            } else {
                docsList
            }
        }
    }

    private var selection: Binding<String?> {
        Binding(get: { currentPath }, set: { value in
            guard let value else { return }
            if value.hasPrefix("category:") {
                let path = String(value.dropFirst("category:".count))
                if expandedCategories.contains(path) { expandedCategories.remove(path) } else { expandedCategories.insert(path) }
                return
            }
            pendingAnchor = nil
            model.docsPath = value
        })
    }

    private var docsList: some View {
        List(selection: selection) {
            Section(isExpanded: $contextExpanded) {
                ForEach(docs.context) { doc in
                    ContextDocRow(doc: doc, dirty: model.isDirty(.projectFile(project.id, doc.path))).tag(doc.path)
                }
            } header: {
                HStack {
                    Text("Agent Context")
                    Spacer()
                    Button { newRule = true } label: { Label("New Rule", systemImage: "plus").labelStyle(.iconOnly) }
                        .buttonStyle(IconButtonStyle())
                        .help("New rule (.claude/rules/…) — Claude Code loads it automatically")
                }
                .help("CLAUDE.md, context files (CLAUDE.local.md, AGENTS.md, .claude/rules/) and the specs CLAUDE.md links to")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .contextMenu { rootMenu }
            }
            Section {
                if docs.folder == nil {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No documentation yet").foregroundStyle(.secondary)
                        Button("Create Documentation…") { creatingDocs = true }
                    }
                    .padding(.vertical, 4)
                    .selectionDisabled()
                } else if docs.tree.isEmpty {
                    Text("No pages").font(.caption).foregroundStyle(.tertiary).selectionDisabled()
                } else {
                    DocsTreeRows(nodes: docs.tree, projectID: project.id, expanded: $expandedCategories, actions: treeActions)
                }
            } header: {
                HStack {
                    Text("Documentation")
                    Spacer()
                    if let folder = docs.folder {
                        Text(folder.isEmpty ? "project root" : folder + "/").font(.caption2.monospaced()).foregroundStyle(.tertiary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .dropDestination(for: String.self) { paths, _ in
                    guard let folder = docs.folder else { return false }
                    return moveInto(paths, folder: folder)
                }
                .contextMenu { rootMenu }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: String.self) { items in
            if let tag = items.first {
                itemMenu(tag)
            } else {
                rootMenu
            }
        }
    }

    @ViewBuilder
    private var rootMenu: some View {
        if let folder = docs.folder {
            Button("New Page…") { newItem = NewDocsItem(category: false, parent: folder) }
            Button("New Excalidraw…") { newItem = NewDocsItem(category: false, parent: folder, diagram: true) }
            Button("New Section…") { newItem = NewDocsItem(category: true, parent: folder) }
            Divider()
            Button("New Context Rule…") { newRule = true }
            Divider()
            Button("Show in Finder") { reveal(inFinder: folder) }
            Button("Choose Another Docs Folder…") { pickDocsFolder() }
        } else {
            Button("Create Documentation…") { creatingDocs = true }
            Button("Choose Docs Folder…") { pickDocsFolder() }
            Divider()
            Button("New Context Rule…") { newRule = true }
        }
    }

    @ViewBuilder
    private func itemMenu(_ tag: String) -> some View {
        if let doc = docs.context.first(where: { $0.path == tag }) {
            contextMenu(doc)
        } else if let node = node(forTag: tag) {
            DocsNodeMenu(node: node, actions: treeActions)
        } else {
            rootMenu
        }
    }

    private func node(forTag tag: String) -> DocsNode? {
        func find(_ nodes: [DocsNode]) -> DocsNode? {
            for n in nodes {
                if n.path == tag || n.indexPath == tag || "category:" + n.path == tag { return n }
                if let hit = find(n.children ?? []) { return hit }
            }
            return nil
        }
        return find(docs.tree)
    }

    private var treeActions: DocsTreeActions {
        DocsTreeActions(
            newPage: { parent in newItem = NewDocsItem(category: false, parent: parent) },
            newDiagram: { parent in newItem = NewDocsItem(category: false, parent: parent, diagram: true) },
            newCategory: { parent in newItem = NewDocsItem(category: true, parent: parent) },
            rename: { renaming = $0 },
            delete: { deleting = $0 },
            moveTargets: { node in moveTargets(for: node) },
            move: { node, folder in moveInto([node.path], folder: folder) },
            drop: { paths, folder in moveInto(paths, folder: folder) },
            reveal: { reveal(inFinder: $0) },
            openInEditor: { path in
                if let url = ProjectDocs.url(path, root: project.url) {
                    model.openInEditor(projectID: project.id, root: project.url, files: [url])
                }
            },
            askAgent: { path in model.docsAgentRequest = DocsAgentRequest(projectID: project.id, page: path, fragment: nil) })
    }

    private var searchResults: some View {
        let hits = searchHits
        return List(selection: Binding(get: { currentPath }, set: { if let p = $0 { pendingAnchor = nil; model.docsPath = p } })) {
            Section("Results: \(hits.count)") {
                ForEach(hits) { hit in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(hit.title).lineLimit(1)
                            Spacer(minLength: 0)
                            Text("\(hit.matches)").font(.caption2).foregroundStyle(.tertiary)
                        }
                        if !hit.snippet.isEmpty {
                            Text(hit.snippet).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Text(hit.path).font(.caption2.monospaced()).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                    }
                    .padding(.vertical, 2)
                    .tag(hit.path)
                }
                if hits.isEmpty && debouncedSearch == model.docsSearch {
                    Text("No results").font(.caption).foregroundStyle(.tertiary).selectionDisabled()
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: String.self) { items in
            if let tag = items.first { itemMenu(tag) } else { rootMenu }
        }
    }

    @ViewBuilder
    private func contextMenu(_ doc: ProjectDoc) -> some View {
        if doc.kind == .spec && !doc.linked {
            Button("Link in CLAUDE.md") { linkIntoClaudeMD(doc.path) }
        }
        if doc.exists {
            Button("Show in Finder") { reveal(inFinder: doc.path) }
            Button("Open in Code Editor") {
                if let url = ProjectDocs.url(doc.path, root: project.url) {
                    model.openInEditor(projectID: project.id, root: project.url, files: [url])
                }
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let path = currentPath {
            if DocsSite.isDiagram(path) {
                DiagramPageView(project: project, path: path, title: docs.title(of: path))
            } else if DocsSite.isPage(path) || docs.contextByPath[path] != nil {
                let isContext = docs.contextByPath[path] != nil
                let highlight = debouncedSearch.trimmingCharacters(in: .whitespaces).isEmpty ? nil : debouncedSearch
                DocPageView(project: project, path: path,
                            role: isContext ? .context : docs.contains(path) ? .page : .file,
                            knownExists: docs.knownExists(path),
                            cachedText: docs.text(of: path),
                            completion: LinkCompletionSource(page: path, pages: docs.pageList),
                            highlight: highlight,
                            anchor: pendingAnchor,
                            openLink: { open($0, from: path) })
            } else {
                FilePreviewPane(project: project, path: path)
            }
        } else if docs.folder == nil {
            NoDocsView(project: project, create: { creatingDocs = true }, pick: pickDocsFolder)
        } else {
            Text("Select a page").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func reload(throttled: Bool = false) {
        if throttled, let lastReloadAt, Date().timeIntervalSince(lastReloadAt) < 2 {
            return
        }
        lastReloadAt = Date()
        reloadDocs()
        if model.showsProjectFiles { reloadFiles() }
    }

    private func reloadDocs() {
        lastReloadAt = Date()
        let current = model.project(project.id) ?? project
        let chosenFolder = current.docsFolder
        let root = project.url
        let existingCache = pageTextCache
        docsLoadGeneration += 1
        let generation = docsLoadGeneration
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> (DocsSnapshot, [ProjectDoc], [String: (mtime: Date?, text: String)]) in
                let folder = chosenFolder ?? DocsSite.detect(root: root)
                var snapshot = DocsSnapshot(folder: folder)
                var cache = existingCache
                if let folder {
                    snapshot.tree = DocsSite.tree(root: root, folder: folder, textCache: &cache)
                    snapshot.homePage = DocsSite.homePage(root: root, folder: folder, tree: snapshot.tree)
                    let pages = DocsSite.allPages(snapshot.tree).filter { $0.kind == .page }.map { node in
                        (path: node.path, title: node.title, text: cache[node.path]?.text ?? "")
                    }
                    snapshot.pages = pages
                    snapshot.pagesByPath = Dictionary(pages.map { ($0.path, ($0.title, $0.text)) }, uniquingKeysWith: { first, _ in first })
                } else {
                    cache = [:]
                }
                let allContext = ProjectDocs.discover(root: root)
                snapshot.context = allContext.filter { $0.kind != .spec || !snapshot.contains($0.path) }
                snapshot.contextByPath = Dictionary(snapshot.context.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
                return (snapshot, allContext, cache)
            }.value
            guard generation == docsLoadGeneration else { return }
            let snapshot = result.0
            docs = snapshot
            docIndex = DocIndex(result.1)
            pageTextCache = result.2
            docsRevision += 1
            if !categoriesLoaded {
                categoriesLoaded = true
                expandedCategories = Set(snapshot.categories.map(\.path))
            }
            if let path = model.docsPath { expandedCategories.formUnion(ProjectFiles.ancestors(of: path)) }
        }
    }

    private func reloadFiles() {
        let root = project.url
        let git = model.git?.executable
        let extraPaths = Array(docIndex.byPath.keys)
        loadGeneration += 1
        let generation = loadGeneration
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> ([String], [FileNode]) in
                let paths = ProjectFiles.list(root: root, git: git)
                let tree = ProjectFiles.tree(paths + extraPaths)
                return (paths, tree)
            }.value
            guard generation == loadGeneration else { return }
            listedPaths = result.0
            files = result.1
            if !filesLoaded {
                filesLoaded = true
                if let path = currentPath { expandedFolders.formUnion(ProjectFiles.ancestors(of: path)) }
                reselectLater()
            }
        }
    }

    private func moveTargets(for node: DocsNode) -> [(path: String, title: String)] {
        guard let folder = docs.folder else { return [] }
        let current = DocsLinks.directory(of: node.path)
        var out: [(String, String)] = []
        if current != folder { out.append((folder, "Documentation (Root)")) }
        for c in docs.categories where c.path != node.path && !c.path.hasPrefix(node.path + "/") && c.path != current {
            let depth = c.path.split(separator: "/").count - folder.split(separator: "/").count - 1
            out.append((c.path, String(repeating: "   ", count: max(0, depth)) + c.title))
        }
        return out
    }

    @discardableResult
    private func moveInto(_ paths: [String], folder: String) -> Bool {
        let moves: [(from: String, to: String)] = paths.compactMap { path in
            guard path != folder, !folder.hasPrefix(path + "/"), DocsLinks.directory(of: path) != folder else { return nil }
            let name = (path as NSString).lastPathComponent
            let dest = folder.isEmpty ? name : folder + "/" + name
            return path == dest ? nil : (path, dest)
        }
        guard !moves.isEmpty else { return false }
        for item in moves where !model.dirtyDocuments(projectID: project.id, under: item.from).isEmpty {
            model.errorMessage = "Save your changes to the pages you are moving first."
            return false
        }
        let root = project.url
        let initialFiles = Array(Set(docs.pages.map(\.path) + docs.context.filter(\.exists).map(\.path)))
        let initialImports = Set(docs.context.map(\.path))
        let projectID = project.id
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { () -> ([(from: String, to: String)], (String, Error)?) in
                var files = initialFiles
                var imports = initialImports
                var completed: [(from: String, to: String)] = []
                for item in moves {
                    do {
                        try DocsLinks.move(item.from, to: item.to, root: root, files: files, importFiles: imports)
                        completed.append(item)
                        files = files.map { DocsLinks.moved($0, from: item.from, to: item.to) ?? $0 }
                        imports = Set(imports.map { DocsLinks.moved($0, from: item.from, to: item.to) ?? $0 })
                    } catch {
                        return (completed, (item.from, error))
                    }
                }
                return (completed, nil)
            }.value
            for item in outcome.0 {
                model.moveDrafts(projectID: projectID, from: item.from, to: item.to)
                if expandedCategories.contains(item.from) { expandedCategories.insert(item.to) }
            }
            if let (failedPath, error) = outcome.1 {
                model.errorMessage = "Couldn't move \(failedPath): \(error.localizedDescription)"
            }
            if !outcome.0.isEmpty {
                model.docsVersion += 1
            }
        }
        return true
    }

    @discardableResult
    private func move(_ from: String, to: String, categoryLabel: String? = nil) -> Bool {
        guard from != to || categoryLabel != nil else { return false }
        if from != to, !model.dirtyDocuments(projectID: project.id, under: from).isEmpty {
            model.errorMessage = "Save your changes to the pages you are moving first."
            return false
        }
        let root = project.url
        let files = Array(Set(docs.pages.map(\.path) + docs.context.filter(\.exists).map(\.path)))
        let importFiles = Set(docs.context.map(\.path))
        let projectID = project.id
        Task {
            let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                Result {
                    if from != to {
                        try DocsLinks.move(from, to: to, root: root, files: files, importFiles: importFiles)
                    }
                    if let categoryLabel {
                        Self.writeCategoryLabel(categoryLabel, folder: to, root: root)
                    }
                }
            }.value
            switch result {
            case .success:
                if from != to {
                    model.moveDrafts(projectID: projectID, from: from, to: to)
                    if expandedCategories.contains(from) { expandedCategories.insert(to) }
                }
                model.docsVersion += 1
            case .failure(let error):
                model.errorMessage = "Couldn't move \(from): \(error.localizedDescription)"
            }
        }
        return true
    }

    nonisolated private static func writeCategoryLabel(_ label: String, folder: String, root: URL) {
        let url = root.appendingPathComponent(folder).appendingPathComponent("_category_.json")
        var obj = (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        obj["label"] = label
        if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url)
        }
    }

    private func delete(_ node: DocsNode) {
        do {
            try FileManager.default.trashItem(at: project.url.appendingPathComponent(node.path), resultingItemURL: nil)
        } catch {
            model.errorMessage = "Couldn't delete \(node.path): \(error.localizedDescription)"
            return
        }
        model.moveDrafts(projectID: project.id, from: node.path, to: nil)
        reloadDocs()
    }

    private func open(_ link: String, from page: String) {
        if let url = URL(string: link), let scheme = url.scheme, !["artel-doc", ArtelResourceHandler.scheme].contains(scheme) {
            NSWorkspace.shared.open(url)
            return
        }
        var anchor: String?
        let target: String?
        if link.hasPrefix("artel-doc:") {
            let raw = String(link.dropFirst("artel-doc:".count))
            target = raw.removingPercentEncoding ?? raw
        } else if link.hasPrefix(ArtelResourceHandler.scheme + "://local/root/") {
            let raw = String(link.dropFirst((ArtelResourceHandler.scheme + "://local/root/").count))
            target = (raw.split(separator: "#").first.map(String.init) ?? raw).removingPercentEncoding
        } else {
            if let hash = link.firstIndex(of: "#") { anchor = String(link[link.index(after: hash)...]) }
            target = DocsLinks.resolve(link, fromPage: page)
        }
        guard let target else { return }
        let fm = FileManager.default
        let candidates = [target] + ["md", "mdx"].map { target + "." + $0 } + ["index.md", "README.md"].map { target + "/" + $0 }
        guard let found = candidates.first(where: { p in
            var dir: ObjCBool = false
            return fm.fileExists(atPath: project.url.appendingPathComponent(p).path, isDirectory: &dir) && !dir.boolValue
        }) else {
            model.errorMessage = "File \(target) not found"
            return
        }
        if DocsSite.isPage(found) || DocsSite.isDiagram(found) || docs.context.contains(where: { $0.path == found }) {
            pendingAnchor = anchor
            model.docsReturnPath = DocsSite.isDiagram(found) && !DocsSite.isDiagram(page) ? page : nil
            model.docsPath = found
        } else if let url = ProjectDocs.url(found, root: project.url) {
            let textLike = ["txt", "swift", "go", "py", "ts", "js", "json", "yaml", "yml", "toml", "rs", "kt", "java", "sh"]
            if textLike.contains(url.pathExtension.lowercased()) {
                model.openInEditor(projectID: project.id, root: project.url, files: [url])
            } else {
                NSWorkspace.shared.open(url)
            }
        }
    }

    @State private var pendingAnchor: String?

    private func linkIntoClaudeMD(_ path: String) {
        let url = project.url.appendingPathComponent(ProjectDocs.claudeMD)
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        do {
            try ProjectDocs.link(path, into: text).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            model.errorMessage = "Couldn't update CLAUDE.md: \(error.localizedDescription)"
        }
        reloadDocs()
    }

    private func reveal(inFinder path: String) {
        let url = path.isEmpty ? project.url : project.url.appendingPathComponent(path)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func pickDocsFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = project.url
        panel.prompt = "Choose"
        panel.message = "Documentation folder inside the project"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let folder = DocsSite.normalizeFolder(url.path, root: project.url) else {
            model.errorMessage = "The documentation folder must be inside the project."
            return
        }
        model.setDocsFolder(folder, for: project.id)
        model.docsPath = nil
        reloadDocs()
    }

    private var filesHeader: some View {
        HStack(spacing: 6) {
            Text("Project Files").font(.callout.weight(.medium))
            Spacer(minLength: 0)
            Button { expandedFolders = [] } label: {
                Label("Collapse All Folders", systemImage: "arrow.down.right.and.arrow.up.left").labelStyle(.iconOnly)
            }
            .buttonStyle(IconButtonStyle())
            .help("Collapse all folders")
            Button { reload() } label: { Label("Reload", systemImage: "arrow.clockwise").labelStyle(.iconOnly) }
                .buttonStyle(IconButtonStyle())
                .help("Reload")
        }
        .windowToolbar()
    }

    private var fileTree: some View {
        FileTreeView(nodes: files, docs: docIndex,
                     selection: Binding(get: { treeSelection }, set: { p in
                         guard let p else { return }
                         treeSelection = p
                         pendingAnchor = nil
                         model.docsPath = p
                     }),
                     expanded: $expandedFolders,
                     menu: { AnyView(fileMenu($0)) })
            .help("Project files, excluding those ignored by .gitignore. Agent documents (CLAUDE.md, specs, context) are marked with a badge.")
    }

    @ViewBuilder
    private func fileMenu(_ path: String) -> some View {
        if DocsSite.isPage(path), docIndex.byPath[path] == nil {
            Button("Link in CLAUDE.md as Spec") { linkIntoClaudeMD(path) }
        }
        if let url = ProjectDocs.url(path, root: project.url) {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Open in Code Editor") { model.openInEditor(projectID: project.id, root: project.url, files: [url]) }
        }
    }

    private func reveal(_ path: String?) {
        guard let path else { treeSelection = nil; return }
        let closed = ProjectFiles.ancestors(of: path).filter { !expandedFolders.contains($0) }
        expandedFolders.formUnion(closed)
        if closed.isEmpty { treeSelection = path } else { reselectLater() }
    }

    private func reselectLater() {
        treeSelection = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            treeSelection = currentPath
        }
    }
}

private struct DocsTreeActions {
    var newPage: (String) -> Void
    var newDiagram: (String) -> Void
    var newCategory: (String) -> Void
    var rename: (DocsNode) -> Void
    var delete: (DocsNode) -> Void
    var moveTargets: (DocsNode) -> [(path: String, title: String)]
    var move: (DocsNode, String) -> Void
    var drop: ([String], String) -> Bool
    var reveal: (String) -> Void
    var openInEditor: (String) -> Void
    var askAgent: (String) -> Void
}

private struct DocsTreeRows: View {
    @Environment(AppModel.self) private var model
    let nodes: [DocsNode]
    let projectID: UUID
    @Binding var expanded: Set<String>
    let actions: DocsTreeActions

    var body: some View {
        ForEach(nodes) { node in
            if node.isCategory {
                DisclosureGroup(isExpanded: Binding(
                    get: { expanded.contains(node.path) },
                    set: { if $0 { expanded.insert(node.path) } else { expanded.remove(node.path) } }
                )) {
                    DocsTreeRows(nodes: node.children ?? [], projectID: projectID, expanded: $expanded, actions: actions)
                } label: {
                    row(node)
                        .tag(node.indexPath ?? "category:" + node.path)
                        .dropDestination(for: String.self) { (paths: [String], _: CGPoint) -> Bool in actions.drop(paths, node.path) }
                }
            } else {
                row(node).tag(node.path)
            }
        }
    }

    private func row(_ node: DocsNode) -> some View {
        let page = node.isCategory ? node.indexPath : node.path
        let dirty = page.map { model.isDirty(.projectFile(projectID, $0)) } ?? false
        return HStack(spacing: 6) {
            Image(systemName: node.kind == .category ? "folder" : node.kind == .diagram ? "scribble.variable" : "doc.text")
                .foregroundStyle(.secondary)
            Text(node.title).lineLimit(1)
            Spacer(minLength: 0)
            if dirty { UnsavedDot() }
        }
        .help(node.path)
        .draggable(node.path)
    }
}

private struct DocsNodeMenu: View {
    let node: DocsNode
    let actions: DocsTreeActions

    var body: some View {
        let folder = node.isCategory ? node.path : DocsLinks.directory(of: node.path)
        Button("New Page…") { actions.newPage(folder) }
        Button("New Excalidraw…") { actions.newDiagram(folder) }
        Button("New Section…") { actions.newCategory(folder) }
        Divider()
        if node.kind == .page || node.indexPath != nil {
            Button("Ask Agent…") { actions.askAgent(node.indexPath ?? node.path) }
        }
        Button("Rename…") { actions.rename(node) }
        let targets = actions.moveTargets(node)
        if !targets.isEmpty {
            Menu("Move To") {
                ForEach(targets, id: \.path) { t in Button(t.title) { actions.move(node, t.path) } }
            }
        }
        Divider()
        Button("Show in Finder") { actions.reveal(node.path) }
        if !node.isCategory { Button("Open in Code Editor") { actions.openInEditor(node.path) } }
        Divider()
        Button("Delete…", role: .destructive) { actions.delete(node) }
    }
}

private struct ContextDocRow: View {
    let doc: ProjectDoc
    let dirty: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: doc.kind == .description ? "doc.richtext" : doc.kind == .spec ? "doc.text" : "brain")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(doc.name).lineLimit(1)
                if doc.path != doc.name {
                    Text((doc.path as NSString).deletingLastPathComponent)
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if dirty { UnsavedDot() }
            if !doc.exists {
                Text("missing").font(.caption2).foregroundStyle(ArtelTheme.crimson)
                    .help("CLAUDE.md links to a file that doesn't exist")
            } else if doc.kind == .spec && !doc.linked {
                Image(systemName: "link.badge.plus").foregroundStyle(ArtelTheme.amber)
                    .help("Not linked in CLAUDE.md — the agent won't see it on its own. Right-click → “Link in CLAUDE.md”.")
            }
        }
    }
}

private struct DocPageView: View {
    enum Role { case page, context, file }

    @Environment(AppModel.self) private var model
    let project: Project
    let path: String
    let role: Role
    let knownExists: Bool?
    let cachedText: String?
    let completion: LinkCompletionSource
    let highlight: String?
    let anchor: String?
    let openLink: (String) -> Void

    @State private var disk = ""
    @State private var loaded = false
    @State private var fileExists = true
    @State private var loadedKey: String?
    @State private var activeKey = ""
    @State private var modified: Date?
    @State private var watcher: FileWatcher?
    @State private var insertion: String?
    @State private var editorSelection = NSRange(location: 0, length: 0)
    @State private var loadGeneration = 0

    private var key: DocumentKey { .projectFile(project.id, path) }
    private var url: URL? { ProjectDocs.url(path, root: project.url) }
    private var dir: String { DocsLinks.directory(of: path) }
    private var isClaudeMD: Bool { path == ProjectDocs.claudeMD }

    var body: some View {
        let editing = model.isEditing(key)
        let currentDisk = loadedKey == key.raw ? disk : (cachedText ?? "")
        let text = model.draftText(key) ?? currentDisk
        let currentExists = loadedKey == key.raw ? fileExists : (knownExists ?? true)
        let currentLoaded = loadedKey == key.raw ? loaded : false
        let invalid = isClaudeMD && editing && !ProjectValidator.hasDescription(text)
        VStack(spacing: 0) {
            header(editing: editing, invalid: invalid, text: text, currentDisk: currentDisk)
            if invalid {
                Label("CLAUDE.md needs a filled-in “## Description” section — the file can't be saved without it.",
                      systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(ArtelTheme.amber)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.bottom, 6)
            }
            if let session = model.docsAgentSession(projectID: project.id, page: path) {
                AgentSessionBar(session: session)
            }
            Divider()
            if !currentExists && !currentLoaded && !editing {
                WindowEmptyState(title: "File Not Found", symbol: "doc.badge.plus", detail: path) {
                    Button("Create") { create() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                MarkdownPane(
                    text: Binding(get: { model.draftText(key) ?? currentDisk }, set: { model.updateDraft(key, text: $0) }),
                    editing: editing,
                    source: MarkdownPreviewSource(
                        root: project.url, baseDir: dir, documentID: project.id.uuidString + path,
                        linkReferences: role == .context, mdx: (path as NSString).pathExtension.lowercased() == "mdx",
                        highlight: highlight, anchor: anchor, emptyText: "The page is empty — click Edit (⌘E)",
                        openLink: openLink,
                        askAgent: { fragment in
                            model.docsAgentRequest = DocsAgentRequest(projectID: project.id, page: path, fragment: fragment)
                        }),
                    insertion: $insertion,
                    referencesForDrop: { references($0) },
                    pasteImage: role == .context ? nil : { saveImage($0, name: nil) },
                    completion: role == .context ? nil : completion,
                    onExit: finishEditing,
                    onSelection: { editorSelection = $0 })
            }
        }
        .task(id: "\(project.id.uuidString)|\(path)") {
            activeKey = key.raw
            insertion = nil
            editorSelection = NSRange(location: 0, length: 0)
            load()
            armWatcher()
        }
        .onChange(of: model.docsVersion) { _, _ in load() }
        .onDisappear {
            watcher = nil
            loadGeneration += 1
            activeKey = ""
        }
    }

    private func header(editing: Bool, invalid: Bool, text: String, currentDisk: String) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(title(text)).font(.headline).lineLimit(1)
                    if model.isDirty(key) { UnsavedDot() }
                }
                Text(path).font(.caption.monospaced()).foregroundStyle(ArtelTheme.muted).lineLimit(1).truncationMode(.middle)
            }
            .frame(minWidth: 68, maxWidth: .infinity, alignment: .leading)
            ViewThatFits(in: .horizontal) {
                headerActions(editing: editing, invalid: invalid, text: text, currentDisk: currentDisk)
                    .labelStyle(.titleAndIcon)
                    .fixedSize()
                headerActions(editing: editing, invalid: invalid, text: text, currentDisk: currentDisk)
                    .labelStyle(.iconOnly)
                    .buttonStyle(IconButtonStyle(size: WindowMetrics.compactHeight))
            }
        }
        .controlSize(.small)
        .windowToolbar()
    }

    private func headerActions(editing: Bool, invalid: Bool, text: String, currentDisk: String) -> some View {
        HStack(spacing: 4) {
            if editing {
                if role != .context {
                    Menu {
                        ForEach(completion.pages.filter { $0.path != path }, id: \.path) { p in
                            Button(p.title) { insertion = "[\(p.title)](\(DocsLinks.target(p.path, fromPage: path)))" }
                        }
                    } label: { Label("Link", systemImage: "link") }
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .menuStyle(.button)
                        .help("Insert a link to a page (or type [[ in the text)")
                    Button { insertImage() } label: { Label("Image", systemImage: "photo") }
                        .help("Insert an image: the file is copied to assets/ next to the page. You can also paste from the clipboard (⌘V)")
                    if ExcalidrawAddon.shared.isInstalled {
                        Button { draw(text) } label: { Label("Draw", systemImage: "scribble.variable") }
                            .help("Insert a new Excalidraw drawing at the cursor and open it for editing")
                    }
                }
                if editorSelection.length > 0 {
                    Button { askAboutSelection(text) } label: { Label("Agent", systemImage: "sparkles") }
                        .help("Ask the agent to change the selected text")
                }
            } else {
                Button { model.docsAgentRequest = DocsAgentRequest(projectID: project.id, page: path, fragment: nil) } label: {
                    Label("Agent", systemImage: "sparkles")
                }
                .help("Ask the agent to extend or rewrite the page. For a fragment, select text and open the context menu")
            }
            MarkdownEditButton(editing: editing, dirty: model.isDirty(key), canSave: !invalid,
                               edit: { model.beginEditing(key, saved: currentDisk) },
                               done: finishEditing,
                               save: saveEditing,
                               discard: { model.discardDraft(key) })
            Menu {
                if let url {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    Button("Open in Code Editor") { model.openInEditor(projectID: project.id, root: project.url, files: [url]) }
                }
            } label: { Label("More", systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
                .menuStyle(.button)
                .buttonStyle(IconButtonStyle())
                .help("More actions")
                .menuIndicator(.hidden)
                .fixedSize()
        }
    }

    private func saveEditing() {
        let wasMissing = loadedKey == key.raw ? !fileExists : (knownExists == false)
        let draftText = model.draftText(key)
        guard model.saveDraft(key) else { return }
        if let draftText {
            disk = draftText
            fileExists = true
            loaded = true
            loadedKey = key.raw
        }
        if wasMissing { armWatcher() }
        load()
    }

    private func finishEditing() {
        let wasMissing = loadedKey == key.raw ? !fileExists : (knownExists == false)
        let draftText = model.draftText(key)
        model.finishEditing(key)
        guard !model.isEditing(key) else { return }
        if let draftText {
            disk = draftText
            fileExists = true
            loaded = true
            loadedKey = key.raw
        }
        if wasMissing { armWatcher() }
        load()
    }

    private func title(_ text: String) -> String {
        DocsSite.pageTitle(front: FrontMatter.parse(text), fileName: (path as NSString).lastPathComponent)
    }

    private func askAboutSelection(_ text: String) {
        guard let fragment = DocsPrompt.fragment(source: text, range: editorSelection) else { return }
        model.docsAgentRequest = DocsAgentRequest(projectID: project.id, page: path, fragment: fragment)
    }

    private func armWatcher() {
        watcher = nil
        guard let url else { return }
        let expectedKey = key.raw
        watcher = FileWatcher(url: url) {
            guard activeKey == expectedKey else { return }
            load(onlyIfModified: true)
        }
    }

    private func load(onlyIfModified: Bool = false) {
        let expectedKey = key
        guard let url else {
            fileExists = false
            loaded = false
            loadedKey = expectedKey.raw
            disk = ""
            modified = nil
            return
        }
        loadGeneration += 1
        let generation = loadGeneration
        let previousModified = onlyIfModified && loadedKey == expectedKey.raw ? modified : nil
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> (exists: Bool, unchanged: Bool, content: String?, mtime: Date?) in
                let fm = FileManager.default
                guard fm.fileExists(atPath: url.path) else {
                    return (false, false, nil, nil)
                }
                let m = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
                if let previousModified, m == previousModified {
                    return (true, true, nil, m)
                }
                let content = try? String(contentsOf: url, encoding: .utf8)
                return (true, false, content, m)
            }.value
            guard generation == loadGeneration, activeKey == expectedKey.raw else { return }
            let wasMissing = loadedKey == expectedKey.raw && !fileExists
            fileExists = result.exists
            if !result.exists {
                disk = ""
                modified = nil
                loaded = false
                loadedKey = expectedKey.raw
                return
            }
            if wasMissing { armWatcher() }
            if result.unchanged { return }
            guard let content = result.content else { return }
            disk = content
            modified = result.mtime
            loaded = true
            loadedKey = expectedKey.raw
            model.reloadDraft(expectedKey, saved: content)
        }
    }

    private func create() {
        let template = isClaudeMD ? ProjectValidator.claudeMDTemplate(projectName: project.name)
            : DocsSite.newPageText(title: DocsSite.prettify(((path as NSString).lastPathComponent as NSString).deletingPathExtension))
        model.beginEditing(key, saved: "", text: template)
    }

    private func references(_ urls: [URL]) -> [String] {
        let root = project.url.resolvingSymlinksInPath().path + "/"
        return urls.compactMap { url in
            guard url.isFileURL else { return url.absoluteString }
            let p = url.resolvingSymlinksInPath().path
            if role == .context {
                return p.hasPrefix(root) ? "@" + p.dropFirst(root.count) : url.absoluteString
            }
            let image = Self.imageExtensions.contains(url.pathExtension.lowercased())
            if p.hasPrefix(root) {
                let rel = String(p.dropFirst(root.count))
                let target = DocsLinks.target(rel, fromPage: path)
                let name = DocsSite.isPage(rel) ? (completion.pages.first { $0.path == rel }?.title ?? url.deletingPathExtension().lastPathComponent)
                    : url.lastPathComponent
                return image || DocsSite.isDiagram(rel) ? "![\(name)](\(target))" : "[\(name)](\(target))"
            }
            guard let copied = copyToAssets(url) else { return nil }
            return image || DocsSite.isDiagram(url.lastPathComponent)
                ? "![\(url.deletingPathExtension().lastPathComponent)](\(copied))" : "[\(url.lastPathComponent)](\(copied))"
        }
    }

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "svg", "webp", "heic", "bmp", "tiff"]

    private var assetsDir: URL {
        project.url.appendingPathComponent(dir.isEmpty ? "assets" : dir + "/assets", isDirectory: true)
    }

    private func copyToAssets(_ source: URL) -> String? {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: assetsDir, withIntermediateDirectories: true)
            let dest = unique(assetsDir.appendingPathComponent(source.lastPathComponent))
            try fm.copyItem(at: source, to: dest)
            return "assets/" + dest.lastPathComponent
        } catch {
            model.errorMessage = "Couldn't copy \(source.lastPathComponent): \(error.localizedDescription)"
            return nil
        }
    }

    private func saveImage(_ data: Data, name: String?) -> String? {
        do {
            try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)
            let stamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)
                .dateSeparator(.dash).timeSeparator(.omitted)).replacingOccurrences(of: "T", with: "-")
            let dest = unique(assetsDir.appendingPathComponent("image-\(stamp).png"))
            try data.write(to: dest)
            return "![](assets/\(dest.lastPathComponent))"
        } catch {
            model.errorMessage = "Couldn't save the image: \(error.localizedDescription)"
            return nil
        }
    }

    private func unique(_ url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var n = 2
        while true {
            let candidate = url.deletingLastPathComponent().appendingPathComponent("\(base)-\(n)" + (ext.isEmpty ? "" : ".\(ext)"))
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            n += 1
        }
    }

    private func draw(_ text: String) {
        let pageName = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let folder = dir.isEmpty ? "assets" : dir + "/assets"
        let drawing = DocsSite.newDrawingPath(title: pageName + "-drawing", folder: folder, root: project.url)
        do {
            try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)
            try DocsSite.emptyDrawing.write(to: project.url.appendingPathComponent(drawing), atomically: true, encoding: .utf8)
        } catch {
            model.errorMessage = "Couldn't create the drawing: \(error.localizedDescription)"
            return
        }
        let ns = text as NSString
        let at = min(editorSelection.location + editorSelection.length, ns.length)
        let embed = "![](\(DocsLinks.target(drawing, fromPage: path)))"
        let before = at > 0 && ns.character(at: at - 1) != 10 ? "\n\n" : ""
        model.updateDraft(key, text: ns.replacingCharacters(in: NSRange(location: at, length: 0), with: before + embed + "\n"))
        model.docsReturnPath = path
        model.docsPath = drawing
        model.beginEditing(.projectFile(project.id, drawing), saved: DocsSite.emptyDrawing)
    }

    private func insertImage() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image] + [UTType(filenameExtension: DocsSite.diagramExtension)].compactMap { $0 }
        panel.prompt = "Insert"
        guard panel.runModal() == .OK else { return }
        insertion = references(panel.urls).joined(separator: "\n")
    }
}

private struct AgentSessionBar: View {
    @Environment(AppModel.self) private var model
    let session: SessionRecord

    var body: some View {
        let activity = model.status(session.id).activity
        HStack(spacing: 8) {
            Image(systemName: activity.symbol).foregroundStyle(activity.color)
            Text("Agent “\(session.name)”: \(activity.title.lowercased())").font(.caption)
            Text("— page changes will appear here automatically").font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button("Open Session") { model.focus(session.id) }
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(activity.color.opacity(0.1))
    }
}

private struct DiagramPageView: View {
    @Environment(AppModel.self) private var model
    let project: Project
    let path: String
    let title: String?
    @State private var version = 0
    @State private var disk = ""
    @State private var loadedKey: String?
    @State private var activeKey = ""
    @State private var watcher: FileWatcher?
    @State private var addon = ExcalidrawAddon.shared
    @State private var loadGeneration = 0

    private var key: DocumentKey { .projectFile(project.id, path) }
    private var url: URL? { ProjectDocs.url(path, root: project.url) }

    var body: some View {
        let name = (path as NSString).lastPathComponent
        let enc = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
        let editing = model.isEditing(key) && addon.isInstalled
        let currentDisk = loadedKey == key.raw ? disk : ""
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if let back = model.docsReturnPath {
                    Button { goBack(to: back) } label: { Label("Back", systemImage: "chevron.left") }
                        .help("Back to \(back)")
                }
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(title ?? DocsSite.prettify((name as NSString).deletingPathExtension)).font(.headline)
                        if model.isDirty(key) { UnsavedDot() }
                    }
                    Text(path).font(.caption.monospaced()).foregroundStyle(ArtelTheme.muted).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if addon.isInstalled {
                    MarkdownEditButton(editing: editing, dirty: model.isDirty(key), doneShortcut: true,
                                       edit: { model.beginEditing(key, saved: currentDisk) },
                                       done: finish,
                                       save: { model.saveDraft(key) },
                                       discard: { model.discardDraft(key) })
                } else {
                    ExcalidrawAddonRow(compact: true)
                }
                Menu {
                    if let url {
                        Button("Open in App") { NSWorkspace.shared.open(url) }
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    }
                } label: { Label("More", systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
                    .menuStyle(.button)
                    .buttonStyle(IconButtonStyle())
                    .help("More actions")
                    .menuIndicator(.hidden)
                    .fixedSize()
            }
            .controlSize(.small)
            .labelStyle(.titleAndIcon)
            .windowToolbar()
            Divider()
            if editing {
                ExcalidrawEditorView(json: model.draftText(key) ?? currentDisk, documentID: project.id.uuidString + path,
                                     onChange: { model.updateDraft(key, text: $0) })
            } else {
                MarkdownWebView(options: MarkdownRenderOptions(markdown: "![\(name)](\(enc)?v=\(version))",
                                                               baseDir: DocsLinks.directory(of: path)),
                                root: project.url, documentID: project.id.uuidString + path, onLink: { _ in })
            }
        }
        .task(id: "\(project.id.uuidString)|\(path)") {
            activeKey = key.raw
            version = 0
            load()
            armWatcher()
        }
        .onChange(of: model.docsVersion) { _, _ in load() }
        .onDisappear {
            watcher = nil
            loadGeneration += 1
            activeKey = ""
        }
    }

    private func armWatcher() {
        watcher = nil
        guard let url else { return }
        let expectedKey = key.raw
        watcher = FileWatcher(url: url) {
            guard activeKey == expectedKey else { return }
            load(bumpVersion: true)
        }
    }

    private func load(bumpVersion: Bool = false) {
        let expectedKey = key
        guard let url else {
            disk = ""
            loadedKey = expectedKey.raw
            return
        }
        loadGeneration += 1
        let generation = loadGeneration
        Task {
            let text = await Task.detached(priority: .userInitiated) {
                try? String(contentsOf: url, encoding: .utf8)
            }.value
            guard generation == loadGeneration, activeKey == expectedKey.raw else { return }
            guard let text else { return }
            disk = text
            loadedKey = expectedKey.raw
            model.reloadDraft(expectedKey, saved: text)
            if bumpVersion { version += 1 }
        }
    }

    private func finish() {
        model.finishEditing(key)
        guard !model.isEditing(key) else { return }
        if let back = model.docsReturnPath { goBack(to: back) }
    }

    private func goBack(to page: String) {
        model.docsReturnPath = nil
        model.docsPath = page
    }
}

private struct NoDocsView: View {
    let project: Project
    let create: () -> Void
    let pick: () -> Void

    var body: some View {
        WindowEmptyState(title: "No Documentation Yet", symbol: "book.pages",
                         detail: "Documentation pages are Docusaurus-compatible Markdown files in a project folder (docs/ by default), with Mermaid and Excalidraw diagrams, math and admonitions. Write them yourself or hand them to an agent.") {
            Button("Create Documentation…", action: create).buttonStyle(WindowButtonStyle(prominent: true))
            Button("Choose Existing Folder…", action: pick)
        }
    }
}

private struct CreateDocsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissPanel) private var dismiss
    let project: Project
    let created: () -> Void
    @State private var folder = DocsSite.defaultFolder

    var body: some View {
        let normalized = DocsSite.normalizeFolder(folder, root: project.url)
        VStack(alignment: .leading, spacing: 12) {
            Text("Project Documentation").font(WindowMetrics.heading)
            Text("Where should the pages live? The folder is created in the project with a starter index.md page.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                TextField("docs", text: $folder)
                    .textFieldStyle(WindowFieldStyle())
                    .font(.body.monospaced())
                    .onSubmit { if let normalized { create(normalized) } }
                Button("Choose…") { choose() }
            }
            Text(normalized.map { "\(project.name)/\($0.isEmpty ? "" : $0 + "/")index.md" } ?? "The folder must be inside the project")
                .font(.caption.monospaced()).foregroundStyle(normalized == nil ? ArtelTheme.crimson : .secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create") { if let normalized { create(normalized) } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(normalized == nil)
            }
        }
        .padding(WindowMetrics.sheetInset)
        .frame(width: 480)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = project.url
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url, let f = DocsSite.normalizeFolder(url.path, root: project.url) {
            folder = f
        }
    }

    private func create(_ folder: String) {
        guard model.createDocs(project: project, folder: folder) != nil else { return }
        created()
        dismiss()
    }
}

private struct NewDocsItemSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissPanel) private var dismiss
    let project: Project
    let docs: DocsSnapshot
    let item: NewDocsItem
    let created: (String, Bool) -> Void
    private let existingPaths: Set<String>
    @State private var title = ""
    @State private var fileName = ""
    @State private var fileNameEdited = false
    @State private var parent = ""

    init(project: Project, docs: DocsSnapshot, item: NewDocsItem, created: @escaping (String, Bool) -> Void) {
        self.project = project
        self.docs = docs
        self.item = item
        self.created = created
        var paths = Set(DocsSite.allPages(docs.tree).map(\.path))
        paths.formUnion(docs.categories.map(\.path))
        self.existingPaths = paths
    }

    var body: some View {
        let path = previewPath
        VStack(alignment: .leading, spacing: 12) {
            Text(item.category ? "New Section" : item.diagram ? "New Excalidraw" : "New Page").font(WindowMetrics.heading)
            Form {
                WindowField("Title", text: $title, prompt: Text(item.category ? "Guide" : item.diagram ? "Request flow" : "Installation"))
                    .onChange(of: title) { _, t in if !fileNameEdited { fileName = t.isEmpty ? "" : DocsSite.slug(t) } }
                WindowField(item.category ? "Folder" : "File", text: Binding(get: { fileName }, set: { fileName = $0; fileNameEdited = true }),
                          prompt: Text(item.category ? "guide" : item.diagram ? "request-flow" : "setup"))
                    .font(.body.monospaced())
                WindowPicker(title: "Location", selection: $parent, options:
                    (docs.folder.map { [.init(value: $0, title: "Documentation (Root)")] } ?? []) +
                    docs.categories.map { .init(value: $0.path, title: $0.title + "  —  " + $0.path) }, showsLabel: true)
            }
            .windowForm()
            .scrollDisabled(true)
            Text(path.map { item.category ? "\($0)/index.md" : $0 } ?? " ").font(.caption.monospaced()).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create") { create() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || path == nil)
            }
        }
        .padding(WindowMetrics.sheetInset)
        .frame(width: 480)
        .onAppear { parent = item.parent }
    }

    private var previewPath: String? {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        let name = fileName.trimmingCharacters(in: .whitespaces)
        let base: String
        let ext: String?
        if item.category {
            base = DocsSite.slug(name.isEmpty ? t : name)
            ext = nil
        } else if item.diagram {
            base = DocsSite.slug(name.isEmpty ? t : name)
            ext = DocsSite.diagramExtension
        } else {
            let file = name.isEmpty ? nil : name
            var candidate = file.map { ($0 as NSString).deletingPathExtension }.flatMap { $0.isEmpty ? nil : $0 } ?? DocsSite.slug(t)
            if candidate.contains("/") || candidate.hasPrefix(".") { candidate = DocsSite.slug(candidate) }
            base = candidate
            ext = file.map { ($0 as NSString).pathExtension.lowercased() }.flatMap { DocsSite.pageExtensions.contains($0) ? $0 : nil } ?? "md"
        }
        var n = 1
        while true {
            let fullName = (n == 1 ? base : "\(base)-\(n)") + (ext.map { ".\($0)" } ?? "")
            let candidate = parent.isEmpty ? fullName : parent + "/" + fullName
            if !existingPaths.contains(candidate) { return candidate }
            n += 1
        }
    }

    private func resolvedTargetPath() -> String? {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        let name = fileName.trimmingCharacters(in: .whitespaces)
        if item.category { return DocsSite.newFolderPath(title: name.isEmpty ? t : name, folder: parent, root: project.url) }
        if item.diagram { return DocsSite.newDrawingPath(title: name.isEmpty ? t : name, folder: parent, root: project.url) }
        return DocsSite.newPagePath(title: t, folder: parent, root: project.url, fileName: name.isEmpty ? nil : name)
    }

    private func create() {
        guard let path = resolvedTargetPath() else { return }
        let t = title.trimmingCharacters(in: .whitespaces)
        do {
            if item.category {
                try DocsSite.createCategory(at: path, label: t, root: project.url)
                let index = path + "/index.md"
                try DocsSite.newPageText(title: t).write(to: project.url.appendingPathComponent(index), atomically: true, encoding: .utf8)
                created(index, true)
            } else {
                let url = project.url.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try (item.diagram ? DocsSite.emptyDrawing : DocsSite.newPageText(title: t))
                    .write(to: url, atomically: true, encoding: .utf8)
                created(path, false)
            }
            dismiss()
        } catch {
            model.errorMessage = "Couldn't create: \(error.localizedDescription)"
        }
    }
}

private struct RenameDocsSheet: View {
    @Environment(\.dismissPanel) private var dismiss
    let project: Project
    let node: DocsNode
    let rename: (String, String?) -> Bool
    @State private var name = ""
    @State private var label = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(node.isCategory ? "Rename Section" : "Rename File").font(WindowMetrics.heading)
            Form {
                if node.isCategory {
                    WindowField("Label", text: $label)
                }
                WindowField(node.isCategory ? "Folder" : "File", text: $name).font(.body.monospaced())
            }
            .windowForm()
            .scrollDisabled(true)
            Text("Links to \(node.isCategory ? "the section's pages" : "this page") from other pages and from CLAUDE.md will be updated.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Rename") { apply() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(newName == nil)
            }
        }
        .padding(WindowMetrics.sheetInset)
        .frame(width: 440)
        .onAppear {
            let file = (node.path as NSString).lastPathComponent
            name = node.isCategory ? file : (file as NSString).deletingPathExtension
            label = node.title
        }
    }

    private var ext: String { (node.path as NSString).pathExtension }

    private var newName: String? {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, !n.contains("/"), !n.hasPrefix(".") else { return nil }
        return node.isCategory || ext.isEmpty ? n : n + "." + ext
    }

    private func apply() {
        guard let newName else { return }
        let dir = DocsLinks.directory(of: node.path)
        let target = dir.isEmpty ? newName : dir + "/" + newName
        let newLabel: String? = {
            guard node.isCategory else { return nil }
            let l = label.trimmingCharacters(in: .whitespaces)
            return !l.isEmpty && l != node.title ? l : nil
        }()
        if target != node.path || newLabel != nil {
            guard rename(target, newLabel) else { return }
        }
        dismiss()
    }
}

private struct NewRuleSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissPanel) private var dismiss
    let project: Project
    let created: (String) -> Void
    @State private var name = ""

    var body: some View {
        let path = ProjectDocs.newPath(kind: .context, name: name)
        VStack(alignment: .leading, spacing: 12) {
            Text("New Context Rule").font(WindowMetrics.heading)
            TextField("style, testing…", text: $name)
                .textFieldStyle(WindowFieldStyle())
                .onSubmit { if let path { create(path) } }
            Text(path.map { "File: \($0)" } ?? " ").font(.caption.monospaced()).foregroundStyle(.secondary)
            Text("Claude Code loads .claude/rules/*.md automatically.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create") { if let path { create(path) } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(path == nil)
            }
        }
        .padding(WindowMetrics.sheetInset)
        .frame(width: 440)
    }

    private func create(_ path: String) {
        guard let url = ProjectDocs.url(path, root: project.url) else { return }
        do {
            if !FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try "# \(url.deletingPathExtension().lastPathComponent)\n\n".write(to: url, atomically: true, encoding: .utf8)
            }
            created(path)
            dismiss()
        } catch {
            model.errorMessage = error.localizedDescription
        }
    }
}

private struct DocsAgentSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissPanel) private var dismiss
    let project: Project
    let request: DocsAgentRequest
    let pageTitle: String?
    @State private var instruction = ""
    @State private var agentID = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(request.fragment == nil ? "Agent: Documentation Page" : "Agent: Page Fragment").font(WindowMetrics.heading)
            if let page = request.page {
                Label { Text(pageTitle.map { "\($0) — \(page)" } ?? page).lineLimit(1).truncationMode(.middle) } icon: {
                    Image(systemName: "doc.text")
                }
                .font(.callout).foregroundStyle(.secondary)
            }
            if let fragment = request.fragment {
                VStack(alignment: .leading, spacing: 4) {
                    Text(fragment.firstLine == fragment.lastLine ? "Line \(fragment.firstLine)" : "Lines \(fragment.firstLine)–\(fragment.lastLine)")
                        .font(.caption).foregroundStyle(.secondary)
                    ScrollView {
                        Text(fragment.text).font(.caption.monospaced()).frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(maxHeight: 110)
                    .padding(8)
                    .background(ArtelTheme.hover)
                }
            }
            Text("What should it do?").font(.callout.weight(.medium))
            TextEditor(text: $instruction)
                .font(.body)
                .frame(minHeight: 90)
                .windowEditor()
            if model.enabledAgents(for: project.id).count > 1 {
                WindowPicker(title: "Agent", selection: $agentID, options: model.enabledAgents(for: project.id).map {
                    .init(value: $0.agentID, title: $0.displayName)
                }, showsLabel: true)
            }
            Text("The session starts in the project folder (not in a worktree) and appears in Workspace. Unsaved page changes are saved before launch.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Launch") { start() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(WindowButtonStyle(prominent: true))
                    .disabled(instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !model.isReady)
                    .help("Launch the agent (⌘⏎)")
            }
        }
        .padding(WindowMetrics.sheetInset)
        .frame(width: 520)
        .onAppear { agentID = model.suggestedAgentID }
    }

    private func start() {
        model.startDocsAgent(request, instruction: instruction, agentID: agentID)
        dismiss()
    }
}

extension ProjectDoc.Kind: Identifiable {
    public var id: String { rawValue }
}
