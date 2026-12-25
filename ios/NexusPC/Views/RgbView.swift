import SwiftUI
import UIKit
import NexusKit

/// Lighting (P10): colour, brightness and effect through OpenRGB on the PC, plus lighting profiles.
/// A lighting profile with the same id as an app profile switches together with it on the PC.
/// Free (agent with plans, no `rgb.sync`): the device list from `rgb.status` is shown, the controls
/// are visible but disabled under `ProCard`.
struct RgbView: View {
    let controller: PCController

    @State private var loaded = false
    @State private var rgb: RgbStatus?
    @State private var loadError: String?
    @State private var devices: [RgbDeviceInfo] = []
    @State private var profiles: [RgbProfileInfo] = []
    @State private var color = Color(red: 0.6, green: 0.2, blue: 1.0)
    @State private var brightness = 100.0
    @State private var effect = "static"
    @State private var status: String?
    @State private var busy = false
    @State private var saving = false
    @State private var newName = ""
    @State private var linkTo = ""
    /// Where `rgb.apply` goes; screen memory only (RGB-IOS-1).
    @State private var target: RgbTarget = .all
    /// Last look per device (`index` + `name`), screen memory only.
    @State private var lookMemory: [RgbDeviceKey: RgbLook] = [:]
    @State private var applyResult: RgbApplyResult?
    @State private var effectReset = false
    /// Which apply button is running (for its spinner).
    @State private var applyingTarget: RgbTarget?
    @State private var scrollRequest = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(controller: PCController) {
        self.controller = controller
    }

    private var syncLock: ProLock? {
        ProLock.check(controller.hello, feature: ProFeature.rgbSync)
    }

