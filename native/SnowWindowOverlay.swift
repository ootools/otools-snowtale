// Third-party window tracking and window-top snow/garlands.
// Geometry comes exclusively from the host's generic `window.list` capability:
// this file never enumerates processes, installs event taps or asks for
// accessibility permission. All coordinates are converted into the local
// SpriteKit scene before any node is created.
import AppKit
import SpriteKit

struct SnowTrackedWindow {
    let id: UInt64
    let rect: CGRect
    let owner: String
    let bundleId: String
}

@MainActor
final class SnowWindowOverlay {
    /// One window's top edge: a small height map for settled snow plus a
    /// lightweight garland. Nodes are reused across polls so snow is not lost.
    @MainActor private final class Cap {
        let id: UInt64
        let root = SKNode()
        private let shade = SKShapeNode()
        private let snow = SKShapeNode()
        private let wire = SKShapeNode()
        private var bulbs: [SKSpriteNode] = []
        private var phases: [CGFloat] = []
        var minX: CGFloat
        var bottomY: CGFloat
        var topY: CGFloat
        var width: CGFloat
        var heights: [CGFloat]
        var dirty = true
        private var preset = -1

        init(id: UInt64, rect: CGRect, preset: Int) {
            self.id = id
            minX = rect.minX
            bottomY = rect.minY
            topY = rect.maxY
            width = rect.width
            let count = max(4, min(320, Int(ceil(width / 12))))
            heights = Array(repeating: 0, count: count)
            root.zPosition = 12
            // The cap path is drawn in local coordinates from (0,0) to
            // (width,0); without anchoring the node to the window's top-left
            // corner every window's snow piled up at the scene origin (screen
            // bottom-left), showing as an extra flat white band at the bottom.
            root.position = CGPoint(x: minX, y: topY)
            shade.fillColor = NSColor(calibratedRed: 0.58, green: 0.68, blue: 0.88, alpha: 0.5)
            shade.strokeColor = .clear
            shade.position.y = -1.2
            shade.zPosition = -0.1
            snow.fillColor = NSColor(calibratedRed: 1, green: 0.985, blue: 0.955, alpha: 0.96)
            snow.strokeColor = NSColor(calibratedRed: 1, green: 0.88, blue: 0.62, alpha: 0.5)
            snow.lineWidth = 1
            snow.zPosition = 0
            wire.strokeColor = NSColor(calibratedRed: 0.10, green: 0.24, blue: 0.16, alpha: 0.62)
            wire.lineWidth = 1.5
            wire.zPosition = 0.4
            root.addChild(shade)
            root.addChild(snow)
            root.addChild(wire)
            setPreset(preset)
        }

        func column(at x: CGFloat) -> Int? {
            let local = x - minX
            guard local >= 0, local < width else { return nil }
            let step = width / CGFloat(heights.count)
            let index = Int(local / step)
            return heights.indices.contains(index) ? index : nil
        }

        func surface(at x: CGFloat) -> CGFloat {
            guard let column = column(at: x) else { return 0 }
            return heights[column]
        }

        @discardableResult
        func add(at x: CGFloat, amount: CGFloat) -> Bool {
            guard let column = column(at: x) else { return false }
            for (offset, weight) in [(0, CGFloat(1)), (-1, 0.6), (1, 0.6)] {
                let index = column + offset
                guard heights.indices.contains(index) else { continue }
                heights[index] = min(16, heights[index] + amount * weight)
            }
            dirty = true
            return true
        }

        func redraw() {
            guard dirty else { return }
            dirty = false
            let path = CGMutablePath()
            let step = width / CGFloat(heights.count)
            path.move(to: .zero)
            for (index, height) in heights.enumerated() {
                path.addLine(to: CGPoint(x: (CGFloat(index) + 0.5) * step, y: height))
            }
            path.addLine(to: CGPoint(x: width, y: 0))
            path.closeSubpath()
            snow.path = path
            shade.path = path
        }

