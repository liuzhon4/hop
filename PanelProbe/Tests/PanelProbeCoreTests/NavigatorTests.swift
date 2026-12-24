import Foundation
import PanelProbeCore

@MainActor
enum NavigatorTests {
    static let tests: [TestCase] = [
        ("reject wrong bundle", rejectWrongBundle),
        ("reject background target", rejectBackgroundTarget),
        ("reject invalid target directory", rejectInvalidTargetDirectory),
        ("reject secure input", rejectSecureInput),
        ("reject stale sheet generation", rejectStaleSheetGeneration),
        ("reject stale Go button sheet", rejectStaleGoButtonSheet),
        ("prevent second Go press", preventSecondGoPress),
        ("confirm path field directly", confirmPathFieldDirectly),
        ("reject unfocused path confirmation", rejectUnfocusedPathConfirmation),
        ("prevent second path confirmation", preventSecondPathConfirmation),
        ("succeed only with matching canonical oracle", succeedWithMatchingCanonicalOracle),
        ("reject unverified directory result", rejectUnverifiedDirectoryResult),
        ("reject success when a file was selected", rejectSuccessWithSelectedFile),
        ("abort on user interruption", abortOnUserInterruption)
    ]

    static func validContext() -> NavigationContext {
        NavigationContext(
            expectedBundleID: "com.liuzhon4.hop.panelhost",
            actualBundleID: "com.liuzhon4.hop.panelhost",
            isTrusted: true,
            isFrontmost: true,
            isSecureInput: false,
            targetExists: true,
            targetIsDirectory: true,
            panelGeneration: 7,
            currentGeneration: 7
        )
    }

    static func rejectWrongBundle() throws {
        var context = validContext()
        context.actualBundleID = "com.example.Other"
        var navigator = Navigator()
        try expect(try beginNavigation(navigator: &navigator, context: context) == nil, "wrong bundle must abort")
        try expectEqual(navigator.terminalState, .aborted, "wrong bundle terminal state")
    }

    static func rejectBackgroundTarget() throws {
        var context = validContext()
        context.isFrontmost = false
        var navigator = Navigator()
        try expect(try beginNavigation(navigator: &navigator, context: context) == nil, "background target must abort")
    }

    static func rejectInvalidTargetDirectory() throws {
        var context = validContext()
        context.targetExists = false
        var navigator = Navigator()
        try expect(try beginNavigation(navigator: &navigator, context: context) == nil, "missing target must abort")
    }

    static func rejectSecureInput() throws {
        var context = validContext()
        context.isSecureInput = true
        var navigator = Navigator()
        try expect(try beginNavigation(navigator: &navigator, context: context) == nil, "secure input must abort")
    }

    static func rejectStaleSheetGeneration() throws {
        var navigator = Navigator()
        _ = try beginNavigation(navigator: &navigator, context: validContext())
        let action = try navigator.goToSheetReady(panelGeneration: 6, sheetID: "sheet-1")
        try expect(action == nil, "stale sheet cannot produce a path write")
        try expectEqual(navigator.terminalState, .aborted, "stale sheet terminal state")
    }

    static func rejectStaleGoButtonSheet() throws {
        var navigator = Navigator()
        _ = try beginNavigation(navigator: &navigator, context: validContext())
        _ = try navigator.goToSheetReady(panelGeneration: 7, sheetID: "sheet-1")
        let action = try navigator.goButtonReady(panelGeneration: 7, sheetID: "sheet-2", buttonID: "go-1")
        try expect(action == nil, "stale Go sheet cannot produce a press")
    }

    static func preventSecondGoPress() throws {
        var navigator = Navigator()
        _ = try beginNavigation(navigator: &navigator, context: validContext())
        _ = try navigator.goToSheetReady(panelGeneration: 7, sheetID: "sheet-1")
        _ = try navigator.goButtonReady(panelGeneration: 7, sheetID: "sheet-1", buttonID: "go-1")
        let second = try navigator.goButtonReady(panelGeneration: 7, sheetID: "sheet-1", buttonID: "go-1")
        try expect(second == nil, "one generation cannot dispatch Go twice")
        try expectEqual(navigator.terminalState, .unverified, "duplicate confirmation remains unverified")
    }

