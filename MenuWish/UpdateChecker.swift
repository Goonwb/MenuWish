import Foundation

struct ReleaseDetails: Equatable, Sendable {
    let version: String
    let page: URL
    // nil means the fallback could only retrieve the version; empty means no notes were published.
    let notes: String?
    var installer: ReleaseInstaller? = nil

    var displayVersion: String {
        UpdateChecker.normalizedVersionString(version)
    }
}

enum UpdateCheckResult: Equatable, Sendable {
    case available(ReleaseDetails)
    case upToDate(ReleaseDetails)
    case noRelease
}

enum UpdateCheckError: Error, Sendable {
    case httpStatus(Int)
    case invalidRelease
    case invalidResponse
}

enum UpdateChecker {
    static let repositoryURL = URL(string: "https://github.com/Goonwb/MenuWish")!
    static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/Goonwb/MenuWish/releases/latest")!

    private struct Release: Decodable {
        let tag_name: String
        let html_url: URL
        let draft: Bool
        let prerelease: Bool
        let body: String?
        let assets: [ReleaseInstaller.Asset]?
    }

    static func checkLatestRelease(currentVersion: String) async throws -> UpdateCheckResult {
        try Task.checkCancellation()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: latestReleaseAPIURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("MenuWish/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else {
            throw UpdateCheckError.invalidResponse
        }

        if [403, 429].contains(http.statusCode) {
            return try await checkViaWebFallback(session: session, currentVersion: currentVersion)
        }

        return try result(data: data, statusCode: http.statusCode, currentVersion: currentVersion)
    }

    private static func checkViaWebFallback(session: URLSession, currentVersion: String) async throws -> UpdateCheckResult {
        var headRequest = URLRequest(
            url: repositoryURL.appendingPathComponent("releases/latest"),
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 20
        )
        headRequest.httpMethod = "HEAD"
        headRequest.setValue("MenuWish/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (_, response) = try await session.data(for: headRequest)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else {
            throw UpdateCheckError.invalidResponse
        }

        let baseResult = try resultFromRedirect(url: http.url, statusCode: http.statusCode, currentVersion: currentVersion)
        switch baseResult {
        case .noRelease:
            return .noRelease
        case let .available(details):
            let notes = await fetchFallbackReleaseNotes(session: session, releasePage: details.page)
            return .available(ReleaseDetails(version: details.version, page: details.page, notes: notes, installer: nil))
        case let .upToDate(details):
            let notes = await fetchFallbackReleaseNotes(session: session, releasePage: details.page)
            return .upToDate(ReleaseDetails(version: details.version, page: details.page, notes: notes, installer: nil))
        }
    }

    private static func fetchFallbackReleaseNotes(session: URLSession, releasePage: URL) async -> String? {
        let request = URLRequest(
            url: repositoryURL.appendingPathComponent("releases.atom"),
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 10
        )
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else {
            return nil
        }
        return notesFromFeed(data: data, releasePage: releasePage)
    }

    static func result(data: Data, statusCode: Int, currentVersion: String) throws -> UpdateCheckResult {
        if statusCode == 404 { return .noRelease }
        guard statusCode == 200 else { throw UpdateCheckError.httpStatus(statusCode) }
        guard let release = try? JSONDecoder().decode(Release.self, from: data),
              !release.draft, !release.prerelease,
              release.html_url.scheme == "https",
              release.html_url.host == "github.com",
              release.html_url.path.hasPrefix("/Goonwb/MenuWish/releases/tag/"),
              versionParts(release.tag_name) != nil else {
            throw UpdateCheckError.invalidRelease
        }
        let installers = (release.assets ?? []).compactMap { ReleaseInstaller(asset: $0, tag: release.tag_name) }
        // Prefer ZIP when available (faster extraction without mounting a disk image), otherwise use DMG.
        let installer = installers.first(where: { $0.kind == .zip }) ?? installers.first
        let details = ReleaseDetails(
            version: release.tag_name,
            page: release.html_url,
            notes: release.body?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            installer: installer
        )
        return try compare(details, currentVersion: currentVersion)
    }

