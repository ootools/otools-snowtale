// Procedural Dock decorations for the OTools SnowTale desktop overlay.
// Adapted from the visual language of SnowTale Sources/SnowScene+Buddies.swift
// and SnowScene+Festive.swift at 55524ebb; MIT, see ../LICENSE. Unlike the
// upstream implementation this file never reads global mouse state, requests
// accessibility permissions, tracks arbitrary third-party windows or plays
// audio. Dock geometry is best-effort: CoreDock live geometry when available,
// otherwise a centered estimate.
import AppKit
import Darwin
import SpriteKit

private enum DockGeometry {
    private typealias GetRect = @convention(c) (UnsafeMutablePointer<CGRect>) -> Void
    private typealias GetOrientation = @convention(c) (UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Void

    static func sceneRect(for size: CGSize) -> CGRect {
        let screen = NSScreen.screens.first
        let reserved = (screen?.visibleFrame.minY ?? 0) - (screen?.frame.minY ?? 0)
        let handle = UnsafeMutableRawPointer(bitPattern: -2)
        if let handle,
           let rawRect = dlsym(handle, "CoreDockGetRect"),
           let rawOrientation = dlsym(handle, "CoreDockGetOrientationAndPinning") {
            let getRect = unsafeBitCast(rawRect, to: GetRect.self)
            let getOrientation = unsafeBitCast(rawOrientation, to: GetOrientation.self)
            var rect = CGRect.zero
            var orientation: Int32 = 0
            var pinning: Int32 = 0
            getRect(&rect)
            getOrientation(&orientation, &pinning)
            // Orientation 2 is the bottom Dock. CoreDock returns top-left
            // global coordinates; SpriteKit uses bottom-left scene coordinates.
            if orientation == 2, rect.width > rect.height, rect.width > 60, rect.height > 16 {
                let rawBottom = size.height - rect.maxY
                let rawTop = size.height - rect.minY
                if rawBottom < 40, rawTop > 12 {
                    let glassBottom = max(5, rawBottom + 5)
                    var glassTop = rawTop - 4
                    if reserved > 10, reserved <= rawTop + 2 { glassTop = reserved - 4 }
                    if glassTop > glassBottom + 12 {
                        let glass = CGRect(
                            x: rect.minX - (screen?.frame.minX ?? 0),
                            y: glassBottom,
                            width: rect.width,
                            height: glassTop - glassBottom
                        )
                        return snowRect(from: glass, size: size)
                    }
                }
            }
        }
        // Upstream-style estimate from Dock preferences: no accessibility access,
        // and follows the visibleFrame reserved strip at the screen bottom.
        if reserved > 20 {
            let width = estimatedWidth(screenWidth: size.width)
            let glass = CGRect(
                x: (size.width - width) / 2 - 8,
                y: 5,
                width: width + 16,
                height: max(12, reserved - 9)
            )
            return snowRect(from: glass, size: size)
        }
        let width = min(420, max(220, size.width * 0.32))
        let glass = CGRect(x: (size.width - width) / 2 - 8, y: 5,
                           width: width + 16, height: 64)
        return snowRect(from: glass, size: size)
    }

    /// Upstream keeps the snow bank inside the Dock pill shoulders so it never
    /// hangs over the rounded ends or floats above the Dock.
    private static func snowRect(from glass: CGRect, size: CGSize) -> CGRect {
        let inset: CGFloat = 6.5
        let x = min(max(0, glass.minX + inset), max(0, size.width - 60))
        let width = min(max(60, glass.width - inset * 2), size.width - x)
        let y = min(max(0, glass.minY), max(0, size.height - 12))
        let height = min(max(12, glass.height), size.height - y)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private static func estimatedWidth(screenWidth: CGFloat) -> CGFloat {
        let dock = UserDefaults(suiteName: "com.apple.dock")
        let tile = CGFloat((dock?.object(forKey: "tilesize") as? Double) ?? 52)
        let showRecents = (dock?.object(forKey: "show-recents") as? Bool) ?? true
        let apps = (dock?.array(forKey: "persistent-apps") as? [[String: Any]]) ?? []
        let others = (dock?.array(forKey: "persistent-others") as? [[String: Any]]) ?? []
        let recents = showRecents ? ((dock?.array(forKey: "recent-apps") as? [[String: Any]]) ?? []) : []
        var known = Set(["com.apple.finder"])
        for item in apps + recents {
            if let data = item["tile-data"] as? [String: Any],
               let identifier = data["bundle-identifier"] as? String {
                known.insert(identifier)
            }
        }
        var runningExtra = 0
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if let identifier = app.bundleIdentifier, !known.contains(identifier) { runningExtra += 1 }
        }
        let tiles = 1 + apps.count + recents.count + runningExtra + others.count + 1
        let separators = (recents.count + runningExtra > 0) ? 2 : 1
        let raw = CGFloat(max(6, tiles)) * (tile + 6.4) + CGFloat(separators) * 14 + 22
        return max(340, min(screenWidth - 40, raw))
    }
}

@inline(__always)
private func fill(_ shape: SKShapeNode, _ color: NSColor, _ point: CGPoint,
                  z: CGFloat = 0, stroke: NSColor? = nil, lineWidth: CGFloat = 0) -> SKShapeNode {
    shape.fillColor = color
    shape.strokeColor = stroke ?? .clear
    shape.lineWidth = lineWidth
    shape.position = point
    shape.zPosition = z
    return shape
}

private func line(_ points: [CGPoint], color: NSColor, width: CGFloat, z: CGFloat = 0) -> SKShapeNode {
    let path = CGMutablePath()
    for (index, point) in points.enumerated() {
        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
    }
    let node = SKShapeNode(path: path)
    node.strokeColor = color
    node.lineWidth = width
    node.lineCap = .round
    node.lineJoin = .round
    node.zPosition = z
    return node
}

private func makeTree(scale: CGFloat = 1, phase: Double = 0) -> SKNode {
    let root = SKNode()
    root.setScale(scale)
    let gold = NSColor(calibratedRed: 1, green: 0.82, blue: 0.30, alpha: 1)
    // trunk + two gift boxes at the base
    root.addChild(fill(SKShapeNode(rectOf: CGSize(width: 5, height: 8), cornerRadius: 1),
                       NSColor(calibratedRed: 0.38, green: 0.24, blue: 0.14, alpha: 1),
                       CGPoint(x: 0, y: 3), z: 0))
    for (gx, boxColor) in [(-6.0, NSColor(calibratedRed: 0.86, green: 0.20, blue: 0.24, alpha: 1)),
                           (5.5, NSColor(calibratedRed: 0.14, green: 0.50, blue: 0.28, alpha: 1))] {
        root.addChild(fill(SKShapeNode(rectOf: CGSize(width: 5, height: 4.4), cornerRadius: 1),
                           boxColor, CGPoint(x: gx, y: 2.4), z: 2.2))
        root.addChild(fill(SKShapeNode(rectOf: CGSize(width: 1.1, height: 4.4)), gold,
                           CGPoint(x: gx, y: 2.4), z: 2.3))
    }
    // three fluffy pine tiers with thin snow-lit branch edges
    let tiers: [(bottom: CGFloat, top: CGFloat, halfW: CGFloat, col: NSColor)] = [
        (10, 30, 13, NSColor(calibratedRed: 0.08, green: 0.36, blue: 0.20, alpha: 1)),
        (25, 46, 10, NSColor(calibratedRed: 0.10, green: 0.44, blue: 0.25, alpha: 1)),
        (41, 60, 7, NSColor(calibratedRed: 0.13, green: 0.52, blue: 0.29, alpha: 1)),
    ]
    for (index, tier) in tiers.enumerated() {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: tier.top))
        path.addQuadCurve(to: CGPoint(x: tier.halfW, y: tier.bottom),
                          control: CGPoint(x: tier.halfW * 0.52, y: (tier.bottom + tier.top) * 0.5 - 2))
        path.addQuadCurve(to: CGPoint(x: 0, y: tier.bottom + 2),
                          control: CGPoint(x: tier.halfW * 0.45, y: tier.bottom - 1))
        path.addQuadCurve(to: CGPoint(x: -tier.halfW, y: tier.bottom),
                          control: CGPoint(x: -tier.halfW * 0.45, y: tier.bottom - 1))
        path.addQuadCurve(to: CGPoint(x: 0, y: tier.top),
                          control: CGPoint(x: -tier.halfW * 0.52, y: (tier.bottom + tier.top) * 0.5 - 2))
        path.closeSubpath()
        root.addChild(fill(SKShapeNode(path: path), tier.col, .zero, z: CGFloat(index) * 0.2 + 0.5,
                           stroke: NSColor(calibratedRed: 0.05, green: 0.22, blue: 0.12, alpha: 0.6),
                           lineWidth: 0.7))
        let snowEdge = CGMutablePath()
        snowEdge.move(to: CGPoint(x: -tier.halfW * 0.8, y: tier.bottom + 2))
        snowEdge.addQuadCurve(to: CGPoint(x: -tier.halfW * 0.2, y: tier.bottom + 5),
                              control: CGPoint(x: -tier.halfW * 0.45, y: tier.bottom + 1))
        snowEdge.move(to: CGPoint(x: tier.halfW * 0.2, y: tier.bottom + 5))
        snowEdge.addQuadCurve(to: CGPoint(x: tier.halfW * 0.8, y: tier.bottom + 2),
                              control: CGPoint(x: tier.halfW * 0.5, y: tier.bottom + 1))
        let edge = SKShapeNode(path: snowEdge)
        edge.strokeColor = NSColor(white: 0.96, alpha: 0.78)
        edge.lineWidth = 1.6
        edge.lineCap = .round
        edge.zPosition = CGFloat(index) * 0.2 + 0.65
        root.addChild(edge)
    }
    // pulsing five-point gold star on top
    let starPath = CGMutablePath()
    for i in 0..<10 {
        let angle = CGFloat(i) * .pi / 5 - .pi / 2
        let r: CGFloat = i.isMultiple(of: 2) ? 5.4 : 2.4
        let point = CGPoint(x: cos(angle) * r, y: 63 + sin(angle) * r)
        if i == 0 { starPath.move(to: point) } else { starPath.addLine(to: point) }
    }
    starPath.closeSubpath()
    let star = fill(SKShapeNode(path: starPath), gold, .zero, z: 2.5,
                    stroke: NSColor(calibratedRed: 1, green: 0.95, blue: 0.65, alpha: 0.9),
                    lineWidth: 0.7)
    star.run(.sequence([.wait(forDuration: phase), .repeatForever(.sequence([
        .scale(to: 1.14, duration: 0.9), .scale(to: 0.94, duration: 0.9),
    ]))]))
    root.addChild(star)
    // twinkling ornament bulbs
    let ornaments: [(CGFloat, CGFloat, NSColor)] = [
        (-5, 16, NSColor(calibratedRed: 1, green: 0.28, blue: 0.24, alpha: 1)),
        (4, 20, gold),
        (-3, 31, gold),
        (5, 36, NSColor(calibratedRed: 1, green: 0.28, blue: 0.24, alpha: 1)),
        (0, 49, NSColor(calibratedRed: 1, green: 0.92, blue: 0.66, alpha: 1)),
    ]
    for (x, y, color) in ornaments {
        root.addChild(fill(SKShapeNode(circleOfRadius: 1.9), color, CGPoint(x: x, y: y), z: 2.4))
    }
    return root
}

