import Foundation
import Testing
@testable import ArtelCore

@Suite struct PaneLayoutTests {
    let screen = PaneRect(x: 0, y: 0, width: 1000, height: 600)

    @Test func insertsNextToTheTargetAlongTheAxis() {
        var layout = PaneLayout.pane("a")
        layout = layout.inserting("b", nextTo: "a", axis: .horizontal)
        #expect(layout == .split(.horizontal, ratio: 0.5, .pane("a"), .pane("b")))
        layout = layout.inserting("c", nextTo: "b", axis: .vertical)
        #expect(layout == .split(.horizontal, ratio: 0.5, .pane("a"), .split(.vertical, ratio: 0.5, .pane("b"), .pane("c"))))
        #expect(layout.paneIDs == ["a", "b", "c"])

        let whole = layout.inserting("d", nextTo: "nope", axis: .vertical)
        #expect(whole == .split(.vertical, ratio: 0.5, layout, .pane("d")))
    }

    @Test func removingLetsTheSiblingTakeTheSplit() {
        let layout = PaneLayout.split(.horizontal, ratio: 0.3, .pane("a"),
                                      .split(.vertical, ratio: 0.7, .pane("b"), .pane("c")))
        #expect(layout.removing("b") == .split(.horizontal, ratio: 0.3, .pane("a"), .pane("c")))
        #expect(layout.removing("a") == .split(.vertical, ratio: 0.7, .pane("b"), .pane("c")))
        #expect(PaneLayout.pane("a").removing("a") == nil)
        #expect(layout.removing("x") == layout)
    }

    @Test func framesSplitTheRoomMinusTheGap() {
        let layout = PaneLayout.split(.horizontal, ratio: 0.5, .pane("a"),
                                      .split(.vertical, ratio: 0.25, .pane("b"), .pane("c")))
        let frames = layout.frames(in: screen, gap: 10)
        #expect(frames["a"] == PaneRect(x: 0, y: 0, width: 495, height: 600))
        #expect(frames["b"] == PaneRect(x: 505, y: 0, width: 495, height: 148))
        #expect(frames["c"] == PaneRect(x: 505, y: 158, width: 495, height: 442))

        let dividers = layout.dividers(in: screen, gap: 10)
        #expect(dividers.map(\.path) == [[], [1]])
        #expect(dividers[0].rect == PaneRect(x: 495, y: 0, width: 10, height: 600))
        #expect(dividers[1].axis == .vertical)
        #expect(dividers[1].container == PaneRect(x: 505, y: 0, width: 495, height: 600))
    }

