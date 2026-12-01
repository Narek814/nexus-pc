import Foundation

/// A lighting device as the app needs it for targeting: `index` and `name` from `rgb.status.devices`.
public struct RgbDevice: Equatable, Sendable {
    public let index: Int
    public let name: String
    public let modes: [String]

    public init(index: Int, name: String, modes: [String] = []) {
        self.index = index
        self.name = name
        self.modes = modes
    }

    public var key: RgbDeviceKey { RgbDeviceKey(index: index, name: name) }
}

/// Identity of a device between `rgb.status` reloads: the pair `index` + `name`.
public struct RgbDeviceKey: Hashable, Sendable {
    public let index: Int
    public let name: String

    public init(index: Int, name: String) {
        self.index = index
        self.name = name
    }
}

/// What `rgb.apply` is aimed at: every device (no `devices` field) or one device (`devices: [index]`).
public enum RgbTarget: Hashable, Sendable {
    case all
    case device(index: Int, name: String)

    public var key: RgbDeviceKey? {
        if case let .device(index, name) = self { return RgbDeviceKey(index: index, name: name) }
        return nil
    }
}

/// Last look (colour, brightness, effect) set for a device; kept only in screen memory.
public struct RgbLook: Equatable, Sendable {
    public var color: String
    public var brightness: Int
    public var effect: String

    public init(color: String, brightness: Int, effect: String) {
        self.color = color
        self.brightness = brightness
        self.effect = effect
    }
}

/// Pure rules for the Lighting screen (RGB-IOS-1): effects per target, `rgb.apply` params, target reconciliation.
public enum RgbTargeting {
    /// Effects the agent always handles itself; device modes with these names are not listed again.
    public static let builtInEffects = ["static", "off"]
    private static let hiddenModes: Set<String> = ["direct", "static", "off"]

    /// Device modes for the target beyond `static`/`off`/`direct`, without case-insensitive repeats, in device order.
    public static func deviceEffects(for target: RgbTarget, devices: [RgbDevice]) -> [String] {
        let source: [RgbDevice]
        switch target {
        case .all: source = devices
        case let .device(index, name): source = devices.filter { $0.index == index && $0.name == name }
        }
        var seen = Set<String>()
        var result: [String] = []
        for device in source {
            for mode in device.modes where !hiddenModes.contains(mode.lowercased()) {
                if seen.insert(mode.lowercased()).inserted {
                    result.append(mode)
                }
            }
        }
        return result
    }

    /// `true` when the effect is built in or offered by the target (case-insensitive).
    public static func supports(_ effect: String, target: RgbTarget, devices: [RgbDevice]) -> Bool {
        let lower = effect.lowercased()
        if builtInEffects.contains(lower) { return true }
        return deviceEffects(for: target, devices: devices).contains { $0.lowercased() == lower }
    }

    /// The effect to keep after a target change: the same one if supported, otherwise `static`.
    public static func effect(_ effect: String, for target: RgbTarget, devices: [RgbDevice]) -> String {
        supports(effect, target: target, devices: devices) ? effect : "static"
    }

    /// `rgb.apply` params. `.all` sends no `devices` field; `.device` sends `devices: [index]`.
    public static func applyParams(color: String, brightness: Int, effect: String, target: RgbTarget) -> [String: Any] {
        var params: [String: Any] = ["color": color, "brightness": brightness, "effect": effect]
        if case let .device(index, _) = target {
            params["devices"] = [index]
        }
        return params
    }

    /// Keeps the target if a device with the same `index` + `name` is still present, otherwise falls back to `.all`.
    /// `lost` is `true` only when a device target was dropped.
    public static func reconcile(_ target: RgbTarget, devices: [RgbDevice]) -> (target: RgbTarget, lost: Bool) {
        guard let key = target.key else { return (.all, false) }
        if devices.contains(where: { $0.key == key }) { return (target, false) }
        return (.all, true)
    }

    /// Device picker is offered only with two or more devices.
    public static func offersTargetChoice(_ devices: [RgbDevice]) -> Bool { devices.count >= 2 }
}

/// Parsed `rgb.apply` result: `results[{index,name,ok,error?}]`.
public struct RgbApplyResult: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public let index: Int
        public let name: String
        public let ok: Bool
        public let error: String?
    }

    public enum Outcome: Equatable, Sendable {
        case ok
        case partial
        case none
    }

    public let items: [Item]

    public init(items: [Item]) {
        self.items = items
    }

    /// Reads `results`; malformed entries are skipped, missing `ok` counts as a failure, empty `error` as no text.
    public init(result: [String: Any]) {
        let raw = result["results"] as? [[String: Any]] ?? []
        items = raw.compactMap { entry in
            guard let index = entry["index"] as? Int else { return nil }
            let error = (entry["error"] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
            return Item(index: index, name: entry["name"] as? String ?? "#\(index)", ok: entry["ok"] as? Bool ?? false, error: error)
        }
    }

    public var applied: Int { items.filter(\.ok).count }
    public var total: Int { items.count }
    public var failures: [Item] { items.filter { !$0.ok } }

    /// Empty results count as `.none`: nothing was applied.
    public var outcome: Outcome {
        if total > 0, applied == total { return .ok }
        return applied > 0 ? .partial : .none
    }

    /// First `limit` failures and how many more are hidden.
    public func visibleFailures(limit: Int = 3) -> (shown: [Item], more: Int) {
        let all = failures
        return (Array(all.prefix(limit)), max(0, all.count - limit))
    }
}
