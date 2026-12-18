// Adapted from SnowTale Sources/SnowPhysics.swift at 55524ebb2b6dee7c82551109753477957b56e139.
// Copyright (c) 2026 Shi Yike and SnowTale Contributors. MIT; see ../LICENSE.
// Kept: layer profiles, warm procedural textures, pile height map and relaxation.
// Removed: global app settings, desktop/Dock tracking, snowballs and asset loading.
import AppKit
import SpriteKit

struct SnowLayer {
    let size: ClosedRange<CGFloat>
    let speed: ClosedRange<CGFloat>
    let alpha: ClosedRange<CGFloat>
    let sway: ClosedRange<CGFloat>
    let wind: CGFloat
    let z: CGFloat
}

let snowLayers: [SnowLayer] = [
    SnowLayer(size: 2.0...3.3, speed: 24...40, alpha: 0.36...0.56, sway: 5...10, wind: 0.5, z: 1),
    SnowLayer(size: 3.4...5.2, speed: 44...70, alpha: 0.65...0.85, sway: 9...16, wind: 0.85, z: 2),
    SnowLayer(size: 5.2...8.2, speed: 75...115, alpha: 0.88...1.00, sway: 14...24, wind: 1.15, z: 7),
]

@MainActor func makeSnowTexture(crystal: Bool) -> SKTexture {
    let s: CGFloat = crystal ? 96 : 64
    let image = NSImage(size: NSSize(width: s, height: s), flipped: false) { _ in
        guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
        let center = CGPoint(x: s / 2, y: s / 2)
        let colors = [
            CGColor(red: 1.00, green: 0.99, blue: 0.95, alpha: 1.0),
            CGColor(red: 1.00, green: 0.96, blue: 0.86, alpha: 0.72),
            CGColor(red: 1.00, green: 0.84, blue: 0.52, alpha: 0.22),
            CGColor(red: 1.00, green: 0.80, blue: 0.45, alpha: 0.0),
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                                     locations: [0, 0.32, 0.62, 1]) {
            ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                   endCenter: center, endRadius: s / 2, options: [])
        }
        if crystal {
            ctx.setLineCap(.round)
            ctx.setStrokeColor(CGColor(red: 1, green: 0.99, blue: 0.94, alpha: 0.98))
            for i in 0..<6 {
                let angle = CGFloat(i) * .pi / 3
                let dx = cos(angle), dy = sin(angle)
                ctx.setLineWidth(3.4)
                ctx.move(to: center)
                ctx.addLine(to: CGPoint(x: center.x + dx * s * 0.45, y: center.y + dy * s * 0.45))
                ctx.strokePath()
                ctx.setLineWidth(2.4)
                for (fraction, length) in [(CGFloat(0.20), CGFloat(0.11)), (CGFloat(0.33), CGFloat(0.095))] {
                    let x = center.x + dx * s * fraction, y = center.y + dy * s * fraction
                    for side in [CGFloat(-1), 1] {
                        let branch = angle + side * (.pi / 3.4)
                        ctx.move(to: CGPoint(x: x, y: y))
                        ctx.addLine(to: CGPoint(x: x + cos(branch) * s * length, y: y + sin(branch) * s * length))
                    }
                }
                ctx.strokePath()
            }
        }
        return true
    }
    return SKTexture(image: image)
}

@MainActor final class SnowFlake {
    let node = SKSpriteNode()
    var speed: CGFloat = 0
    var sway: CGFloat = 0
    var frequency: CGFloat = 1
    var phase: CGFloat = 0
    var wind: CGFloat = 1
    var radius: CGFloat = 4
}

@MainActor final class SnowPile {
    static let columnWidth: CGFloat = 3
    let width: CGFloat
    var maxHeight: CGFloat
    var heights: [CGFloat]
    var caps: [CGFloat]
    let body = SKShapeNode()
    let shade = SKShapeNode()
    let rim = SKShapeNode()
    var dirty = true
    /// Upstream `Pile.allowMoundGrowth`: let the full-width ground bank grow
    /// into continuous natural drifts instead of a clipped straight strip.
    var allowMoundGrowth = false
    /// Upstream `Pile.dockGapZone`: the physical gap between the Dock and the
    /// screen edge can only hold a shallow layer; without this cap the ground
    /// bank grows into the flat white band visible under every Dock icon.
    struct DockGapZone: Equatable {
        let minX: CGFloat
        let maxX: CGFloat
        let maxH: CGFloat
    }
    var dockGapZone: DockGapZone?

