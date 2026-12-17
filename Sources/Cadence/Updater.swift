import AppKit
import Foundation
import Observation

/// A release published on GitHub.
struct ReleaseInfo: Equatable {
    let version: String
    let notes: String
    let downloadURL: URL
    let pageURL: URL
}

/// Checks GitHub Releases for a newer Cadence, shows the update prompt, and installs updates.
///
/// - At launch and then once a day (if automatic checks are on) it looks for a newer release and prompts.
/// - With automatic installs on, it downloads the update quietly and swaps it in when Cadence quits.
/// - "Remind Me Later" hides the prompt for the next 5 launches.
/// - "Update" downloads the release zip, checks it is Cadence, swaps it in and relaunches.
@MainActor
@Observable
final class Updater {
    enum Phase: Equatable {
        case idle
        case checking
        case upToDate
        case available(ReleaseInfo)
        case downloading(Double)
        case installing
        case failed(String)
    }

    static let repository = "sachinth19/Cadence"
    static let snoozeLaunches = 5

    private(set) var phase: Phase = .idle
    /// Drives the update sheet.
    var isPromptShown = false
    private(set) var automaticChecks: Bool
    /// Download updates without asking and install them when Cadence quits.
    private(set) var autoInstall: Bool
    private(set) var lastChecked: Date?
    /// An update that's downloaded and waiting for Cadence to quit.
    private(set) var readyToInstall: ReleaseInfo?
    @ObservationIgnored private var pendingApp: URL?
    @ObservationIgnored private var dailyTimer: Timer?
    @ObservationIgnored private var quitObserver: NSObjectProtocol?

    private let defaults = UserDefaults.standard
    @ObservationIgnored private var didHandleLaunch = false

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    var availableRelease: ReleaseInfo? {
        if case .available(let release) = phase { return release }
        return nil
    }

