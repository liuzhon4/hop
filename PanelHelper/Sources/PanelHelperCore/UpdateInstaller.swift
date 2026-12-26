import Foundation

public enum InstallObstacle: Equatable, Sendable {
    case translocated
    case notWritable(String)

    public var message: String {
        switch self {
        case .translocated:
            return "轻跳正从 App Translocation 运行（例如直接从“下载”打开）。请先把 轻跳.app 移到“应用程序”文件夹，再重新打开后更新。"
        case .notWritable(let path):
            return "无法自动替换：轻跳所在位置不可写（\(path)）。请把 轻跳.app 移到“应用程序”文件夹，或在 Finder 中手动替换。"
        }
    }
}

public enum InstallObstacleDetector {
    public static func detect(
        appURL: URL,
        isWritable: (URL) -> Bool,
        isReadOnlyVolume: (URL) -> Bool
    ) -> InstallObstacle? {
        if appURL.path.contains("/AppTranslocation/") {
            return .translocated
        }
        let parent = appURL.deletingLastPathComponent()
        if isReadOnlyVolume(parent) || !isWritable(parent) {
            return .notWritable(parent.path)
        }
        return nil
    }
}

public enum ShellQuote {
    public static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

public struct InstallPlan: Equatable, Sendable {
    public let appURL: URL
    public let stagingDirectory: URL
    public let stagedAppURL: URL
    public let backupURL: URL
    public let scriptURL: URL
    public let parentPID: Int32

    private init(
        appURL: URL,
        stagingDirectory: URL,
        stagedAppURL: URL,
        backupURL: URL,
        scriptURL: URL,
        parentPID: Int32
    ) {
        self.appURL = appURL
        self.stagingDirectory = stagingDirectory
        self.stagedAppURL = stagedAppURL
        self.backupURL = backupURL
        self.scriptURL = scriptURL
        self.parentPID = parentPID
    }

    public static func make(appURL: URL, parentPID: Int32, uuid: UUID = UUID()) -> InstallPlan {
        let parent = appURL.deletingLastPathComponent()
        let token = uuid.uuidString.lowercased()
        let staging = parent.appendingPathComponent(".hop-update-\(token)", isDirectory: true)
        return InstallPlan(
            appURL: appURL,
            stagingDirectory: staging,
            stagedAppURL: staging.appendingPathComponent("轻跳.app", isDirectory: true),
            backupURL: parent.appendingPathComponent(".hop-update-backup-\(token).app", isDirectory: true),
            scriptURL: staging.appendingPathComponent("install.sh"),
            parentPID: parentPID
        )
    }

    public func withStagedAppURL(_ url: URL) -> InstallPlan {
        InstallPlan(
            appURL: appURL,
            stagingDirectory: stagingDirectory,
            stagedAppURL: url,
            backupURL: backupURL,
            scriptURL: scriptURL,
            parentPID: parentPID
        )
    }

    public static func script(for plan: InstallPlan) -> String {
        """
        #!/bin/sh
        # args: parentPID app stagedApp backup stagingDir
        OPEN_CMD="${HOP_OPEN_CMD:-/usr/bin/open}"
        MAX_TICKS="${HOP_WAIT_TICKS:-300}"
        pid="$1"
        app="$2"
        staged="$3"
        backup="$4"
        staging="$5"
        i=0
        while kill -0 "$pid" 2>/dev/null; do
          i=$((i+1))
          [ "$i" -gt "$MAX_TICKS" ] && exit 1
          sleep 0.1
        done
        rm -rf "$backup"
        mv "$app" "$backup" || exit 1
        if mv "$staged" "$app"; then
          xattr -dr com.apple.quarantine "$app" >/dev/null 2>&1 || true
          "$OPEN_CMD" -n "$app"
          rm -rf "$backup" "$staging" >/dev/null 2>&1 || true
        else
          mv "$backup" "$app" >/dev/null 2>&1 || true
          "$OPEN_CMD" -n "$app" >/dev/null 2>&1 || true
          rm -rf "$staging" >/dev/null 2>&1 || true
          exit 1
        fi

        """
    }
}