    init(width: CGFloat, maxHeight: CGFloat, parent: SKNode) {
        self.width = width
        self.maxHeight = maxHeight
        // Bound allocations even when a malformed host sends an extreme size.
        let count = max(1, min(16_384, Int(ceil(width / Self.columnWidth))))
        heights = Array(repeating: 0, count: count)
        caps = (0..<count).map { i in
            let edge = min(CGFloat(i) + 0.5, CGFloat(count - i) - 0.5) * Self.columnWidth
            return maxHeight * min(1, edge / (maxHeight * 2.2)).squareRoot()
        }
        // Exact upstream Pile palette: warm off-white body, moonlit blue
        // shadow 1.5pt below, and a golden additive rim on real snow only.
        body.fillColor = NSColor(calibratedRed: 1.0, green: 0.985, blue: 0.955, alpha: 0.97)
        body.strokeColor = .clear
        body.lineWidth = 0
        body.zPosition = 5
        shade.fillColor = NSColor(calibratedRed: 0.52, green: 0.62, blue: 0.86, alpha: 0.9)
        shade.strokeColor = .clear
        shade.lineWidth = 0
        shade.zPosition = 4
        shade.position.y = -1.5
        rim.fillColor = .clear
        rim.strokeColor = NSColor(calibratedRed: 1.0, green: 0.86, blue: 0.52, alpha: 0.72)
        rim.blendMode = .add
        rim.lineWidth = 2.2
        rim.lineCap = .round
        rim.lineJoin = .round
        rim.zPosition = 5.1
        rim.position.y = 0.6
        parent.addChild(shade)
        parent.addChild(body)
        parent.addChild(rim)
    }

    func column(at x: CGFloat) -> Int? {
        guard x >= 0, x < width else { return nil }
        let column = Int(x / Self.columnWidth)
        return column < heights.count ? column : nil
    }

    func surface(at x: CGFloat) -> CGFloat {
        guard let column = column(at: x) else { return 0 }
        return heights[column]
    }

    /// Upstream `roll()`: a ball rolling across a pile takes a fraction of each
    /// column's height and grows by the collected snow area. Returns the total
    /// height removed so the caller can grow the ball radius.
    @discardableResult
    func take(from localX: CGFloat, to localTo: CGFloat, fraction: CGFloat) -> CGFloat {
        guard let first = column(at: max(0, localX)),
              let last = column(at: min(width - 0.1, localTo)), first <= last else { return 0 }
        let f = max(0, min(1, fraction))
        var collected: CGFloat = 0
        for column in first...last {
            let amount = heights[column] * f
            heights[column] -= amount
            collected += amount
        }
        dirty = true
        return collected
    }

    func add(at column: Int, amount: CGFloat) {
        for (offset, weight) in [(0, CGFloat(1)), (-1, 0.75), (1, 0.75), (-2, 0.45), (2, 0.45), (-3, 0.2), (3, 0.2)] {
            let index = column + offset
            guard heights.indices.contains(index) else { continue }
            let next = heights[index] + amount * weight
            let inGap = dockGapZone.map {
                let x = (CGFloat(index) + 0.5) * Self.columnWidth
                return x >= $0.minX && x <= $0.maxX
            } ?? false
            if allowMoundGrowth, !inGap, next >= caps[index] * 0.94 {
                // Upstream grows the cap itself once a column is nearly full,
                // producing rolling drifts up to 2.3x the base thickness.
                let wave = 0.72 + 0.28 * sin(CGFloat(index) * 0.045)
                let ceiling = maxHeight * (1.75 + 0.55 * wave)
                let edge = min(CGFloat(index) + 0.5,
                               CGFloat(heights.count - index) - 0.5) * Self.columnWidth
                let edgeT = min(1, edge / (ceiling * 1.8))
                let grown = ceiling * edgeT.squareRoot()
                if caps[index] < grown {
                    caps[index] = min(grown, caps[index] + amount * weight * 0.35)
                }
            }
            heights[index] = min(caps[index], next)
        }
        dirty = true
    }

