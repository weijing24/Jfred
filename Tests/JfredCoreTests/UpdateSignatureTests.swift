import Foundation
import Testing
@testable import JfredCore

struct UpdateSignatureTests {
    @Test func requirementMatchesTheCodesignScript() throws {
        let script = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // JfredCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repository root
            .appendingPathComponent("scripts/codesign-app.sh")
        let text = try String(contentsOf: script, encoding: .utf8)
        let prefix = "release_requirement='"
        let lines = text.split(separator: "\n").filter { $0.hasPrefix(prefix) }
        try #require(lines.count == 1, "scripts/codesign-app.sh must set release_requirement exactly once")
        let line = lines[0]
        #expect(line.hasSuffix("'"))
        let value = String(line.dropFirst(prefix.count).dropLast())
        #expect(value == UpdateSignature.requirement)
    }

    @Test func requirementPinsTheBundleIdAndOneCertificate() {
        let prefix = "identifier \"\(AppUpdateFeed.bundleIdentifier)\" and certificate leaf = H\""
        let requirement = UpdateSignature.requirement
        #expect(requirement.hasPrefix(prefix))
        #expect(requirement.hasSuffix("\""))
        let hash = String(requirement.dropFirst(prefix.count).dropLast())
        #expect(hash.range(of: "^[0-9a-f]{40}$", options: .regularExpression) != nil)
    }

