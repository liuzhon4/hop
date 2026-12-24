import ApplicationServices
import Foundation
@testable import PanelProbeCore

@MainActor
enum AXReadClientTests {
    static let tests: [TestCase] = [
        ("resolve one native open panel", resolveOneOpenPanel),
        ("reject multiple open panels", rejectMultipleOpenPanels),
        ("reject ordinary window", rejectOrdinaryWindow),
        ("resolve unique go-to sheet", resolveUniqueGoToSheet),
        ("reject multiple go-to sheets", rejectMultipleGoToSheets),
        ("reject wrong sheet identifier", rejectWrongSheetIdentifier),
        ("reject multiple path fields", rejectMultiplePathFields),
        ("resolve oracle nonce", resolveOracleNonce),
        ("resolve message nonce fallback", resolveMessageNonceFallback),
        ("reject wrong message prefix", rejectWrongMessagePrefix),
        ("reject missing or duplicate nonce", rejectInvalidNonce),
        ("enforce bounded resolver traversal", enforceBoundedTraversal),
        ("reject truncated sheet field and nonce", rejectTruncatedSheetFieldNonce),
        ("reject disabled message fallback", rejectDisabledMessageFallback),
        ("reject duplicate message nonce", rejectDuplicateMessageNonce),
        ("validate focused sheet ownership", validateFocusedSheetOwnership),
        ("include attached window sheets as top-level candidates", includeAttachedWindowSheets)
    ]

    static func resolveOneOpenPanel() throws {
        let panel = nativePanel(id: "panel-1")
        let resolved = try AXCandidateResolver.singleOpenPanel([panel])
        try expectEqual(resolved.id, "panel-1", "unique panel")
    }

    static func rejectMultipleOpenPanels() throws {
        do {
            _ = try AXCandidateResolver.singleOpenPanel([
                nativePanel(id: "panel-1"), nativePanel(id: "panel-2")
            ])
            throw TestFailure(description: "two panels must be ambiguous")
        } catch is AXReadError {}
    }

    static func rejectOrdinaryWindow() throws {
        let window = AXReadNode(id: "window", role: "AXWindow", title: "Open Questions")
        do {
            _ = try AXCandidateResolver.singleOpenPanel([window])
            throw TestFailure(description: "ordinary window must not resolve")
        } catch is AXReadError {}
    }

    static func resolveUniqueGoToSheet() throws {
        let root = AXReadNode(children: [goToSheet(id: "sheet-1")])
        let resolved = try AXCandidateResolver.singleGoToSheet(root)
        try expectEqual(resolved.id, "sheet-1", "unique go-to sheet")
    }

    static func rejectMultipleGoToSheets() throws {
        let root = AXReadNode(children: [goToSheet(id: "sheet-1"), goToSheet(id: "sheet-2")])
        do {
            _ = try AXCandidateResolver.singleGoToSheet(root)
            throw TestFailure(description: "multiple go-to sheets must fail")
        } catch is AXReadError {}
    }

    static func rejectWrongSheetIdentifier() throws {
        let root = AXReadNode(children: [
            AXReadNode(id: "other", role: "AXSheet", identifier: "OtherSheet")
        ])
        do {
            _ = try AXCandidateResolver.singleGoToSheet(root)
            throw TestFailure(description: "wrong sheet identifier must fail")
        } catch is AXReadError {}
    }

    static func rejectMultiplePathFields() throws {
        let root = AXReadNode(children: [
            goToSheet(id: "sheet-1"),
            AXReadNode(id: "field-2", role: "AXTextField", identifier: "PathTextField")
        ])
        do {
            _ = try AXCandidateResolver.singlePathField(root)
            throw TestFailure(description: "multiple path fields must fail")
        } catch is AXReadError {}
    }

    static func resolveOracleNonce() throws {
        let root = AXReadNode(children: [
            AXReadNode(id: "nonce", identifier: "PanelHostOracleNonce", value: "nonce-1")
        ])
        try expectEqual(try AXCandidateResolver.oracleNonce(root), "nonce-1", "nonce value")
    }

    static func resolveMessageNonceFallback() throws {
        let root = AXReadNode(children: [
            AXReadNode(id: "message", role: "AXStaticText", identifier: "_messageTextField", value: "PanelHostOracleNonce: nonce-message")
        ])
        try expectEqual(try AXCandidateResolver.oracleNonce(root), "nonce-message", "message nonce fallback")
    }

    static func rejectWrongMessagePrefix() throws {
        let root = AXReadNode(children: [
            AXReadNode(id: "message", role: "AXStaticText", identifier: "_messageTextField", value: "Untrusted: nonce-message")
        ])
        do {
            _ = try AXCandidateResolver.oracleNonce(root)
            throw TestFailure(description: "wrong message prefix must fail")
        } catch is AXReadError {}
    }

