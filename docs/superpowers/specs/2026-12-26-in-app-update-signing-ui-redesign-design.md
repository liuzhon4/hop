# 轻跳应用内更新、自签名证书与设置界面重做设计文档

- 日期：2026-12-26
- 状态：待确认（Proposed）
- 仓库：`hop`（基线 `main` @ `b2ea268`，v0.4.0）
- 相关文档：[v0.4.0 设置窗口设计](2026-12-26-settings-and-update-check-design.md)

## 1. 意图与原因

v0.4.0 的更新检查只弹提示并打开 GitHub release 页面，用户仍需在浏览器中下载（可能被 GitHub
要求登录）并手动把 `轻跳.app` 拖进“应用程序”；同时发布包为 ad-hoc 签名，每次替换新版后
macOS 27.3 都会把新版视为新 App，辅助功能授权失效，需要重新走一次首次配置。另外用户反馈当前
设置窗口“不好看”，要求整体改版。

本次目标：

1. **应用内直接下载并自动安装更新**：在设置窗口点“下载并安装更新”即可完成 下载 → 校验 →
   解压 → 校验新 App → 原子替换 → 自动重启，不再需要浏览器、GitHub 登录或手动替换 App。
2. **更新后不用重新授权**：发布签名从 ad-hoc 改为稳定的自签名证书，使 TCC 的 Designated
   Requirement 跨版本保持不变，自签名后各版本间更新保留辅助功能授权。
3. **重做设置窗口 UI**：改为原生 macOS 设置风格（侧边栏 + 分层卡片 + 图标化状态 + 步骤条 +
   更新进度卡），修复当前界面平淡、文字墙、层级弱的问题。

## 2. 目标 / 非目标 / 反目标

### 目标

- 更新栏提供“下载并安装更新”：应用内通过 GitHub Releases API 找到 `Hop-<version>.zip` 资产，
  用 `URLSession` 直接下载（显示进度，可取消），不经浏览器、不需要 GitHub 登录。
- 完整校验链：GitHub 资产 `sha256` digest（必检）+ Ed25519 分离签名 `<zip>.sig`（发布构建配置公钥后必检）
  + zip 路径安全检查 + 新 App 的 bundle ID / 版本 / 架构 / `codesign --verify --deep --strict` 校验。
- 原子安装与回滚：解压到已安装 App 同卷的临时目录；detached shell helper 等旧进程退出后把旧 App
  移为备份、移入新 App、重启；新 App 移入失败则恢复旧 App。任何失败都不破坏现有安装。
- 自动检查仍只做元数据请求；下载/安装必须由用户点击触发（“下载并安装更新”按钮或更新提醒的
  “下载并安装”）。自动检查关闭时无任何自动请求/下载。
- 自签名发布签名：新增 `Hop Release Signing` 自签名证书流程；发布构建的 DR 为
  `identifier "com.liuzhon4.hop" and certificate leaf = H"..."`，跨版本稳定；构建脚本支持并用
  校验强制发布包不是 ad-hoc。
- 应用内更新成功后自动重启，新版本在设置窗口的“更新”栏显示一次“已更新到 vX.Y.Z”。
- 设置窗口整体视觉重做：侧边栏导航 + 卡片式内容 + 语义色状态 + 图标瓦片 + 步骤条 + 更新进度与
  错误状态；支持浅色/深色；保持原生 SwiftUI、无第三方 UI 依赖。

### 非目标

- 不申请 Developer ID、不做公证/App Store、不做沙盒。
- 不引入 Sparkle / appcast / XPC 更新服务，不引入第三方更新依赖（自研，保持零第三方依赖）。
- 不做静默/后台自动安装；不做增量（delta）更新；不支持 `pkg`/`dmg`，只处理 `Hop-<version>.zip`。
- 不做提权安装（不调用 `osascript ... with administrator privileges`）；不可写位置直接提示并回退。
- 不改面板检测、导航、浮窗、权限判定核心逻辑（除 UI 展示与 `UpdateController` 状态机外）。
- 不实现 v0.4.0 及更早版本的应用内更新（v0.4.0 用户需手动装一次 v0.5.0；自 v0.5.0 起才有应用内更新，
  且自 v0.5.0 起为自签名）。

### 反目标（即使能跑也算失败）

- 校验失败（摘要/签名/路径/包校验）后仍替换 App，或替换失败后旧 App 丢失/损坏。
- 跟随重定向到 GitHub 以外的主机，或使用非 `https` 的下载/签名地址。
- 在 App Translocation（`/AppTranslocation/`）、只读卷、不可写目录尝试替换。
- 自动检查开启时后台自动下载或自动安装；或自动开关关闭时仍发起自动请求。
- 自签名版本之间的更新导致辅助功能授权失效（若真机验证发现自签名仍丢授权，必须如实记录并回退
  “更新后自动打开首次配置引导”的兜底，不得宣称保留）。
- UI 重做后出现浅色/深色不可读、控件不可键盘访问、窗口尺寸溢出或需要 macOS 15+ 才有的 API。
- 发布构建误用 ad-hoc 签名（`certificate leaf` 校验失败则构建脚本必须失败）。
- 生产代码提供绕过 github.com 主机白名单或摘要/签名校验的环境变量/后门（测试只能通过注入接口或
  独立 harness 进行）。

## 3. 调研依据与签名 Spike

### 3.1 GitHub 上的成熟做法

- **GitHubReleaseUpdater**（Swift Package，专为 `swift build` + `codesign -s -` + GitHub Releases
  zip 的小工具设计）：以 GitHub 为每个资产自动生成的 `sha256` digest 作为信任锚；安全解压（拒绝
  `..`、绝对路径、越界符号链接）；校验 bundle ID / 版本 / 签名 / 架构；原子替换并重启；支持进度；
  App Translocation 与不可写位置给出明确错误；不支持沙盒（轻跳无沙盒）。限制：ad-hoc 下信任锚是
  GitHub 账号 + digest，账号被攻破可发恶意版本。
- **alexrel/AppUpdater**：`update.json` 携带大小、SHA-256 与 Ed25519 签名；`UpdateInstaller.obstacle(for:)`
  显式区分 translocated / read-only / unwritable；写 `~/Library/Logs/<App> Update.log`。
- **Tauri updater**（社区总结）：HTTP 下载 → `ditto -x -k` 解压到 bundle 旁的临时目录 →
  `codesign --verify` → detached helper 替换 → `open -n`；通过 `URLSession`/`curl` 下载的 zip 无
  `com.apple.quarantine`，ad-hoc App 自替换后重启不触发 Gatekeeper。
