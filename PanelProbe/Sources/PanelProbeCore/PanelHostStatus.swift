import Foundation

public struct GenerationToken: Codable, Hashable, Sendable {
    public let hostInstanceID: String
    public let processIdentifier: Int32
    public let generation: Int
    public let panelNonce: String

    public init(hostInstanceID: String, processIdentifier: Int32, generation: Int, panelNonce: String) {
        self.hostInstanceID = hostInstanceID
        self.processIdentifier = processIdentifier
        self.generation = generation
        self.panelNonce = panelNonce
    }
}

public struct PanelHostStatus: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var hostInstanceID: String
    public var processIdentifier: Int32
    public var generation: Int
    public var panelNonce: String
    public var writeSequence: UInt64
    public var updatedAtUptime: Double
    public var state: String
    public var directoryPath: String?
    public var selectedPaths: [String]

    public init(
        schemaVersion: Int,
        hostInstanceID: String,
        processIdentifier: Int32,
        generation: Int,
        panelNonce: String,
        writeSequence: UInt64,
        updatedAtUptime: Double,
        state: String,
        directoryPath: String?,
        selectedPaths: [String]
    ) {
        self.schemaVersion = schemaVersion
        self.hostInstanceID = hostInstanceID
        self.processIdentifier = processIdentifier
        self.generation = generation
        self.panelNonce = panelNonce
        self.writeSequence = writeSequence
        self.updatedAtUptime = updatedAtUptime
        self.state = state
        self.directoryPath = directoryPath
        self.selectedPaths = selectedPaths
    }
}