    static func rejectInvalidNonce() throws {
        for root in [
            AXReadNode(children: []),
            AXReadNode(children: [
                AXReadNode(id: "n1", identifier: "PanelHostOracleNonce", value: "a"),
                AXReadNode(id: "n2", identifier: "PanelHostOracleNonce", value: "b")
            ])
        ] {
            do {
                _ = try AXCandidateResolver.oracleNonce(root)
                throw TestFailure(description: "missing or duplicate nonce must fail")
            } catch is AXReadError {}
        }
    }

    static func enforceBoundedTraversal() throws {
        var branch = actionGroup()
        for index in 0..<9 {
            branch = AXReadNode(id: "group-\(index)", role: "AXGroup", children: [branch])
        }
        let panel = AXReadNode(
            id: "deep", role: "AXWindow", identifier: "open-panel", children: [branch]
        )
        do {
            _ = try AXCandidateResolver.singleOpenPanel([panel])
            throw TestFailure(description: "deep controls cannot authorize panel")
        } catch is AXReadError {}
    }

    static func rejectTruncatedSheetFieldNonce() throws {
        var deepChildren = [goToSheet(id: "sheet-1"), goToSheet(id: "sheet-2")]
        for index in 0..<8 {
            deepChildren = [AXReadNode(id: "group-\(index)", role: "AXGroup", children: deepChildren)]
        }
        do {
            _ = try AXCandidateResolver.singleGoToSheet(AXReadNode(children: deepChildren))
            throw TestFailure(description: "candidates beyond budget must fail closed")
        } catch is AXReadError {}
    }

    static func rejectDisabledMessageFallback() throws {
        let root = AXReadNode(children: [
            AXReadNode(id: "message", identifier: "_messageTextField", value: "PanelHostOracleNonce: nonce-message")
        ])
        do {
            _ = try AXCandidateResolver.oracleNonce(root, allowsMessageFallback: false)
            throw TestFailure(description: "disabled message fallback must fail")
        } catch is AXReadError {}
    }

    static func rejectDuplicateMessageNonce() throws {
        let root = AXReadNode(children: [
            AXReadNode(id: "m1", identifier: "_messageTextField", value: "PanelHostOracleNonce: a"),
            AXReadNode(id: "m2", identifier: "_messageTextField", value: "PanelHostOracleNonce: b")
        ])
        do {
            _ = try AXCandidateResolver.oracleNonce(root)
            throw TestFailure(description: "duplicate message nonce must fail")
        } catch is AXReadError {}
    }

    static func validateFocusedSheetOwnership() throws {
        let panel = AXElementIdentity(element: AXUIElementCreateApplication(1))
        let sheet = AXElementIdentity(element: AXUIElementCreateApplication(2))
        let parent = AXElementIdentity(element: AXUIElementCreateApplication(3))
        try expect(AXSheetOwnership.belongs(candidate: sheet, panel: panel, ancestors: [sheet, parent, panel]), "owned sheet ancestor chain")
        let other = AXElementIdentity(element: AXUIElementCreateApplication(4))
        try expect(!AXSheetOwnership.belongs(candidate: sheet, panel: other, ancestors: [sheet, parent, panel]), "unrelated sheet owner")
    }

    static func includeAttachedWindowSheets() throws {
        let window = AXElementIdentity(element: AXUIElementCreateApplication(1))
        let panelSheet = AXElementIdentity(element: AXUIElementCreateApplication(2))
        let goToSheet = AXElementIdentity(element: AXUIElementCreateApplication(3))
        let candidates = AXReadClient.topLevelIdentities(
            windows: [window],
            focusedWindow: goToSheet,
            attachedSheets: { _ in [panelSheet] }
        )
        try expect(candidates.contains(panelSheet), "attached panel sheet remains a top-level candidate")
        try expect(candidates.contains(window), "host window remains a candidate")
        try expect(candidates.contains(goToSheet), "focused sheet remains a candidate")
        let deduped = AXReadClient.topLevelIdentities(
            windows: [window],
            focusedWindow: panelSheet,
            attachedSheets: { _ in [panelSheet] }
        )
        try expectEqual(deduped.count, 2, "focused attached sheet is deduplicated")
    }

    static func nativePanel(id: String) -> AXReadNode {
        AXReadNode(
            id: id, role: "AXWindow", subrole: "AXStandardWindow",
            identifier: "open-panel", children: [actionGroup()]
        )
    }

    static func actionGroup() -> AXReadNode {
        AXReadNode(role: "AXSplitGroup", children: [
            AXReadNode(id: "cancel", role: "AXButton", identifier: "CancelButton", title: "Cancel"),
            AXReadNode(id: "open", role: "AXButton", identifier: "OKButton", title: "Open")
        ])
    }

    static func goToSheet(id: String) -> AXReadNode {
        AXReadNode(
            id: id, role: "AXSheet", identifier: "GoToWindow",
            children: [AXReadNode(id: "field", role: "AXTextField", identifier: "PathTextField")]
        )
    }
}