    @Test func verifyArgumentsPinTheRequirementAsLiteralSource() {
        let arguments = UpdateSignature.verifyArguments(appPath: "/tmp/JfredUpdate-x/Jfred.app")
        #expect(arguments == [
            "--verify", "--deep", "--strict",
            "--test-requirement", "=" + UpdateSignature.requirement,
            "/tmp/JfredUpdate-x/Jfred.app",
        ])
    }

    /// An ad-hoc signature is valid, so a plain `--verify --deep --strict`
    /// accepts it. The pinned check must reject it with codesign's
    /// "requirement not satisfied" status, which also proves the arguments parse.
    @Test func adHocSignedBundleFailsThePinnedCheck() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("jfred-signature-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Jfred.app", isDirectory: true)
        let macOS = app.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: macOS.appendingPathComponent("Jfred").path)
        let plist: [String: Any] = [
            "CFBundleIdentifier": AppUpdateFeed.bundleIdentifier,
            "CFBundleExecutable": "Jfred",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "0.0.1",
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: app.appendingPathComponent("Contents/Info.plist"))

        #expect(try codesign(["--force", "--sign", "-", app.path]) == 0)
        #expect(try codesign(["--verify", "--deep", "--strict", app.path]) == 0)
        #expect(try codesign(UpdateSignature.verifyArguments(appPath: app.path)) == UpdateSignature.requirementNotSatisfiedStatus)
    }

    @Test func officialManifestURLAcceptsLatestAndVersionedPathsOnly() {
        let latest = AppUpdateFeed.latestManifestURL()
        #expect(latest.absoluteString == "https://github.com/weijing24/Jfred/releases/latest/download/release-manifest.json")
        #expect(AppUpdateFeed.manifestName == "release-manifest.json")
        #expect(AppUpdateFeed.isOfficialManifestURL(latest))
        #expect(AppUpdateFeed.isOfficialManifestURL(URL(string: "https://GitHub.com/weijing24/Jfred/releases/latest/download/release-manifest.json")!))
        #expect(AppUpdateFeed.isOfficialManifestURL(URL(string: "https://github.com/weijing24/Jfred/releases/download/v1.2.3/release-manifest.json")!))
        #expect(AppUpdateFeed.isOfficialManifestURL(URL(string: "https://github.com/weijing24/Jfred/releases/download/v10.0.0/release-manifest.json")!))

        #expect(!AppUpdateFeed.isOfficialManifestURL(URL(string: "http://github.com/weijing24/Jfred/releases/latest/download/release-manifest.json")!))
        #expect(!AppUpdateFeed.isOfficialManifestURL(URL(string: "https://github.com:443/weijing24/Jfred/releases/latest/download/release-manifest.json")!))
        #expect(!AppUpdateFeed.isOfficialManifestURL(URL(string: "https://user:secret@github.com/weijing24/Jfred/releases/latest/download/release-manifest.json")!))
        #expect(!AppUpdateFeed.isOfficialManifestURL(URL(string: "https://github.com/weijing24/Jfred/releases/latest/download/release-manifest.json?raw=1")!))
        #expect(!AppUpdateFeed.isOfficialManifestURL(URL(string: "https://github.com/weijing24/Jfred/releases/latest/download/release-manifest.json#notes")!))
        #expect(!AppUpdateFeed.isOfficialManifestURL(URL(string: "https://github.com.evil/weijing24/Jfred/releases/latest/download/release-manifest.json")!))
        #expect(!AppUpdateFeed.isOfficialManifestURL(URL(string: "https://evilgithub.com/weijing24/Jfred/releases/latest/download/release-manifest.json")!))
        #expect(!AppUpdateFeed.isOfficialManifestURL(URL(string: "https://objects.githubusercontent.com/weijing24/Jfred/releases/latest/download/release-manifest.json")!))
        #expect(!AppUpdateFeed.isOfficialManifestURL(URL(string: "https://github.com/other/Jfred/releases/latest/download/release-manifest.json")!))
        #expect(!AppUpdateFeed.isOfficialManifestURL(URL(string: "https://github.com/weijing24/Jfred/releases/download/v1.2/release-manifest.json")!))
        #expect(!AppUpdateFeed.isOfficialManifestURL(URL(string: "https://github.com/weijing24/Jfred/releases/download/1.2.3/release-manifest.json")!))
        #expect(!AppUpdateFeed.isOfficialManifestURL(URL(string: "https://github.com/weijing24/Jfred/releases/download/v1.2.3-beta/release-manifest.json")!))
        #expect(!AppUpdateFeed.isOfficialManifestURL(URL(string: "https://github.com/weijing24/Jfred/releases/download/V1.2.3/release-manifest.json")!))
        #expect(!AppUpdateFeed.isOfficialManifestURL(URL(string: "https://github.com/weijing24/Jfred/releases/latest/download/other.json")!))
    }

    @Test func releaseManifestParsesAsOneGitHubRelease() throws {
        let sha = String(repeating: "ab", count: 32)
        let manifest = """
        [{"tag_name":"v1.2.3","body":"Ship the manifest.","prerelease":false,"draft":false,"assets":[{"name":"Jfred-1.2.3-arm64.dmg","browser_download_url":"https://github.com/weijing24/Jfred/releases/download/v1.2.3/Jfred-1.2.3-arm64.dmg","size":42,"digest":"sha256:\(sha)"}]}]
        """
        let catalog = try AppUpdateFeed.parse(Data(manifest.utf8), architecture: "arm64")
        #expect(catalog.publishedCount == 1)
        let release = try #require(catalog.releases.first)
        #expect(release.version == "1.2.3")
        #expect(release.tag == "v1.2.3")
        #expect(release.notes == "Ship the manifest.")
        #expect(!release.prerelease)
        #expect(release.asset.name == "Jfred-1.2.3-arm64.dmg")
        #expect(release.asset.byteCount == 42)
        #expect(release.asset.sha256 == sha)
        #expect(release.asset.downloadURL.absoluteString == "https://github.com/weijing24/Jfred/releases/download/v1.2.3/Jfred-1.2.3-arm64.dmg")
    }

    @Test func httpFailureMessageNamesRateLimitsAndOtherStatuses() {
        let utc = TimeZone(secondsFromGMT: 0)!
        let reset = "1735693200" // 2025-01-01 01:00:00 UTC
        let limited = AppUpdateFeed.httpFailureMessage(
            statusCode: 403,
            rateLimitRemaining: " 0 ",
            rateLimitResetUnix: reset,
            now: Date(timeIntervalSince1970: 1_735_689_600),
            timeZone: utc
        )
        #expect(limited == "GitHub API rate limit exceeded (resets at 01:00). Try again later or switch proxy node.")

        let noReset = AppUpdateFeed.httpFailureMessage(
            statusCode: 429,
            rateLimitRemaining: nil,
            rateLimitResetUnix: nil,
            now: Date(timeIntervalSince1970: 0),
            timeZone: utc
        )
        #expect(noReset == "GitHub API rate limit exceeded. Try again later or switch proxy node.")
        #expect(AppUpdateFeed.httpFailureMessage(statusCode: 429, rateLimitRemaining: "0", rateLimitResetUnix: "soon", timeZone: utc) == noReset)
        #expect(AppUpdateFeed.httpFailureMessage(statusCode: 429, rateLimitRemaining: "0", rateLimitResetUnix: "0", timeZone: utc) == noReset)

        let forbidden = AppUpdateFeed.httpFailureMessage(
            statusCode: 403,
            rateLimitRemaining: "12",
            rateLimitResetUnix: reset,
            timeZone: utc
        )
        #expect(forbidden == "Couldn't check for updates (HTTP 403). Check the network and try again.")
        #expect(AppUpdateFeed.httpFailureMessage(statusCode: 502, rateLimitRemaining: "0", rateLimitResetUnix: reset, timeZone: utc) == "Couldn't check for updates (HTTP 502). Check the network and try again.")
    }

    private func codesign(_ arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }
}
