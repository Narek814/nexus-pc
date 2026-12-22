import AppIntents
import Foundation
import NexusKit
import Observation

struct PCStatus: Equatable {
    var name: String
    var os: String
    var uptimeSeconds: Int
    var userSessionAvailable: Bool
}

struct RemoteApp: Identifiable, Equatable {
    let id: String
    let name: String
    let canClose: Bool
}

struct RemoteProfile: Identifiable, Equatable {
    let id: String
    let name: String
    let appCount: Int
}

/// One agent error: what the section shows (`lastError`) and a line in the Diagnostics log.
struct PCErrorRecord: Equatable, Identifiable {
    let id = UUID()
    let date: Date
    /// Section where it happened (`control`, `files`, …); `nil` if not known.
    let section: String?
    let code: String
    let details: ServerErrorDetails?
    /// The PC's own text: a fallback only, always visible in Diagnostics.
    let message: String
}

enum PowerCommand: Equatable {
    case shutdown(delaySeconds: Int)
    case restart(delaySeconds: Int)
    case sleep
    case lock
    case cancel
}

/// State of the paired PC and every action on it. One connection, re-established when needed.
@MainActor
@Observable
final class PCController {
    enum ConnectionState: Equatable {
        case notPaired
        case connecting
        case online
        case offline(String)
    }

    private(set) var pc: PairedPC?
    private(set) var state: ConnectionState = .notPaired
    private(set) var status: PCStatus?
    private(set) var capabilities: Set<String> = []
    private(set) var apps: [RemoteApp] = []
    private(set) var profiles: [RemoteProfile] = []
    private(set) var pendingPower: String?
    private(set) var metrics: MetricsReading?
    /// This iPhone's key fingerprint for the paired PC, as the agent's "devices" shows it (T3).
    private(set) var deviceKeyFingerprint: String?
    /// Last `system.hello` of the current connection (plan fields after `auth.prove`).
    private(set) var hello: AgentHello?
    /// Last agent error (code, details, PC message, section).
    private(set) var lastError: PCErrorRecord?
    /// Diagnostics log: the last `diagnosticsCapacity` agent errors, in memory only (never saved to disk).
    private(set) var diagnostics: [PCErrorRecord] = []
    static let diagnosticsCapacity = 50
    /// After `rate.limited` with `retryAfter`: "Try Again" stays disabled until this moment.
    private(set) var retryDisabledUntil: Date?
    /// The screen fell back to JPEG frames (`screen.videoUnavailable` or `plan.required`); shown in Diagnostics.
    private(set) var screenJpegFallback = false
    var banner: String?

    private var connection: NexusConnection?
    private var connecting = false
    /// Plan of the signed-in account; `nil` when signed out or not loaded yet.
    private var accountPlan: AccountPlan?
    private var planSync = PlanSync()

    init() {
        pc = PairingStore.load().first
        state = pc == nil ? .notPaired : .offline(String(localized: "state.connecting"))
        deviceKeyFingerprint = Self.keyFingerprint(for: pc)
    }

    func paired(_ newPC: PairedPC) {
        pc = newPC
        planSync.reset() // a run for the previous pairing must not hold back the new one
        deviceKeyFingerprint = Self.keyFingerprint(for: newPC)
        connection?.close()
        connection = nil
        Task { await refresh() }
    }

    func forget() {
        guard let pc else {
            return
        }
        connection?.close()
        connection = nil
        PairingStore.forget(pc)
        self.pc = nil
        planSync.reset()
        deviceKeyFingerprint = nil
        status = nil
        hello = nil
        capabilities = []
        lastError = nil
        diagnostics = []
        retryDisabledUntil = nil
        screenJpegFallback = false
        apps = []
        profiles = []
        state = .notPaired
    }

    /// Connects if needed, then reloads status, apps and profiles.
    func refresh() async {
        guard pc != nil else {
            return
        }
        await LiveActivities.endExpired()
        do {
            let connection = try await ensureConnection()
            try await load(using: connection)
            state = .online
            Task { await syncPlan() } // on its own: the answer may take almost a minute
        } catch {
            drop(error)
        }
    }

    // MARK: - Pro rights on the PC (PRO-SYNC-2, rules in `PlanSync`)

    /// The account plan became known, changed, or is gone (`nil`, signed out).
    func setAccountPlan(_ plan: AccountPlan?) {
        accountPlan = plan
        Task { await syncPlan() }
    }

