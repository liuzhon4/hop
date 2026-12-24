import Foundation

public enum PanelHostStatusLocation {
    public static func makeDefault() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AllenPanelHost-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700]
        )
        return directory.appendingPathComponent("status.json")
    }
}