/// Dock pile and upstream-aligned Christmas trees.
@MainActor
final class SnowDockScene {
    let root = SKNode()
    private var pileHolder = SKNode()
    private var pile: SnowPile?
    private var animated: [SKNode] = []
    private var buddies = SKNode()
    private var dockRect: CGRect = .zero
    private var size: CGSize = .zero
    private var treeEnabled = true
    private var treePlacement = 0
    private var driftDepth: Int = 24

    init(size: CGSize) {
        root.zPosition = 6
        resize(size)
    }

    func resize(_ next: CGSize) {
        guard next.width > 1, next.height > 1 else { return }
        size = next
        rebuild()
    }

    /// The six-kind buddy cast lives in SnowBuddyCast now. This legacy hook
    /// only hides the removed Dock decoration node for compatibility.
    func setBuddiesVisible(_ visible: Bool) {
        buddies.isHidden = !visible
    }

    func setTrees(enabled: Bool, placement: Int) {
        let value = max(0, min(2, placement))
        guard enabled != treeEnabled || value != treePlacement else { return }
        treeEnabled = enabled
        treePlacement = value
        rebuild()
    }

    func setDriftDepth(_ value: Int) {
        let depth = max(10, min(48, value))
        guard depth != driftDepth else { return }
        driftDepth = depth
        rebuild()
    }

