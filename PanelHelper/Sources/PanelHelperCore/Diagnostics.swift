import Foundation

public enum LogRedactor {
    public static func path(
        _ path: String,
        detailed: Bool,
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> String {
        if detailed { return path }
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        let relative = standardized.hasPrefix(homeDirectory)
            ? "~" + String(standardized.dropFirst(homeDirectory.count))
            : standardized
        let components = relative.split(separator: "/").map(String.init)
        guard let last = components.last else { return "…" }
        return components.count > 1 ? "…/\(last)" : last
    }
}

public final class DiagnosticLogger {
    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else if let env = ProcessInfo.processInfo.environment["PANEL_HELPER_LOG_FILE"], !env.isEmpty {
            self.fileURL = URL(fileURLWithPath: env)
        } else {
            self.fileURL = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Logs/PanelHelper/panel-helper.log")
        }
    }

    public func log(_ event: String, detail: String? = nil) {
        let formatter = ISO8601DateFormatter()
        var line = "\(formatter.string(from: Date())) \(event)"
        if let detail, !detail.isEmpty {
            line += " \(detail)"
        }
        line += "\n"
        let directory = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: fileURL, options: .atomic)
        }
    }
}
