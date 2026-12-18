// Host-local SnowTale settings. This is deliberately a small, validated store:
// the scene and the plugin-owned settings view share it, but neither reads
// UserDefaults, other applications, or global input state.
import AppKit
import CoreFoundation

enum SnowFollowTarget: String {
    case none
    case dock
    case frontmost
}

enum SnowSpaceBehavior: String {
    case desktop
    case all
}

enum SnowApplyResult {
    case success((snapshot: [String: Any], changed: Set<String>))
    case failure(String)
}

@MainActor
final class SnowSettings {
    static let shared = SnowSettings()

    private(set) var flakes: Int = 340
    private(set) var wind: CGFloat = 0
    private(set) var accumulation: Bool = true
    private(set) var alpha: Double = 1
    private(set) var clickThrough: Bool = true
    private(set) var alwaysOnTop: Bool = true
    private(set) var follow: SnowFollowTarget = .none
    private(set) var spaceBehavior: SnowSpaceBehavior = .desktop
    private(set) var dockScene: Bool = true
    private(set) var buddies: Bool = true
    private(set) var garlands: Bool = true
    private(set) var garlandPreset: Int = 0
    private(set) var flyingSleigh: Bool = true
    private(set) var snowmen: Bool = true
    private(set) var snowballFight: Bool = true
    private(set) var snowplow: Bool = true
    private(set) var windowTopSnow: Bool = false
    private(set) var windowGarlands: Bool = false
    private(set) var interactiveSnowballs: Bool = true
    private(set) var impactSound: Bool = false

    // Remaining portable SnowTale configuration knobs.
    private(set) var flakeSize: Double = 1
    private(set) var driftDepth: Int = 24
    private(set) var buddyCounts: [Int] = [1, 1, 1, 1, 1, 1]
    private(set) var treeEnabled: Bool = true
    private(set) var treePlacement: Int = 0
    private(set) var plowStyle: Int = 0
    private(set) var plowSpeed: Double = 1
    private(set) var garlandTwinkle: Double = 0.45
    private(set) var reindeerInterval: Int = 60
    private(set) var santaWithReindeer: Bool = true
    private(set) var saveBattery: Bool = false

    private var listeners: [Int: (SnowSettings) -> Void] = [:]
    private var nextListener = 1

    func addListener(_ listener: @escaping (SnowSettings) -> Void) -> Int {
        let token = nextListener
        nextListener += 1
        listeners[token] = listener
        return token
    }

    func removeListener(_ token: Int) {
        listeners.removeValue(forKey: token)
    }

    func snapshot() -> [String: Any] {
        [
            "flakes": flakes,
            "wind": Double(wind),
            "accumulation": accumulation,
            "alpha": alpha,
            "clickThrough": clickThrough,
            "alwaysOnTop": alwaysOnTop,
            "follow": follow.rawValue,
            "spaceBehavior": spaceBehavior.rawValue,
            "dockScene": dockScene,
            "buddies": buddies,
            "garlands": garlands,
            "garlandPreset": garlandPreset,
            "flyingSleigh": flyingSleigh,
            "snowmen": snowmen,
            "snowballFight": snowballFight,
            "snowplow": snowplow,
            "windowTopSnow": windowTopSnow,
            "windowGarlands": windowGarlands,
            "interactiveSnowballs": interactiveSnowballs,
            "impactSound": impactSound,
            "flakeSize": flakeSize,
            "driftDepth": driftDepth,
            "buddyCounts": buddyCounts,
            "treeEnabled": treeEnabled,
            "treePlacement": treePlacement,
            "plowStyle": plowStyle,
            "plowSpeed": plowSpeed,
            "garlandTwinkle": garlandTwinkle,
            "reindeerInterval": reindeerInterval,
            "santaWithReindeer": santaWithReindeer,
            "saveBattery": saveBattery,
        ]
    }