    init() {
        automaticChecks = defaults.object(forKey: "update.automatic") as? Bool ?? true
        autoInstall = defaults.bool(forKey: "update.autoInstall")
        lastChecked = defaults.object(forKey: "update.lastChecked") as? Date
        quitObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.installPendingOnQuit() }
        }
    }

    // MARK: Launch

    /// Call once per app launch.
    func appLaunched() {
        guard !didHandleLaunch else { return }
        didHandleLaunch = true
        startDailyChecks()
        guard automaticChecks else { return }
        let snoozed = defaults.integer(forKey: "update.snoozeLaunches")
        if snoozed > 0 {
            // "Remind Me Later" is counting down; skip this launch.
            defaults.set(snoozed - 1, forKey: "update.snoozeLaunches")
            return
        }
        Task { await check(userInitiated: false) }
    }

    /// While Cadence stays open, looks again once a day.
    private func startDailyChecks() {
        let t = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.automaticChecks, self.readyToInstall == nil, !self.isPromptShown else { return }
                if let last = self.lastChecked, Date().timeIntervalSince(last) < 86_400 { return }
                if self.defaults.integer(forKey: "update.snoozeLaunches") > 0 { return }
                Task { await self.check(userInitiated: false) }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        dailyTimer = t
    }

    // MARK: Checking

    /// From the menu or Settings: always shows the result.
    func checkNow() {
        Task { await check(userInitiated: true) }
    }

    func check(userInitiated: Bool) async {
        guard phase != .checking, !isBusyInstalling else { return }
        phase = .checking
        if userInitiated { isPromptShown = true }

        do {
            let release = try await fetchLatestRelease()
            lastChecked = Date()
            defaults.set(lastChecked, forKey: "update.lastChecked")
            if Self.isVersion(release.version, newerThan: currentVersion) {
                phase = .available(release)
                if autoInstall && !userInitiated {
                    if readyToInstall?.version != release.version { await prepareQuietly(release) }
                } else {
                    isPromptShown = true
                }
            } else {
                phase = .upToDate
            }
        } catch {
            phase = .failed("Couldn't check for updates. \(error.localizedDescription)")
            if !userInitiated { phase = .idle }
        }
    }

    private var isBusyInstalling: Bool {
        switch phase {
        case .downloading, .installing: return true
        default: return false
        }
    }

    private func fetchLatestRelease() async throws -> ReleaseInfo {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: URL
        }
        struct Release: Decodable {
            let tag_name: String
            let body: String?
            let html_url: URL
            let assets: [Asset]
        }

        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repository)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Cadence/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15

        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.server }
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard let asset = release.assets.first(where: { $0.name.lowercased().hasSuffix(".zip") }) else {
            throw UpdateError.noDownload
        }
        return ReleaseInfo(
            version: release.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV")),
            notes: release.body ?? "",
            downloadURL: asset.browser_download_url,
            pageURL: release.html_url
        )
    }

    // MARK: Prompt buttons

    func remindLater() {
        defaults.set(Self.snoozeLaunches, forKey: "update.snoozeLaunches")
        isPromptShown = false
    }

    func cancel() {
        isPromptShown = false
        if case .failed = phase { phase = .idle }
        if phase == .upToDate { phase = .idle }
    }

    func setAutomaticChecks(_ on: Bool) {
        automaticChecks = on
        defaults.set(on, forKey: "update.automatic")
    }

    func setAutoInstall(_ on: Bool) {
        autoInstall = on
        defaults.set(on, forKey: "update.autoInstall")
        if on, let release = availableRelease, readyToInstall == nil {
            Task { await prepareQuietly(release) }
        }
    }

    /// Installs the downloaded update now and reopens Cadence.
    func restartToUpdate() {
        guard let app = pendingApp else { return }
        pendingApp = nil
        do {
            try relaunch(replacing: Bundle.main.bundleURL, with: app)
        } catch {
            phase = .failed("The update couldn't be installed. \(error.localizedDescription)")
        }
    }

    // MARK: Installing

    func installUpdate() {
        if pendingApp != nil {
            restartToUpdate()
            return
        }
        guard let release = availableRelease else { return }
        Task { await install(release) }
    }

    private func install(_ release: ReleaseInfo) async {
        do {
            let newApp = try await download(release)
            try relaunch(replacing: Bundle.main.bundleURL, with: newApp)
        } catch {
            phase = .failed("The update couldn't be installed. \(error.localizedDescription)")
        }
    }

    /// Downloads in the background; the update goes in when Cadence quits.
    private func prepareQuietly(_ release: ReleaseInfo) async {
        do {
            let newApp = try await download(release)
            pendingApp = newApp
            readyToInstall = release
            phase = .available(release)
        } catch {
            phase = .available(release)
        }
    }

    private func installPendingOnQuit() {
        guard let app = pendingApp else { return }
        pendingApp = nil
        try? startInstaller(replacing: Bundle.main.bundleURL, with: app, reopen: false)
    }

    /// Downloads and unpacks a release, checks it is Cadence, and returns the new app.
    private func download(_ release: ReleaseInfo) async throws -> URL {
        let appURL = Bundle.main.bundleURL
        let parent = appURL.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parent.path) else {
            throw UpdateError.notWritable(parent.path)
        }
        do {
            phase = .downloading(0)
            let work = FileManager.default.temporaryDirectory
                .appendingPathComponent("CadenceUpdate-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let zip = work.appendingPathComponent("Cadence.zip")
            try await Self.download(release.downloadURL, to: zip) { progress in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if case .downloading = self.phase { self.phase = .downloading(progress) }
                }
            }

            phase = .installing
            let unpacked = work.appendingPathComponent("unpacked", isDirectory: true)
            try await run("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path])

            guard let newApp = try FileManager.default
                .contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil)
                .first(where: { $0.pathExtension == "app" }) else { throw UpdateError.badArchive }
            let newInfo = Bundle(url: newApp)?.infoDictionary
            guard newInfo?["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier else {
                throw UpdateError.badArchive
            }
            return newApp
        }
    }

    /// Runs off the main thread; reports progress (0…1) about every 1%.
    nonisolated private static func download(
        _ url: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let (bytes, response) = try await URLSession.shared.bytes(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.server }
        let expected = max(response.expectedContentLength, 1)
        var data = Data()
        data.reserveCapacity(Int(expected))
        var lastReported = 0.0
        for try await byte in bytes {
            data.append(byte)
            let fraction = Double(data.count) / Double(expected)
            if fraction - lastReported >= 0.01 {
                lastReported = fraction
                progress(min(fraction, 1))
            }
        }
        try data.write(to: destination)
    }

    /// Hands over to a small script that waits for Cadence to quit, swaps the app and reopens it.
    private func relaunch(replacing appURL: URL, with newApp: URL) throws {
        try startInstaller(replacing: appURL, with: newApp, reopen: true)
        NSApp.terminate(nil)
    }

    /// Starts the script that swaps the app once Cadence has quit.
    private func startInstaller(replacing appURL: URL, with newApp: URL, reopen: Bool) throws {
        let script = """
        #!/bin/sh
        while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
        rm -rf "$2" && /usr/bin/ditto "$3" "$2" && /usr/bin/xattr -dr com.apple.quarantine "$2" 2>/dev/null
        if [ "$4" = "1" ]; then /usr/bin/open "$2"; fi
        """
        let scriptURL = newApp.deletingLastPathComponent().appendingPathComponent("install.sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            scriptURL.path,
            String(ProcessInfo.processInfo.processIdentifier),
            appURL.path,
            newApp.path,
            reopen ? "1" : "0",
        ]
        try process.run()
    }

    private func run(_ tool: String, _ arguments: [String]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.terminationHandler = { p in
                if p.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: UpdateError.badArchive)
                }
            }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
    }

    // MARK: Versions

    /// "0.11.0" > "0.10.2", "1.0" > "0.99.9".
    static func isVersion(_ a: String, newerThan b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}

enum UpdateError: LocalizedError {
    case server, noDownload, badArchive, notWritable(String)

    var errorDescription: String? {
        switch self {
        case .server: return "GitHub didn't respond as expected."
        case .noDownload: return "The latest release has no download attached yet."
        case .badArchive: return "The downloaded file isn't a valid Cadence app."
        case .notWritable(let path): return "Cadence can't replace itself in \(path). Download the update from the release page instead."
        }
    }
}