    /// Public release redirects remain available when the unauthenticated API is rate limited.
    static func resultFromRedirect(url: URL?, statusCode: Int, currentVersion: String) throws -> UpdateCheckResult {
        if statusCode == 404 { return .noRelease }
        guard statusCode == 200 else { throw UpdateCheckError.httpStatus(statusCode) }
        guard let url, url.scheme == "https", url.host == "github.com",
              url.path.hasPrefix("/Goonwb/MenuWish/releases/tag/") else {
            throw UpdateCheckError.invalidRelease
        }
        return try compare(ReleaseDetails(version: url.lastPathComponent, page: url, notes: nil), currentVersion: currentVersion)
    }

    /// The public Atom feed is a best-effort notes fallback. The latest stable
    /// release was already determined by GitHub's redirect, not by feed order.
    static func notesFromFeed(data: Data, releasePage: URL) -> String? {
        guard data.count <= 2_000_000,
              let feed = try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]),
              let entries = feed.rootElement()?.elements(forName: "entry"),
              let entry = entries.first(where: { entry in
                  entry.elements(forName: "link").contains {
                      $0.attribute(forName: "href")?.stringValue == releasePage.absoluteString
                  }
              }), let content = entry.elements(forName: "content").first else { return nil }
        let body = content.stringValue ?? ""
        guard content.attribute(forName: "type")?.stringValue == "html" else {
            return body.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let html = try? XMLDocument(xmlString: "<html><body>\(body)</body></html>",
            options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever]),
              let root = html.rootElement() else { return nil }
        return feedText(root)
            .replacingOccurrences(of: #"\n[\t ]*\n(?:[\t ]*\n)+"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func feedText(_ node: XMLNode) -> String {
        if node.kind == .text { return node.stringValue ?? "" }
        let name = node.name?.lowercased() ?? ""
        if ["script", "style", "img", "svg"].contains(name) { return "" }
        let text = (node.children ?? []).map(feedText).joined()
        switch name {
        case "br": return "\n"
        case "hr": return "\n\n---\n\n"
        case "h1", "h2", "h3", "h4", "h5", "h6": return "\n## \(text)\n"
        case "li": return "\n- " + text.trimmingCharacters(in: .whitespacesAndNewlines)
        case "p", "div", "ul", "ol": return "\n" + text + "\n"
        case "strong", "b": return "**\(text)**"
        default: return text
        }
    }

    private static func compare(_ release: ReleaseDetails, currentVersion: String) throws -> UpdateCheckResult {
        guard let latest = versionParts(release.version), let current = versionParts(currentVersion) else {
            throw UpdateCheckError.invalidRelease
        }

        for index in 0..<max(latest.count, current.count) {
            let lhs = index < latest.count ? latest[index] : 0
            let rhs = index < current.count ? current[index] : 0
            if lhs > rhs { return .available(release) }
            if lhs < rhs { return .upToDate(release) }
        }
        return .upToDate(release)
    }

    static func normalizedVersionString(_ value: String) -> String {
        var version = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if version.lowercased().hasPrefix("v") {
            version.removeFirst()
        }
        return version
    }

    static func versionParts(_ value: String) -> [Int]? {
        let version = normalizedVersionString(value)
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...4).contains(parts.count),
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy({ $0.isASCII && $0.isNumber }) }) else { return nil }
        let numbers = parts.compactMap { Int($0) }
        return numbers.count == parts.count ? numbers : nil
    }

    static func versionsEqual(_ lhs: String, _ rhs: String) -> Bool {
        guard let a = versionParts(lhs), let b = versionParts(rhs) else { return false }
        let count = max(a.count, b.count)
        for index in 0..<count {
            let left = index < a.count ? a[index] : 0
            let right = index < b.count ? b[index] : 0
            if left != right { return false }
        }
        return true
    }

    static func isNewerVersion(_ candidate: String, than baseline: String) -> Bool {
        guard let a = versionParts(candidate), let b = versionParts(baseline) else { return false }
        let count = max(a.count, b.count)
        for index in 0..<count {
            let left = index < a.count ? a[index] : 0
            let right = index < b.count ? b[index] : 0
            if left > right { return true }
            if left < right { return false }
        }
        return false
    }
}