    func currentDockRect() -> CGRect { dockRect }

    /// Exposes the Dock pile height map to the snowplow, mirroring upstream's
    /// `dockPile` cleanup surface. The plow clears real columns here instead of
    /// only clearing the bottom-of-screen pile.
    func dockPile() -> SnowPile? { pile }

    /// Local x of the Dock pile height map in scene coordinates.
    func dockPileOriginX() -> CGFloat { pileHolder.position.x }

    /// Absolute scene y of the Dock snow surface at a scene x, if the column
    /// belongs to the Dock pill. Mirrors upstream's dock-first landing test.
    func surfaceY(at x: CGFloat) -> CGFloat? {
        guard let pile,
              x >= pileHolder.position.x,
              x <= pileHolder.position.x + pile.width else { return nil }
        return dockRect.maxY + pile.surface(at: x - pileHolder.position.x)
    }

    /// Adds snowfall to a Dock column, returning false when x is outside the
    /// Dock pill so the caller can fall back to the ground pile.
    @discardableResult
    func addSnow(at x: CGFloat, amount: CGFloat) -> Bool {
        guard let pile,
              x >= pileHolder.position.x,
              x <= pileHolder.position.x + pile.width,
              let column = pile.column(at: x - pileHolder.position.x) else { return false }
        pile.add(at: column, amount: amount)
        return true
    }