- **Sparkle 2 + EdDSA**：ad-hoc App 在 `SUUpdateValidator` 中可通过（EdDSA 通过且新 App 自身签名有效），
  但需嵌入 framework/XPC、维护 appcast；ad-hoc 下 EdDSA 密钥无法轮换；与 SwiftPM 构建和设置窗口
  风格不搭。**不采用**。
- **TCC 与签名**：TCC 按代码签名的 Designated Requirement 匹配授权；ad-hoc 的 DR 是
  `cdhash H"..."`，每次构建都变；稳定自签名证书的 DR 是
  `identifier "com.liuzhon4.hop" and certificate leaf = H"..."`，跨版本不变（多个开源项目用此方法
  让辅助功能/屏幕录制授权跨更新保留）。

### 3.2 本机 macOS 27.3 Spike 结果（2026-12-26）

在临时 keychain（已删除）里创建自签名 Code Signing 证书 `Hop Spike Self-Signed`，对两个
`CFBundleVersion` 不同（41 / 42）的轻跳构建签名：

- 两者 `codesign -d -r-` 输出的 Designated Requirement 完全相同：
  `identifier "com.liuzhon4.hop" and certificate leaf = H"b82414f4b0dd487086573dc8207eb5ad523d5aaf"`
- 两者 `codesign --verify --deep --strict` 均通过（`valid on disk` / `satisfies its Designated Requirement`）。
- 自签名证书在 `security find-identity` 中显示 `CSSMERR_TP_NOT_TRUSTED`（不影响 codesign 签名与
  `codesign --verify`；Gatekeeper 仍不信任，首次浏览器安装仍需右键打开）。
- OpenSSL 4.1 生成 PKCS#12 需加 `-macalg sha1 -certpbe PBE-SHA1-3DES -keypbe PBE-SHA1-3DES` 才能
  被 `security import` 导入（写入 RELEASING 文档）。

仍需在实现阶段用真机验证的风险点（见 §5.12）：自签名跨版本 TCC 授权真实保留、在 `/Applications`
下由 helper 自替换是否触发 macOS App Management 提示/拒绝。

## 4. 方案选择

- 已选：**自研轻量应用内更新器 + 稳定自签名发布证书 + SwiftUI 设置界面重做**；校验链采用
  GitHub digest（必检）+ Ed25519 分离签名（配置公钥后必检）。
- 为什么不直接依赖 GitHubReleaseUpdater：保持零第三方依赖与完整校验链控制（Ed25519、取消、
  自定义 UI 状态）；其边界处理方式作为实现参考。
- 为什么不用 Sparkle：框架嵌入/发版流程改造大、ad-hoc 密钥不可轮换、UI 与设置窗口割裂。

## 5. 详细设计

### 5.1 发布签名（自签名证书）

- 证书：`Hop Release Signing`，自签名 Code Signing 证书（RSA 2048 或 ECDSA P-256，10 年），
  私钥仅存维护者 Keychain；导出 `.p12` 离线备份（**不进仓库**）；丢失/更换证书会让用户的 TCC
  授权重新失效一次。
- 构建脚本 `PanelHelper/scripts/build.sh`：
  - 保持默认 ad-hoc（开发）；新增环境变量 `PANEL_HELPER_RELEASE_SIGN=1`：要求
    `PANEL_HELPER_SIGN_IDENTITY` 非空且不是 `-`，签名后运行
    `codesign --verify --deep --strict`，并用 `codesign -d -r-` 检查输出必须包含
    `certificate leaf` 而不是 `cdhash`；不满足则构建失败（防止误发 ad-hoc 包）。
  - 发布命令：`PANEL_HELPER_SIGN_IDENTITY="Hop Release Signing" PANEL_HELPER_RELEASE_SIGN=1 ./PanelHelper/scripts/build.sh`。
  - 自签名发布不启用 `--options runtime`（无需公证，避免 library validation 干扰）。
- 版本过渡：v0.4.0（ad-hoc）→ v0.5.0（自签名）为一次性切换：v0.4.0 用户手动下载 v0.5.0 并重新
  授权一次；v0.5.0 起应用内更新且自签名之间 DR 相同，授权保留（真机验证见 §5.12）。
- 首次从浏览器下载的 v0.5.0 仍带 quarantine，安装说明保留“右键打开 / xattr”；应用内下载的更新
  zip 无 quarantine，替换后重启不再触发 Gatekeeper。
- RELEASING.md 增加：用 Keychain Access 或 OpenSSL 生成证书/导入/备份步骤（含上面的 PKCS#12 兼容参数）、
  发布签名命令与 DR 校验。

### 5.2 更新元数据与资产校验

扩展 `PanelHelperCore/UpdateChecking.swift`：

```swift
public struct ReleaseAsset: Equatable, Codable, Sendable {
    public let name: String          // 必须等于 "Hop-\(release.version).zip"
    public let size: Int
    public let downloadURL: URL      // 已校验 https + github.com + /liuzhon4/hop/releases/download/
    public let sha256: String        // 来自 GitHub asset digest 的 64 位小写 hex
    public let signatureURL: URL?    // 同名 "<name>.sig" 资产；可选
}

// ReleaseInfo 新增：public let asset: ReleaseAsset

public enum UpdateCheckError: Error, Equatable, Sendable {
    // 既有 case ...
    case missingUpdateAsset
    case invalidDigest
    case missingSignature
    case invalidDownloadURL
}
```

`GitHubReleaseDecoder.decode(data:)` 新增规则：

- 解码 `assets: [{name, size, digest, browser_download_url}]`；按 `Hop-\(version).zip` 精确匹配 zip
  资产（找不到 → `.missingUpdateAsset`）。
- `digest` 必须形如 `sha256:<64 hex>`，转成小写 hex 保存（缺失/非法 → `.invalidDigest`）。
- `browser_download_url` 必须 `https`、host `github.com`、path 前缀 `/liuzhon4/hop/releases/download/`
  （否则 `.invalidDownloadURL`）。
- 同名 `<zip>.sig` 资产存在时校验其 `browser_download_url`（规则同上）；缺失时 `signatureURL = nil`
  （是否必须由 App 的 `HopUpdatePublicKey` 决定，见 §5.3）。
- 现有按 `html_url` 的页面校验保持不变（用于“在 GitHub 上查看”兜底）。

`UpdateCheckError` 到中文文案的映射在 `UpdateController` 中补充：`missingUpdateAsset` → “发布缺少
更新包资产”，`invalidDigest` → “发布缺少有效的 SHA-256 摘要”，`missingSignature` → “发布缺少签名文件”，
`invalidDownloadURL` → “下载地址不可信”。

### 5.3 校验链与文件格式

新增 `PanelHelperCore/UpdateVerification.swift`：