    /// Saving or deleting lighting profiles is not allowed for this iPhone (the section itself is).
    private var missesProfilePermission: Bool {
        !controller.can("rgb.profiles.upsert") || !controller.can("rgb.profiles.delete")
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if let status {
                            Text(verbatim: status).font(.footnote).foregroundStyle(Theme.cyan)
                        }
                        content
                    }
                    .padding(20)
                }
                .refreshable { await load() }
                .onChange(of: scrollRequest) {
                    if reduceMotion {
                        proxy.scrollTo(Self.lookAnchor, anchor: .top)
                    } else {
                        withAnimation { proxy.scrollTo(Self.lookAnchor, anchor: .top) }
                    }
                }
            }
        }
        .navigationTitle(Text("section.rgb"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(isPresented: $saving) { saveSheet }
    }

    @ViewBuilder
    private var content: some View {
        if let loadError {
            ErrorCard(message: loadError) { Task { await load() } }
        } else if !loaded {
            LoadingState { Task { await load() } }
        } else if let rgb, !rgb.available || rgb.isConflict {
            unavailableCard(rgb)
        } else {
            if let lock = syncLock {
                ProCard(feature: lock.text)
            }
            SectionHeader("rgb.section.look")
                .id(Self.lookAnchor)
            lookCard
                .disabled(syncLock != nil)
            SectionHeader("rgb.section.profiles")
            if missesProfilePermission {
                PermissionCard(permission: .rgb, isChecking: controller.state == .connecting) {
                    Task {
                        await controller.refresh()
                        await load()
                    }
                }
            }
            profilesCard
                .disabled(syncLock != nil)
            SectionHeader("rgb.section.devices")
            devicesCard
        }
    }

    // MARK: - Cards

    /// `available: false` or another program holds the lighting: text by `reasonCode` (error-texts.md, 3.9).
    private func unavailableCard(_ rgb: RgbStatus) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            ErrorCard(message: MonitoringView.text(ErrorPresentation.rgbUnavailable(rgb))) {
                Task { await load() }
            }
            Text("rgb.unavailable.help")
                .font(.caption)
                .foregroundStyle(Theme.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var lookCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                if offersTargetChoice {
                    Picker(selection: Binding(get: { deviceTarget == nil ? RgbTarget.all : target }, set: { selectTarget($0) })) {
                        Text("rgb.target.all").tag(RgbTarget.all)
                        ForEach(devices) { device in
                            Text(verbatim: targetLabel(device)).tag(device.target)
                        }
                    } label: {
                        Text("rgb.target")
                    }
                    .pickerStyle(.menu)
                    .tint(Theme.cyan)
                }
                ColorPicker(selection: $color, supportsOpacity: false) { Text("rgb.color") }
                VStack(alignment: .leading, spacing: 4) {
                    Text("rgb.brightness \(Int(brightness))")
                    Slider(value: $brightness, in: 0...100, step: 5) {
                        Text("rgb.brightness \(Int(brightness))")
                    }
                    .tint(Theme.violet)
                }
                Picker(selection: $effect) {
                    Text("rgb.effect.static").tag("static")
                    Text("rgb.effect.off").tag("off")
                    ForEach(deviceEffects, id: \.self) { name in
                        Text(verbatim: name).tag(name)
                    }
                } label: {
                    Text("rgb.effect")
                }
                .pickerStyle(.menu)
                .tint(Theme.cyan)
                if effectReset {
                    Text("rgb.effect.reset")
                        .font(.caption2)
                        .foregroundStyle(Theme.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("rgb.effect.help")
                    .font(.caption2)
                    .foregroundStyle(Theme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                applyButtons
                if let applyResult {
                    ApplyResultCard(result: applyResult)
                        .transition(.opacity)
                }
            }
            .font(.subheadline)
            .foregroundStyle(Theme.textPrimary)
        }
        .onChange(of: color) { applyResult = nil }
        .onChange(of: brightness) { applyResult = nil }
        .onChange(of: effect) { applyResult = nil }
    }

    @ViewBuilder
    private var applyButtons: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            if let device = deviceTarget {
                NeonButton(
                    title: "rgb.apply.device \(device.name)",
                    systemImage: "wand.and.stars",
                    isLoading: applyingTarget == device.target
                ) {
                    Task { await apply(to: device.target) }
                }
                .lineLimit(2)
                .truncationMode(.middle)
                .accessibilityLabel(Text("rgb.apply.device \(device.name)"))
                .disabled(!canApply)
                Button {
                    Task { await apply(to: .all) }
                } label: {
                    HStack(spacing: Theme.Space.s) {
                        if applyingTarget == RgbTarget.all {
                            ProgressView()
                        }
                        Text("rgb.apply.all")
                    }
                    .frame(minHeight: Theme.Size.hit)
                    .contentShape(Rectangle())
                }
                .foregroundStyle(Theme.cyan)
                .disabled(!canApply)
                Text("rgb.saveAsProfile.allOnly")
                    .font(.caption2)
                    .foregroundStyle(Theme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                NeonButton(title: "rgb.apply", systemImage: "wand.and.stars", isLoading: applyingTarget != nil) {
                    Task { await apply(to: .all) }
                }
                .disabled(!canApply)
                Button {
                    newName = ""
                    linkTo = ""
                    saving = true
                } label: {
                    Text("rgb.saveAsProfile")
                        .frame(minHeight: Theme.Size.hit)
                }
                .foregroundStyle(Theme.cyan)
                .disabled(!controller.can("rgb.profiles.upsert"))
            }
            if devices.isEmpty {
                Text("rgb.empty.applyHint")
                    .font(.caption)
                    .foregroundStyle(Theme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var profilesCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                if profiles.isEmpty {
                    Text("rgb.profiles.empty")
                        .font(.caption)
                        .foregroundStyle(Theme.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(profiles) { profile in
                    HStack(spacing: 12) {
                        Circle()
                            .fill(Color(hex: profile.color) ?? .gray)
                            .frame(width: 22, height: 22)
                            .overlay(Circle().stroke(Theme.textMuted.opacity(0.4)))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: profile.name).font(.subheadline.weight(.semibold))
                            Text(verbatim: profileCaption(profile))
                                .font(.caption2)
                                .foregroundStyle(Theme.textMuted)
                        }
                        Spacer()
                        Button {
                            Task { await applyProfile(profile) }
                        } label: {
                            Image(systemName: "play.fill")
                        }
                        .foregroundStyle(Theme.cyan)
                        .disabled(busy)
                        .accessibilityLabel(Text("rgb.profile.apply"))
                    }
                    .contextMenu {
                        Button { load(profile) } label: { Text("rgb.profile.loadToEditor") }
                        Button(role: .destructive) {
                            Task { await delete(profile) }
                        } label: {
                            Text("rgb.profile.delete")
                        }
                        .disabled(!controller.can("rgb.profiles.delete"))
                    }
                }
                Text("rgb.profiles.hint")
                    .font(.caption2)
                    .foregroundStyle(Theme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Theme.textPrimary)
        }
    }

    private var devicesCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                if devices.isEmpty {
                    Text("rgb.empty.body")
                        .font(.caption)
                        .foregroundStyle(Theme.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(devices) { device in
                    if offersTargetChoice, syncLock == nil {
                        let selected = target.key == device.key
                        Button {
                            selectTarget(device.target)
                            scrollRequest += 1
                        } label: {
                            deviceRow(device, selected: selected)
                                .frame(minHeight: Theme.Size.hit)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .accessibilityHint(Text("rgb.device.selectHint"))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    } else {
                        deviceRow(device, selected: false)
                            .accessibilityElement(children: .combine)
                    }
                }
                Text("rgb.skydimo")
                    .font(.caption2)
                    .foregroundStyle(Theme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Theme.textPrimary)
        }
    }

    private var saveSheet: some View {
        NavigationStack {
            Form {
                if !controller.profiles.isEmpty {
                    Section {
                        Picker(selection: $linkTo) {
                            Text("rgb.save.noLink").tag("")
                            ForEach(controller.profiles) { profile in
                                Text(verbatim: profile.name).tag(profile.id)
                            }
                        } label: {
                            Text("rgb.save.linkTo")
                        }
                    } footer: {
                        Text("rgb.save.linkFooter")
                    }
                }
                if linkTo.isEmpty {
                    Section {
                        TextField(text: $newName) { Text("rgb.save.namePlaceholder") }
                    } header: {
                        Text("rgb.save.name")
                    }
                }
            }
            .navigationTitle(Text("rgb.save.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { saving = false } label: { Text("common.cancel") }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        saving = false
                        Task { await saveProfile() }
                    } label: {
                        Text("common.save")
                    }
                    .disabled(linkTo.isEmpty && newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func deviceRow(_ device: RgbDeviceInfo, selected: Bool) -> some View {
        HStack {
            Image(systemName: device.symbol).foregroundStyle(Theme.violet).frame(width: 24)
                .accessibilityHidden(true)
            Text(verbatim: device.name).font(.subheadline)
            Spacer()
            Text("rgb.leds \(device.leds)").font(.caption).foregroundStyle(Theme.textMuted)
            if selected {
                Image(systemName: "checkmark").foregroundStyle(Theme.cyan).accessibilityHidden(true)
            }
        }
    }

    // MARK: - Derived

    private static let lookAnchor = "rgb.look"

    private var rgbDevices: [RgbDevice] {
        devices.map { RgbDevice(index: $0.id, name: $0.name, modes: $0.modes) }
    }

    private var offersTargetChoice: Bool { RgbTargeting.offersTargetChoice(rgbDevices) }

    /// Device mode only with ≥ 2 devices; with 0–1 the screen works as "All".
    private var deviceTarget: RgbDeviceInfo? {
        guard offersTargetChoice, let key = target.key else { return nil }
        return devices.first { $0.key == key }
    }

    /// Apply is possible unless a request runs, there are no devices or the PC is offline (Free disables the card).
    private var canApply: Bool {
        !busy && !devices.isEmpty && controller.state == .online
    }

    private var currentLook: RgbLook {
        RgbLook(color: color.hexString, brightness: Int(brightness), effect: effect)
    }

    /// Picker text: the device name, with a number when several devices share it.
    private func targetLabel(_ device: RgbDeviceInfo) -> String {
        let same = devices.filter { $0.name == device.name }
        guard same.count > 1, let position = same.firstIndex(where: { $0.id == device.id }) else { return device.name }
        return String(localized: "rgb.target.duplicate \(device.name) \(position + 1)")
    }

    /// Device modes for the current target beyond the ones the agent handles itself (static colour, off, direct).
    private var deviceEffects: [String] {
        RgbTargeting.deviceEffects(for: deviceTarget == nil ? .all : target, devices: rgbDevices)
    }

    private func profileCaption(_ profile: RgbProfileInfo) -> String {
        let effectName = switch profile.effect.lowercased() {
        case "static": String(localized: "rgb.effect.static.short")
        case "off": String(localized: "rgb.effect.off.short")
        default: profile.effect
        }
        var parts = ["\(effectName) · \(profile.brightness)%"]
        if let linked = controller.profiles.first(where: { $0.id == profile.id }) {
            parts.append(String(localized: "rgb.linkedWith \(linked.name)"))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Actions

    private func load() async {
        do {
            let result = try await controller.fetch("rgb.status")
            rgb = RgbStatus(result: result)
            loadError = nil
            devices = (result["devices"] as? [[String: Any]] ?? []).compactMap(RgbDeviceInfo.init)
            profiles = (result["profiles"] as? [[String: Any]] ?? []).compactMap(RgbProfileInfo.init)
            let reconciled = RgbTargeting.reconcile(target, devices: rgbDevices)
            if reconciled.lost {
                target = .all
                applyResult = nil
                status = String(localized: "rgb.target.lost")
            }
            if !offersTargetChoice {
                target = .all
            }
            effect = RgbTargeting.effect(effect, for: target, devices: rgbDevices)
        } catch {
            rgb = nil
            loadError = message(error)
        }
        loaded = true
    }

    private func apply(to applyTarget: RgbTarget) async {
        busy = true
        applyingTarget = applyTarget
        applyResult = nil
        AccessibilityNotification.Announcement(String(localized: "rgb.applying")).post()
        defer {
            busy = false
            applyingTarget = nil
        }
        let look = currentLook
        let params = RgbTargeting.applyParams(color: look.color, brightness: look.brightness, effect: look.effect, target: applyTarget)
        do {
            let result = RgbApplyResult(result: try await controller.fetch("rgb.apply", payload: params))
            AdsService.shared.userActionCompleted()
            status = nil
            if let key = applyTarget.key {
                lookMemory[key] = look
            }
            if reduceMotion {
                applyResult = result
            } else {
                withAnimation(.easeInOut(duration: 0.2)) { applyResult = result }
            }
            AccessibilityNotification.Announcement(resultHeadline(result)).post()
        } catch {
            status = message(error)
        }
    }

    /// Changes the target, remembering the look of the device left and restoring the one of the device chosen.
    private func selectTarget(_ newTarget: RgbTarget) {
        guard newTarget != target else { return }
        if let key = target.key {
            lookMemory[key] = currentLook
        }
        target = newTarget
        if let key = newTarget.key, let saved = lookMemory[key] {
            color = Color(hex: saved.color) ?? color
            brightness = Double(saved.brightness)
            effect = saved.effect
        }
        let fitted = RgbTargeting.effect(effect, for: newTarget, devices: rgbDevices)
        effectReset = fitted != effect
        effect = fitted
        applyResult = nil
    }

    private func resultHeadline(_ result: RgbApplyResult) -> String {
        switch result.outcome {
        case .ok: String(localized: "rgb.result.ok \(result.applied) \(result.total)")
        case .partial: String(localized: "rgb.result.partial \(result.applied) \(result.total)")
        case .none: String(localized: "rgb.result.none")
        }
    }

    private func applyProfile(_ profile: RgbProfileInfo) async {
        busy = true
        defer { busy = false }
        do {
            status = "\(profile.name): " + summary(try await controller.fetch("rgb.profiles.apply", payload: ["profileId": profile.id]))
            AdsService.shared.userActionCompleted()
        } catch {
            status = message(error)
        }
    }

    private func load(_ profile: RgbProfileInfo) {
        color = Color(hex: profile.color) ?? color
        brightness = Double(profile.brightness)
        effect = profile.effect
    }

    private func saveProfile() async {
        let id: String
        let name: String
        if let linked = controller.profiles.first(where: { $0.id == linkTo }) {
            id = linked.id
            name = linked.name
        } else {
            name = newName.trimmingCharacters(in: .whitespaces)
            id = Slug.make(name, taken: profiles.map(\.id) + controller.profiles.map(\.id))
        }
        var profile = RgbTargeting.applyParams(color: color.hexString, brightness: Int(brightness), effect: effect, target: .all)
        profile["id"] = id
        profile["name"] = name
        do {
            _ = try await controller.fetch("rgb.profiles.upsert", payload: ["profile": profile])
            status = String(localized: "rgb.profile.saved \(name)")
            await load()
        } catch {
            status = message(error)
        }
    }

    private func delete(_ profile: RgbProfileInfo) async {
        do {
            _ = try await controller.fetch("rgb.profiles.delete", payload: ["profileId": profile.id])
            status = String(localized: "rgb.profile.deleted \(profile.name)")
            await load()
        } catch {
            status = message(error)
        }
    }

    private func summary(_ result: [String: Any]) -> String {
        let items = result["results"] as? [[String: Any]] ?? []
        let applied = result["applied"] as? Int ?? 0
        let failed = items.filter { !($0["ok"] as? Bool ?? false) }
        if failed.isEmpty {
            return String(localized: "rgb.applied \(applied) \(items.count)")
        }
        let names = failed.compactMap { $0["name"] as? String }.joined(separator: ", ")
        let why = failed.first?["error"] as? String ?? ""
        return String(localized: "rgb.appliedPartial \(applied) \(items.count) \(names) \(why)")
    }

    private func message(_ error: Error) -> String {
        MonitoringView.describe(error)
    }
}

/// Result of `rgb.apply` per device (ios-lighting.md, 2.4 and 3).
private struct ApplyResultCard: View {
    let result: RgbApplyResult

    var body: some View {
        let visible = result.visibleFailures(limit: 3)
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Label {
                headline
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: icon).foregroundStyle(tint)
            }
            .font(.footnote)
            ForEach(visible.shown, id: \.index) { item in
                Group {
                    if let error = item.error {
                        Text("rgb.result.deviceError \(item.name) \(error)")
                    } else {
                        Text("rgb.result.deviceErrorUnknown \(item.name)")
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.textMuted)
                .fixedSize(horizontal: false, vertical: true)
            }
            if visible.more > 0 {
                Text("rgb.result.more \(visible.more)")
                    .font(.caption)
                    .foregroundStyle(Theme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(Theme.textPrimary)
        .padding(Theme.Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var headline: some View {
        switch result.outcome {
        case .ok: Text("rgb.result.ok \(result.applied) \(result.total)")
        case .partial: Text("rgb.result.partial \(result.applied) \(result.total)")
        case .none: Text("rgb.result.none")
        }
    }

    private var icon: String {
        switch result.outcome {
        case .ok: "checkmark.circle"
        case .partial: "exclamationmark.triangle"
        case .none: "xmark.octagon"
        }
    }

    private var tint: Color {
        switch result.outcome {
        case .ok: Theme.Palette.stateSuccess
        case .partial: Theme.Palette.stateWarning
        case .none: Theme.Palette.stateDanger
        }
    }
}

struct RgbDeviceInfo: Identifiable {
    let id: Int
    let name: String
    let type: String
    let leds: Int
    let modes: [String]

    init?(_ p: [String: Any]) {
        guard let index = p["index"] as? Int, let name = p["name"] as? String else { return nil }
        id = index
        self.name = name
        type = p["type"] as? String ?? ""
        leds = p["leds"] as? Int ?? 0
        modes = p["modes"] as? [String] ?? []
    }

    var key: RgbDeviceKey { RgbDeviceKey(index: id, name: name) }
    var target: RgbTarget { .device(index: id, name: name) }

    var symbol: String {
        switch type {
        case "mouse": "computermouse.fill"
        case "keyboard": "keyboard.fill"
        case "gpu": "cpu.fill"
        case "cooler": "fanblades.fill"
        case "ledstrip": "light.strip.2.fill"
        case "dram": "memorychip.fill"
        case "motherboard": "rectangle.3.group.fill"
        default: "lightbulb.fill"
        }
    }
}

struct RgbProfileInfo: Identifiable {
    let id: String
    let name: String
    let color: String
    let brightness: Int
    let effect: String

    init?(_ p: [String: Any]) {
        guard let id = p["id"] as? String, let name = p["name"] as? String else { return nil }
        self.id = id
        self.name = name
        color = p["color"] as? String ?? "#FFFFFF"
        brightness = p["brightness"] as? Int ?? 100
        effect = p["effect"] as? String ?? "static"
    }
}

/// Same rules as Identifiers.Slugify on the PC: ASCII letters/digits, Cyrillic transliterated, '-' between words.
enum Slug {
    static func make(_ name: String, taken: [String]) -> String {
        var out = ""
        for c in name.lowercased() {
            if c.isASCII, c.isLetter || c.isNumber {
                out.append(c)
            } else if let latin = cyrillic[c] {
                out += latin
            } else if !out.isEmpty, out.last != "-" {
                out.append("-")
            }
        }
        var slug = out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if slug.isEmpty {
            slug = "light"
        }
        if slug.count > 56 {
            slug = String(slug.prefix(56)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        }
        var candidate = slug
        var i = 2
        while taken.contains(candidate) {
            candidate = "\(slug)-\(i)"
            i += 1
        }
        return candidate
    }

    /// Lower-case Russian letters (U+0430–U+044F, U+0451) as escapes: string literals here stay ASCII.
    private static let cyrillic: [Character: String] = [
        "\u{0430}": "a", "\u{0431}": "b", "\u{0432}": "v", "\u{0433}": "g", "\u{0434}": "d", "\u{0435}": "e",
        "\u{0451}": "e", "\u{0436}": "zh", "\u{0437}": "z", "\u{0438}": "i", "\u{0439}": "y", "\u{043A}": "k",
        "\u{043B}": "l", "\u{043C}": "m", "\u{043D}": "n", "\u{043E}": "o", "\u{043F}": "p", "\u{0440}": "r",
        "\u{0441}": "s", "\u{0442}": "t", "\u{0443}": "u", "\u{0444}": "f", "\u{0445}": "h", "\u{0446}": "ts",
        "\u{0447}": "ch", "\u{0448}": "sh", "\u{0449}": "sch", "\u{044A}": "", "\u{044B}": "y", "\u{044C}": "",
        "\u{044D}": "e", "\u{044E}": "yu", "\u{044F}": "ya",
    ]
}

extension Color {
    init?(hex: String) {
        guard hex.count == 7, hex.first == "#", let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }
}