    static func confirmPathFieldDirectly() throws {
        var navigator = Navigator()
        _ = try beginNavigation(navigator: &navigator, context: validContext())
        _ = try navigator.goToSheetReady(panelGeneration: 7, sheetID: "sheet-1")
        let action = try navigator.pathFieldReadyForConfirmation(
            panelGeneration: 7, sheetID: "sheet-1", fieldID: "field-1", fieldIsFocused: true
        )
        try expectEqual(action, .confirmPath(fieldID: "field-1"), "targeted path confirmation")
        try expectEqual(navigator.terminalState, .pending, "verification remains pending")
    }

    static func rejectUnfocusedPathConfirmation() throws {
        var navigator = Navigator()
        _ = try beginNavigation(navigator: &navigator, context: validContext())
        _ = try navigator.goToSheetReady(panelGeneration: 7, sheetID: "sheet-1")
        let action = try navigator.pathFieldReadyForConfirmation(
            panelGeneration: 7, sheetID: "sheet-1", fieldID: "field-1", fieldIsFocused: false
        )
        try expect(action == nil, "unfocused field cannot produce confirmation")
        try expectEqual(navigator.terminalState, .aborted, "unfocused field must abort")
    }

    static func preventSecondPathConfirmation() throws {
        var navigator = Navigator()
        _ = try beginNavigation(navigator: &navigator, context: validContext())
        _ = try navigator.goToSheetReady(panelGeneration: 7, sheetID: "sheet-1")
        _ = try navigator.pathFieldReadyForConfirmation(
            panelGeneration: 7, sheetID: "sheet-1", fieldID: "field-1", fieldIsFocused: true
        )
        let second = try navigator.pathFieldReadyForConfirmation(
            panelGeneration: 7, sheetID: "sheet-1", fieldID: "field-1", fieldIsFocused: true
        )
        try expect(second == nil, "path confirmation cannot be replayed")
        try expectEqual(navigator.terminalState, .unverified, "duplicate path confirmation is unverified")
    }

    static func succeedWithMatchingCanonicalOracle() throws {
        var navigator = Navigator()
        _ = try beginNavigation(navigator: &navigator, context: validContext())
        _ = try navigator.goToSheetReady(panelGeneration: 7, sheetID: "sheet-1")
        _ = try navigator.goButtonReady(panelGeneration: 7, sheetID: "sheet-1", buttonID: "go-1")
        navigator.verify(directoryPath: "/private/tmp", selectedPaths: [], expectedPath: "/tmp")
        try expectEqual(navigator.terminalState, .succeeded, "canonical directory match")
    }

    static func rejectUnverifiedDirectoryResult() throws {
        var navigator = Navigator()
        _ = try beginNavigation(navigator: &navigator, context: validContext())
        _ = try navigator.goToSheetReady(panelGeneration: 7, sheetID: "sheet-1")
        _ = try navigator.goButtonReady(panelGeneration: 7, sheetID: "sheet-1", buttonID: "go-1")
        navigator.verify(directoryPath: "/Users", selectedPaths: [], expectedPath: "/tmp")
        try expectEqual(navigator.terminalState, .unverified, "wrong directory cannot report success")
    }

    static func rejectSuccessWithSelectedFile() throws {
        var navigator = Navigator()
        _ = try beginNavigation(navigator: &navigator, context: validContext())
        _ = try navigator.goToSheetReady(panelGeneration: 7, sheetID: "sheet-1")
        _ = try navigator.goButtonReady(panelGeneration: 7, sheetID: "sheet-1", buttonID: "go-1")
        navigator.verify(directoryPath: "/tmp", selectedPaths: ["/tmp/file.txt"], expectedPath: "/tmp")
        try expectEqual(navigator.terminalState, .unverified, "selected file blocks success")
    }

    static func abortOnUserInterruption() throws {
        var navigator = Navigator()
        _ = try beginNavigation(navigator: &navigator, context: validContext())
        navigator.abort()
        let action = try navigator.goToSheetReady(panelGeneration: 7, sheetID: "sheet-1")
        try expect(action == nil, "interrupted navigation cannot write a path")
        try expectEqual(navigator.terminalState, .aborted, "user interruption terminal state")
    }

}

private func beginNavigation(navigator: inout Navigator, context: NavigationContext) throws -> NavigationMutation? {
    try navigator.begin(context: context, targetPath: "/tmp")
}