```swift
public enum PayloadVerifier {
    public static func sha256Hex(ofFileAt url: URL) throws -> String
    public static func verifyEd25519(signature: Data, payload: Data, publicKeyBase64: String) -> Bool
}

public enum ArchivePathValidator {
    public static func isSafeEntry(_ entry: String) -> Bool   // 拒绝绝对路径、含 ".." 段、空名
}

public struct AppBundleExpectation: Equatable, Sendable {
    public let bundleIdentifier: String   // "com.liuzhon4.hop"
    public let version: String            // release.version.description
    public let architecture: String       // 当前运行架构，如 "arm64"
}

public enum AppBundleValidator {
    public static func validate(
        appURL: URL,
        expectation: AppBundleExpectation,
        verifyCodeSignature: (URL) throws -> Void = SystemCodeSignatureVerifier.verify
    ) throws -> Void
}

public enum SystemCodeSignatureVerifier {
    public static func verify(_ appURL: URL) throws   // /usr/bin/codesign --verify --deep --strict
}
```

规则：

- **摘要**：流式 SHA-256（CryptoKit `SHA256`）比较 `ReleaseAsset.sha256`，不匹配即失败。
- **Ed25519**：App 从 Info.plist `HopUpdatePublicKey`（base64 的 32 字节 raw 公钥）读取公钥；
  - 仓库的 `Info.plist` 直接提交真实公钥（实现阶段生成发布密钥对后写入；私钥绝不入库），因此所有
    构建（含开发构建）在公钥非空时都强制要求 `.sig`；
  - 公钥非空：`signatureURL` 必须存在（否则 `.missingSignature`），下载 `.sig` 后用 CryptoKit
    `Curve25519.Signing.PublicKey(rawRepresentation:).isValidSignature(sig, for: zipData)` 验证；
  - 公钥为空/缺失（仅自定义开发构建）：跳过签名校验，但 digest 仍必检；`PANEL_HELPER_RELEASE_SIGN=1`
    的发布构建若公钥为空必须构建失败。
- **运行签名类型检测**（新增 `PanelProbeCore/AppSignature.swift`，UI 文案依据）：
  ```swift
  public enum AppSigningKind: Equatable, Sendable { case adHoc, selfSigned, developerID, unknown }
  public enum AppSignature {
      public static func current() -> AppSigningKind
      // SecCodeCopySelf + SecCodeCopySigningInformation(kSecCSSigningInformation)
  }
  ```
  判定：`kSecCodeInfoCertificates` 为空 → `.adHoc`；有证书且 `kSecCodeInfoTeamIdentifier` 为空/缺失 →
  `.selfSigned`；有证书且有 Team ID → `.developerID`；Security API 失败 → `.unknown`。UI 据此决定
  “授权保留”文案与页脚说明，**不用公钥是否存在当代理**（公钥只代表能校验更新，不代表当前 App 的签名类型）。
- **zip 路径安全**：用 `/usr/bin/unzip -Z1 <zip>` 列出条目，每个条目 `ArchivePathValidator.isSafeEntry`；
  任一非法则拒绝（不调用 ditto）。
- **解压**：`/usr/bin/ditto -x -k <zip> <stagingDir>`（保留符号链接与代码签名）。
- **新 App 校验**（`AppBundleValidator`）：
  - staging 目录下顶层或单层包装目录内恰好一个 `.app`；
  - `CFBundleIdentifier == com.liuzhon4.hop`；
  - `CFBundleShortVersionString == release.version.description`；
  - `/usr/bin/lipo -archs <executable>` 输出包含当前架构（`arm64`）；
  - 遍历 bundle 内符号链接，解析后的路径必须仍在 bundle 根目录内；
  - `codesign --verify --deep --strict <app>` 通过（自签名可过）。
- 任一校验失败：清理 staging、保留现有 App，返回明确错误。

### 5.4 下载

新增 `PanelHelperCore/UpdateDownloading.swift`：

```swift
public protocol UpdateDownloading: Sendable {
    func download(
        asset: ReleaseAsset,
        signatureURL: URL?,
        into directory: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> DownloadedUpdate
}

public struct DownloadedUpdate: Equatable, Sendable {
    public let zipURL: URL
    public let signatureFileURL: URL?
}

public final class URLSessionUpdateDownloader: UpdateDownloading { ... }
```

- 下载 zip 到新建的 `FileManager.default.temporaryDirectory/HopUpdate-<UUID>/`；若需要签名，再下载 `.sig`。
- 进度：zip 下载的 `expectedContentLength` 与已接收字节数比例（0…1），主线程节流回传。
- 重定向策略：不使用自动跟随；实现 `URLSessionTaskDelegate.urlSession(_:task:willPerformHTTPRedirection:newRequest:completionHandler:)`，仅允许目标 host 为 `github.com` 或以 `.githubusercontent.com` 结尾，否则取消并抛 `.invalidDownloadURL`。
- 可取消：`Task` 取消时取消 URLSession 任务并删除临时目录；`UpdateController` 提供 `cancelDownload()`。
- 配置：ephemeral、超时（请求 15s、资源 120s）、无 Cookie；不发送账号信息；UA 仍为 `Hop/<version>`。

### 5.5 安装器（原子替换 + 回滚 + 重启）

新增 `PanelHelperCore/UpdateInstaller.swift`：

```swift
public enum InstallObstacle: Equatable, Sendable {
    case translocated                 // 路径含 /AppTranslocation/
    case notWritable(String)          // 所在目录不可写 / 只读卷
}

public enum InstallObstacleDetector {
    public static func detect(appURL: URL, isWritable: (URL) -> Bool, isReadOnlyVolume: (URL) -> Bool) -> InstallObstacle?
}

public enum ShellQuote {
    public static func quote(_ value: String) -> String   // 单引号包裹，内部 ' → '\''
}

public struct InstallPlan: Equatable, Sendable {
    public let appURL: URL
    public let stagingDirectory: URL   // 与 appURL 同父目录：.hop-update-<UUID>
    public let stagedAppURL: URL       // stagingDirectory/Hop.app（或解压出的 .app 路径）
    public let backupURL: URL          // 同父目录 .hop-update-backup-<UUID>.app
    public let scriptURL: URL          // stagingDirectory/install.sh
    public let parentPID: Int32
    public static func make(appURL: URL, parentPID: Int32, uuid: UUID = UUID()) -> InstallPlan
    public static func script(for plan: InstallPlan) -> String
}

public final class UpdateInstaller {
    public func install(downloaded: DownloadedUpdate, release: ReleaseInfo, plan: InstallPlan) throws
    // 1) 校验 zip/.sig/摘要/路径；2) ditto 解压到 staging；3) AppBundleValidator；
    // 4) 写 install.sh；5) 以 /bin/sh launch（detached）；调用方随后 NSApp.terminate。
}
```