    /// The server answered a purchase or a restore (`AccountModel.planConfirmations`).
    func purchaseConfirmed() {
        planSync.confirm()
        Task { await syncPlan() }
    }

    /// Asks the PC to refresh its rights when its plan differs from the account's. In the background: a failure
    /// never reaches the banner, `lastError`, Diagnostics or the "Try Again" pause.
    /// `refresh()` starts this again after a reload; equal plans end it in `begin`, before any network use.
    func syncPlan() async {
        guard state == .online, let pcId = pc?.pcId,
              let run = planSync.begin(pcId: pcId, accountPlan: accountPlan, hello: hello, now: Date()) else {
            return
        }
        // `forget()` and `paired()` drop the run, so a current run also means the same PC after every `await`.
        while planSync.isCurrent(run), let pc {
            let answer = await askForPlan(pc, run: run)
            switch planSync.received(answer, run: run, accountPlan: accountPlan, now: Date()) {
            case .stop:
                return
            case .reload:
                await refresh()
                // The main connection may have expired (sign-in lasts 1 h) and `refresh()` closed it: this reload is
                // ours, so reconnect once instead of leaving the app offline.
                if state != .online { await refresh() }
                return
            case let .wait(seconds):
                try? await Task.sleep(for: .seconds(seconds))
                guard planSync.resume(run: run, accountPlan: accountPlan, hello: hello, isOnline: state == .online) else {
                    return
                }
            }
        }
    }

    /// One `account.refresh` on its own connection: the agent runs the requests of one connection in turn, so on
    /// the main one a slow answer would hold up everything else.
    private func askForPlan(_ pc: PairedPC, run: Int) async -> PlanSync.Answer {
        do {
            let connection = try await PCSession.connect(pc)
            defer { connection.close() }
            guard planSync.isCurrent(run) else {
                return .connectionFailed // the PC was forgotten or replaced meanwhile: this answer is ignored
            }
            let result = try await connection.request(PlanSync.command, timeout: 60).unwrap()
            return .plan(result["plan"] as? String)
        } catch {
            return PlanSync.Answer(error: error)
        }
    }

    func perform(_ command: PowerCommand) async {
        let (type, payload, confirmed): (String, [String: Any], Bool) = switch command {
        case let .shutdown(delay): ("power.shutdown", ["delaySeconds": delay], true)
        case let .restart(delay): ("power.restart", ["delaySeconds": delay], true)
        case .sleep: ("power.sleep", [:], false)
        case .lock: ("power.lock", [:], false)
        case .cancel: ("power.cancel", [:], false)
        }
        await run(type, payload: payload, confirmed: confirmed) { [weak self] result in
            guard let self else { return }
            switch command {
            case .shutdown, .restart:
                let delay = result["delaySeconds"] as? Int ?? 0
                let isRestart: Bool
                if case .restart = command {
                    isRestart = true
                } else {
                    isRestart = false
                }
                let time = Self.duration(delay)
                if delay > 0 {
                    self.pendingPower = isRestart
                        ? String(localized: "banner.restart.in \(time)")
                        : String(localized: "banner.shutdown.in \(time)")
                    self.banner = isRestart
                        ? String(localized: "banner.restart.scheduled \(time)")
                        : String(localized: "banner.shutdown.scheduled \(time)")
                } else {
                    self.pendingPower = nil
                    self.banner = isRestart ? String(localized: "banner.restart.now") : String(localized: "banner.shutdown.now")
                }
                if delay > 0 {
                    let action: String
                    if case .restart = command {
                        action = "restart"
                    } else {
                        action = "shutdown"
                    }
                    LiveActivities.startCountdown(pcName: self.status?.name ?? self.pc?.name ?? "PC", action: action, endsAt: Date().addingTimeInterval(TimeInterval(delay)))
                }
            case .sleep:
                self.banner = String(localized: "banner.sleep")
                self.state = .offline(String(localized: "state.asleep"))
            case .lock:
                self.banner = String(localized: "banner.locked")
            case .cancel:
                self.pendingPower = nil
                self.banner = String(localized: "banner.shutdownCanceled")
                Task { await LiveActivities.endAll() }
            }
        }
    }

    func launch(_ app: RemoteApp) async {
        await run("apps.launch", payload: ["appId": app.id]) { [weak self] _ in
            self?.banner = String(localized: "banner.launched \(app.name)")
        }
    }