    private func rebuild() {
        root.removeAllChildren()
        animated.removeAll()
        pileHolder = SKNode()
        root.addChild(pileHolder)

        dockRect = DockGeometry.sceneRect(for: size)
        let top = min(max(0, dockRect.maxY), size.height)
        let width = min(max(80, dockRect.width), size.width)
        let left = min(max(0, dockRect.minX), max(0, size.width - width))

        pileHolder.position = CGPoint(x: left, y: top)
        pile = SnowPile(width: width,
                        maxHeight: CGFloat(driftDepth) * 0.85,
                        parent: pileHolder)
        if let pile {
            // Upstream `dockPile` is a real height map sitting inside the Dock
            // pill shoulders. Seed an uneven bank, then keep feeding it from
            // falling flakes so the plow cannot leave the Dock permanently bare.
            for column in pile.heights.indices {
                let x = CGFloat(column) * SnowPile.columnWidth
                let drift = 2.6 * sin(x * 0.017 + 0.6) + 1.8 * sin(x * 0.041 + 2.1)
                let amount = max(6, CGFloat(driftDepth) * 0.62 + drift)
                pile.heights[column] = min(pile.caps[column], amount)
            }
            pile.dirty = true
            pile.redraw()
        }

        // Upstream tree placement: 0 Dock only, 1 screen bottom only, 2 both.
        if treeEnabled, treePlacement == 0 || treePlacement == 2 {
            let leftTree = makeTree(scale: 0.62)
            leftTree.position = CGPoint(x: max(28, left + 18), y: top - 2)
            let rightTree = makeTree(scale: 0.54)
            rightTree.position = CGPoint(x: min(size.width - 26, left + width - 16), y: top - 4)
            root.addChild(leftTree)
            root.addChild(rightTree)
        }
        if treeEnabled, treePlacement == 1 || treePlacement == 2 {
            let leftX = min(92, size.width * 0.12)
            let rightX = size.width - leftX
            for (x, scale) in [(leftX, 1.05), (rightX, 0.95)] {
                let tree = makeTree(scale: scale)
                tree.position = CGPoint(x: x, y: 2)
                root.addChild(tree)
            }
        }

        // Upstream has no permanently parked Dock reindeer/sleigh; its
        // four-deer Santa team flies across the desktop (SnowReindeerTeam).
        buddies = SKNode()
        root.addChild(buddies)
    }