- `InstallObstacleDetector`：先看路径是否包含 `/AppTranslocation/`；再看 `appURL.deletingLastPathComponent()`
  是否可写、卷是否只读。检查时机有两处：
  1. 用户点“下载并安装更新”时**先检查**；命中则不下载，直接进入
     `.failed(release, message, downloadedFile: nil)`；
  2. 下载/校验完成后、真正解压替换前**再检查一次**（期间位置可能变化）；命中则进入
     `.failed(release, message, downloadedFile: zipURL)`，保留 zip 供“在 Finder 中显示”。
  文案：`.translocated` → “轻跳正从 App Translocation 运行（例如直接从“下载”打开）。请先把
  轻跳.app 移到“应用程序”文件夹，再重新打开后更新。”；`.notWritable(path)` → “无法自动替换：轻跳所在
  位置不可写（<path>）。请把 轻跳.app 移到“应用程序”文件夹，或在 Finder 中手动替换。”
  `/Applications` 对管理员用户可写，正常通过。
- staging 与备份都在已安装 App 的同一父目录（同卷，`rename` 原子）；目录/文件权限 `0700`。
- 生成的 `install.sh`（由 `ShellQuote.quote` 安全引用所有路径，支持空格/中文/单引号）：
  ```sh
  #!/bin/sh
  # args: parentPID app stagedApp backup stagingDir
  OPEN_CMD="${HOP_OPEN_CMD:-/usr/bin/open}"
  pid="$1"; app="$2"; staged="$3"; backup="$4"; staging="$5"
  i=0
  while kill -0 "$pid" 2>/dev/null; do
    i=$((i+1)); [ "$i" -gt 300 ] && exit 1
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
  ```
  实际实现允许按此模板调整，但必须满足：最多等 30s 且超时不改动任何文件；旧 App 先移备份；新 App
  移入失败必须恢复旧 App；`HOP_OPEN_CMD` 可在测试中替换。
- `UpdateInstaller.install` 以 `Process` 启动 `/bin/sh <scriptURL> <parentPID> <app> <stagedApp> <backup> <staging>`
  （`standardInput/Output/Error = FileHandle.nullDevice`，不等待退出）；返回后 `UpdateController`
  把 `lastUpdatedToVersion = release.version.description` 写入 `HelperSettings`，通知 UI 显示
  “即将重启以完成更新”，然后 `NSApp.terminate(nil)`；helper 等到进程退出后完成替换并 `open -n`。

### 5.6 更新状态机与行为

把状态模型与纯判定放到 `PanelHelperCore/UpdateState.swift`（可单测），`UpdateController` 只做
调度/网络/安装编排：

```swift
public struct UpdateState: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case idle
        case checking
        case upToDate(version: String)
        case available(ReleaseInfo, skipped: Bool)
        case downloading(ReleaseInfo, progress: Double)
        case verifying(ReleaseInfo)
        case installing(ReleaseInfo)
        case failed(ReleaseInfo?, message: String, downloadedFile: URL?)
    }
    public var phase: Phase = .idle
    public var lastCheckedAt: Date?
    public var skippedVersion: String?
    public var autoCheckEnabled: Bool = true
    public var lastUpdatedToVersion: String?   // 仅内存：启动时由 HelperSettings 播种
    public init()

    public var canStartCheck: Bool     // .idle / .upToDate / .available(_, skipped: true) / .failed(nil, _, _)
    public var hasPendingUpdate: Bool  // .available(_, skipped: false) / .downloading / .verifying / .installing / .failed(release != nil, _, _)
    public var menuTitle: String       // 见下表
}

public enum LaunchPresentation: Equatable, Sendable {
    case none
    case permissionsGuide
    case updateSuccess(version: String)
}

public enum LaunchPresentationPolicy {
    public static func decide(
        firstRun: Bool,
        versionChanged: Bool,
        authorized: Bool,
        updatedVersionMatches: Bool,
        currentVersion: String
    ) -> LaunchPresentation
}
```

- `UpdateController` 持有 `private(set) var state: UpdateState`；方法：`start()/stop()`、
  `setAutoCheckEnabled(_:)`、`checkNow(manual:)`、`skip/unskip`、`downloadAndInstall(_ release:)`、
  `cancelDownload()`、`clearLastUpdatedBanner()`、`hasKnownAvailableUpdate()`（= `state.hasPendingUpdate`）、
  `menuTitle()`（= `state.menuTitle`）。
- 检查守卫：
  - `checkNow(manual:)` 自身 `guard state.canStartCheck` 且当前无进行中的异步任务；否则直接返回。
  - 自动检查（启动 5s / 每小时）额外要求 `autoCheckEnabled` 且 `state.canStartCheck` 且
    `UpdateSchedule.isDue`。
  - 菜单 `handleCheckUpdatesMenu()`：打开设置窗口“更新”栏；仅当
    `!updateController.hasKnownAvailableUpdate() && updateController.state.canStartCheck` 时调用
    `checkNow(manual: true)`。因此 `.failed(release, …)` 点击菜单只打开窗口保留“在 Finder 中显示/重试”，
    `.downloading/.verifying/.installing/.available(skipped:false)` 不会被重新检查覆盖；`.failed(nil, …)`
    与 `.available(skipped:true)` 可以重新检查。
- 行为：
  - `checkNow(manual:)`：同现有逻辑（24h 调度、失败静默、手动失败展示错误、自动提醒）改用新 Phase；
    自动检查成功发现新版本时的 `.available` 不改变当前正在进行的下载/安装（由 `canStartCheck` 保证）。
  - 自动检查发现新版本（未跳过/未提醒过）：`NSAlert` 标题“发现新版本 vX.Y.Z”，按钮
    “下载并安装”（调用 `downloadAndInstall` 并打开设置窗口更新栏）与“稍后”。
  - `downloadAndInstall(_ release:)`：先做 `InstallObstacleDetector.detect`（命中 → `.failed(release,
    message, downloadedFile: nil)` 并返回）；否则 `.downloading` → 下载器（进度更新）→ `.verifying`
    → 再次障碍检测（命中 → `.failed(release, message, downloadedFile: zipURL)`）→ 调用 `UpdateInstaller.install`
    （校验、解压、生成脚本、启动 helper）→ `.installing` → 写 `lastUpdatedToVersion` → 短暂延迟
    （约 0.4s 让 UI 显示“即将重启以完成更新”）→ `NSApp.terminate(nil)`。
  - 失败：phase `.failed(release, message, downloadedFile)`；`downloadedFile` 仅在 zip 已下载且校验通过
    后存在；“在 Finder 中显示”按钮只在 `downloadedFile != nil` 时显示；不修改现有 App。
  - `cancelDownload`：仅 `.downloading` / `.verifying` 阶段可用；取消下载任务并删除临时目录，phase 恢复
    为 `.available(release, skipped: state.skippedVersion == release.version.description)`（若该版本仍是
    被跳过状态，菜单标题与侧边栏圆点保持“已跳过”语义）。
  - 一次只允许一个下载/安装；忙碌时“立即检查”“跳过/恢复”“下载并安装更新”等按钮禁用。
