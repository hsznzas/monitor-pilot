import AppKit
import CryptoKit
import Foundation

/// Self-update from GitHub Releases.
///
/// Each release carries MonitorPilot.zip and MonitorPilot.zip.sig. The .sig is an Ed25519
/// signature of the zip made with a private key that only lives in the release Mac's Keychain
/// (see release.sh). The public half is below, so a zip that was not signed by that key is never
/// installed, even if someone swapped the file on GitHub.
enum UpdateConfig {
    static let repo = "hsznzas/monitor-pilot"
    static let zipName = "MonitorPilot.zip"
    static let sigName = "MonitorPilot.zip.sig"
    static let publicKey = "Kxzv1eTkG5EeyOFxHyWkZvclCXPv4j69z5LcXdIjlb8="
    static let checkEvery: TimeInterval = 6 * 3600
}

struct Release: Equatable {
    let version: String
    let notes: String
    let zip: URL
    let sig: URL
    let page: URL
}

enum UpdateError: LocalizedError {
    case network(String)
    case noRelease
    case missingFiles
    case badSignature
    case wrongApp(String)
    case notNewer(String)
    case cantWrite(String)
    case translocated
    case step(String)

    var errorDescription: String? {
        switch self {
        case .network(let s): return "Could not reach GitHub (\(s))."
        case .noRelease: return "No release found on GitHub."
        case .missingFiles: return "The release is missing its zip or signature file."
        case .badSignature: return "The download failed its signature check, so it was not installed."
        case .wrongApp(let s): return "The download is not Monitor Pilot (\(s)), so it was not installed."
        case .notNewer(let v): return "The download is version \(v), which is not newer. Nothing changed."
        case .cantWrite(let p): return "Can't replace the app at \(p). Move Monitor Pilot to Applications and try again."
        case .translocated: return "macOS is running Monitor Pilot from a temporary copy. Move it to Applications, open it from there, then update."
        case .step(let s): return s
        }
    }
}

/// The parts that do real work. No UI, so the CLI can use them too.
enum UpdateEngine {
    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// "1.10" is newer than "1.9"; missing parts count as 0.
    static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            s.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")).split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        c.timeoutIntervalForResource = 300
        c.httpAdditionalHeaders = ["User-Agent": "MonitorPilot-Updater"]
        return URLSession(configuration: c)
    }()

    static func latestRelease() async throws -> Release {
        let url = URL(string: "https://api.github.com/repos/\(UpdateConfig.repo)/releases/latest")!
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let data: Data, resp: URLResponse
        do { (data, resp) = try await session.data(for: req) } catch { throw UpdateError.network(error.localizedDescription) }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 404 { throw UpdateError.noRelease }
        guard code == 200 else { throw UpdateError.network("HTTP \(code)") }
        struct Asset: Decodable { let name: String; let browser_download_url: URL }
        struct Payload: Decodable { let tag_name: String; let body: String?; let html_url: URL; let assets: [Asset] }
        let p: Payload
        do { p = try JSONDecoder().decode(Payload.self, from: data) } catch { throw UpdateError.network("unexpected reply") }
        guard let zip = p.assets.first(where: { $0.name == UpdateConfig.zipName })?.browser_download_url,
              let sig = p.assets.first(where: { $0.name == UpdateConfig.sigName })?.browser_download_url else {
            throw UpdateError.missingFiles
        }
        let version = p.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        return Release(version: version, notes: p.body ?? "", zip: zip, sig: sig, page: p.html_url)
    }

    static func verify(zip: Data, signatureText: String) -> Bool {
        guard let keyData = Data(base64Encoded: UpdateConfig.publicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              let sig = Data(base64Encoded: signatureText.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
        return key.isValidSignature(sig, for: zip)
    }

    /// Downloads, checks and swaps in the new app. Returns the installed version.
    /// The running copy keeps running; the caller relaunches.
    static func install(_ release: Release, progress: @Sendable (String) -> Void = { _ in }) async throws -> String {
        let target = Bundle.main.bundleURL
        if target.path.contains("/AppTranslocation/") { throw UpdateError.translocated }
        let folder = target.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: folder.path) else { throw UpdateError.cantWrite(folder.path) }

        let work = FileManager.default.temporaryDirectory.appendingPathComponent("MonitorPilot-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        progress("Downloading \(release.version)…")
        let zipData: Data, sigData: Data
        do {
            let (z, zr) = try await session.data(from: release.zip)
            let (s, sr) = try await session.data(from: release.sig)
            guard (zr as? HTTPURLResponse)?.statusCode == 200, (sr as? HTTPURLResponse)?.statusCode == 200 else {
                throw UpdateError.network("download failed")
            }
            zipData = z; sigData = s
        } catch let e as UpdateError { throw e } catch { throw UpdateError.network(error.localizedDescription) }

        progress("Checking the signature…")
        guard verify(zip: zipData, signatureText: String(decoding: sigData, as: UTF8.self)) else { throw UpdateError.badSignature }

        progress("Unpacking…")
        let zipFile = work.appendingPathComponent(UpdateConfig.zipName)
        try zipData.write(to: zipFile)
        let unpacked = work.appendingPathComponent("new")
        try run("/usr/bin/ditto", ["-x", "-k", zipFile.path, unpacked.path], "Could not unpack the download.")
        let newApp = unpacked.appendingPathComponent(target.lastPathComponent)
        let fallback = unpacked.appendingPathComponent("MonitorPilot.app")
        let app = FileManager.default.fileExists(atPath: newApp.path) ? newApp : fallback
        guard let info = Bundle(url: app)?.infoDictionary else { throw UpdateError.wrongApp("no app inside the zip") }
        let id = info["CFBundleIdentifier"] as? String ?? "?"
        guard id == Bundle.main.bundleIdentifier else { throw UpdateError.wrongApp(id) }
        let newVersion = info["CFBundleShortVersionString"] as? String ?? "0"
        guard isNewer(newVersion, than: currentVersion) else { throw UpdateError.notNewer(newVersion) }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path], "The new app's code seal is broken, so it was not installed.")
        _ = try? run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", app.path], "")

        progress("Installing…")
        try swapIn(app, at: target)
        return newVersion
    }

    /// Puts `app` where `target` is without ever leaving the user with no app.
    /// The new copy is first staged next to the target (same disk), so the swap itself is two renames
    /// that either happen fully or not at all.
    private static func swapIn(_ app: URL, at target: URL) throws {
        let fm = FileManager.default
        let folder = target.deletingLastPathComponent()
        let staged = folder.appendingPathComponent(".MonitorPilot-update.app")
        let old = folder.appendingPathComponent(".MonitorPilot-previous.app")
        try? fm.removeItem(at: staged)
        try? fm.removeItem(at: old)
        do {
            try fm.copyItem(at: app, to: staged)   // may cross disks; the live app is untouched
        } catch {
            try? fm.removeItem(at: staged)
            throw UpdateError.cantWrite(folder.path)
        }
        guard rename(target.path, old.path) == 0 else {
            try? fm.removeItem(at: staged)
            throw UpdateError.cantWrite(folder.path)
        }
        guard rename(staged.path, target.path) == 0 else {
            if rename(old.path, target.path) != 0 {
                throw UpdateError.step("The update stopped halfway. Your previous app is at \(old.path); rename it to \(target.lastPathComponent).")
            }
            try? fm.removeItem(at: staged)
            throw UpdateError.step("Could not put the new app in place, so the old one was kept.")
        }
        try? fm.removeItem(at: old)
    }

    @discardableResult
    private static func run(_ tool: String, _ args: [String], _ failure: String) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 && !failure.isEmpty { throw UpdateError.step(failure) }
        return p.terminationStatus
    }

    /// Waits for this process to quit, then opens the (new) app at the same path.
    /// Gives up after 60 s so it never opens the app at some random later moment.
    static func relaunchAfterExit() throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "i=0; while kill -0 \(getpid()) 2>/dev/null; do i=$((i+1)); [ $i -gt 300 ] && exit 0; sleep 0.2; done; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try p.run()
    }
}

