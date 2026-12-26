import Foundation

public struct SemanticVersion: Equatable, Comparable, Codable, CustomStringConvertible, Sendable {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int = 0, patch: Int = 0) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public init?(_ raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") {
            text.removeFirst()
        }
        guard !text.isEmpty else { return nil }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(part) else {
                return nil
            }
            numbers.append(value)
        }
        major = numbers[0]
        minor = numbers.count > 1 ? numbers[1] : 0
        patch = numbers.count > 2 ? numbers[2] : 0
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    public var description: String {
        "\(major).\(minor).\(patch)"
    }
}

public struct ReleaseAsset: Equatable, Codable, Sendable {
    public let name: String
    public let size: Int
    public let downloadURL: URL
    public let sha256: String
    public let signatureURL: URL?

    public init(name: String, size: Int, downloadURL: URL, sha256: String, signatureURL: URL?) {
        self.name = name
        self.size = size
        self.downloadURL = downloadURL
        self.sha256 = sha256
        self.signatureURL = signatureURL
    }
}

public struct ReleaseInfo: Equatable, Codable, Sendable {
    public let version: SemanticVersion
    public let tagName: String
    public let title: String
    public let notes: String
    public let releasePageURL: URL
    public let publishedAt: Date?
    public let asset: ReleaseAsset

    public init(
        version: SemanticVersion,
        tagName: String,
        title: String,
        notes: String,
        releasePageURL: URL,
        publishedAt: Date?,
        asset: ReleaseAsset
    ) {
        self.version = version
        self.tagName = tagName
        self.title = title
        self.notes = notes
        self.releasePageURL = releasePageURL
        self.publishedAt = publishedAt
        self.asset = asset
    }
}

public enum UpdateCheckError: Error, Equatable, Sendable {
    case invalidResponse
    case httpStatus(Int)
    case invalidReleasePageURL
    case invalidVersion(String)
    case decodingFailed
    case missingUpdateAsset
    case invalidDigest
    case missingSignature
    case invalidDownloadURL
}

public enum GitHubReleaseDecoder {
    private struct Payload: Decodable {
        struct Asset: Decodable {
            let name: String?
            let size: Int?
            let digest: String?
            let browserDownloadURL: String?

            private enum CodingKeys: String, CodingKey {
                case name
                case size
                case digest
                case browserDownloadURL = "browser_download_url"
            }
        }

        let tagName: String?
        let name: String?
        let body: String?
        let htmlURL: String?
        let publishedAt: String?
        let draft: Bool?
        let prerelease: Bool?
        let assets: [Asset]?