- 菜单标题映射（`UpdateState.menuTitle`）：
  - `.available(release, skipped: false)` → `有新版本 vX.Y.Z…`
  - `.downloading(_, progress)` → `正在下载更新… N%`（向下取整）
  - `.verifying` / `.installing` → `正在安装更新…`
  - `.failed(release != nil, _, _)` → `更新失败（点击查看）`
  - 其余（含 `.failed(nil, _, _)`、`.available(skipped: true)`、`.idle`、`.checking`、`.upToDate`）→ `检查更新…`
- 启动与成功横幅（单一启动决策，避免两条自动打开路径冲突）：
  - `LaunchPresentationPolicy.decide` 优先级：`!authorized && (firstRun || versionChanged)` →
    `.permissionsGuide`；否则 `updatedVersionMatches` → `.updateSuccess(version: currentVersion)`；否则 `.none`。
  - 启动时（`AppDelegate` 的 0.35s 延迟回调内）：读 `settings.lastUpdatedToVersion`，若等于当前版本，
    先把它播种到 `UpdateController.state.lastUpdatedToVersion`（仅内存），并**立即持久化清空**
    `settings.lastUpdatedToVersion = nil`。随后按上面的 policy 决定：
    - `.permissionsGuide`：打开设置窗口“权限与模式”栏执行首次配置引导；若用户本次会话切到“更新”栏，
      仍能看到“已更新到 vX”横幅；下次启动不再出现（持久化已清空）。
    - `.updateSuccess(version)`：打开设置窗口“更新”栏显示绿色成功横幅；`clearLastUpdatedBanner()`
      只清空内存状态（用于横幅上的关闭按钮），不涉及磁盘。
    - `.none`：不自动打开窗口。
- 自动检查保持元数据请求；下载/安装永远只在用户点击后发生。

### 5.7 设置界面重做

以 `SettingsView.swift` 为核心拆分为 5 个文件：`SettingsView.swift`（根视图 + 侧边栏 + 内容切换）、
`PermissionsSettingsView.swift`、`UpdatesSettingsView.swift`、`AboutSettingsView.swift`、
`SettingsComponents.swift`（可复用卡片/瓦片/徽章/步骤条）。全部 SwiftUI，`macOS 14+` API。

**窗口与导航**

- 窗口 780×600 固定（不可缩放），标题“轻跳设置”，标准 `[.titled, .closable, .miniaturizable]`；居中。
- 左侧 196pt 侧边栏（`.regularMaterial` 背景），右侧内容区（`windowBackgroundColor`）可滚动，内边距 24。
- 侧边栏顶部：App 图标 36×36、`轻跳 Hop`（headline）、`v<version>`（caption、secondary）。
- 三个导航项（图标置于 24×24 圆角彩色底块中）：
  - 权限与模式：`checkmark.shield.fill`（蓝）
  - 更新：`arrow.down.circle.fill`（绿/强调色）；有新版本时右侧显示小圆点徽标
  - 关于：`info.circle.fill`（灰）
  - 选中项：强调色 14% 圆角背景 + 主文字；未选中：secondary 文字；整行可点击、可键盘聚焦。
- 导航控件不再使用顶部分段 `Picker`。

**视觉规范**

- 卡片：`RoundedRectangle(cornerRadius: 12, style: .continuous)` 填充 `Color(nsColor: .controlBackgroundColor)`，
  0.5pt `separatorColor` 描边，极轻阴影；卡片内边距 16–18。
- 语义色：全局/已授权/最新 → `.green`；仅所选 App/部分可用 → `.orange`；未授权/失败 → `.red`；
  可更新/主操作 → `Color.accentColor`。徽章/图标底块用对应颜色 12% 透明度填充。
- 文字层级：页面标题 `.title2.weight(.semibold)`，卡片标题 `.headline`，正文 `.callout`，辅助说明
  `.subheadline`/`.caption` + `.secondary`；避免整段长文直接堆叠（长说明放入折叠区）。
- 所有图标瓦片与状态瓦片加 `accessibilityLabel`；颜色不做唯一信息载体（同时有文字值）。
- 状态/阶段切换使用 `.animation(.snappy(duration: 0.2), value: ...)`；进度条平滑更新。
- 浅色/深色模式均使用系统语义颜色，不硬编码色值。

**权限与模式页**

1. 标题“权限与模式” + 副标题（`管理轻跳可以控制哪些 App`）。
2. **Hero 状态卡**：左侧 44pt 状态图标（未授权 `exclamationmark.shield.fill` 红 / 全局
   `checkmark.shield.fill` 绿 / 按 App `checkmark.shield.fill` 橙 / 旧系统已授权 绿）；中间状态标题
   （`未授权` / `已授权 · 所有 App` / `已授权 · 仅所选 App` / `已授权`）与一行说明（未授权：
   “完成下方配置后即可使用”；其他按模式给简短说明）；右侧按钮 `打开系统设置`（`borderedProminent`，
   主操作）与 `重新检测`（`bordered`）。Hero 卡下方 2×2 状态瓦片（`StatusTile`，图标 + 标签 + 值徽章）：
   - 控制范围（`globe`）：所有 App（覆盖系统保护）/ 仅所选 App（选取 App）/ 未授权 / 全部 App（旧版授权）
   - Finder（`folder`）：已授权 / 未授权
   - 最近使用的 App（`app.badge` 或 `macwindow`）：`<名称>：已授权/未授权` 或 `—`
   - 按键发送（`keyboard`）：允许 / 不允许（`showsPostEventWarning` 时卡片下方显示橙色提示条）
3. **授权模式**：并排两张 `ModeComparisonCard`（窄窗口下纵向堆叠），每张含图标 + 标题 + 当前模式
   徽章（“当前模式”）+ 三条要点（`生效范围` / `按键发送` / `适合`）+ `DisclosureGroup("详细说明")`
   收纳原文长说明：
   - 覆盖系统保护（全局）`globe`：范围“所有 App 以及以后新装的 App”；按键发送“支持”；适合“想在任何
     App 里使用轻跳”。详细说明：现有“Override System Protections … 5 项全局风险说明 … 轻跳实际只读
     Finder 窗口路径和前台 App 的打开面板，并且只在你点击“是”后发送跳转按键。”文案。
   - 选取 App（按 App）`app.badge.checkmark`：范围“仅你勾选的 App，新 App 需再次添加”；按键发送
     “不支持（跳转可能无法完成）”；适合“只想在少数 App 里使用”。详细说明：现有“Choose Apps …”
     文案。
   - 旧系统（<27.3）：单张说明卡 + 2 步步骤条。