    @discardableResult
    func apply(_ patch: [String: Any]) -> SnowApplyResult {
        let allowed: Set<String> = [
            "flakes", "wind", "accumulation", "alpha",
            "clickThrough", "alwaysOnTop", "follow", "spaceBehavior",
            "dockScene", "buddies", "garlands", "garlandPreset", "flyingSleigh",
            "snowmen", "snowballFight", "snowplow",
            "windowTopSnow", "windowGarlands", "interactiveSnowballs", "impactSound",
            "flakeSize", "driftDepth", "buddyCounts", "treeEnabled",
            "treePlacement", "plowStyle", "plowSpeed", "garlandTwinkle",
            "reindeerInterval", "santaWithReindeer", "saveBattery",
        ]
        guard patch.keys.allSatisfy({ allowed.contains($0) }) else {
            return .failure("invalidConfiguration")
        }

        var flakes = self.flakes
        var wind = self.wind
        var accumulation = self.accumulation
        var alpha = self.alpha
        var clickThrough = self.clickThrough
        var alwaysOnTop = self.alwaysOnTop
        var follow = self.follow
        var spaceBehavior = self.spaceBehavior
        var dockScene = self.dockScene
        var buddies = self.buddies
        var garlands = self.garlands
        var garlandPreset = self.garlandPreset
        var flyingSleigh = self.flyingSleigh
        var snowmen = self.snowmen
        var snowballFight = self.snowballFight
        var snowplow = self.snowplow
        var windowTopSnow = self.windowTopSnow
        var windowGarlands = self.windowGarlands
        var interactiveSnowballs = self.interactiveSnowballs
        var impactSound = self.impactSound
        var flakeSize = self.flakeSize
        var driftDepth = self.driftDepth
        var buddyCounts = self.buddyCounts
        var treeEnabled = self.treeEnabled
        var treePlacement = self.treePlacement
        var plowStyle = self.plowStyle
        var plowSpeed = self.plowSpeed
        var garlandTwinkle = self.garlandTwinkle
        var reindeerInterval = self.reindeerInterval
        var santaWithReindeer = self.santaWithReindeer
        var saveBattery = self.saveBattery

        if let raw = patch["flakes"] {
            guard let value = SnowSettings.number(raw), value.isFinite,
                  value.rounded() == value, (40...950).contains(value) else {
                return .failure("invalidFlakeCount")
            }
            flakes = Int(value)
        }
        if let raw = patch["wind"] {
            guard let value = SnowSettings.number(raw), value.isFinite, (-1...1).contains(value) else {
                return .failure("invalidWind")
            }
            wind = CGFloat(value)
        }
        if let raw = patch["accumulation"] {
            guard let value = SnowSettings.flag(raw) else { return .failure("invalidAccumulation") }
            accumulation = value
        }
        if let raw = patch["alpha"] {
            guard let value = SnowSettings.number(raw), value.isFinite, (0.05...1).contains(value) else {
                return .failure("invalidAlpha")
            }
            alpha = value
        }
        if let raw = patch["clickThrough"] {
            guard let value = SnowSettings.flag(raw) else { return .failure("invalidClickThrough") }
            clickThrough = value
        }
        if let raw = patch["alwaysOnTop"] {
            guard let value = SnowSettings.flag(raw) else { return .failure("invalidAlwaysOnTop") }
            alwaysOnTop = value
        }
        if let raw = patch["follow"] {
            guard let text = raw as? String, let value = SnowFollowTarget(rawValue: text) else {
                return .failure("invalidFollowTarget")
            }
            follow = value
        }
        if let raw = patch["spaceBehavior"] {
            guard let text = raw as? String, let value = SnowSpaceBehavior(rawValue: text) else {
                return .failure("invalidSpaceBehavior")
            }
            spaceBehavior = value
        }
        if let raw = patch["dockScene"] {
            guard let value = SnowSettings.flag(raw) else { return .failure("invalidDockScene") }
            dockScene = value
        }
        if let raw = patch["buddies"] {
            guard let value = SnowSettings.flag(raw) else { return .failure("invalidBuddies") }
            buddies = value
        }
        if let raw = patch["garlands"] {
            guard let value = SnowSettings.flag(raw) else { return .failure("invalidGarlands") }
            garlands = value
        }
        if let raw = patch["garlandPreset"] {
            guard let value = SnowSettings.number(raw), value.isFinite,
                  value.rounded() == value, (0...3).contains(value) else {
                return .failure("invalidGarlandPreset")
            }
            garlandPreset = Int(value)
        }
        if let raw = patch["flyingSleigh"] {
            guard let value = SnowSettings.flag(raw) else { return .failure("invalidFlyingSleigh") }
            flyingSleigh = value
        }
        if let raw = patch["snowmen"] {
            guard let value = SnowSettings.flag(raw) else { return .failure("invalidSnowmen") }
            snowmen = value
        }
        if let raw = patch["snowballFight"] {
            guard let value = SnowSettings.flag(raw) else { return .failure("invalidSnowballFight") }
            snowballFight = value
        }
        if let raw = patch["snowplow"] {
            guard let value = SnowSettings.flag(raw) else { return .failure("invalidSnowplow") }
            snowplow = value
        }
        if let raw = patch["windowTopSnow"] {
            guard let value = SnowSettings.flag(raw) else { return .failure("invalidWindowTopSnow") }
            windowTopSnow = value
        }
        if let raw = patch["windowGarlands"] {
            guard let value = SnowSettings.flag(raw) else { return .failure("invalidWindowGarlands") }
            windowGarlands = value
        }
        if let raw = patch["interactiveSnowballs"] {
            guard let value = SnowSettings.flag(raw) else { return .failure("invalidInteractiveSnowballs") }
            interactiveSnowballs = value
        }
        if let raw = patch["impactSound"] {
            guard let value = SnowSettings.flag(raw) else { return .failure("invalidImpactSound") }
            impactSound = value
        }
        if let raw = patch["flakeSize"] {
            guard let value = SnowSettings.number(raw), value.isFinite,
                  (0.55...1.65).contains(value) else { return .failure("invalidFlakeSize") }
            flakeSize = value
        }
        if let raw = patch["driftDepth"] {
            guard let value = SnowSettings.number(raw), value.isFinite,
                  value.rounded() == value, (10...48).contains(value) else {
                return .failure("invalidDriftDepth")
            }
            driftDepth = Int(value)
        }
        if let raw = patch["buddyCounts"] {
            guard let values = raw as? [Any], values.count == 6 else {
                return .failure("invalidBuddyCounts")
            }
            var parsed: [Int] = []
            for item in values {
                guard let value = SnowSettings.number(item), value.isFinite,
                      value.rounded() == value, (0...3).contains(value) else {
                    return .failure("invalidBuddyCounts")
                }
                parsed.append(Int(value))
            }
            guard parsed.reduce(0, +) <= 14 else { return .failure("invalidBuddyCounts") }
            buddyCounts = parsed
        }
        if let raw = patch["treeEnabled"] {
            guard let value = SnowSettings.flag(raw) else { return .failure("invalidTreeEnabled") }
            treeEnabled = value
        }
        if let raw = patch["treePlacement"] {
            guard let value = SnowSettings.number(raw), value.isFinite,
                  value.rounded() == value, (0...2).contains(value) else {
                return .failure("invalidTreePlacement")
            }
            treePlacement = Int(value)
        }
        if let raw = patch["plowStyle"] {
            guard let value = SnowSettings.number(raw), value.isFinite,
                  value.rounded() == value, (0...3).contains(value) else {
                return .failure("invalidPlowStyle")
            }
            plowStyle = Int(value)
        }
        if let raw = patch["plowSpeed"] {
            guard let value = SnowSettings.number(raw), value.isFinite,
                  (0.5...2.2).contains(value) else { return .failure("invalidPlowSpeed") }
            plowSpeed = value
        }
        if let raw = patch["garlandTwinkle"] {
            guard let value = SnowSettings.number(raw), value.isFinite,
                  (0...1).contains(value) else { return .failure("invalidGarlandTwinkle") }
            garlandTwinkle = value
        }
        if let raw = patch["reindeerInterval"] {
            guard let value = SnowSettings.number(raw), value.isFinite,
                  value.rounded() == value, (60...1800).contains(value) else {
                return .failure("invalidReindeerInterval")
            }
            reindeerInterval = Int(value)
        }
        if let raw = patch["santaWithReindeer"] {
            guard let value = SnowSettings.flag(raw) else { return .failure("invalidSantaWithReindeer") }
            santaWithReindeer = value
        }
        if let raw = patch["saveBattery"] {
            guard let value = SnowSettings.flag(raw) else { return .failure("invalidSaveBattery") }
            saveBattery = value
        }

        var changed: Set<String> = []
        if flakes != self.flakes { self.flakes = flakes; changed.insert("flakes") }
        if wind != self.wind { self.wind = wind; changed.insert("wind") }
        if accumulation != self.accumulation { self.accumulation = accumulation; changed.insert("accumulation") }
        if alpha != self.alpha { self.alpha = alpha; changed.insert("alpha") }
        if clickThrough != self.clickThrough { self.clickThrough = clickThrough; changed.insert("clickThrough") }
        if alwaysOnTop != self.alwaysOnTop { self.alwaysOnTop = alwaysOnTop; changed.insert("alwaysOnTop") }
        if follow != self.follow { self.follow = follow; changed.insert("follow") }
        if spaceBehavior != self.spaceBehavior { self.spaceBehavior = spaceBehavior; changed.insert("spaceBehavior") }
        if dockScene != self.dockScene { self.dockScene = dockScene; changed.insert("dockScene") }
        if buddies != self.buddies { self.buddies = buddies; changed.insert("buddies") }
        if garlands != self.garlands { self.garlands = garlands; changed.insert("garlands") }
        if garlandPreset != self.garlandPreset { self.garlandPreset = garlandPreset; changed.insert("garlandPreset") }
        if flyingSleigh != self.flyingSleigh { self.flyingSleigh = flyingSleigh; changed.insert("flyingSleigh") }
        if snowmen != self.snowmen { self.snowmen = snowmen; changed.insert("snowmen") }
        if snowballFight != self.snowballFight { self.snowballFight = snowballFight; changed.insert("snowballFight") }
        if snowplow != self.snowplow { self.snowplow = snowplow; changed.insert("snowplow") }
        if windowTopSnow != self.windowTopSnow { self.windowTopSnow = windowTopSnow; changed.insert("windowTopSnow") }
        if windowGarlands != self.windowGarlands { self.windowGarlands = windowGarlands; changed.insert("windowGarlands") }
        if interactiveSnowballs != self.interactiveSnowballs { self.interactiveSnowballs = interactiveSnowballs; changed.insert("interactiveSnowballs") }
        if impactSound != self.impactSound { self.impactSound = impactSound; changed.insert("impactSound") }
        if flakeSize != self.flakeSize { self.flakeSize = flakeSize; changed.insert("flakeSize") }
        if driftDepth != self.driftDepth { self.driftDepth = driftDepth; changed.insert("driftDepth") }
        if buddyCounts != self.buddyCounts { self.buddyCounts = buddyCounts; changed.insert("buddyCounts") }
        if treeEnabled != self.treeEnabled { self.treeEnabled = treeEnabled; changed.insert("treeEnabled") }
        if treePlacement != self.treePlacement { self.treePlacement = treePlacement; changed.insert("treePlacement") }
        if plowStyle != self.plowStyle { self.plowStyle = plowStyle; changed.insert("plowStyle") }
        if plowSpeed != self.plowSpeed { self.plowSpeed = plowSpeed; changed.insert("plowSpeed") }
        if garlandTwinkle != self.garlandTwinkle { self.garlandTwinkle = garlandTwinkle; changed.insert("garlandTwinkle") }
        if reindeerInterval != self.reindeerInterval { self.reindeerInterval = reindeerInterval; changed.insert("reindeerInterval") }
        if santaWithReindeer != self.santaWithReindeer { self.santaWithReindeer = santaWithReindeer; changed.insert("santaWithReindeer") }
        if saveBattery != self.saveBattery { self.saveBattery = saveBattery; changed.insert("saveBattery") }

        if !changed.isEmpty {
            for callback in listeners.values { callback(self) }
        }
        return .success((snapshot(), changed))
    }

    func reset() -> [String: Any] {
        flakes = 340
        wind = 0
        accumulation = true
        alpha = 1
        clickThrough = true
        alwaysOnTop = true
        follow = .none
        spaceBehavior = .desktop
        dockScene = true
        buddies = true
        garlands = true
        garlandPreset = 0
        flyingSleigh = true
        snowmen = true
        snowballFight = true
        snowplow = true
        windowTopSnow = false
        windowGarlands = false
        interactiveSnowballs = true
        impactSound = false
        flakeSize = 1
        driftDepth = 24
        buddyCounts = [1, 1, 1, 1, 1, 1]
        treeEnabled = true
        treePlacement = 0
        plowStyle = 0
        plowSpeed = 1
        garlandTwinkle = 0.45
        reindeerInterval = 60
        santaWithReindeer = true
        saveBattery = false
        for callback in listeners.values { callback(self) }
        return snapshot()
    }

    private static func number(_ value: Any?) -> Double? {
        guard let value = value as? NSNumber,
              CFGetTypeID(value) != CFBooleanGetTypeID() else { return nil }
        return value.doubleValue
    }

    private static func flag(_ value: Any?) -> Bool? {
        guard let value = value as? NSNumber,
              CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
        return value.boolValue
    }
}
