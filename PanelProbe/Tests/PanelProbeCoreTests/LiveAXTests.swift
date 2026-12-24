import Foundation
import PanelProbeCore

@MainActor
enum LiveAXTests {
    static let tests: [TestCase] = [
        ("decode PanelHost status", decodePanelHostStatus),
        ("reject incomplete PanelHost status", rejectIncompletePanelHostStatus),
        ("map missing AX string to unavailable", mapMissingAXString),
        ("reject malformed AX string", rejectMalformedAXString),
        ("reject truncated live snapshot", rejectTruncatedLiveSnapshot),
        ("share traversal budget across roots", shareTraversalBudgetAcrossRoots)
    ]

    static func decodePanelHostStatus() throws {
        let data = Data("""
        {
          "schemaVersion": 1,
          "hostInstanceID": "host-test",
          "processIdentifier": 99,
          "generation": 3,
          "panelNonce": "nonce-test",
          "writeSequence": 4,
          "updatedAtUptime": 123.5,
          "state": "open",
          "directoryPath": "/tmp/probe target",
          "selectedPaths": []
        }
        """.utf8)

        let status = try JSONDecoder().decode(PanelHostStatus.self, from: data)

        try expectEqual(status.generation, 3, "generation")
        try expectEqual(status.state, "open", "state")
        try expectEqual(status.directoryPath, "/tmp/probe target", "directory path")
        try expect(status.selectedPaths.isEmpty, "no selected files")
    }

    static func rejectIncompletePanelHostStatus() throws {
        let data = Data("""
        {"generation": 3, "state": "open", "directoryPath": null}
        """.utf8)
        do {
            _ = try JSONDecoder().decode(PanelHostStatus.self, from: data)
            throw TestFailure(description: "missing selectedPaths must not decode")
        } catch is DecodingError {
            // Expected malformed fixture rejection.
        }
    }

    static func mapMissingAXString() throws {
        try expect(try LiveAXDecoder.optionalString(nil) == nil, "nil AX value should be unavailable")
        try expect(try LiveAXDecoder.optionalString(NSNull()) == nil, "AX null should be unavailable")
        try expectEqual(try LiveAXDecoder.optionalString("AXWindow"), "AXWindow", "AX string")
    }

    static func rejectMalformedAXString() throws {
        do {
            _ = try LiveAXDecoder.optionalString(NSNumber(value: 42))
            throw TestFailure(description: "numeric AX value must not become a role string")
        } catch is AXSnapshotError {
            // Expected malformed attribute rejection.
        }
    }

    static func rejectTruncatedLiveSnapshot() throws {
        let panel = AXNodeSnapshot(
            id: "panel-1", role: "AXWindow", subrole: "AXStandardWindow",
            identifier: "open-panel", title: nil,
            children: [PanelClassifierTests.actionGroup()]
        )
        let snapshot = PanelSnapshot(
            processIdentifier: 42,
            generation: 1,
            windows: [panel],
            isTruncated: true,
            visitedNodeCount: SnapshotBudget.default.maximumNodes
        )

        let evidence = PanelClassifier.classify(snapshot)

        try expect(!evidence.canNavigate, "truncated live data must not authorize navigation")
        try expect(evidence.isTruncated, "live truncation must remain visible in evidence")
    }

    static func shareTraversalBudgetAcrossRoots() throws {
        var tracker = SnapshotTraversalTracker(maximumNodes: 3)
        var rootsVisited = 0
        for _ in 0..<2 {
            for _ in 0..<3 where tracker.visitNode() {
                rootsVisited += 1
            }
        }
        try expectEqual(rootsVisited, 3, "two roots share one global node budget")
        try expectEqual(tracker.visitedNodeCount, 3, "live snapshot visited count")
        try expect(tracker.isTruncated, "budget exhaustion is recorded")
    }
}