4. **首次使用配置**：`SetupStepper`（24pt 编号圆点 + 连线，纵向）：
   1. 点“打开系统设置”，进入 隐私与安全性 → System & App Protection Override（旧系统为“辅助功能”）。
   2. 若弹出“Choose Apps for ‘轻跳.app’ to Control”窗口，直接看下一步；否则点列表左下角“＋”→
      Recently Requested → 轻跳.app。
   3. 选择模式（两张子卡片并排）：**所有 App** — Override System Protections → 逐项点 5 个 OK →
      Allow System & App Protection Override；**部分 App** — Choose Apps → 点“＋”搜索 Finder（选中
      Finder.app）以及 TextEdit、Chrome、Safari 等 → Done。
   4. 回到本页点“重新检测”（Hero 卡右侧按钮），确认顶部状态变为“已授权 · 所有 App”或“已授权 · 仅所选 App”。
   5. 在任意 App 打开文件面板测试；若跳转未完成，展开上方“详细说明”确认模式限制。

**更新页**

1. 标题“更新”。
2. **版本 Hero 卡**：App 图标 44 + `轻跳 Hop` / `v<version>` + 状态胶囊（`已是最新` 绿 /
   `发现新版本 vX` 强调色 / `正在检查…` 带进度指示 / `更新失败` 红）；右侧 `立即检查` 按钮；
   下方 `上次检查：…` / `尚未检查` 小字。
3. **可用更新卡**（phase == available）：标题 `发现新版本 vX.Y.Z`（skipped 时追加“（已跳过自动提醒）”）、
   发布日期；release notes 放入内嵌滚动区（最大高度 180，浅色卡片底）；主按钮
   `下载并安装更新`（`arrow.down.circle.fill`，prominent），次按钮 `跳过此版本` / `恢复此版本提醒`。
4. **进度卡**（downloading / verifying / installing）：
   - downloading：线性 `ProgressView(value:)` + `下载中 42%…` + `取消` 按钮；
   - verifying：不确定进度指示 + `正在校验更新…`（摘要、签名、解压校验）；
   - installing：不确定进度指示 + `正在准备安装…` → `即将重启以完成更新`；
   - 完成后短暂显示“正在重启…”。
5. **失败横幅**（phase == failed，release != nil 或手动检查失败）：红色 12% 底圆角条 + 警告图标 +
   消息 + `重试`；仅当 `downloadedFile != nil` 时追加 `在 Finder 中显示`
   （`NSWorkspace.activateFileViewerSelecting`）；追加 `在 GitHub 上查看`（打开验证过的 release 页面）。
   障碍类失败（未下载，`downloadedFile == nil`）只显示 `重试` 与 `在 GitHub 上查看`。
6. **自动检查卡**：`Toggle("启动时自动检查更新")` + 说明“每 24 小时检查一次；只访问 GitHub Releases
   API 获取版本与更新包信息，不会自动下载或安装”；旁边显示上次检查时间。
7. **成功横幅**（重启后 `lastUpdatedToVersion == currentVersion`，仅内存状态）：绿色卡片
   `已更新到 vX.Y.Z` + 副文案（按 `AppSignature.current()` 与授权状态）：
   - 未授权 → “请按引导完成辅助功能授权。”
   - 已授权且 `.selfSigned` → “辅助功能授权已保留。”
   - 已授权且 `.adHoc` → “当前为 ad-hoc 构建：之后的更新可能需要重新授权。”
   - `.developerID` / `.unknown` → “更新完成。”
   横幅带关闭按钮 → `clearLastUpdatedBanner()`。
8. 底部小字（`caption`、secondary）：
   - 固定：“更新下载自 GitHub Releases 并通过 SHA-256 与签名校验；安装由轻跳的更新助手完成，替换前会校验新版本。”
   - 再按 `AppSignature.current()` 追加：`.selfSigned` → “当前构建由自签名证书签名：更新后辅助功能授权保留。”；
     `.adHoc` → “当前构建为 ad-hoc 签名：更新后需要重新完成一次授权。”；`.developerID` → “当前构建由
     Developer ID 签名。”；`.unknown` → 不追加。
   - `HopUpdatePublicKey` 为空时追加：“未配置更新签名公钥（仅 SHA-256 校验）。”

**关于页**

- 居中 App 图标 96×96、`轻跳 Hop`（title2 semibold）、`版本 <version>`（caption secondary）、一句简介。
- 分组卡片两行：`GitHub 仓库`（打开 https://github.com/liuzhon4/hop）、`隐私说明`（打开
  https://github.com/liuzhon4/hop/blob/main/docs/PRIVACY.md）；分隔线；`许可：MIT`。
- 卡片下方 caption：“无遥测、无账号；更新检查/下载只访问 GitHub。”

**窗口打开语义（顺带修复 v0.4.0 审查的 deferred minor）**

- `SettingsWindowController.show(tab: SettingsViewModel.Tab?)`：`nil` 保持当前栏（首次为“权限与模式”），
  非 `nil` 切到指定栏。
- 菜单栏：`辅助功能权限：…` → `show(tab: .permissions)`；`设置…` → `show(tab: nil)`；
  `检查更新…` / `有新版本…` → `show(tab: .updates)`（无已知可用更新时并触发手动检查）。
- 设置窗口不再用 `NSApp.activate(ignoringOtherApps: true)`（弃用），改为 `NSApp.activate()` +
  `window.makeKeyAndOrderFront(nil)`（若实测在引导自动打开时不能置前，可保留 `orderFrontRegardless()`）。

### 5.8 设置持久化

`HelperSettings` 新增字段（`decodeIfPresent` 默认值，保持旧 `settings.json` 兼容）：

| 键 | 类型 | 默认 | 用途 |
|---|---|---|---|
| `lastUpdatedToVersion` | String? | `nil` | 应用内更新重启前写入；新进程启动时播种到内存并立即清空磁盘值（横幅只在本次启动展示） |

`SettingsStore` 增加 `setLastUpdatedToVersion(_:)`。其余复用 `autoCheckUpdates`、`lastUpdateCheckAt`、
`skippedUpdateVersion`、`notifiedUpdateVersion`、`lastLaunchedVersion`、`onboardingShown`。

### 5.9 发布流程与文档

- `Info.plist`：新增 `HopUpdatePublicKey`（Ed25519 raw 公钥 base64）。实现阶段生成发布密钥对后把公钥
  直接提交进 `Info.plist`（所有构建统一强制 `.sig`；私钥存 `~/.config/hop/update-ed25519.pem`，不进仓库）；
  `PANEL_HELPER_RELEASE_SIGN=1` 时构建脚本校验该键非空。版本号按 RELEASING 升至 `0.5.0` / build `5`
  （实施阶段做）。