    @Test func dragTurnsIntoAClampedRatio() {
        let container = PaneRect(x: 100, y: 0, width: 1010, height: 600)
        #expect(PaneLayout.ratio(for: 605, in: container, axis: .horizontal, gap: 10, minimum: 100) == 0.5)
        #expect(PaneLayout.ratio(for: 0, in: container, axis: .horizontal, gap: 10, minimum: 100) == 0.1)
        #expect(PaneLayout.ratio(for: 5000, in: container, axis: .horizontal, gap: 10, minimum: 100) == 0.9)

        let layout = PaneLayout.split(.horizontal, ratio: 0.5, .pane("a"),
                                      .split(.vertical, ratio: 0.5, .pane("b"), .pane("c")))
        #expect(layout.settingRatio(0.2, at: [1]) == .split(.horizontal, ratio: 0.5, .pane("a"),
                                                             .split(.vertical, ratio: 0.2, .pane("b"), .pane("c"))))
        #expect(layout.settingRatio(0, at: []) == .split(.horizontal, ratio: PaneLayout.minRatio, .pane("a"),
                                                         .split(.vertical, ratio: 0.5, .pane("b"), .pane("c"))))
        #expect(layout.settingRatio(0.2, at: [0]) == layout)
    }

    @Test func navigatesToTheNeighbourAcrossTheEdge() {
        let layout = PaneLayout.split(.horizontal, ratio: 0.5, .pane("a"),
                                      .split(.vertical, ratio: 0.5, .pane("b"), .pane("c")))
        #expect(layout.neighbor(of: "a", .right, in: screen) != nil)
        #expect(layout.neighbor(of: "b", .left, in: screen) == "a")
        #expect(layout.neighbor(of: "c", .left, in: screen) == "a")
        #expect(layout.neighbor(of: "b", .down, in: screen) == "c")
        #expect(layout.neighbor(of: "c", .up, in: screen) == "b")
        #expect(layout.neighbor(of: "a", .left, in: screen) == nil)
        #expect(layout.neighbor(of: "a", .up, in: screen) == nil)
    }

    @Test func gridOfOldTabs() {
        #expect(PaneLayout.grid([]) == nil)
        #expect(PaneLayout.grid(["a"]) == .pane("a"))
        let three = PaneLayout.grid(["a", "b", "c"])!
        let frames = three.frames(in: PaneRect(x: 0, y: 0, width: 900, height: 600))
        #expect(frames.values.allSatisfy { $0.width == 300 && $0.height == 600 })
        #expect(three.paneIDs == ["a", "b", "c"])

        let five = PaneLayout.grid(["a", "b", "c", "d", "e"])!
        let f = five.frames(in: PaneRect(x: 0, y: 0, width: 900, height: 600))
        #expect(f["a"]?.width == 300 && f["a"]?.height == 300)
        #expect(f["d"]?.y == 300 && f["d"]?.width == 450)
        #expect(five.paneIDs == ["a", "b", "c", "d", "e"])
    }

    @Test func reconcileDropsGonePanesAndAddsNewOnes() {
        let layout = PaneLayout.split(.horizontal, ratio: 0.5, .pane("a"), .pane("b"))
        #expect(PaneLayout.reconciled(layout, with: ["a", "b"]) == layout)
        #expect(PaneLayout.reconciled(layout, with: ["b"]) == .pane("b"))
        #expect(PaneLayout.reconciled(layout, with: []) == nil)
        #expect(PaneLayout.reconciled(nil, with: ["x"]) == .pane("x"))

        let grown = PaneLayout.reconciled(layout, with: ["a", "b", "c"])!
        #expect(Set(grown.paneIDs) == ["a", "b", "c"])
        #expect(grown == .split(.horizontal, ratio: 0.5, .split(.vertical, ratio: 0.5, .pane("a"), .pane("c")), .pane("b")))

        let duplicated = PaneLayout.split(.horizontal, ratio: 0.5, .pane("a"), .pane("a"))
        #expect(PaneLayout.reconciled(duplicated, with: ["a"]) == .pane("a"))
    }

    @Test func autoAxisFollowsThePaneShape() {
        let layout = PaneLayout.pane("a")
        #expect(layout.autoAxis(for: "a", in: PaneRect(x: 0, y: 0, width: 1600, height: 900)) == .horizontal)
        #expect(layout.autoAxis(for: "a", in: PaneRect(x: 0, y: 0, width: 900, height: 900)) == .vertical)
        #expect(layout.autoAxis(for: nil, in: PaneRect(x: 0, y: 0, width: 2000, height: 900)) == .horizontal)
    }

    @Test func equalize() {
        let layout = PaneLayout.split(.horizontal, ratio: 0.2, .pane("a"),
                                      .split(.horizontal, ratio: 0.9, .pane("b"), .pane("c")))
        let even = layout.equalized
        let frames = even.frames(in: PaneRect(x: 0, y: 0, width: 900, height: 100))
        #expect(frames.values.allSatisfy { $0.width == 300 })
    }

    @Test func codableRoundTrip() throws {
        let layout = PaneLayout.split(.vertical, ratio: 0.25, .pane("a"),
                                      .split(.horizontal, ratio: 0.5, .pane("b"), .pane("c")))
        let data = try JSONEncoder().encode(layout)
        #expect(try JSONDecoder().decode(PaneLayout.self, from: data) == layout)
        let odd = #"{"axis":"horizontal","ratio":7,"first":{"pane":"a"},"second":{"pane":"b"}}"#
        #expect(try JSONDecoder().decode(PaneLayout.self, from: Data(odd.utf8))
                == .split(.horizontal, ratio: PaneLayout.maxRatio, .pane("a"), .pane("b")))
    }
}

@Suite struct TerminalPanelTests {
    let split = PaneLayout.split(.horizontal, ratio: 0.4, .pane("one"), .pane("two"))
    let screen = PaneRect(x: 0, y: 0, width: 1600, height: 900)
    let shell = SessionRecord(id: "shell", name: "Terminal", projectID: UUID(), cwd: "/tmp",
                              model: nil, permissionMode: "", kind: .terminal)

    @Test func quickTerminalSplitsOnlyTheFocusedPaneAndCanBeSplitAgain() {
        var tab = WorkspaceTab(title: "Work", layout: split)
        tab.insertPane(shell.id, nextTo: "two", axis: nil, in: screen)
        let expected = PaneLayout.split(.horizontal, ratio: 0.4, .pane("one"),
                                        .split(.vertical, ratio: 0.5, .pane("two"), .pane("shell")))
        #expect(tab.visibleLayout == expected)
        tab.terminalPanel = TerminalPanel(sessionID: shell.id)
        #expect(tab.visibleLayout == expected)
        #expect(tab.visibleLayout?.neighbor(of: "two", .down, in: screen) == shell.id)

        tab.insertPane("next", nextTo: shell.id, axis: nil, in: screen)
        #expect(tab.visibleLayout == expected.inserting("next", nextTo: shell.id, axis: .horizontal))
        tab.terminalPanel?.hidden = true
        #expect(tab.visibleLayout == split.inserting("next", nextTo: "two", axis: .vertical))
        tab.removePane(shell.id)
        #expect(tab.terminalPanel == nil)
        #expect(tab.layout == split.inserting("next", nextTo: "two", axis: .vertical))
    }