        func setPreset(_ next: Int) {
            let value = max(0, min(3, next))
            guard value != preset else { return }
            preset = value
            wire.removeFromParent()
            for bulb in bulbs { bulb.removeFromParent() }
            bulbs.removeAll(); phases.removeAll()

            let wirePath = CGMutablePath()
            let left: CGFloat = 6
            let span = max(20, width - 12)
            wirePath.move(to: CGPoint(x: left, y: 1))
            let swags = max(1, min(6, Int((span / 130).rounded())))
            let swagWidth = span / CGFloat(swags)
            for index in 0..<swags {
                let x0 = left + CGFloat(index) * swagWidth
                wirePath.addQuadCurve(to: CGPoint(x: x0 + swagWidth, y: 1),
                                      control: CGPoint(x: x0 + swagWidth / 2, y: -9))
            }
            wire.path = wirePath
            root.addChild(wire)

            let palettes: [[NSColor]] = [
                [.red, NSColor(calibratedRed: 1, green: 0.8, blue: 0.28, alpha: 1),
                 NSColor(calibratedRed: 0.3, green: 0.84, blue: 0.42, alpha: 1)],
                [NSColor(calibratedRed: 1, green: 0.72, blue: 0.34, alpha: 1),
                 NSColor(calibratedRed: 1, green: 0.9, blue: 0.62, alpha: 1)],
                [NSColor(calibratedRed: 0.56, green: 0.86, blue: 1, alpha: 1),
                 NSColor(calibratedRed: 0.86, green: 0.96, blue: 1, alpha: 1)],
                [NSColor(calibratedRed: 1, green: 0.4, blue: 0.62, alpha: 1),
                 NSColor(calibratedRed: 1, green: 0.88, blue: 0.42, alpha: 1),
                 NSColor(calibratedRed: 0.55, green: 0.9, blue: 0.62, alpha: 1)],
            ]
            let palette = palettes[value]
            let glow = makeGlowTexture(diameter: 16)
            let count = max(2, min(24, swags * 3))
            for index in 0..<count {
                let u = (CGFloat(index) + 0.5) / CGFloat(count)
                let x = left + u * span
                let sag = 4 * (u * CGFloat(swags)).truncatingRemainder(dividingBy: 1)
                let bulbY = 1 - sag * (1 - sag) * 9 - 2
                let node = SKSpriteNode(texture: glow)
                node.size = CGSize(width: 13, height: 13)
                node.blendMode = .add
                node.color = palette[index % palette.count]
                node.colorBlendFactor = 1
                node.position = CGPoint(x: x, y: bulbY)
                node.zPosition = 0.5
                root.addChild(node)
                bulbs.append(node)
                phases.append(CGFloat(index) * 0.83)
            }
        }

        func update(time: CGFloat, twinkle: CGFloat, garlands: Bool) {
            guard !bulbs.isEmpty else { return }
            let frequency = 1 + twinkle * 5
            let amplitude = 0.12 + twinkle * 0.14
            for (index, bulb) in bulbs.enumerated() {
                bulb.isHidden = !garlands
                guard garlands else { continue }
                let phase = phases.indices.contains(index) ? phases[index] : 0
                bulb.alpha = 0.55 + amplitude * (0.5 + 0.5 * sin(time * frequency + phase))
            }
            wire.isHidden = !garlands
        }

        func remove() {
            root.removeAllChildren()
            root.removeFromParent()
        }
    }

    let root = SKNode()
    private var caps: [UInt64: Cap] = [:]
    private var sceneSize: CGSize
    private var enabled = false
    private var showSnow = true
    private var showGarlands = true
    private var preset = 0
    private var twinkle: CGFloat = 0.45
    private var requestInFlight = false
    private var requestStarted: TimeInterval = 0
    private var lastPoll: TimeInterval = -10
    private let pollInterval: TimeInterval = 1.6
    private(set) var windows: [SnowTrackedWindow] = []

    init(size: CGSize) {
        sceneSize = size
        root.zPosition = 12
    }

    func setEnabled(_ enabled: Bool, snow: Bool, garlands: Bool) {
        self.enabled = enabled
        showSnow = snow
        showGarlands = garlands
        root.isHidden = !enabled || (!snow && !garlands)
        if !enabled { clearCaps() }
    }

    func setPreset(_ next: Int) {
        preset = max(0, min(3, next))
        for cap in caps.values { cap.setPreset(preset) }
    }

    func setTwinkle(_ value: Double) {
        twinkle = max(0, min(1, CGFloat(value)))
    }

    func resize(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        sceneSize = size
        clearCaps()
    }

    /// Polls the host window list at a bounded rate. Results are geometries
    /// only; no process data or screenshots cross the plugin boundary.
    func poll(currentTime: TimeInterval) {
        // An older host may not answer `window.list`; never wedge the poller.
        if requestInFlight, currentTime - requestStarted > 8 { requestInFlight = false }
        guard enabled, !requestInFlight, currentTime - lastPoll >= pollInterval else { return }
        lastPoll = currentTime
        requestInFlight = true
        requestStarted = currentTime
        _ = SnowRuntime.requestHostData(
            action: "window.list",
            payload: ["includeSystem": false]
        ) { [weak self] result in
            guard let self else { return }
            self.requestInFlight = false
            guard result["ok"] as? Bool == true,
                  let data = result["data"] as? [String: Any],
                  let list = data["windows"] as? [[String: Any]] else { return }
            self.apply(list)
        }
    }