    /// Deterministic smooth value noise (not a sine wave): builds an uneven,
    /// natural-looking ground drift from the first frame. Upstream reaches a
    /// similar shape after long-running snowfall plus clumps and snowballs;
    /// seeding it keeps the wallpaper from starting as a dead-flat strip.
    private static func noiseHash(_ i: Int) -> CGFloat {
        var x = UInt(bitPattern: i) &* 0x9E3779B1 &+ 0x85EBCA6B
        x ^= x >> 16
        x &*= 0xC2B2AE35
        x ^= x >> 13
        return CGFloat(x & 0xFFFF) / 65535.0
    }

    /// Upstream `updateMaxH()`: change the drift depth in place. Rebuilding a
    /// fresh pile and copying raw heights left stale, thicker seed columns at
    /// one end (a visible "two pieces joined" step). Instead recompute the caps
    /// for the new depth and scale existing snow proportionally, so the whole
    /// bank grows/shrinks smoothly with no seam.
    func updateMaxHeight(_ newMaxHeight: CGFloat) {
        let ratio = maxHeight > 0 ? newMaxHeight / maxHeight : 1
        maxHeight = newMaxHeight
        let count = heights.count
        caps = (0..<count).map { i -> CGFloat in
            let edge = min(CGFloat(i) + 0.5, CGFloat(count - i) - 0.5) * Self.columnWidth
            return newMaxHeight * min(1, edge / (newMaxHeight * 2.2)).squareRoot()
        }
        applyDockGapCap()
        for i in heights.indices {
            heights[i] = min(caps[i], heights[i] * ratio)
        }
        dirty = true
    }

    /// Re-clamps caps and existing snow under the Dock to the shallow gap.
    func applyDockGapCap() {
        guard let gap = dockGapZone else { return }
        var changed = false
        for i in heights.indices {
            let x = (CGFloat(i) + 0.5) * Self.columnWidth
            guard x >= gap.minX && x <= gap.maxX else { continue }
            if caps[i] > gap.maxH {
                caps[i] = gap.maxH
                changed = true
            }
            if heights[i] > caps[i] {
                heights[i] = caps[i]
                changed = true
            }
        }
        if changed { dirty = true }
    }

    func seedNaturalDrift() {
        let count = heights.count
        guard count > 1 else { return }
        let octaves: [(CGFloat, CGFloat)] = [(0.0035, 1.0), (0.010, 0.45), (0.026, 0.2)]
        for i in heights.indices {
            let x = (CGFloat(i) + 0.5) * Self.columnWidth
            var h: CGFloat = 0
            for (freq, amp) in octaves {
                let p = x * freq
                let i0 = Int(floor(p))
                let f = p - CGFloat(i0)
                let s = f * f * (3 - 2 * f)
                let n0 = Self.noiseHash(i0)
                let n1 = Self.noiseHash(i0 &+ 1)
                h += (n0 + (n1 - n0) * s) * amp
            }
            // Keep the seed low: it is only an anti-flat baseline. Upstream
            // starts from an empty height map; a tall seed read as "too thick".
            heights[i] = min(caps[i], max(0, h * maxHeight * 0.30))
        }
        applyDockGapCap()
        dirty = true
    }

    func copySnow(from old: SnowPile) {
        for i in heights.indices {
            let x = (CGFloat(i) + 0.5) * Self.columnWidth
            if let c = old.column(at: x) { heights[i] = min(caps[i], old.heights[c]) }
        }
        dirty = true
    }

    func clear() {
        heights = Array(repeating: 0, count: heights.count)
        dirty = true
    }

    func redraw() {
        guard dirty else { return }
        dirty = false
        if heights.count > 1 {
            for i in 0..<(heights.count - 1) {
                let difference = heights[i] - heights[i + 1]
                if abs(difference) > 1.0 {
                    let mass = (abs(difference) - 1.0) * 0.3 * (difference > 0 ? 1 : -1)
                    heights[i] = max(0, min(caps[i], heights[i] - mass))
                    heights[i + 1] = max(0, min(caps[i + 1], heights[i + 1] + mass))
                    if abs(mass) > 0.02 { dirty = true }
                }
            }
        }
        guard heights.reduce(0, +) >= 0.5 else {
            body.path = nil; shade.path = nil; rim.path = nil
            return
        }
        let path = CGMutablePath()
        let top = CGMutablePath()
        var topStarted = false
        path.move(to: .zero)
        for i in heights.indices {
            let point = CGPoint(x: (CGFloat(i) + 0.5) * Self.columnWidth, y: heights[i])
            path.addLine(to: point)
            // Upstream only lights the rim where real snow exists; a full-width
            // line made bare Dock shoulders read as a flat white strip.
            if heights[i] > 0.6 {
                if topStarted { top.addLine(to: point) } else { top.move(to: point); topStarted = true }
            } else {
                topStarted = false
            }
        }
        path.addLine(to: CGPoint(x: width, y: 0))
        path.closeSubpath()
        body.path = path; shade.path = path; rim.path = top
    }

