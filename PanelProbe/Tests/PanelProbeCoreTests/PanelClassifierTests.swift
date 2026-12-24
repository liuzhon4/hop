import Darwin
import Foundation
import PanelProbeCore

typealias TestCase = (String, @MainActor () throws -> Void)

struct TestFailure: Error, CustomStringConvertible {
    let description: String
}

func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    if try !condition() { throw TestFailure(description: message) }
}

func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String) throws {
    if actual != expected {
        throw TestFailure(description: "\(message): got \(actual), expected \(expected)")
    }
}

@main
@MainActor
struct PanelClassifierTests {
    static func main() {
        LedgerTests.runChildIfRequested()
        ExperimentAuthorizationTests.runChildIfRequested()
        var tests: [TestCase] = [
            ("accept native open window", acceptNativeOpenWindow),
            ("reject identifier without structure", rejectIdentifierWithoutStructure),
            ("reject ordinary lookalike window", rejectOrdinaryLookalike),
            ("deduplicate focused alias", deduplicateFocusedAlias),
            ("reject save panel", rejectSavePanel),
            ("reject two distinct open panels", rejectTwoDistinctPanels),
            ("enforce depth budget", enforceDepthBudget),
            ("enforce node budget", enforceNodeBudget)
        ]
        tests.append(contentsOf: LiveAXTests.tests)
        tests.append(contentsOf: NavigatorTests.tests)
        tests.append(contentsOf: OracleStatusTests.tests)
        tests.append(contentsOf: LedgerTests.tests)
        tests.append(contentsOf: NavigationSessionTests.tests)
        tests.append(contentsOf: SystemNavigationDriverTests.tests)
        tests.append(contentsOf: AXReadClientTests.tests)
        tests.append(contentsOf: SystemNavigationDriverReadTests.tests)
        tests.append(contentsOf: NavigationAuditTests.tests)
        tests.append(contentsOf: ExperimentAuthorizationTests.tests)
        tests.append(contentsOf: GatedMutationTests.tests)
        tests.append(contentsOf: ExternalNavigationTests.tests)
        var failures = 0
        for (name, test) in tests {
            do {
                try test()
                print("PASS \(name)")
            } catch {
                failures += 1
                print("FAIL \(name): \(error)")
            }
        }
        if failures > 0 {
            print("\(failures) test(s) failed")
            exit(1)
        }
        print("\(tests.count) tests passed")
    }

    static func acceptNativeOpenWindow() throws {
        let panel = nativePanel(id: "panel-1", identifier: "open-panel")
        let snapshot = PanelSnapshot(processIdentifier: 42, generation: 1, windows: [panel])
        let evidence = PanelClassifier.classify(snapshot)
        try expectEqual(evidence.kind, .open, "native panel kind")
        try expectEqual(evidence.panelID, "panel-1", "native panel identity")
        try expect(evidence.canNavigate, "native panel should be actionable")
    }

    static func rejectIdentifierWithoutStructure() throws {
        let panel = AXNodeSnapshot(
            id: "panel-1", role: "AXWindow", subrole: "AXStandardWindow",
            identifier: "open-panel", title: nil, children: []
        )
        let evidence = PanelClassifier.classify(
            PanelSnapshot(processIdentifier: 42, generation: 1, windows: [panel])
        )
        try expect(evidence.kind == nil, "identifier alone must not classify a panel")
        try expect(!evidence.canNavigate, "identifier alone must not authorize navigation")
    }

    static func rejectOrdinaryLookalike() throws {
        let panel = nativePanel(id: "window-1", identifier: nil, title: "Open Questions")
        let evidence = PanelClassifier.classify(
            PanelSnapshot(processIdentifier: 42, generation: 1, windows: [panel])
        )
        try expect(evidence.kind == nil, "ordinary window must not classify as open panel")
        try expect(!evidence.canNavigate, "ordinary window must not authorize navigation")
    }