    /// From a widget link: the profile list may not be loaded yet.
    func runProfile(id: String) async {
        if profiles.isEmpty {
            await refresh()
        }
        if let profile = profiles.first(where: { $0.id == id }) {
            await runProfile(profile)
        } else {
            banner = String(localized: "banner.profileNotFound \(id)")
        }
    }

    func runProfile(_ profile: RemoteProfile) async {
        await run("profiles.run", payload: ["profileId": profile.id]) { [weak self] result in
            let started = result["started"] as? Int ?? 0
            let lighting = switch result["lighting"] as? String {
            case "applied": String(localized: "banner.profile.lighting.applied")
            case "unavailable": String(localized: "banner.profile.lighting.unavailable")
            case "noDevices": String(localized: "banner.profile.lighting.noDevices")
            default: ""
            }
            let summary = String(localized: "banner.profile.started \(profile.name) \(started) \(profile.appCount)")
            self?.banner = lighting.isEmpty ? summary : summary + " · " + lighting
        }
    }

    /// Read-only request for other screens (Monitoring). Reconnects once if authentication expired.
    /// `section` (e.g. `files`) goes to the Diagnostics log and clears that section's `plan.limit` notice on success.
    func fetch(_ type: String, payload: [String: Any] = [:], confirmed: Bool = false, timeout: TimeInterval = 15,
               section: String? = nil) async throws -> [String: Any] {
        do {
            var response = try await ensureConnection().request(type, payload: payload, confirmed: confirmed, timeout: timeout)
            if response.errorCode == "auth.required" {
                connection?.close()
                connection = nil
                response = try await ensureConnection().request(type, payload: payload, confirmed: confirmed, timeout: timeout)
            }
            let result = try response.unwrap()
            clearLimitNotice(section: section)
            return result
        } catch let error as NexusError {
            if case let .server(code, message, details) = error {
                record(code: code, details: details, message: message, section: section)
                throw error
            }
            drop(error)
            throw error
        }
    }

    func can(_ command: String) -> Bool {
        capabilities.contains(command)
    }

    /// Fingerprint of the public half of this phone's key for the PC; the private key stays in the Secure Enclave.
    private static func keyFingerprint(for pc: PairedPC?) -> String? {
        guard let pc, let signer = try? PairingStore.signer(for: pc) else {
            return nil
        }
        return DeviceCrypto.deviceKeyFingerprint(publicKey: signer.publicKeySPKI)
    }

    // MARK: - Internals

    private func run(_ type: String, payload: [String: Any] = [:], confirmed: Bool = false, section: String? = nil,
                     onSuccess: @escaping ([String: Any]) -> Void) async {
        do {
            let connection = try await ensureConnection()
            var response = try await connection.request(type, payload: payload, confirmed: confirmed)
            if response.errorCode == "auth.required" {
                // Authentication expired (1 h) or the device was revoked: reconnect once.
                self.connection?.close()
                self.connection = nil
                response = try await ensureConnection().request(type, payload: payload, confirmed: confirmed)
            }
            let result = try response.unwrap()
            clearLimitNotice(section: section)
            onSuccess(result)
        } catch let error as NexusError {
            if case let .server(code, message, details) = error {
                record(code: code, details: details, message: message, section: section)
                banner = Self.bannerText(code: code, details: details, message: message, section: section)
            } else {
                drop(error)
            }
        } catch {
            drop(error)
        }
    }

    private func ensureConnection() async throws -> NexusConnection {
        if let connection {
            return connection
        }
        guard let pc else {
            throw NexusError.connection(String(localized: "state.notConnected"))
        }
        state = .connecting
        let connection = try await PCSession.connect(pc)
        self.connection = connection
        return connection
    }