    func remove() {
        body.removeFromParent(); shade.removeFromParent(); rim.removeFromParent()
    }
}

@MainActor
func makeGlowTexture(diameter: CGFloat = 96) -> SKTexture {
    let size = max(8, Int(diameter.rounded()))
    let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
        guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
        let center = CGPoint(x: CGFloat(size) / 2, y: CGFloat(size) / 2)
        let colors = [
            CGColor(red: 1, green: 0.95, blue: 0.78, alpha: 0.95),
            CGColor(red: 1, green: 0.82, blue: 0.5, alpha: 0.32),
            CGColor(red: 1, green: 0.7, blue: 0.36, alpha: 0),
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                                     locations: [0, 0.28, 1]) {
            ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                   endCenter: center, endRadius: CGFloat(size) / 2, options: [])
        }
        return true
    }
    return SKTexture(image: image)
}

@MainActor
func makeSkyTexture(width: CGFloat, height: CGFloat) -> SKTexture {
    let w = max(1, Int(width.rounded()))
    let h = max(1, Int(height.rounded()))
    let image = NSImage(size: NSSize(width: w, height: h), flipped: false) { _ in
        guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
        let colors = [
            CGColor(red: 0.035, green: 0.055, blue: 0.12, alpha: 1),
            CGColor(red: 0.09, green: 0.12, blue: 0.23, alpha: 1),
            CGColor(red: 0.22, green: 0.21, blue: 0.32, alpha: 1),
            CGColor(red: 0.46, green: 0.34, blue: 0.34, alpha: 1),
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                                     locations: [0, 0.42, 0.78, 1]) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: CGFloat(h)),
                                   end: .zero, options: [])
        }
        let warm = [
            CGColor(red: 1, green: 0.72, blue: 0.4, alpha: 0.16),
            CGColor(red: 1, green: 0.72, blue: 0.4, alpha: 0),
        ] as CFArray
        if let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: warm,
                                 locations: [0, 1]) {
            let center = CGPoint(x: CGFloat(w) * 0.78, y: CGFloat(h) * 0.74)
            ctx.drawRadialGradient(glow, startCenter: center, startRadius: 0,
                                   endCenter: center, endRadius: CGFloat(max(w, h)) * 0.55, options: [])
        }
        return true
    }
    return SKTexture(image: image)
}

/// Parallax night sky, moon and tree line. All geometry is bounded by the
/// view size and rebuilt only on resize; per-frame work is alpha and small
/// position changes, so it stays cheap next to the flake simulation.
@MainActor
final class SnowBackdrop {
    let root = SKNode()
    private let sky = SKSpriteNode()
    private let moon = SKSpriteNode()
    private let halo = SKSpriteNode()
    private var hills: [SKShapeNode] = []
    private var stars: [SKSpriteNode] = []
    private var phases: [CGFloat] = []
    private var size: CGSize = .zero
    private var wallpaper = false

    init(size: CGSize) {
        self.size = size
        root.zPosition = -100
        halo.texture = makeGlowTexture(diameter: 180)
        halo.blendMode = .add
        halo.zPosition = -97
        moon.texture = makeGlowTexture(diameter: 42)
        moon.blendMode = .add
        moon.zPosition = -96
        root.addChild(sky)
        root.addChild(halo)
        root.addChild(moon)
        rebuild()
    }

    func resize(_ next: CGSize) {
        guard next.width > 0, next.height > 0 else { return }
        size = next
        rebuild()
    }

    /// The bounded preview can use an opaque night sky. A desktop wallpaper
    /// must keep the user's windows readable, so only faint night accents stay.
    func setWallpaperMode(_ enabled: Bool) {
        wallpaper = enabled
        applyMode()
    }

    private func applyMode() {
        sky.isHidden = wallpaper
        for hill in hills { hill.isHidden = wallpaper }
        moon.alpha = wallpaper ? 0.34 : 1
        halo.alpha = wallpaper ? 0.22 : 0.72
    }