    static func deduplicateFocusedAlias() throws {
        let panel = nativePanel(id: "panel-1", identifier: "open-panel")
        let snapshot = PanelSnapshot(
            processIdentifier: 42, generation: 1,
            windows: [panel], focusedWindow: panel
        )
        let evidence = PanelClassifier.classify(snapshot)
        try expectEqual(evidence.kind, .open, "same panel alias kind")
        try expect(evidence.canNavigate, "same panel alias must not be ambiguous")
    }

    static func rejectSavePanel() throws {
        let panel = nativePanel(id: "panel-save", identifier: "save-panel")
        let evidence = PanelClassifier.classify(
            PanelSnapshot(processIdentifier: 42, generation: 1, windows: [panel])
        )
        try expect(evidence.kind == nil, "save panel is outside this probe")
        try expect(!evidence.canNavigate, "save panel must not authorize navigation")
    }

    static func rejectTwoDistinctPanels() throws {
        let first = nativePanel(id: "panel-1", identifier: "open-panel")
        let second = nativePanel(id: "panel-2", identifier: "open-panel")
        let evidence = PanelClassifier.classify(
            PanelSnapshot(processIdentifier: 42, generation: 1, windows: [first, second])
        )
        try expect(evidence.kind == nil, "two distinct panels are ambiguous")
        try expect(!evidence.canNavigate, "ambiguous panels must not authorize navigation")
    }

    static func enforceDepthBudget() throws {
        var branch = actionGroup()
        for _ in 0..<8 {
            branch = AXNodeSnapshot(
                id: UUID().uuidString, role: "AXGroup", subrole: nil,
                identifier: nil, title: nil, children: [branch]
            )
        }
        let panel = AXNodeSnapshot(
            id: "deep-panel", role: "AXWindow", subrole: "AXStandardWindow",
            identifier: "open-panel", title: nil, children: [branch]
        )
        let evidence = PanelClassifier.classify(
            PanelSnapshot(processIdentifier: 42, generation: 1, windows: [panel])
        )
        try expect(!evidence.canNavigate, "controls beyond the depth budget cannot authorize")
        try expect(evidence.isTruncated, "depth exhaustion must be visible")
    }

    static func enforceNodeBudget() throws {
        let noise = (0..<300).map { index in
            AXNodeSnapshot(
                id: "noise-\(index)", role: "AXStaticText", subrole: nil,
                identifier: nil, title: "row", children: []
            )
        }
        let panel = AXNodeSnapshot(
            id: "crowded-panel", role: "AXWindow", subrole: "AXStandardWindow",
            identifier: "open-panel", title: nil, children: noise + [actionGroup()]
        )
        let evidence = PanelClassifier.classify(
            PanelSnapshot(processIdentifier: 42, generation: 1, windows: [panel])
        )
        try expect(!evidence.canNavigate, "controls beyond the node budget cannot authorize")
        try expect(evidence.isTruncated, "node exhaustion must be visible")
        try expect(
            evidence.visitedNodeCount <= SnapshotBudget.default.maximumNodes,
            "structural search exceeded its node budget"
        )
    }

    static func nativePanel(id: String, identifier: String?, title: String? = nil) -> AXNodeSnapshot {
        AXNodeSnapshot(
            id: id, role: "AXWindow", subrole: "AXStandardWindow",
            identifier: identifier, title: title, children: [actionGroup()]
        )
    }

    static func actionGroup() -> AXNodeSnapshot {
        AXNodeSnapshot(
            id: UUID().uuidString, role: "AXSplitGroup", subrole: nil,
            identifier: nil, title: nil,
            children: [
                AXNodeSnapshot(
                    id: UUID().uuidString, role: "AXButton", subrole: nil,
                    identifier: "CancelButton", title: "Cancel", children: []
                ),
                AXNodeSnapshot(
                    id: UUID().uuidString, role: "AXButton", subrole: nil,
                    identifier: "OKButton", title: "Open", children: []
                )
            ]
        )
    }
}