- `PanelHelper/scripts/sign-update.sh <zip> <private-key.pem>`：生成 `<zip>.sig`（`openssl pkeyutl
  -sign -rawin -inkey ...`），并打印校验命令。
- `docs/RELEASING.md`：
  - 发布前本地验证（既有）+ 签名 spike/真机要点；
  - 自签名证书创建/导入/备份（含 OpenSSL 4.1 PKCS#12 兼容参数）、发布构建命令、DR 必须含
    `certificate leaf`；
  - 生成/保管 Ed25519 更新签名私钥（`~/.config/hop/update-ed25519.pem`，chmod 600，离线备份；丢失
    后旧客户端无法验证新更新，需手动重装）；
  - 发布步骤：签名构建 → zip → `shasum -a 256` → `sign-update.sh` 生成 `.sig` → `gh release create`
    同时上传 `Hop-<version>.zip` 与 `Hop-<version>.zip.sig`；Release 非 draft、非 prerelease、tag
    为 `v<version>`；
  - v0.5.0 过渡说明：v0.4.0（含更早）用户需手动安装一次 v0.5.0 并重新授权一次；v0.5.0 起应用内
    更新且自签名保留授权。
- `README.md` / `README.en.md`：安装段更新（v0.5.0 一次性手动安装 + 重新授权说明；之后设置窗口
  “下载并安装更新”）；功能列表加“应用内自动更新”“更新后保留授权”；移除“只提示、手动下载”等
  旧描述；权限/隐私/已知限制同步（自签名首次仍需右键打开；无 Developer ID/公证）。
- `docs/PRIVACY.md`：网络节增加下载流程：用户点击“下载并安装更新”时，从 GitHub 下载
  `Hop-<version>.zip` 与 `.sig`（`github.com` 及 `*.githubusercontent.com` 重定向；发布版本必传，
  App 配置公钥后必检），本地校验后替换并重启；无遥测；自动检查仍只取 release 元数据；settings.json
  字段增加 `lastUpdatedToVersion`；`What is written` 更新。
- `docs/ARCHITECTURE.md`：新增 `UpdateVerification`、`UpdateDownloader`、`UpdateInstaller`、
  `SettingsComponents` 等组件与流程说明；测试数更新。
- `CHANGELOG.md`：Unreleased 记录应用内更新、自签名、UI 重做（发布时转为 `[0.5.0] - <date>`）。
- 新 release notes `docs/releases/v0.5.0.md`（发布任务时写）。

### 5.10 测试计划

核心单测（`PanelHelperCoreTests`，无真实网络/真实 App 替换）：

1. **Release 资产解码**：合法 assets（zip + .sig、digest sha256）→ `ReleaseAsset`；缺 zip 资产 →
   `.missingUpdateAsset`；digest 缺失/非 `sha256:<64hex>` → `.invalidDigest`；下载 URL 非 https /
   非 github.com / 非 `/liuzhon4/hop/releases/download/` → `.invalidDownloadURL`；`.sig` 的 URL 校验；
   无 `.sig` 资产时 `signatureURL == nil`。
2. **PayloadVerifier**：已知字节的 SHA-256 hex；文件 SHA-256；Ed25519（测试生成
   `Curve25519.Signing.PrivateKey` 签名、raw 公钥 base64）通过/篡改/错误公钥失败/非法 base64 返回 false。
3. **ArchivePathValidator**：`Hop.app/Contents/Info.plist`、`folder/Hop.app/...` 通过；`../evil`、
   `/abs/path`、`a/../../b`、空字符串拒绝。
4. **AppBundleValidator**：临时构造 fake `.app`（Info.plist）验证 bundle id/版本不匹配报错；符号链接
   指向 bundle 外报错；注入 `verifyCodeSignature` 抛错时传播；成功路径通过。架构检查通过注入
   `architecture` 或使用当前可执行文件路径验证。
5. **ShellQuote / InstallPlan / script**：含空格/中文/单引号的路径被正确引用；`script(for:)` 包含等待
   循环、备份/回滚、`HOP_OPEN_CMD`、30s 超时逻辑。
6. **install.sh 行为**：在临时目录用假 old/new 目录 + `HOP_OPEN_CMD=/usr/bin/true` 实际执行脚本：
   父进程退出后替换成功、备份被清理、旧/新内容正确；`staged` 缺失时失败并恢复旧 App、返回非零；
   父进程超时（用 `sleep` 模拟）不改动任何文件。
7. **InstallObstacleDetector**：`/AppTranslocation/...` → `.translocated`；不可写/只读卷 → `.notWritable`；
   可写普通目录 → `nil`。
8. **UpdateState / LaunchPresentationPolicy 纯逻辑**：`canStartCheck`、`hasPendingUpdate`、`menuTitle`
   对全部 Phase 的判定（含 `.failed(nil,_,_)` vs `.failed(release,…)`、`.available(skipped: true/false)`、
   downloading/verifying/installing）；`cancelDownload` 后恢复的 `skipped` 来自 `skippedVersion`；
   `LaunchPresentationPolicy.decide` 优先级（未授权且 firstRun/versionChanged → `.permissionsGuide`
   即使 `updatedVersionMatches` 为真；已授权且 updated → `.updateSuccess`；否则 `.none`）。
9. **HelperSettings**：`lastUpdatedToVersion` 默认 nil、旧 JSON 解码、setter 往返。
10. **更新检查现有测试**：保持全部通过（34→更多），修正因 `ReleaseInfo.asset` 新增字段带来的 fixture 更新。

手工/真机验收（macOS 27.3）：

- 自签名：用 `Hop Release Signing` 签两个版本；`codesign -d -r-` DR 相同；`codesign --verify --deep --strict` 通过；
  真实安装 v0.5.0 并授权后，用应用内更新到 v0.5.1，确认辅助功能授权仍在（无需重授权）。
- 应用内更新 E2E（自动化，不绕过生产校验）：在 `PanelHelper` 包新增**不随 App 分发**的 dev 可执行
  target `UpdateHarness`（不拷入 `轻跳.app`，仅用于测试/脚本），直接调用生产的 `UpdateVerifier` /
  `UpdateInstaller` / `install.sh`，由测试注入本地 fixture zip 与 `.sig`（不经过网络地址校验）。
  在 `/tmp` 复制 `轻跳.app` 作为被测副本，构造版本号更高的 fixture（签名/校验后）走完
  校验 → 解压 → 校验 → 替换脚本 → 重启；确认旧 App 备份清理、失败注入时旧 App 完好并可重新打开。
  **生产 App 不提供**绕过 host 白名单/校验的环境变量。真实网络路径的 UI E2E 在发布 v0.5.0 后以
  v0.5.0 → v0.5.1 实际更新完成一次并记录结果。确认 `/Applications` 下自替换无 App Management 阻断
  （若系统弹窗/拒绝，记录并实现提示/回退）。