    private func load(using connection: NexusConnection) async throws {
        let hello = AgentHello(result: try await connection.request("system.hello").unwrap())
        self.hello = hello
        capabilities = hello.capabilities
        // A new hello: the screen picks its mode again, and an old plan.limit notice no longer applies.
        screenJpegFallback = false
        if lastError?.code == "plan.limit" {
            lastError = nil
        }
        let s = try await connection.request("pc.status").unwrap()
        status = PCStatus(
            name: s["pcName"] as? String ?? pc?.name ?? String(localized: "state.pcFallbackName"),
            os: s["os"] as? String ?? "",
            uptimeSeconds: s["uptimeSeconds"] as? Int ?? 0,
            userSessionAvailable: s["userSession"] as? String == "available")
        learnAddresses(from: s)

        if capabilities.contains("apps.list"), let list = try? await connection.request("apps.list").unwrap() {
            apps = (list["apps"] as? [[String: Any]] ?? []).compactMap { item in
                guard let id = item["id"] as? String, let name = item["name"] as? String else { return nil }
                return RemoteApp(id: id, name: name, canClose: item["canClose"] as? Bool ?? false)
            }
        } else {
            apps = []
        }
        if capabilities.contains("profiles.list"), let list = try? await connection.request("profiles.list").unwrap() {
            profiles = (list["profiles"] as? [[String: Any]] ?? []).compactMap { item in
                guard let id = item["id"] as? String, let name = item["name"] as? String else { return nil }
                return RemoteProfile(id: id, name: name, appCount: (item["appIds"] as? [Any])?.count ?? 0)
            }
        } else {
            profiles = []
        }
        if capabilities.contains("metrics.snapshot"), let snapshot = try? await connection.request("metrics.snapshot").unwrap() {
            metrics = MetricsReading(snapshot)
        }
        // Lets Siri match spoken profile and app names ("Start Gaming in Nexus PC").
        NexusShortcuts.updateAppShortcutParameters()
    }

    /// Remembers the PC's current addresses (new first, e.g. a new DHCP address or Tailscale) and its
    /// Wake-on-LAN targets, so it can be reached and woken later.
    private func learnAddresses(from status: [String: Any]) {
        guard var current = pc else {
            return
        }
        if let hosts = status["hosts"] as? [String], !hosts.isEmpty {
            var merged: [String] = []
            for host in hosts + current.hosts where !merged.contains(host) {
                merged.append(host)
            }
            current.hosts = Array(merged.prefix(8))
        }
        if let wake = status["wake"] as? [[String: Any]] {
            let targets = wake.compactMap { item -> WakeTarget? in
                guard let mac = item["mac"] as? String, let broadcast = item["broadcast"] as? String else { return nil }
                return WakeTarget(mac: mac, broadcast: broadcast, wireless: item["wireless"] as? Bool ?? false)
            }
            if !targets.isEmpty {
                current.wake = targets
            }
        }
        if current != pc {
            pc = current
            PairingStore.update(current)
        }
    }

    var canWake: Bool {
        !(pc?.wake ?? []).isEmpty
    }

    var wakeIsWireless: Bool {
        (pc?.wake ?? []).allSatisfy(\.wireless)
    }

    /// Sends the wake signal, then keeps trying to connect for up to 2 minutes.
    func wake() async {
        guard let pc else {
            return
        }
        let sent = await WakeService.send(to: pc)
        guard sent > 0 else {
            banner = String(localized: "wake.sendFailed")
            return
        }
        banner = String(localized: "wake.sent")
        state = .offline(String(localized: "wake.waking"))
        for _ in 0..<12 {
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            await refresh()
            if state == .online {
                banner = String(localized: "wake.online \(status?.name ?? pc.name)")
                return
            }
            state = .offline(String(localized: "wake.waking"))
        }
        state = .offline(wakeIsWireless
            ? String(localized: "wake.failed.wireless")
            : String(localized: "wake.failed.wired"))
    }