    func update(time: CGFloat, wind: CGFloat) {
        guard !root.isHidden else { return }
        if pile?.dirty == true { pile?.redraw() }
        for (index, node) in animated.enumerated() {
            node.position.y = max(0, dockRect.maxY + 1) + sin(time * 1.35 + CGFloat(index) * 0.7) * 1.6
            node.zRotation = sin(time * 0.9 + CGFloat(index)) * 0.015 + wind * 0.01
        }
        if !buddies.isHidden, let buddy = buddies.children.first {
            buddy.zRotation = sin(time * 1.8) * 0.035
        }
    }

    func snapshot() -> [String: Any] {
        ["dock": [dockRect.minX, dockRect.minY, dockRect.width, dockRect.height],
         "reindeer": 0,
         "sleigh": false,
         "buddy": false,
         "treeEnabled": treeEnabled,
         "treePlacement": treePlacement,
         "snowMass": pile?.heights.reduce(0, +) ?? 0]
    }

    func remove() {
        pile?.remove()
        pile = nil
        root.removeAllChildren()
        root.removeFromParent()
    }
}

/// Upstream-style fairy lights immediately under the menu bar. The bulbs and
/// glow are deliberately large enough to read through the wallpaper overlay.
@MainActor
final class SnowGarland {
    let root = SKNode()
    private var bulbs: [SKNode] = []
    private var phases: [CGFloat] = []
    private var size: CGSize = .zero
    private var preset = 0
    private var twinkle: CGFloat = 0.45

    init(size: CGSize) {
        root.zPosition = 13
        resize(size)
    }

    func resize(_ next: CGSize) {
        guard next.width > 100, next.height > 100, next != size else { return }
        size = next
        rebuild()
    }

    func setPreset(_ next: Int) {
        let value = max(0, min(3, next))
        guard value != preset else { return }
        preset = value
        rebuild()
    }

    func setTwinkle(_ value: Double) {
        twinkle = max(0, min(1, CGFloat(value)))
    }