/// Drives updates for the app UI: checks now and then, and installs on request.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    enum Phase: Equatable {
        case idle, checking, upToDate, available, working(String), failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var latest: Release?
    @Published private(set) var lastCheck: Date? = UserDefaults.standard.object(forKey: "updateLastCheck") as? Date
    @Published var autoCheck: Bool = UserDefaults.standard.object(forKey: "updateAutoCheck") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoCheck, forKey: "updateAutoCheck") }
    }
    @Published var autoInstall: Bool = UserDefaults.standard.bool(forKey: "updateAutoInstall") {
        didSet { UserDefaults.standard.set(autoInstall, forKey: "updateAutoInstall") }
    }

    var current: String { UpdateEngine.currentVersion }
    var updateAvailable: Bool { latest.map { UpdateEngine.isNewer($0.version, than: current) } ?? false }
    private var timer: Timer?

    func start() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            await checkIfDue()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            Task { @MainActor in await Updater.shared.checkIfDue() }
        }
    }

    private func checkIfDue() async {
        guard autoCheck else { return }
        if let last = lastCheck, Date().timeIntervalSince(last) < UpdateConfig.checkEvery { return }
        await check(quiet: true)
        if updateAvailable && autoInstall { await install() }
    }

    /// quiet: a background check doesn't show "you're up to date" or network errors.
    func check(quiet: Bool = false) async {
        if case .working = phase { return }
        phase = .checking
        do {
            let r = try await UpdateEngine.latestRelease()
            latest = r
            lastCheck = Date()
            UserDefaults.standard.set(lastCheck, forKey: "updateLastCheck")
            phase = updateAvailable ? .available : .upToDate
        } catch {
            phase = quiet ? (updateAvailable ? .available : .idle) : .failed(error.localizedDescription)
        }
    }

    private var installing = false
    private var installRun = 0

    func install() async {
        guard !installing else { return }
        installing = true
        defer { installing = false }
        if latest == nil { await check() }
        guard let r = latest, updateAvailable else { return }
        installRun += 1
        let run = installRun
        phase = .working("Starting…")
        do {
            let v = try await UpdateEngine.install(r) { msg in
                Task { @MainActor in
                    // Drop progress that arrives after this install already finished.
                    let u = Updater.shared
                    if u.installRun == run, case .working = u.phase { u.phase = .working(msg) }
                }
            }
            installRun += 1   // ends progress updates for this run
            do {
                try UpdateEngine.relaunchAfterExit()
            } catch {
                phase = .failed("Installed \(v). Quit and reopen Monitor Pilot to use it.")
                return
            }
            phase = .working("Installed \(v). Restarting…")
            try? await Task.sleep(nanoseconds: 400_000_000)
            NSApp.terminate(nil)
        } catch {
            installRun += 1
            phase = .failed(error.localizedDescription)
        }
    }
}