    private func rebuild() {
        sky.texture = makeSkyTexture(width: size.width, height: size.height)
        sky.size = size
        sky.position = CGPoint(x: size.width / 2, y: size.height / 2)

        let moonSize: CGFloat = min(46, max(20, size.height * 0.1))
        let center = CGPoint(x: size.width * 0.78, y: size.height * 0.76)
        moon.size = CGSize(width: moonSize, height: moonSize)
        moon.position = center
        halo.size = CGSize(width: moonSize * 4.2, height: moonSize * 4.2)
        halo.position = center

        for node in hills { node.removeFromParent() }
        hills.removeAll()
        let tints: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (0.12, 0.16, 0.28, 0.82),
            (0.08, 0.11, 0.21, 0.92),
            (0.045, 0.065, 0.13, 1),
        ]
        for (index, tint) in tints.enumerated() {
            let hill = SKShapeNode(path: hillPath(level: 0.12 + CGFloat(index) * 0.055,
                                                  amplitude: 0.035 + CGFloat(index) * 0.014,
                                                  phase: CGFloat(index) * 1.7))
            hill.fillColor = NSColor(calibratedRed: tint.0, green: tint.1, blue: tint.2, alpha: tint.3)
            hill.strokeColor = NSColor(calibratedRed: 1, green: 0.84, blue: 0.6, alpha: 0.08)
            hill.lineWidth = 1
            hill.zPosition = -95 + CGFloat(index)
            hills.append(hill)
            root.addChild(hill)
        }

        for node in stars { node.removeFromParent() }
        stars.removeAll()
        phases.removeAll()
        let texture = makeGlowTexture(diameter: 20)
        let count = min(26, max(8, Int(size.width / 28)))
        for index in 0..<count {
            let star = SKSpriteNode(texture: texture)
            star.blendMode = .add
            star.color = NSColor(calibratedRed: 1, green: 0.93, blue: 0.8, alpha: 1)
            star.colorBlendFactor = 0.7
            let ratio = CGFloat(index) / CGFloat(max(1, count - 1))
            let spread = sin(ratio * .pi) * 0.16
            star.position = CGPoint(
                x: size.width * (0.05 + ratio * 0.9),
                y: size.height * (0.62 + (sin(CGFloat(index) * 12.9898) * 0.5 + 0.5) * 0.3 - spread)
            )
            let diameter = CGFloat(3 + (index % 4))
            star.size = CGSize(width: diameter, height: diameter)
            star.zPosition = -96
            let phase = CGFloat(index) * 0.83
            phases.append(phase)
            stars.append(star)
            root.addChild(star)
        }
        applyMode()
    }

    private func hillPath(level: CGFloat, amplitude: CGFloat, phase: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let start: CGFloat = -18
        let end = size.width + 18
        let step = max(6, size.width / 40)
        var first = true
        var x = start
        while x <= end {
            let t = x / max(1, size.width)
            let y = size.height * (level
                + sin(t * 8.4 + phase) * amplitude
                + sin(t * 19.7 + phase * 1.6) * amplitude * 0.35)
            if first { path.move(to: CGPoint(x: x, y: y)); first = false }
            else { path.addLine(to: CGPoint(x: x, y: y)) }
            x += step
        }
        path.addLine(to: CGPoint(x: end, y: -4))
        path.addLine(to: CGPoint(x: start, y: -4))
        path.closeSubpath()
        return path
    }

    func update(time: CGFloat, wind: CGFloat) {
        let ambient: CGFloat = wallpaper ? 0.32 : 1
        halo.alpha = (0.72 + 0.12 * sin(time * 0.6)) * ambient
        for (index, star) in stars.enumerated() {
            let phase = phases.indices.contains(index) ? phases[index] : 0
            star.alpha = (0.28 + 0.42 * (0.5 + 0.5 * sin(time * (0.7 + phase * 0.03) + phase))) * ambient
        }
        for (index, hill) in hills.enumerated() {
            hill.position.x = sin(time * 0.05 + CGFloat(index)) * 3 + wind * CGFloat(index + 1) * 2
        }
    }

    func remove() {
        for node in hills { node.removeFromParent() }
        for node in stars { node.removeFromParent() }
        hills.removeAll()
        stars.removeAll()
        phases.removeAll()
        sky.removeFromParent()
        moon.removeFromParent()
        halo.removeFromParent()
        root.removeAllChildren()
        root.removeFromParent()
    }
}