    @Test func widePaneSplitsRightAndExplicitDirectionWins() {
        var tab = WorkspaceTab(title: "Work")
        tab.insertPane("one", nextTo: nil, axis: nil, in: screen)
        tab.insertPane("two", nextTo: "one", axis: .vertical, in: screen)
        tab.insertPane(shell.id, nextTo: "one", axis: nil, in: screen)
        #expect(tab.visibleLayout == .split(.vertical, ratio: 0.5,
            .split(.horizontal, ratio: 0.5, .pane("one"), .pane("shell")), .pane("two")))
    }

    @Test func nestedSplitKeepsItsSizeThroughHideResizeAndRestore() throws {
        var tab = WorkspaceTab(title: "Work", layout: split)
        tab.insertPane(shell.id, nextTo: "two", axis: nil, in: screen)
        tab.terminalPanel = TerminalPanel(sessionID: shell.id)
        tab.resizeSplit(0.65, at: [1])
        tab.terminalPanel?.hidden = true
        #expect(tab.visibleLayout == split)
        tab.resizeSplit(0.42, at: [])
        let saved = try JSONEncoder().encode(tab)
        var restored = try JSONDecoder().decode(WorkspaceTab.self, from: saved)
        #expect(restored.visibleLayout == split.settingRatio(0.42, at: []))
        restored.terminalPanel?.hidden = false
        #expect(restored.visibleLayout == .split(.horizontal, ratio: 0.42, .pane("one"),
            .split(.vertical, ratio: 0.65, .pane("two"), .pane("shell"))))
    }

    @Test func hiddenTerminalDoesNotAffectAutoAxisOrVisibleDividers() {
        var tab = WorkspaceTab(title: "Work", layout: .pane("one"))
        tab.insertPane(shell.id, nextTo: "one", axis: nil, in: screen)
        tab.terminalPanel = TerminalPanel(sessionID: shell.id)
        tab.terminalPanel?.hidden = true
        tab.insertPane("two", nextTo: "one", axis: nil, in: screen)
        tab.resizeSplit(0.4, at: [])
        #expect(tab.visibleLayout == split)
        tab.equalizePanes()
        #expect(tab.visibleLayout == split.equalized)
        tab.terminalPanel?.hidden = false
        #expect(tab.layout == .split(.horizontal, ratio: 0.5, split.equalized, .pane(shell.id)))
    }

    @Test func oldFullWidthTerminalRejoinsTheTreeExactlyOnce() throws {
        let saved = """
        {"id":"\(UUID())","title":"Work","layout":{"axis":"horizontal","ratio":0.4,
         "first":{"pane":"one"},"second":{"pane":"two"}},
         "terminalPanel":{"sessionID":"shell","hidden":false,"mainRatio":0.75}}
        """
        var tab = try JSONDecoder().decode(WorkspaceTab.self, from: Data(saved.utf8))
        let agents = ["one", "two"].map {
            SessionRecord(id: $0, name: $0, projectID: shell.projectID, cwd: "/tmp", model: nil, permissionMode: "")
        }
        tab.reconcilePanes(with: agents + [shell])
        #expect(tab.visibleLayout == split.inserting(shell.id, nextTo: "two", axis: .vertical))
        tab.terminalPanel?.hidden = true
        tab.reconcilePanes(with: agents + [shell])
        #expect(tab.visibleLayout == split)
        #expect(tab.layout?.paneIDs == ["one", "two", shell.id])
    }

    @Test func existingTerminalStaysInPlaceAndInvalidPanelReferencesAreCleared() {
        var tab = WorkspaceTab(title: "Local", layout: .pane(shell.id))
        tab.reconcilePanes(with: [shell])
        #expect(tab.terminalPanel == nil)
        #expect(tab.layout == .pane(shell.id))
        tab.terminalPanel = TerminalPanel(sessionID: shell.id)
        tab.reconcilePanes(with: [shell])
        #expect(tab.layout == .pane(shell.id))
        #expect(tab.visibleLayout?.paneIDs == [shell.id])
        tab.terminalPanel?.hidden = true
        #expect(tab.visibleLayout == nil)
        var agent = shell
        agent.kind = .agent
        tab.reconcilePanes(with: [agent])
        #expect(tab.terminalPanel == nil)
        #expect(tab.layout == .pane(agent.id))
        tab.terminalPanel = TerminalPanel(sessionID: "missing")
        tab.reconcilePanes(with: [agent])
        #expect(tab.terminalPanel == nil)
    }

    @Test func closingOrMovingAPanelDoesNotChangeTheMainTree() {
        var tab = WorkspaceTab(title: "Local", layout: split)
        tab.insertPane(shell.id, nextTo: "one", axis: .horizontal, in: screen)
        tab.terminalPanel = TerminalPanel(sessionID: shell.id)
        tab.terminalPanel?.hidden = true
        tab.removePane(shell.id)
        #expect(tab.visibleLayout == split)
        #expect(tab.terminalPanel == nil)
    }
}