    private func apply(_ list: [[String: Any]]) {
        let display = NSScreen.main?.frame ?? CGRect(origin: .zero, size: sceneSize)
        var seen: Set<UInt64> = []
        var tracked: [SnowTrackedWindow] = []
        for item in list {
            guard let rawId = item["id"] as? NSNumber,
                  let x = (item["x"] as? NSNumber)?.doubleValue,
                  let y = (item["y"] as? NSNumber)?.doubleValue,
                  let width = (item["width"] as? NSNumber)?.doubleValue,
                  let height = (item["height"] as? NSNumber)?.doubleValue,
                  let layer = (item["layer"] as? NSNumber)?.intValue,
                  layer == 0 else { continue }
            let id = rawId.uint64Value
            let global = CGRect(x: x, y: y, width: width, height: height)
            // CGWindow bounds use a top-left origin; SpriteKit uses bottom-left.
            let local = CGRect(
                x: global.minX - display.minX,
                y: display.height - (global.minY - display.minY + global.height),
                width: global.width,
                height: global.height
            )
            guard local.width >= 120, local.height >= 80,
                  local.maxX > 0, local.minX < sceneSize.width,
                  local.maxY > 0, local.minY < sceneSize.height else { continue }
            // A nearly full-screen window is not a Desk accessory edge: tracking
            // it would make one cap swallow every flake and visually freeze the
            // snowfall at the top edge. Keep only ordinary on-screen windows.
            let coversScreen = local.width >= sceneSize.width * 0.96
                && local.height >= sceneSize.height * 0.96
            if coversScreen { continue }
            seen.insert(id)
            tracked.append(SnowTrackedWindow(id: id, rect: local,
                                             owner: item["owner"] as? String ?? "",
                                             bundleId: item["bundleId"] as? String ?? ""))
            if let cap = caps[id] {
                // Follow the window when the user moves or resizes it.
                cap.minX = local.minX
                cap.bottomY = local.minY
                cap.topY = local.maxY
                cap.width = local.width
                cap.root.position = CGPoint(x: local.minX, y: local.maxY)
            } else {
                let cap = Cap(id: id, rect: local, preset: preset)
                caps[id] = cap
                root.addChild(cap.root)
            }
        }
        for id in caps.keys where !seen.contains(id) {
            caps.removeValue(forKey: id)?.remove()
        }
        windows = tracked.sorted { $0.rect.minX < $1.rect.minX }
    }

    private func clearCaps() {
        for cap in caps.values { cap.remove() }
        caps.removeAll()
        windows.removeAll()
    }

    /// Snow landing on a window's top edge is resolved before the ground pile.
    func surfaceY(at x: CGFloat) -> CGFloat? {
        guard showSnow, !root.isHidden else { return nil }
        var best: CGFloat?
        for cap in caps.values {
            let surface = cap.topY + cap.surface(at: x)
            if best == nil || surface > best! { best = surface }
        }
        return best
    }

    @discardableResult
    func addSnow(at x: CGFloat, amount: CGFloat) -> Bool {
        guard showSnow, !root.isHidden else { return false }
        var handled = false
        for cap in caps.values where cap.column(at: x) != nil {
            handled = cap.add(at: x, amount: amount) || handled
        }
        return handled
    }

    /// The overlay is drawn above ordinary windows, so flakes inside a tracked
    /// window body must be concealed to preserve the upstream "behind windows"
    /// look. Only the cap along the top edge remains visible.
    func contains(_ point: CGPoint) -> Bool {
        guard !root.isHidden else { return false }
        for cap in caps.values {
            if point.x >= cap.minX, point.x <= cap.minX + cap.width,
               point.y <= cap.topY, point.y >= cap.bottomY {
                return true
            }
        }
        return false
    }

    func update(time: CGFloat) {
        guard !root.isHidden else { return }
        for cap in caps.values {
            if showSnow { cap.redraw() }
            cap.update(time: time, twinkle: twinkle, garlands: showGarlands)
        }
    }

    func snapshot() -> [String: Any] {
        ["enabled": !root.isHidden, "snow": showSnow, "garlands": showGarlands,
         "windows": windows.count, "caps": caps.count,
         "titles": windows.map { $0.bundleId.isEmpty ? $0.owner : $0.bundleId },
         "pending": requestInFlight]
    }

    func remove() {
        clearCaps()
        root.removeAllChildren()
        root.removeFromParent()
    }
}