    private func rebuild() {
        root.removeAllChildren()
        bulbs.removeAll()
        phases.removeAll()
        let y = size.height - 26
        let left: CGFloat = 22
        let span = max(100, size.width - 44)
        let swags = max(3, Int((span / 160).rounded()))
        let step = span / CGFloat(swags)

        // 0 classic · 1 warm · 2 ice · 3 candy
        let palette: [NSColor]
        let wireColor: NSColor
        switch preset {
        case 1:
            palette = [
                NSColor(calibratedRed: 1, green: 0.72, blue: 0.32, alpha: 1),
                NSColor(calibratedRed: 1, green: 0.52, blue: 0.22, alpha: 1),
                NSColor(calibratedRed: 1, green: 0.86, blue: 0.52, alpha: 1),
                NSColor(calibratedRed: 1, green: 0.94, blue: 0.72, alpha: 1),
            ]
            wireColor = NSColor(calibratedRed: 0.32, green: 0.22, blue: 0.14, alpha: 0.6)
        case 2:
            palette = [
                NSColor(calibratedRed: 0.56, green: 0.86, blue: 1, alpha: 1),
                NSColor(calibratedRed: 0.76, green: 0.92, blue: 1, alpha: 1),
                NSColor(calibratedRed: 0.42, green: 0.72, blue: 1, alpha: 1),
                NSColor(calibratedRed: 0.92, green: 0.98, blue: 1, alpha: 1),
            ]
            wireColor = NSColor(calibratedRed: 0.20, green: 0.36, blue: 0.52, alpha: 0.6)
        case 3:
            palette = [
                NSColor(calibratedRed: 1, green: 0.36, blue: 0.62, alpha: 1),
                NSColor(calibratedRed: 1, green: 0.86, blue: 0.36, alpha: 1),
                NSColor(calibratedRed: 0.52, green: 0.90, blue: 0.60, alpha: 1),
                NSColor(calibratedRed: 1, green: 0.96, blue: 0.70, alpha: 1),
            ]
            wireColor = NSColor(calibratedRed: 0.52, green: 0.18, blue: 0.30, alpha: 0.6)
        default:
            palette = [
                NSColor(calibratedRed: 1, green: 0.28, blue: 0.24, alpha: 1),
                NSColor(calibratedRed: 1, green: 0.78, blue: 0.30, alpha: 1),
                NSColor(calibratedRed: 0.28, green: 0.82, blue: 0.42, alpha: 1),
                NSColor(calibratedRed: 1, green: 0.92, blue: 0.72, alpha: 1),
            ]
            wireColor = NSColor(calibratedRed: 0.10, green: 0.28, blue: 0.17, alpha: 0.66)
        }
        let wire = CGMutablePath()
        wire.move(to: CGPoint(x: left, y: y))
        for index in 0..<swags {
            let x0 = left + CGFloat(index) * step
            let x1 = x0 + step
            wire.addQuadCurve(to: CGPoint(x: x1, y: y),
                              control: CGPoint(x: (x0 + x1) / 2, y: y - 26))
        }
        let wireGlow = SKShapeNode(path: wire)
        wireGlow.strokeColor = NSColor(white: 0.96, alpha: 0.10)
        wireGlow.lineWidth = 4
        wireGlow.blendMode = .add
        root.addChild(wireGlow)
        let wireNode = SKShapeNode(path: wire)
        wireNode.strokeColor = wireColor
        wireNode.lineWidth = 1.7
        root.addChild(wireNode)

        let haloTexture = makeGlowTexture(diameter: 22)
        for swag in 0..<swags {
            for index in 0..<4 {
                let u = (CGFloat(index) + 0.5) / 4
                let x = left + (CGFloat(swag) + u) * step
                let bulbY = y - 4 * u * (1 - u) * 26 - 8
                let color = palette[(swag * 4 + index) % palette.count]
                let holder = SKNode()
                holder.position = CGPoint(x: x, y: bulbY)

                let socket = SKShapeNode(rectOf: CGSize(width: 2.8, height: 2.8), cornerRadius: 0.9)
                socket.fillColor = NSColor(white: 0.18, alpha: 0.9)
                socket.strokeColor = .clear
                socket.position = CGPoint(x: 0, y: 6)
                holder.addChild(socket)

                let halo = SKSpriteNode(texture: haloTexture)
                halo.size = CGSize(width: 22, height: 22)
                halo.blendMode = .add
                halo.color = color
                halo.colorBlendFactor = 1
                halo.alpha = 0.66
                holder.addChild(halo)

                let bulb = SKShapeNode(circleOfRadius: 4.2)
                bulb.fillColor = color
                bulb.strokeColor = NSColor(white: 0.96, alpha: 0.86)
                bulb.lineWidth = 0.9
                let core = SKShapeNode(circleOfRadius: 1.5)
                core.fillColor = .white
                core.strokeColor = .clear
                core.blendMode = .add
                core.position = CGPoint(x: -1.3, y: 1.3)
                bulb.addChild(core)
                holder.addChild(bulb)

                root.addChild(holder)
                bulbs.append(holder)
                phases.append(CGFloat(swag * 4 + index) * 0.71)
            }
        }
    }

    func update(time: CGFloat) {
        guard !root.isHidden else { return }
        for (index, bulb) in bulbs.enumerated() {
            let phase = phases.indices.contains(index) ? phases[index] : 0
            let frequency = 1.0 + twinkle * 5.0
            let amplitude = 0.16 + twinkle * 0.14
            bulb.alpha = 0.62 + amplitude * (0.5 + 0.5 * sin(time * frequency + phase))
        }
    }

    func snapshot() -> [String: Any] {
        ["preset": preset, "bulbs": bulbs.count, "bulbDiameter": 8.4, "twinkle": Double(twinkle)]
    }

    func remove() {
        root.removeAllChildren()
        root.removeFromParent()
    }
}