- 失败路径：断网、digest 不匹配、`.sig` 不匹配、zip 含 `../`、版本号不符、Translocation（从 Downloads
  以 quarantine 启动或 DMG 运行）、只读目录 → 均不替换、不破坏现有安装并显示可操作提示。
- 设置窗口 UI：浅色/深色截图检查；三栏切换；权限状态（未授权 / 全局 / 按 App 模拟数据）布局；
  更新各阶段（检查中/最新/可用/下载中/校验/安装/失败/已更新）通过 `UpdateHarness` 或注入假状态验证；
  键盘焦点/无障碍标签；窗口 780×600 无截断、无横向滚动；无 Dock 图标。

### 5.11 文件清单（实现阶段）

- 修改：`PanelHelperCore/UpdateChecking.swift`、`Settings.swift`、`UpdateController.swift`、
  `SettingsView.swift`（拆分）、`SettingsViewModel.swift`、`SettingsWindowController.swift`、
  `StatusItemController.swift`、`AppDelegate.swift`、`Info.plist`、`PanelHelper/Package.swift`
  （新增 dev target `UpdateHarness`）、`PanelHelper/Tests/PanelHelperCoreTests/main.swift`、
  `PanelHelper/scripts/build.sh`、`docs/RELEASING.md`、`docs/PRIVACY.md`、`docs/ARCHITECTURE.md`、
  `README.md`、`README.en.md`、`CHANGELOG.md`。
- 新增：`PanelProbeCore/AppSignature.swift`；`PanelHelperCore/UpdateVerification.swift`、
  `UpdateDownloading.swift`、`UpdateInstaller.swift`、`UpdateState.swift`；
  `PanelHelper/SettingsComponents.swift`、`PermissionsSettingsView.swift`、`UpdatesSettingsView.swift`、
  `AboutSettingsView.swift`；`PanelHelper/Sources/UpdateHarness/main.swift`（dev-only E2E harness）；
  `PanelHelper/scripts/sign-update.sh`；`docs/releases/v0.5.0.md`（发布时）。
- 无新第三方依赖。

### 5.12 风险与实现阶段必须先验证的点

1. **自签名 TCC 保留真机验证**：DR 稳定已由 spike 证明；仍需在 27.3 上真实授权后跨自签名版本更新
   验证授权保留（若系统仍重置，则 UI/文档改为“更新后自动打开引导重新授权”，不虚报）。
2. **App Management / 自替换**：macOS 13+ 对 App 修改其他 App 有 App Management 保护；轻跳替换自身
   是否需要用户授权或会被拒绝，需在 27.3 上实测（测试副本放 `/Applications` 或临时目录）。若被阻断：
   捕获失败并回退到“在 Finder 中显示已下载 zip + 手动替换”，并调整宣传文案。
3. **首次打开自签名包**：从浏览器下载仍受 Gatekeeper 隔离；README/Release notes 保留右键打开/xattr 指引；
   应用内更新包无 quarantine 应可直接重启。
4. **持久化与兼容**：`ReleaseInfo` 新增 `asset` 后 `GitHubReleaseDecoder` 的旧测试 fixture 需更新；
   旧 `settings.json` 不受影响。
5. **更新期间退出/断电**：helper 在应用退出后才替换；若用户取消或应用崩溃，staging 可能残留隐藏
   `.hop-update-*` 目录（`0700`），下次安装清理同名新目录，应用启动时可选做超过 24h 残留清理。

## 6. 关键决策记录

- 应用内更新由用户点击触发，自动检查只取元数据；不做静默安装。
- 检查与菜单守卫统一由 `UpdateState.canStartCheck` / `hasPendingUpdate` 决定；失败态、下载/安装进行中
  不被手动/自动检查覆盖；取消下载按 `skippedVersion` 恢复 skipped 状态。
- 启动自动打开只走一个决策 `LaunchPresentationPolicy`：首次配置引导优先于“已更新到 vX”成功横幅；
  `lastUpdatedToVersion` 在启动时播种到内存后立即从磁盘清空。
- 安装障碍在下载前与替换前各检查一次；下载前命中不下载，替换前命中保留 zip 供“在 Finder 中显示”。
- 生产代码不加入任何绕过主机白名单/摘要/签名校验的环境变量；进程级 E2E 用不随 App 分发的
  `UpdateHarness` 通过依赖注入完成，真实网络路径用 v0.5.0→v0.5.1 实际更新验证。
- `HopUpdatePublicKey` 直接提交在 Info.plist（发布构建必须非空），运行签名类型由
  `AppSignature.current()` 从代码签名证书/Team ID 检测，不用公钥是否存在当代理。
- 校验链：GitHub asset sha256 digest 必检 + Ed25519 `.sig`（`HopUpdatePublicKey` 配置后必检）+
  zip/app 校验 + `codesign --verify`；信任锚由 Ed25519 私钥（发布方掌控）与 GitHub 账号共同构成。
- 安装采用同卷 staging + detached shell helper 原子替换/回滚 + `open -n` 重启；不提权、不沙盒、
  不支持只读/Translocation 位置（明确提示并回退）。
- 自签名证书 `Hop Release Signing` 替代 ad-hoc 发布签名；v0.4.0 → v0.5.0 一次性手动安装并重新
  授权；之后应用内更新保留授权（待真机确认）。
- UI 重做为侧边栏 + 卡片 + 图标状态瓦片 + 步骤条 + 更新进度卡；不再使用顶部分段控件，保留原
  事实性文案（长说明折叠）。
- `设置…` 保留当前栏（修复 v0.4.0 deferred minor #3）；`辅助功能权限` 强制权限栏；`检查更新…`
  打开更新栏并按需手动检查。

## 7. 留给实现者的细节

- 卡片阴影强度、圆角细节、图标底块颜色搭配、SF Symbols 最终选型（可替换为语义相近符号）。
- release notes 滚动区的高度与滚动条样式；进度百分比取整方式。
- staging/备份目录命名细节（保持隐藏前缀与 `0700`）；脚本模板实现细节（满足 §5.5 约束即可）。
- `UpdateInstaller` 的 `Process` 启动参数细节（`/bin/sh`、null 设备、working directory）。
- Ed25519 密钥生成/备份命令的具体写法（只需与 `sign-update.sh` 和文档一致）。
- 自签名证书用 RSA 2048 还是 ECDSA P-256（两者都可行；建议 P-256，体积小）。