    private func drop(_ error: Error) {
        connection?.close()
        connection = nil
        state = .offline((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
    }

    // MARK: - Agent errors

    /// Remembers an agent error: `lastError`, the in-memory Diagnostics ring buffer and the
    /// `rate.limited` retry pause.
    func record(code: String, details: ServerErrorDetails?, message: String, section: String?) {
        let entry = PCErrorRecord(date: Date(), section: section, code: code, details: details, message: message)
        lastError = entry
        diagnostics.append(entry)
        if diagnostics.count > Self.diagnosticsCapacity {
            diagnostics.removeFirst(diagnostics.count - Self.diagnosticsCapacity)
        }
        if code == "rate.limited", let seconds = details?.retryAfter, seconds > 0 {
            retryDisabledUntil = entry.date.addingTimeInterval(TimeInterval(seconds))
        }
    }

    /// A successful command in the section of a `plan.limit` error hides its `LimitNotice`.
    /// The Diagnostics log keeps the entry.
    private func clearLimitNotice(section: String?) {
        guard let section, let error = lastError, error.code == "plan.limit", error.section == section else {
            return
        }
        lastError = nil
    }

    /// Set by the screen when it falls back to JPEG frames (`screen.videoUnavailable`, `plan.required`).
    func setScreenJpegFallback(_ value: Bool) {
        screenJpegFallback = value
    }

    // MARK: - Diagnostics

    /// Connection state as a fixed word for the exported report (never the offline text).
    var connectionStateCode: String {
        switch state {
        case .notPaired: "notPaired"
        case .connecting: "connecting"
        case .online: "online"
        case .offline: "offline"
        }
    }

    /// Commands that show a permission is on for this iPhone (the same commands the sections check).
    static let permissionCommands: [(PermissionName, [String])] = [
        (.input, ["input.move"]),
        (.screen, ["screen.start"]),
        (.files, ["files.list"]),
        (.clipboard, ["clipboard.get"]),
        (.automation, ["automations.list"]),
        (.power, ["power.lock", "power.sleep", "power.shutdown", "power.restart"]),
        (.apps, ["apps.list"]),
        (.monitoring, ["metrics.snapshot"]),
        (.rgb, ["rgb.status"]),
    ]

    /// Permissions this iPhone has on the PC, judged by the capabilities of the current connection.
    var grantedPermissions: [PermissionName] {
        let capabilities = capabilities
        return Self.permissionCommands.filter { entry in entry.1.contains { capabilities.contains($0) } }.map(\.0)
    }

    /// Plan line in Diagnostics (`diag.plan.*`); `nil` for agents without the entitlements.v1 marker.
    var diagnosticsPlanKey: String? {
        guard let hello, hello.supportsEntitlements else {
            return nil
        }
        switch hello.entitlementState {
        case .expired, .revoked: return "diag.plan.ended"
        case .grace: return "diag.plan.grace"
        default: return hello.plan == "pro" ? "diag.plan.pro" : "diag.plan.free"
        }
    }

    /// App version as "1.0 (42)".
    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    /// Text for "Export Log": white-listed fields only (`DiagnosticsReport`); no PC message, name, ids or addresses.
    func diagnosticsReport() -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let plans = hello?.supportsEntitlements == true
        return DiagnosticsReport.text(
            generatedAt: Date(),
            appVersion: Self.appVersion,
            osVersion: "iOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
            connectionState: connectionStateCode,
            plan: plans ? hello?.plan : nil,
            entitlementState: plans ? hello?.entitlementState?.rawValue : nil,
            capabilities: capabilities,
            screenJpegMode: screenJpegFallback,
            entries: diagnostics.map { DiagnosticsEntry(date: $0.date, section: $0.section, code: $0.code, details: $0.details) })
    }

    /// Whether "Try Again" is allowed now (`rate.limited` with `retryAfter`).
    func canRetry(at date: Date = Date()) -> Bool {
        guard let until = retryDisabledUntil else {
            return true
        }
        return date >= until
    }

    /// Toast text for an agent error, chosen by code (docs/design/error-texts.md, 2). The code is never shown.
    static func bannerText(code: String, details: ServerErrorDetails?, message: String, section: String?) -> String? {
        let presentation = ErrorPresentation.for(code: code, details: details, section: section)
        switch presentation.style {
        case .silent:
            return nil
        case .pro:
            // pro.feature.<feature>.body, pro.expired.body or pro.revoked.body; a key missing from the
            // catalog (Bundle returns the key itself) falls back to the card title.
            let key = presentation.key ?? "pro.card.title"
            let text = localized(key)
            return text == key ? localized("pro.card.title") : text
        case .limit:
            if let limit = details?.limit {
                let text = ByteCountFormatter.string(fromByteCount: limit, countStyle: .binary)
                return localized("limit.files.bodyWithLimit").replacingOccurrences(of: "{LIMIT}", with: text)
            }
            return localized("limit.files.body")
        default:
            if let key = presentation.key {
                return localized(key)
            }
            return ErrorPresentation.fallbackMessage(message) ?? localized("error.generic.body")
        }
    }

    /// Key looked up at run time (the key comes from `ErrorPresentation`).
    private static func localized(_ key: String) -> String {
        Bundle.main.localizedString(forKey: key, value: nil, table: nil)
    }

    /// "5 min" / "30 sec" in the app's language (whole minutes from 60 s, as before).
    static func duration(_ seconds: Int) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .short
        formatter.allowedUnits = seconds >= 60 ? [.minute] : [.second]
        let value = seconds >= 60 ? TimeInterval(seconds / 60 * 60) : TimeInterval(seconds)
        return formatter.string(from: value) ?? "\(seconds)"
    }
}