        private enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case name
            case body
            case htmlURL = "html_url"
            case publishedAt = "published_at"
            case draft
            case prerelease
            case assets
        }
    }

    public static func validateReleasePageURL(_ raw: String?) -> URL? {
        guard let raw,
              let url = URL(string: raw),
              url.scheme == "https",
              url.host == "github.com",
              url.path.hasPrefix("/liuzhon4/hop/releases/") else {
            return nil
        }
        return url
    }

    public static func validateDownloadURL(_ raw: String?) -> URL? {
        guard let raw,
              let url = URL(string: raw),
              url.scheme == "https",
              url.host == "github.com",
              url.path.hasPrefix("/liuzhon4/hop/releases/download/") else {
            return nil
        }
        return url
    }

    public static func decode(data: Data) throws -> ReleaseInfo {
        let payload: Payload
        do {
            payload = try JSONDecoder().decode(Payload.self, from: data)
        } catch {
            throw UpdateCheckError.decodingFailed
        }
        if payload.draft == true || payload.prerelease == true {
            throw UpdateCheckError.decodingFailed
        }
        let tag = payload.tagName ?? ""
        guard let version = SemanticVersion(tag) else {
            throw UpdateCheckError.invalidVersion(tag)
        }
        guard let pageURL = validateReleasePageURL(payload.htmlURL) else {
            throw UpdateCheckError.invalidReleasePageURL
        }
        let trimmedName = payload.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (trimmedName?.isEmpty == false ? trimmedName : nil) ?? "v\(version)"
        let notes = payload.body ?? ""
        let publishedAt = payload.publishedAt.flatMap(parseISO8601)
        let asset = try decodeAsset(assets: payload.assets ?? [], version: version)
        return ReleaseInfo(
            version: version,
            tagName: tag,
            title: title,
            notes: notes,
            releasePageURL: pageURL,
            publishedAt: publishedAt,
            asset: asset
        )
    }

    private static func decodeAsset(assets: [Payload.Asset], version: SemanticVersion) throws -> ReleaseAsset {
        let zipName = "Hop-\(version.description).zip"
        guard let zip = assets.first(where: { $0.name == zipName }) else {
            throw UpdateCheckError.missingUpdateAsset
        }
        guard let downloadURL = validateDownloadURL(zip.browserDownloadURL) else {
            throw UpdateCheckError.invalidDownloadURL
        }
        let hexDigest = try normalizedSHA256(zip.digest)
        var signatureURL: URL?
        if let signature = assets.first(where: { $0.name == "\(zipName).sig" }) {
            guard let url = validateDownloadURL(signature.browserDownloadURL) else {
                throw UpdateCheckError.invalidDownloadURL
            }
            signatureURL = url
        }
        return ReleaseAsset(
            name: zipName,
            size: zip.size ?? 0,
            downloadURL: downloadURL,
            sha256: hexDigest,
            signatureURL: signatureURL
        )
    }

    private static func normalizedSHA256(_ raw: String?) throws -> String {
        guard let raw else { throw UpdateCheckError.invalidDigest }
        let lowered = raw.lowercased()
        let prefix = "sha256:"
        guard lowered.hasPrefix(prefix) else { throw UpdateCheckError.invalidDigest }
        let hex = String(lowered.dropFirst(prefix.count))
        guard hex.count == 64, hex.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
            throw UpdateCheckError.invalidDigest
        }
        return hex
    }

    private static func parseISO8601(_ raw: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: raw) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: raw)
    }
}

public enum UpdateAvailability: Equatable, Sendable {
    case upToDate(current: SemanticVersion)
    case available(ReleaseInfo, skipped: Bool)
}

public enum UpdateEvaluator {
    public static func evaluate(current: SemanticVersion, release: ReleaseInfo, skippedVersion: String?) -> UpdateAvailability {
        guard release.version > current else {
            return .upToDate(current: current)
        }
        return .available(release, skipped: release.version.description == skippedVersion)
    }
}

public enum UpdateSchedule {
    public static let interval: TimeInterval = 86_400

    public static func isDue(lastCheck: Date?, now: Date) -> Bool {
        guard let lastCheck else { return true }
        let elapsed = now.timeIntervalSince(lastCheck)
        return elapsed < 0 || elapsed >= interval
    }
}

public enum UpdateAlertPolicy {
    public static func shouldAutoNotify(release: ReleaseInfo, skippedVersion: String?, notifiedVersion: String?) -> Bool {
        let version = release.version.description
        return version != skippedVersion && version != notifiedVersion
    }
}

public protocol ReleaseFetching: Sendable {
    func fetchLatestRelease() async throws -> ReleaseInfo
}

public final class GitHubReleaseClient: ReleaseFetching, @unchecked Sendable {
    public static let endpoint = URL(string: "https://api.github.com/repos/liuzhon4/hop/releases/latest")!

    private let session: URLSession
    private let userAgent: String

    public init(userAgent: String, session: URLSession? = nil) {
        self.userAgent = userAgent
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 10
            configuration.timeoutIntervalForResource = 15
            configuration.httpCookieStorage = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: configuration)
        }
    }

    public func fetchLatestRelease() async throws -> ReleaseInfo {
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "GET"
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw UpdateCheckError.invalidResponse
        }
        guard http.statusCode == 200 else {
            throw UpdateCheckError.httpStatus(http.statusCode)
        }
        return try GitHubReleaseDecoder.decode(data: data)
    }
}
