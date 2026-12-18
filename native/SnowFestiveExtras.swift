// Festive characters and scenes adapted from SnowTale
// Sources/SnowScene+Festive.swift, SnowScene+Buddies.swift and SnowScene.swift
// at 55524ebb2b6dee7c82551109753477957b56e139; MIT, see ../LICENSE.
// All visuals are procedural SKShapeNodes. This host-local port never reads
// global mouse state, requests accessibility permission, tracks third-party
// windows or runs an NSApplication: every interaction below is a self-contained
// SpriteKit animation inside the wallpaper layer.
import AppKit
import SpriteKit

// MARK: - Small shape helpers (file-scoped to avoid clashing with other files)

@inline(__always)
func xFill(_ node: SKShapeNode, _ color: NSColor, _ point: CGPoint,
                   z: CGFloat = 0, stroke: NSColor? = nil, lineWidth: CGFloat = 0) -> SKShapeNode {
    node.fillColor = color
    node.strokeColor = stroke ?? .clear
    node.lineWidth = lineWidth
    node.position = point
    node.zPosition = z
    return node
}

private func xLine(_ points: [CGPoint], color: NSColor, width: CGFloat, z: CGFloat = 0) -> SKShapeNode {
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

private func xEllipse(_ size: CGSize, _ color: NSColor, _ point: CGPoint, z: CGFloat = 0) -> SKShapeNode {
    xFill(SKShapeNode(ellipseOf: size), color, point, z: z)
}

func xCircle(_ radius: CGFloat, _ color: NSColor, _ point: CGPoint, z: CGFloat = 0) -> SKShapeNode {
    xFill(SKShapeNode(circleOfRadius: radius), color, point, z: z)
}

/// Short-lived sparkle/snow burst used by the cannon, muzzle and dodge jumps.
@MainActor
func xBurst(in parent: SKNode, at point: CGPoint, count: Int = 8,
                    radius: CGFloat = 2.2, tint: NSColor? = nil, z: CGFloat = 9) {
    let color = tint ?? NSColor(calibratedRed: 1, green: 0.99, blue: 0.95, alpha: 0.95)
    for _ in 0..<count {
        let dot = xCircle(CGFloat.random(in: radius * 0.6...radius * 1.4), color, point, z: z)
        let angle = CGFloat.random(in: 0...(2 * .pi))
        let distance = CGFloat.random(in: 8...22)
        parent.addChild(dot)
        dot.run(.sequence([
            .group([
                .move(by: CGVector(dx: cos(angle) * distance, dy: sin(angle) * distance + 12),
                      duration: 0.45),
                .fadeOut(withDuration: 0.45),
                .scale(to: 0.2, duration: 0.45),
            ]),
            .removeFromParent(),
        ]))
    }
}

// MARK: - Santa's reindeer team pulling a sleigh (with reins, Santa and gifts)

private func makeGallopingDeer(lead: Bool, phase: TimeInterval) -> SKNode {
    let deer = SKNode()
    let brown = NSColor(calibratedRed: 0.48, green: 0.27, blue: 0.13, alpha: 1)
    let darkBrown = NSColor(calibratedRed: 0.34, green: 0.18, blue: 0.09, alpha: 1)
    let belly = NSColor(calibratedRed: 0.76, green: 0.56, blue: 0.35, alpha: 1)
    let cream = NSColor(calibratedRed: 0.90, green: 0.76, blue: 0.56, alpha: 1)
    let antler = NSColor(calibratedRed: 0.30, green: 0.16, blue: 0.08, alpha: 1)
    let red = NSColor(calibratedRed: 0.88, green: 0.12, blue: 0.14, alpha: 1)
    let gold = NSColor(calibratedRed: 0.96, green: 0.74, blue: 0.22, alpha: 1)

    // tail + body + belly
    let tail = CGMutablePath()
    tail.move(to: CGPoint(x: -31, y: 5)); tail.addLine(to: CGPoint(x: -47, y: 13))
    tail.addLine(to: CGPoint(x: -42, y: -2)); tail.closeSubpath()
    deer.addChild(xFill(SKShapeNode(path: tail), cream, .zero, z: -1))
    deer.addChild(xEllipse(CGSize(width: 67, height: 34), brown, CGPoint(x: -2, y: 0)))
    deer.addChild(xEllipse(CGSize(width: 43, height: 14), belly, CGPoint(x: 1, y: -6), z: 1))
    // red collar + gold bell
    let collar = xFill(SKShapeNode(rectOf: CGSize(width: 11, height: 22), cornerRadius: 4), red, CGPoint(x: 25, y: 4), z: 1.5)
    collar.zRotation = -0.35
    deer.addChild(collar)
    deer.addChild(xCircle(3.4, gold, CGPoint(x: 31, y: -5), z: 2))
    // neck + head + muzzle + eye
    deer.addChild(xEllipse(CGSize(width: 27, height: 31), brown, CGPoint(x: 35, y: 11), z: 1))
    deer.addChild(xEllipse(CGSize(width: 25, height: 14), cream, CGPoint(x: 50, y: 5), z: 2))
    deer.addChild(xEllipse(CGSize(width: 9, height: 14), cream, CGPoint(x: 28, y: 24), z: 1))
    deer.addChild(xCircle(2.1, antler, CGPoint(x: 42, y: 15), z: 3))
    // branching antlers
    for baseX: CGFloat in [29, 41] {
        let antlerNode = SKNode()
        antlerNode.position = CGPoint(x: baseX, y: 23)
        antlerNode.zPosition = -1
        let stem = SKShapeNode(rectOf: CGSize(width: 3, height: 24), cornerRadius: 1.5)
        stem.zRotation = 0.12
        antlerNode.addChild(xFill(stem, antler, CGPoint(x: 0, y: 10)))
        for (y, angle, x) in [(9.0, -0.85, -5.0), (15.0, 0.8, 5.0), (21.0, -0.75, -5.0)] {
            let branch = SKShapeNode(rectOf: CGSize(width: 2.5, height: 13), cornerRadius: 1.2)
            branch.zRotation = CGFloat(angle)
            antlerNode.addChild(xFill(branch, antler, CGPoint(x: CGFloat(x), y: CGFloat(y))))
        }
        deer.addChild(antlerNode)
    }
    // leading Rudolph has a glowing red nose
    if lead {
        let glow = xCircle(8, red.withAlphaComponent(0.28), CGPoint(x: 63, y: 6), z: 2)
        glow.glowWidth = 6
        deer.addChild(glow)
        deer.addChild(xCircle(4.4, red, CGPoint(x: 63, y: 6), z: 3))
    } else {
        deer.addChild(xCircle(2.8, darkBrown, CGPoint(x: 62, y: 6), z: 3))
    }
    // four galloping legs
    for (i, x) in [-24.0, -9.0, 9.0, 24.0].enumerated() {
        let leg = SKNode()
        leg.position = CGPoint(x: CGFloat(x), y: -10)
        leg.zPosition = -1
        leg.addChild(xFill(SKShapeNode(rectOf: CGSize(width: 5, height: 26), cornerRadius: 2), brown, CGPoint(x: 0, y: -11)))
        deer.addChild(leg)
        let a: CGFloat = i.isMultiple(of: 2) ? 0.72 : -0.72
        let gallop = SKAction.repeatForever(.sequence([
            .rotate(toAngle: a, duration: 0.17), .rotate(toAngle: -a, duration: 0.17),
        ]))
        leg.run(.sequence([.wait(forDuration: phase + Double(i) * 0.025), gallop]))
    }
    return deer
}

private func makeSantaSleigh() -> SKNode {
    let root = SKNode()
    let red = NSColor(calibratedRed: 0.78, green: 0.10, blue: 0.16, alpha: 1)
    let gold = NSColor(calibratedRed: 0.98, green: 0.78, blue: 0.30, alpha: 1)
    let white = NSColor(calibratedRed: 0.98, green: 0.96, blue: 0.92, alpha: 1)
    let skin = NSColor(calibratedRed: 0.96, green: 0.80, blue: 0.66, alpha: 1)

    // carved red/gold sleigh body
    let body = CGMutablePath()
    body.move(to: CGPoint(x: -34, y: 12))
    body.addQuadCurve(to: CGPoint(x: 40, y: 10), control: CGPoint(x: 2, y: 4))
    body.addQuadCurve(to: CGPoint(x: 50, y: -19), control: CGPoint(x: 48, y: -8))
    body.addLine(to: CGPoint(x: -24, y: -19))
    body.addQuadCurve(to: CGPoint(x: -34, y: 12), control: CGPoint(x: -33, y: -4))
    body.closeSubpath()
    root.addChild(xFill(SKShapeNode(path: body), red, .zero, z: 3, stroke: gold, lineWidth: 1.4))
    root.addChild(xFill(SKShapeNode(rectOf: CGSize(width: 74, height: 5), cornerRadius: 2.5), gold, CGPoint(x: 8, y: 10), z: 4))
    // curved runner
    let runner = CGMutablePath()
    runner.move(to: CGPoint(x: -30, y: -31))
    runner.addCurve(to: CGPoint(x: 46, y: -31), control1: CGPoint(x: -10, y: -40), control2: CGPoint(x: 26, y: -40))
    runner.addQuadCurve(to: CGPoint(x: 62, y: -14), control: CGPoint(x: 64, y: -32))
    let runnerNode = SKShapeNode(path: runner)
    runnerNode.strokeColor = gold
    runnerNode.lineWidth = 5
    runnerNode.lineCap = .round
    runnerNode.zPosition = 2
    root.addChild(runnerNode)
    for x: CGFloat in [-14, 30] {
        root.addChild(xFill(SKShapeNode(rectOf: CGSize(width: 4, height: 18), cornerRadius: 2), gold, CGPoint(x: x, y: -23), z: 2))
    }
    // Santa: red suit, white beard, hat
    let santa = SKNode()
    santa.name = "santa"
    santa.position = CGPoint(x: 4, y: 20)
    santa.zPosition = 5
    santa.addChild(xEllipse(CGSize(width: 24, height: 30), red, CGPoint(x: 0, y: 6), z: 0))
    santa.addChild(xFill(SKShapeNode(rectOf: CGSize(width: 25, height: 5), cornerRadius: 2), gold, CGPoint(x: 0, y: 0), z: 1))
    santa.addChild(xCircle(3.2, gold, CGPoint(x: 0, y: 0), z: 2))
    santa.addChild(xCircle(10, skin, CGPoint(x: 0, y: 25), z: 1))
    santa.addChild(xEllipse(CGSize(width: 15, height: 11), white, CGPoint(x: 1, y: 20), z: 2))
    santa.addChild(xCircle(1.6, NSColor.black, CGPoint(x: -3, y: 27), z: 2))
    santa.addChild(xCircle(1.6, NSColor.black, CGPoint(x: 4, y: 27), z: 2))
    santa.addChild(xCircle(2.8, NSColor(calibratedRed: 0.95, green: 0.55, blue: 0.52, alpha: 1), CGPoint(x: 1, y: 23), z: 3))
    // hat
    let hat = CGMutablePath()
    hat.move(to: CGPoint(x: -9, y: 31)); hat.addQuadCurve(to: CGPoint(x: -12, y: 44), control: CGPoint(x: -4, y: 42))
    hat.addQuadCurve(to: CGPoint(x: 9, y: 31), control: CGPoint(x: 5, y: 38)); hat.closeSubpath()
    santa.addChild(xFill(SKShapeNode(path: hat), red, .zero, z: 3))
    santa.addChild(xFill(SKShapeNode(rectOf: CGSize(width: 20, height: 5), cornerRadius: 2.5), white, CGPoint(x: 0, y: 31), z: 4))
    santa.addChild(xCircle(3, white, CGPoint(x: -12, y: 44), z: 4))
    root.addChild(santa)
    // a pair of wrapped gifts in the sleigh
    let giftColors: [(CGFloat, CGFloat, CGFloat, NSColor, NSColor)] = [
        (22, 4, 12, NSColor(calibratedRed: 0.20, green: 0.56, blue: 0.32, alpha: 1), gold),
        (36, 3, 10, NSColor(calibratedRed: 0.90, green: 0.28, blue: 0.30, alpha: 1), gold),
    ]
    for (gx, gy, gs, boxCol, ribCol) in giftColors {
        root.addChild(xFill(SKShapeNode(rectOf: CGSize(width: gs, height: gs * 0.85), cornerRadius: 1.6), boxCol, CGPoint(x: gx, y: gy), z: 5))
        root.addChild(xFill(SKShapeNode(rectOf: CGSize(width: 2.4, height: gs * 0.85)), ribCol, CGPoint(x: gx, y: gy), z: 6))
    }
    return root
}

/// Santa's four-reindeer team pulling a red/gold sleigh across the desktop.
/// Autonomous: no global input, no jingle key, no third-party window tracking.
@MainActor
final class SnowReindeerTeam {
    let root = SKNode()
    private var vehicle: SKNode?
    private var elapsed: TimeInterval = 0
    private var lastStart: TimeInterval?
    private var firstDelay: TimeInterval = 8
    private var interval: TimeInterval = 60
    private var size: CGSize = .zero
    private var enabled = true
    private var santaVisible = true
    private(set) var flights: UInt64 = 0

    init(size: CGSize) {
        root.zPosition = 12
        resize(size)
    }

    func resize(_ next: CGSize) { size = next }

    func setEnabled(_ next: Bool) {
        guard next != enabled else { return }
        enabled = next
        if !next {
            vehicle?.removeAllActions()
            vehicle?.removeFromParent()
            vehicle = nil
            lastStart = nil
        }
    }

    func setInterval(_ seconds: Int) {
        // Recomputed dynamically in update(), so shortening the interval takes
        // effect immediately instead of waiting out the old countdown.
        interval = TimeInterval(max(60, min(1800, seconds)))
    }

    func setSanta(_ visible: Bool) {
        santaVisible = visible
        vehicle?.childNode(withName: "sleigh")?
            .childNode(withName: "santa")?.isHidden = !visible
    }

    func trigger() {
        if let vehicle {
            vehicle.removeAllActions()
            vehicle.removeFromParent()
            self.vehicle = nil
        }
        lastStart = nil
        firstDelay = 0
    }

    func update(_ dt: TimeInterval, time: CGFloat) {
        guard enabled, size.width > 100 else { return }
        elapsed += dt
        if let vehicle {
            // xScale carries the travel direction: positive flies left→right,
            // negative flies right→left (mirrored rig).
            let direction: CGFloat = vehicle.xScale >= 0 ? 1 : -1
            vehicle.position.x += direction * CGFloat(dt) * (size.width / 9.0)
            vehicle.position.y += sin(time * 1.5) * CGFloat(dt) * 12
            if (direction > 0 && vehicle.position.x > size.width + 260) ||
               (direction < 0 && vehicle.position.x < -260) {
                vehicle.removeAllActions()
                vehicle.removeFromParent()
                self.vehicle = nil
            }
            return
        }
        let due: Bool
        if let lastStart {
            due = elapsed - lastStart >= interval
        } else {
            due = elapsed >= firstDelay
        }
        guard due else { return }
        spawn()
    }

    private func spawn() {
        let leftToRight = flights % 2 == 0
        flights += 1
        lastStart = elapsed
        let rig = SKNode()
        // four reindeer in two rows, connected to the sleigh by golden reins
        let specs: [(CGPoint, CGFloat, Bool, TimeInterval)] = [
            (CGPoint(x: 92, y: 8), 0.62, false, 0.10),
            (CGPoint(x: 112, y: 18), 0.60, false, 0.04),
            (CGPoint(x: 140, y: 10), 0.58, false, 0.12),
            (CGPoint(x: 164, y: 20), 0.56, true, 0.00),
        ]
        let reinPath = CGMutablePath()
        for (pos, scale, _, _) in specs {
            reinPath.move(to: CGPoint(x: 48, y: 6))
            reinPath.addQuadCurve(to: CGPoint(x: pos.x + 18 * scale, y: pos.y + 4),
                                  control: CGPoint(x: (pos.x + 48) * 0.5, y: pos.y - 6))
        }
        let reins = SKShapeNode(path: reinPath)
        reins.strokeColor = NSColor(calibratedRed: 0.96, green: 0.74, blue: 0.22, alpha: 0.9)
        reins.lineWidth = 1.6
        reins.zPosition = 0.5
        rig.addChild(reins)
        for (pos, scale, lead, phase) in specs {
            let deer = makeGallopingDeer(lead: lead, phase: phase)
            deer.position = pos
            deer.setScale(scale)
            rig.addChild(deer)
        }
        let sleigh = makeSantaSleigh()
        sleigh.name = "sleigh"
        sleigh.childNode(withName: "santa")?.isHidden = !santaVisible
        sleigh.position = CGPoint(x: 0, y: 0)
        sleigh.setScale(0.9)
        rig.addChild(sleigh)

        rig.position = CGPoint(x: leftToRight ? -280 : size.width + 280,
                               y: size.height * 0.80)
        // Keep the mirroring sign: setScale() would overwrite xScale back to
        // positive and break right-to-left flights.
        let baseScale: CGFloat = 0.85
        rig.xScale = (leftToRight ? 1 : -1) * baseScale
        rig.yScale = baseScale
        root.addChild(rig)
        vehicle = rig
    }

    struct SleighState {
        let position: CGPoint
        let direction: CGFloat
        let santa: Bool
    }

    /// Current sleigh position/direction while flying, for gift drops.
    func activeSleigh() -> SleighState? {
        guard enabled, let vehicle else { return nil }
        return SleighState(position: vehicle.position,
                           direction: vehicle.xScale >= 0 ? 1 : -1,
                           santa: santaVisible)
    }

    func snapshot() -> [String: Any] {
        ["active": vehicle != nil, "enabled": enabled, "flights": flights,
         "reindeer": 4, "santa": santaVisible, "interval": interval,
         "elapsed": elapsed, "lastStart": lastStart ?? -1]
    }

    func remove() {
        vehicle?.removeAllActions()
        vehicle = nil
        root.removeAllChildren()
        root.removeFromParent()
    }
}

// MARK: - Snowman (three stacked balls with carrot nose, coal eyes, scarf, hat, buttons and stick arms)

// Ported verbatim in behaviour from upstream Sources/SnowPhysics.swift:
// the ball is lit from the top-left with a bluish shade at the bottom-right,
// and a separate speck layer rotates on top so the ball reads as a sphere
// rather than a flat circle.
@MainActor func makeSnowballTexture() -> SKTexture {
    let s: CGFloat = 128
    let image = NSImage(size: NSSize(width: s, height: s), flipped: false) { _ in
        guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
        ctx.addEllipse(in: CGRect(x: 1, y: 1, width: s - 2, height: s - 2))
        ctx.clip()
        let colors = [
            CGColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1),
            CGColor(red: 0.94, green: 0.96, blue: 1.00, alpha: 1),
            CGColor(red: 0.68, green: 0.75, blue: 0.88, alpha: 1),
        ] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: colors, locations: [0, 0.55, 1]) else { return false }
        ctx.drawRadialGradient(gradient,
                               startCenter: CGPoint(x: s * 0.38, y: s * 0.64), startRadius: 0,
                               endCenter: CGPoint(x: s * 0.5, y: s * 0.5), endRadius: s * 0.55,
                               options: [.drawsAfterEndLocation])
        return true
    }
    return SKTexture(image: image)
}

@MainActor func makeSpeckTexture() -> SKTexture {
    let s: CGFloat = 128
    let image = NSImage(size: NSSize(width: s, height: s), flipped: false) { _ in
        guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
        ctx.addEllipse(in: CGRect(x: 6, y: 6, width: s - 12, height: s - 12))
        ctx.clip()
        for _ in 0..<30 {
            let d = CGFloat.random(in: 3...8)
            ctx.setFillColor(CGColor(red: 0.66, green: 0.73, blue: 0.87,
                                     alpha: CGFloat.random(in: 0.25...0.55)))
            ctx.fillEllipse(in: CGRect(x: CGFloat.random(in: 6...(s - 14)),
                                       y: CGFloat.random(in: 6...(s - 14)),
                                       width: d, height: d))
        }
        return true
    }
    return SKTexture(image: image)
}

/// One upstream-style snowball node: a lit body sprite plus a rotating speck layer.
@MainActor func makeSnowballNode(radius r: CGFloat,
                                         bodyTex: SKTexture, speckTex: SKTexture) -> SKNode {
    let node = SKNode()
    let body = SKSpriteNode(texture: bodyTex)
    body.size = CGSize(width: r * 2, height: r * 2)
    let specks = SKSpriteNode(texture: speckTex)
    specks.size = body.size
    specks.zPosition = 0.1
    specks.zRotation = CGFloat.random(in: 0...(2 * .pi))
    node.addChild(body)
    node.addChild(specks)
    return node
}

func makeSnowmanFace(headRadius r: CGFloat) -> (SKNode, SKNode) {
    let face = SKNode()
    face.zPosition = 0.5
    let coal = NSColor(calibratedWhite: 0.08, alpha: 1)
    let red = NSColor(calibratedRed: 0.82, green: 0.16, blue: 0.18, alpha: 1)
    for sx: CGFloat in [-1, 1] {
        face.addChild(xCircle(max(1, r * 0.09), coal, CGPoint(x: sx * r * 0.3, y: r * 0.22)))
    }
    let nose = CGMutablePath()
    nose.move(to: CGPoint(x: r * 0.02, y: r * 0.06))
    nose.addLine(to: CGPoint(x: r * 0.75, y: -r * 0.04))
    nose.addLine(to: CGPoint(x: r * 0.02, y: -r * 0.12))
    nose.closeSubpath()
    face.addChild(xFill(SKShapeNode(path: nose), NSColor(calibratedRed: 0.96, green: 0.52, blue: 0.13, alpha: 1), .zero))
    for k in 0..<5 {
        let a = CGFloat.pi * (1.2 + 0.15 * CGFloat(k))
        face.addChild(xCircle(max(0.7, r * 0.05), coal, CGPoint(x: cos(a) * r * 0.42, y: sin(a) * r * 0.42 - r * 0.05)))
    }
    face.addChild(xFill(SKShapeNode(rect: CGRect(x: -r * 0.85, y: -r * 0.98, width: r * 1.7, height: r * 0.3), cornerRadius: r * 0.12), red, .zero))
    let tail = xFill(SKShapeNode(rect: CGRect(x: r * 0.3, y: -r * 1.55, width: r * 0.28, height: r * 0.7), cornerRadius: r * 0.08), red, .zero)
    tail.zRotation = -0.15
    face.addChild(tail)
    // little top hat
    let hatDark = NSColor(calibratedWhite: 0.14, alpha: 1)
    face.addChild(xFill(SKShapeNode(rectOf: CGSize(width: r * 1.55, height: max(2.2, r * 0.22)), cornerRadius: r * 0.08), hatDark, CGPoint(x: 0, y: r * 0.88)))
    face.addChild(xFill(SKShapeNode(rectOf: CGSize(width: r * 1.0, height: r * 0.85), cornerRadius: r * 0.1), hatDark, CGPoint(x: 0, y: r * 1.32)))
    face.addChild(xFill(SKShapeNode(rectOf: CGSize(width: r * 1.02, height: max(1.6, r * 0.18))), red, CGPoint(x: 0, y: r * 1.03)))

    let bodyDecor = SKNode()
    bodyDecor.zPosition = 0.5
    return (face, bodyDecor)
}

@MainActor private func makeSnowman(radii: [CGFloat], scale: CGFloat = 1,
                                     bodyTex: SKTexture, speckTex: SKTexture) -> SKNode {
    let root = SKNode()
    root.setScale(scale)
    let coal = NSColor(calibratedWhite: 0.08, alpha: 1)
    let brown = NSColor(calibratedRed: 0.42, green: 0.28, blue: 0.16, alpha: 1)
    guard radii.count == 2 else { return root }
    let bodyR = radii[0], headR = radii[1]
    // Two-ball Dock snowman: the former oversized bottom ball is removed.
    let bodyY = bodyR
    let body = makeSnowballNode(radius: bodyR, bodyTex: bodyTex, speckTex: speckTex)
    body.position = CGPoint(x: 0, y: bodyY)
    body.zPosition = 6.8
    root.addChild(body)
    let headY = bodyY + bodyR + headR * 0.82
    let head = makeSnowballNode(radius: headR, bodyTex: bodyTex, speckTex: speckTex)
    head.position = CGPoint(x: 0, y: headY)
    head.zPosition = 7.1
    root.addChild(head)
    // The face is a root-level node here, so it must sit above the head ball;
    // at the old z=0.5 the head covered the eyes and carrot nose completely.
    let (face, _) = makeSnowmanFace(headRadius: headR)
    face.position = CGPoint(x: 0, y: headY)
    face.zPosition = 7.2
    root.addChild(face)
    // two coal buttons on the body ball
    for k in 0..<2 {
        root.addChild(xCircle(max(0.8, bodyR * 0.07), coal,
                              CGPoint(x: 0, y: bodyY + bodyR * (0.28 - 0.42 * CGFloat(k))), z: 7.0))
    }
    // stick arms from the body ball
    for sx: CGFloat in [-1, 1] {
        let arm = CGMutablePath()
        arm.move(to: CGPoint(x: sx * bodyR * 0.85, y: bodyY + bodyR * 0.15))
        arm.addLine(to: CGPoint(x: sx * bodyR * 1.75, y: bodyY + bodyR * 0.65))
        arm.move(to: CGPoint(x: sx * bodyR * 1.4, y: bodyY + bodyR * 0.45))
        arm.addLine(to: CGPoint(x: sx * bodyR * 1.55, y: bodyY + bodyR * 0.85))
        let stick = SKShapeNode(path: arm)
        stick.strokeColor = brown
        stick.lineWidth = max(1.2, bodyR * 0.09)
        stick.lineCap = .round
        stick.zPosition = 7.0
        root.addChild(stick)
    }
    return root
}

/// A pair of snowmen on the Dock/ground that periodically jump and toss
/// snowballs at each other (a self-contained snowball fight; no pointer events).
@MainActor
final class SnowmanFight {
    struct Fighter {
        let node: SKNode
        let baseY: CGFloat
        let phase: TimeInterval
        var vy: CGFloat = 0
        var falling = false
    }

    let root = SKNode()
    private var snowmen: [Fighter] = []
    private var balls: [(node: SKNode, vx: CGFloat, vy: CGFloat)] = []
    private var size: CGSize = .zero
    private var dockTop: CGFloat = 0
    private var dockRect: CGRect = .zero
    private var enabled = true
    private var timer: TimeInterval = 5
    private var bodyTex: SKTexture?
    private var speckTex: SKTexture?
    private(set) var built: UInt64 = 0
    private(set) var tosses: UInt64 = 0
    private(set) var dodges: UInt64 = 0
    private(set) var hits: UInt64 = 0

    init(size: CGSize) {
        root.zPosition = 8
        bodyTex = makeSnowballTexture()
        speckTex = makeSpeckTexture()
        resize(size)
    }

    func resize(_ next: CGSize) {
        guard next.width > 1, next.height > 1, next != size else { return }
        size = next
        rebuild()
    }

    func setDockRect(_ rect: CGRect) {
        if rect.equalTo(dockRect) { return }
        dockRect = rect
        rebuild()
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        root.isHidden = !on
    }

    func triggerToss() { timer = 0 }

    private func rebuild() {
        for item in snowmen { item.node.removeAllActions(); item.node.removeFromParent() }
        snowmen.removeAll()
        for ball in balls { ball.node.removeAllActions(); ball.node.removeFromParent() }
        balls.removeAll()
        dockTop = min(max(0, dockRect.maxY), size.height)
        let centre = dockRect.minX + dockRect.width / 2
        let baseX = dockRect.width > 100 ? centre : size.width * 0.5
        let span = dockRect.width > 100 ? min(dockRect.width * 0.5, 240) : min(size.width * 0.4, 300)
        // Two-ball Dock snowman; the former 17pt bottom ball made the pair too tall.
        let radii: [CGFloat] = [12.5, 9]
        guard let bodyTex, let speckTex else { return }
        for (idx, offset) in [-span / 2, span / 2].enumerated() {
            let man = makeSnowman(radii: radii, scale: 0.95, bodyTex: bodyTex, speckTex: speckTex)
            man.position = CGPoint(x: max(30, min(size.width - 30, baseX + offset)), y: dockTop)
            man.setScale(0.2)
            let pop = SKAction.sequence([
                .wait(forDuration: Double(idx) * 0.12),
                .scale(to: 1.04, duration: 0.16),
                .scale(to: 0.95, duration: 0.08),
            ])
            man.run(pop)
            root.addChild(man)
            snowmen.append(Fighter(node: man, baseY: dockTop, phase: Double(idx) * 0.9))
            built += 1
        }
    }

    private func toss(from source: SKNode, to target: SKNode) {
        let start = CGPoint(x: source.position.x + (target.position.x > source.position.x ? 18 : -18),
                            y: source.position.y + 34)
        let dx = target.position.x - start.x
        let ball: SKNode
        if let bodyTex, let speckTex {
            ball = makeSnowballNode(radius: 4, bodyTex: bodyTex, speckTex: speckTex)
        } else {
            ball = xCircle(4, NSColor(calibratedRed: 1, green: 1, blue: 1, alpha: 0.95), .zero)
        }
        ball.position = start
        ball.zPosition = 2
        root.addChild(ball)
        // simple ballistic arc, gravity ~620 px/s^2, flight ~0.8s
        let flight: CGFloat = 0.8
        let vx = dx / flight
        let vy: CGFloat = 250
        balls.append((ball, vx, vy))
        tosses += 1
        // jump animation on the thrower and a squish on impact
        let up = SKAction.moveBy(x: 0, y: 10, duration: 0.18)
        let down = SKAction.moveBy(x: 0, y: -10, duration: 0.22)
        source.run(.sequence([up, down]))
    }

    func update(_ dt: TimeInterval, time: CGFloat) {
        guard enabled, !root.isHidden else { return }
        timer -= dt
        if timer <= 0, snowmen.count >= 2 {
            timer = 4.5
            let i = Int.random(in: 0..<snowmen.count)
            let j = (i + 1) % snowmen.count
            if !snowmen[i].falling, !snowmen[j].falling {
                toss(from: snowmen[i].node, to: snowmen[j].node)
            }
        }
        let step = CGFloat(dt)
        var remaining: [(node: SKNode, vx: CGFloat, vy: CGFloat)] = []
        for var ball in balls {
            ball.node.position.x += ball.vx * step
            ball.node.position.y += ball.vy * step
            ball.vy -= 620 * step
            if ball.node.position.y <= dockTop || ball.node.position.x < -30 || ball.node.position.x > size.width + 30 {
                ball.node.removeFromParent()
            } else {
                remaining.append(ball)
            }
        }
        balls = remaining
        for index in snowmen.indices {
            var item = snowmen[index]
            if item.falling {
                var y = item.node.position.y + item.vy * step
                item.vy -= 720 * step
                if y <= item.baseY {
                    y = item.baseY
                    item.falling = false
                    item.vy = 0
                    xBurst(in: root, at: CGPoint(x: item.node.position.x, y: y + 3),
                           count: 5, radius: 1.6, z: 3)
                }
                item.node.position.y = y
                snowmen[index] = item
            } else {
                item.node.zRotation = sin(time * 1.4 + item.phase) * 0.02
            }
        }
    }

    /// Upstream `stepBuddies()` dodge: when a sweeper drives into a character,
    /// launch them upward with vy=280 and burst snow at their feet. The plow
    /// calls this for both ground and Dock sweepers.
    func dodge(near x: CGFloat, surfaceY y: CGFloat, halfWidth: CGFloat = 62) {
        guard enabled, !root.isHidden else { return }
        for index in snowmen.indices {
            let item = snowmen[index]
            guard abs(y - item.baseY) < 24, abs(x - item.node.position.x) < halfWidth else { continue }
            guard !item.falling else { continue }
            var jumping = item
            jumping.vy = 280
            jumping.falling = true
            jumping.node.removeAllActions()
            jumping.node.position.y = item.baseY
            xBurst(in: root, at: CGPoint(x: item.node.position.x, y: item.baseY + 18),
                   count: 8, radius: 2.2, z: 9)
            snowmen[index] = jumping
            dodges += 1
        }
    }

    /// Aim points for the reindeer cannon: the two snowmen, like upstream's
    /// `fireSnowballCannon(by:toward:)` target list.
    func targetPoints() -> [CGPoint] {
        snowmen.map { CGPoint(x: $0.node.position.x, y: $0.node.position.y + 18) }
    }

    func hit(at point: CGPoint, radius: CGFloat = 26) -> Bool {
        for index in snowmen.indices {
            let item = snowmen[index]
            guard hypot(item.node.position.x - point.x, item.node.position.y + 14 - point.y) <= radius else { continue }
            if !item.falling {
                var reacting = item
                reacting.vy = 210
                reacting.falling = true
                let baseX = item.node.xScale
                let baseY = item.node.yScale
                item.node.removeAllActions()
                item.node.zRotation += 0.12
                item.node.run(.sequence([
                    .scaleX(to: baseX * 1.14, y: baseY * 0.84, duration: 0.06),
                    .scaleX(to: baseX * 0.94, y: baseY * 1.10, duration: 0.10),
                    .scaleX(to: baseX, y: baseY, duration: 0.12),
                    .rotate(toAngle: 0, duration: 0.10),
                ]))
                snowmen[index] = reacting
            }
            hits += 1
            xBurst(in: root, at: point, count: 12, radius: 2.6, z: 10)
            return true
        }
        return false
    }

    func snapshot() -> [String: Any] {
        ["enabled": enabled, "snowmen": snowmen.count, "flyingBalls": balls.count,
         "built": built, "tosses": tosses, "dodges": dodges, "hits": hits]
    }

    func remove() {
        for item in snowmen { item.node.removeAllActions() }
        for ball in balls { ball.node.removeAllActions() }
        snowmen.removeAll(); balls.removeAll()
        root.removeAllChildren()
        root.removeFromParent()
    }
}

// MARK: - Snowplow (four festive liveries, pushes a growing snow wave and clears piles)

private func makeSnowplow(style: Int) -> SKNode {
    let n = SKNode()
    let bodyMain: NSColor, bodyTrim: NSColor, bedAccent: NSColor, beaconCol: NSColor
    switch style {
    case 1:
        bodyMain = NSColor(calibratedRed: 0.86, green: 0.16, blue: 0.20, alpha: 1)
        bodyTrim = NSColor(calibratedRed: 0.96, green: 0.78, blue: 0.24, alpha: 1)
        bedAccent = NSColor(calibratedRed: 0.14, green: 0.54, blue: 0.30, alpha: 1)
        beaconCol = NSColor(calibratedRed: 1, green: 0.86, blue: 0.28, alpha: 1)
    case 2:
        bodyMain = NSColor(calibratedRed: 0.74, green: 0.44, blue: 0.22, alpha: 1)
        bodyTrim = NSColor(calibratedRed: 0.99, green: 0.97, blue: 0.94, alpha: 1)
        bedAccent = NSColor(calibratedRed: 0.90, green: 0.22, blue: 0.28, alpha: 1)
        beaconCol = NSColor(calibratedRed: 1, green: 0.46, blue: 0.62, alpha: 1)
    case 3:
        bodyMain = NSColor(calibratedRed: 0.32, green: 0.72, blue: 0.96, alpha: 1)
        bodyTrim = NSColor(calibratedRed: 0.86, green: 0.96, blue: 1, alpha: 1)
        bedAccent = NSColor(calibratedRed: 0.20, green: 0.48, blue: 0.80, alpha: 1)
        beaconCol = NSColor(calibratedRed: 0.68, green: 0.94, blue: 1, alpha: 1)
    default:
        bodyMain = NSColor(calibratedRed: 0.98, green: 0.76, blue: 0.14, alpha: 1)
        bodyTrim = NSColor(calibratedRed: 0.85, green: 0.60, blue: 0.08, alpha: 1)
        bedAccent = NSColor(calibratedRed: 0.16, green: 0.18, blue: 0.22, alpha: 1)
        beaconCol = NSColor(calibratedRed: 1, green: 0.62, blue: 0.12, alpha: 1)
    }
    let glass = NSColor(calibratedRed: 0.72, green: 0.90, blue: 1, alpha: 1)
    let blade = NSColor(calibratedRed: 0.94, green: 0.80, blue: 0.36, alpha: 1)
    let dark = NSColor(calibratedWhite: 0.14, alpha: 1)

    // cargo bed + cabin + window
    n.addChild(xFill(SKShapeNode(rectOf: CGSize(width: 30, height: 12), cornerRadius: 2), bodyMain, CGPoint(x: -12, y: 12), z: 2))
    n.addChild(xFill(SKShapeNode(rectOf: CGSize(width: 26, height: 4), cornerRadius: 2), bedAccent, CGPoint(x: -12, y: 19), z: 2.2))
    n.addChild(xFill(SKShapeNode(rectOf: CGSize(width: 17, height: 17), cornerRadius: 3), bodyMain, CGPoint(x: 9, y: 16), z: 2))
    n.addChild(xFill(SKShapeNode(rectOf: CGSize(width: 12, height: 9), cornerRadius: 2), glass, CGPoint(x: 11, y: 18), z: 2.3))
    // beacon
    n.addChild(xFill(SKShapeNode(rectOf: CGSize(width: 6, height: 3), cornerRadius: 1.5), beaconCol, CGPoint(x: 9, y: 26), z: 2.5))
    // wheels
    for x: CGFloat in [-18, 10] {
        let wheel = xCircle(6, dark, CGPoint(x: x, y: 5), z: 3)
        n.addChild(wheel)
        n.addChild(xCircle(2.6, bodyTrim, CGPoint(x: x, y: 5), z: 3.2))
    }
    // front plow arm and curved blade (facing +x)
    n.addChild(xLine([CGPoint(x: 20, y: 8), CGPoint(x: 30, y: 4)], color: bodyTrim, width: 3, z: 3))
    let bladePath = CGMutablePath()
    bladePath.move(to: CGPoint(x: 30, y: 16))
    bladePath.addQuadCurve(to: CGPoint(x: 36, y: 0), control: CGPoint(x: 40, y: 8))
    bladePath.addLine(to: CGPoint(x: 30, y: 0))
    bladePath.closeSubpath()
    n.addChild(xFill(SKShapeNode(path: bladePath), blade, .zero, z: 3.1, stroke: bodyTrim, lineWidth: 1))
    return n
}

private enum PlowSurface {
    case ground
    case dock
}

private final class PlowSweeper {
    let node: SKNode
    let wave: SKShapeNode
    let surface: PlowSurface
    let pile: SnowPile
    /// Pile-local x origin in scene coordinates (0 for the ground pile).
    let originX: CGFloat
    let dir: CGFloat
    let scale: CGFloat
    let baseY: CGFloat
    let endX: CGFloat
    let frontOffset: CGFloat
    let speed: CGFloat
    var prevFrontX: CGFloat
    var waveMass: CGFloat = 0

    init(node: SKNode, wave: SKShapeNode, surface: PlowSurface, pile: SnowPile,
         originX: CGFloat, dir: CGFloat, scale: CGFloat, baseY: CGFloat,
         endX: CGFloat, frontOffset: CGFloat, speed: CGFloat, startX: CGFloat) {
        self.node = node
        self.wave = wave
        self.surface = surface
        self.pile = pile
        self.originX = originX
        self.dir = dir
        self.scale = scale
        self.baseY = baseY
        self.endX = endX
        self.frontOffset = frontOffset
        self.speed = speed
        self.prevFrontX = startX + dir * frontOffset
    }
}

/// Snowplows that clear both upstream cleanup surfaces: the screen-bottom
/// ground pile and the Dock pill pile. Each sweeper pushes a snow wave and
/// clears real height-map columns; the Dock truck falls off the pill edge.
@MainActor
final class SnowPlowRun {
    let root = SKNode()
    private var sweepers: [PlowSweeper] = []
    private var wait: TimeInterval = 14
    private var forceNext = false
    /// Upstream `cleanupGraceUntil`: suppress fresh deposits while trucks run
    /// and for a short moment after they finish, so the cleared bank cannot be
    /// immediately repainted as a thin white strip behind the plow.
    private var grace: TimeInterval = 0
    private var size: CGSize = .zero
    private weak var pile: SnowPile?
    private weak var dockPile: SnowPile?
    private var dockRect: CGRect = .zero
    private var dockOriginX: CGFloat = 0
    private var onSweep: ((CGFloat, CGFloat, Bool) -> Void)?
    private var enabled = true
    private var style = 0
    private var speedScale: CGFloat = 1
    private(set) var runs: UInt64 = 0
    private(set) var dockRuns: UInt64 = 0
    private(set) var clearedColumns: UInt64 = 0
    private(set) var dockClearedColumns: UInt64 = 0
    private(set) var contacts: UInt64 = 0

    init(size: CGSize, pile: SnowPile?) {
        root.zPosition = 9
        self.size = size
        self.pile = pile
    }

    func resize(_ next: CGSize) { size = next }
    func setPile(_ next: SnowPile?) { pile = next }
    func setDockPile(_ next: SnowPile?, rect: CGRect, originX: CGFloat) {
        dockPile = next
        dockRect = rect
        dockOriginX = originX
    }
    func setSweepObserver(_ callback: ((CGFloat, CGFloat, Bool) -> Void)?) {
        onSweep = callback
    }
    func setEnabled(_ on: Bool) {
        enabled = on
        if !on { finishAll() }
    }
    func setStyle(_ next: Int) { style = max(0, min(3, next)) }
    func setSpeedScale(_ value: Double) { speedScale = max(0.5, min(2.2, CGFloat(value))) }
    func trigger() { forceNext = true; wait = 0 }

    /// Whether falling snow may still add to the banks. Mirrors upstream's
    /// `!cleanupActive && t >= cleanupGraceUntil` deposit gate.
    var allowsSnowDeposition: Bool { sweepers.isEmpty && grace <= 0 }

    private func finishAll() {
        for sweeper in sweepers {
            sweeper.node.removeAllActions()
            sweeper.node.removeFromParent()
            sweeper.wave.removeFromParent()
        }
        sweepers.removeAll()
        forceNext = false
        grace = 0
    }

    private func makeWave() -> SKShapeNode {
        let node = SKShapeNode()
        node.fillColor = NSColor(calibratedRed: 1, green: 0.985, blue: 0.955, alpha: 0.95)
        node.strokeColor = NSColor(calibratedRed: 0.72, green: 0.82, blue: 1, alpha: 0.8)
        node.lineWidth = 1
        node.zPosition = -1
        root.addChild(node)
        return node
    }

    private func startCleanup() {
        let groundReady = pile?.heights.contains(where: { $0 > 0.5 }) ?? false
        let dockReady = dockPile?.heights.contains(where: { $0 > 0.5 }) ?? false
        // Upstream clears the full-width ground bank with a sweeper once it
        // fills up. The "bottom white line" came from a hidden/residual pile,
        // not from the truck, so the ground run stays enabled in wallpaper mode.
        if let pile, groundReady || forceNext {
            let scale: CGFloat = 0.9
            let vehicle = makeSnowplow(style: style)
            vehicle.position = CGPoint(x: -60, y: 2)
            vehicle.setScale(scale)
            root.addChild(vehicle)
            let sweeper = PlowSweeper(node: vehicle, wave: makeWave(), surface: .ground,
                                      pile: pile, originX: 0, dir: 1, scale: scale, baseY: 2,
                                      endX: size.width + 60, frontOffset: 36 * scale,
                                      speed: size.width / 11 * speedScale, startX: -60)
            sweepers.append(sweeper)
            runs += 1
        }
        if let dockPile, dockRect.width > 40, dockReady || forceNext {
            // Upstream starts the Dock sweeper on the right side of the pill and
            // drives left, scaled down to 0.78, then tips off the left edge.
            let scale: CGFloat = 0.78
            let vehicle = makeSnowplow(style: (style + 1) % 4)
            vehicle.xScale = -scale
            vehicle.yScale = scale
            let startX = dockRect.minX + dockRect.width - 18 * scale
            let endX = dockRect.minX + 4 * scale
            let baseY = min(max(0, dockRect.maxY), size.height)
            vehicle.position = CGPoint(x: startX, y: baseY)
            root.addChild(vehicle)
            let sweeper = PlowSweeper(node: vehicle, wave: makeWave(), surface: .dock,
                                      pile: dockPile, originX: dockOriginX, dir: -1, scale: scale,
                                      baseY: baseY, endX: endX, frontOffset: 36 * scale,
                                      speed: -max(90, dockRect.width / 3.6) * speedScale, startX: startX)
            sweepers.append(sweeper)
            dockRuns += 1
            xBurst(in: root, at: CGPoint(x: startX, y: baseY + 14), count: 7, radius: 2, z: 10)
        }
        forceNext = false
        if sweepers.isEmpty { wait = 6 }
    }

    private func clearColumns(_ sweeper: PlowSweeper, front: CGFloat) {
        let pile = sweeper.pile
        let lo = max(0, min(sweeper.prevFrontX, front) - sweeper.originX)
        let hi = min(pile.width, max(sweeper.prevFrontX, front) - sweeper.originX)
        guard hi > lo else { return }
        for column in pile.heights.indices {
            let x = (CGFloat(column) + 0.5) * SnowPile.columnWidth
            // Upstream skips only empty columns. Keeping a 0.4pt tolerance here
            // used to leave a faint, perfectly flat line after the truck had
            // passed — exactly the "white strip" reported at the screen bottom.
            guard x >= lo, x < hi, pile.heights[column] > 0 else { continue }
            let height = pile.heights[column]
            sweeper.waveMass = min(34, sweeper.waveMass + height * 0.5)
            for offset in -2...2 where pile.heights.indices.contains(column + offset) {
                // Upstream's Dock truck visibly shaves the bank, but zeroing the
                // height map left the right half bare until slow snowfall refilled
                // it. Keep a shallow base so the bank stays continuous.
                let index = column + offset
                let remaining = sweeper.surface == .dock ? pile.heights[index] * 0.55 : 0
                pile.heights[index] = max(0, remaining)
            }
            pile.dirty = true
            if sweeper.surface == .ground {
                clearedColumns += 1
            } else {
                dockClearedColumns += 1
            }
        }
    }

    private func redrawWave(_ sweeper: PlowSweeper) {
        let wave = sweeper.wave
        guard sweeper.waveMass > 0.6 else { wave.path = nil; return }
        let w = (18 + sweeper.waveMass * 1.5) * sweeper.scale
        let h = (5 + sweeper.waveMass * 0.72) * sweeper.scale
        let path = CGMutablePath()
        path.move(to: .zero)
        path.addQuadCurve(to: CGPoint(x: w * 0.45, y: h), control: CGPoint(x: w * 0.15, y: h * 0.9))
        path.addQuadCurve(to: CGPoint(x: w, y: 0), control: CGPoint(x: w * 0.78, y: h * 0.65))
        path.closeSubpath()
        wave.path = path
        wave.xScale = sweeper.dir
        wave.position = CGPoint(x: sweeper.node.position.x + sweeper.dir * 33 * sweeper.scale,
                                y: sweeper.baseY + 4 * sweeper.scale)
    }

    private func finish(_ sweeper: PlowSweeper, at index: Int) {
        sweeper.wave.removeFromParent()
        let node = sweeper.node
        node.removeAllActions()
        if sweeper.surface == .dock {
            // Upstream Dock/window sweepers tumble off the left edge.
            let start = node.position
            let path = CGMutablePath()
            path.move(to: start)
            path.addQuadCurve(to: CGPoint(x: start.x - 54 * sweeper.scale,
                                          y: max(-40, start.y - 180)),
                              control: CGPoint(x: start.x - 24 * sweeper.scale, y: start.y - 2))
            node.run(.sequence([
                .group([
                    .follow(path, asOffset: false, orientToPath: false, duration: 0.72),
                    .rotate(byAngle: 0.9, duration: 0.72),
                    .fadeOut(withDuration: 0.72),
                ]),
                .removeFromParent(),
            ]))
            xBurst(in: root, at: CGPoint(x: start.x - 10, y: start.y + 12), count: 8, z: 10)
        } else {
            node.run(.sequence([.fadeOut(withDuration: 0.3), .removeFromParent()]))
        }
        sweepers.remove(at: index)
        if sweepers.isEmpty {
            wait = 38
            finishCleanup()
        }
    }

    /// Upstream `finishCleanup()`: once the last truck leaves, every managed
    /// bank is reset. Without this, columns left behind by frame-quantised
    /// sweeps (or by the shallow-snow threshold) stay visible as a thin white
    /// strip until slow snowfall happens to cover them again.
    private func finishCleanup() {
        grace = 1.2
        pile?.clear()
        dockPile?.clear()
    }

    func update(_ dt: TimeInterval, time: CGFloat) {
        guard enabled, size.width > 100 else { return }
        if grace > 0 { grace = max(0, grace - dt) }
        if sweepers.isEmpty {
            wait -= dt
            guard wait <= 0 else { return }
            startCleanup()
            return
        }
        let step = CGFloat(dt)
        for index in sweepers.indices.reversed() {
            let sweeper = sweepers[index]
            sweeper.node.position.x += sweeper.speed * step
            let front = sweeper.node.position.x + sweeper.dir * sweeper.frontOffset
            clearColumns(sweeper, front: front)
            sweeper.prevFrontX = front
            sweeper.waveMass = max(0, sweeper.waveMass - step * 4)
            redrawWave(sweeper)
            onSweep?(sweeper.node.position.x, sweeper.baseY, sweeper.surface == .dock)
            contacts += 1
            if (sweeper.dir > 0 && front >= sweeper.endX) ||
               (sweeper.dir < 0 && front <= sweeper.endX) {
                finish(sweeper, at: index)
            }
        }
    }

    func snapshot() -> [String: Any] {
        ["enabled": enabled, "active": !sweepers.isEmpty, "style": style,
         "speedScale": Double(speedScale),
         "runs": runs, "dockRuns": dockRuns,
         "clearedColumns": clearedColumns, "dockClearedColumns": dockClearedColumns,
         "contacts": contacts, "deposit": allowsSnowDeposition,
         "grace": Double(grace)]
    }

    func remove() { finishAll(); root.removeAllChildren(); root.removeFromParent() }
}

// MARK: - Reindeer snowball cannon (upstream fireSnowballCannon easter egg)

/// Upstream lets any buddy raise a red/gold snowball cannon. This battery
/// borrows an existing buddy from SnowBuddyCast for each rig, supports up to
/// three simultaneous cannons, and mirrors the upstream aim/direction math.
@MainActor
final class SnowCannonBattery {
    private struct Shot {
        let node: SKNode
        var vx: CGFloat
        var vy: CGFloat
        let targetX: CGFloat
        let targetY: CGFloat
    }

    private struct Rig {
        let shooter: Int
        let cannon: SKNode
        var fuse: TimeInterval
        var life: TimeInterval
        let muzzle: CGPoint
        let target: CGPoint
        let dir: CGFloat
    }

    let root = SKNode()
    private var rigs: [Rig] = []
    private var shots: [Shot] = []
    private var targets: () -> [CGPoint] = { [] }
    private var shooterProvider: () -> SnowBuddyCast.CannonShooter? = { nil }
    private var shooterFacing: ((Int, CGFloat) -> Void)?
    private var shooterFired: ((Int) -> Void)?
    private var forcedTargets: [CGPoint] = []
    private var bodyTex: SKTexture?
    private var speckTex: SKTexture?
    private var size: CGSize = .zero
    private var enabled = true
    private var timer: TimeInterval = 9
    private(set) var fired: UInt64 = 0
    private(set) var hits: UInt64 = 0
    private static let maxRigs = 3

    init(size: CGSize) {
        root.zPosition = 10
        bodyTex = makeSnowballTexture()
        speckTex = makeSpeckTexture()
        resize(size)
    }

    func resize(_ next: CGSize) { size = next }
    func setTargets(_ provider: @escaping () -> [CGPoint]) { targets = provider }
    func setShooterProvider(_ provider: @escaping () -> SnowBuddyCast.CannonShooter?) {
        shooterProvider = provider
    }
    func setShooterCallbacks(facing: @escaping (Int, CGFloat) -> Void,
                             fired: @escaping (Int) -> Void) {
        shooterFacing = facing
        shooterFired = fired
    }
    func setEnabled(_ on: Bool) {
        enabled = on
        root.isHidden = !on
    }
    func trigger() { forcedTargets.removeAll(); timer = 0 }
    func trigger(at point: CGPoint) {
        forcedTargets = [point]
        timer = 0
        fireBurst(count: Self.maxRigs)
    }

    private func buildCannon(aim: CGFloat) -> (node: SKNode, barrel: SKNode) {
        let cannon = SKNode()
        cannon.zPosition = 10
        let red = NSColor(calibratedRed: 0.84, green: 0.14, blue: 0.18, alpha: 1)
        let gold = NSColor(calibratedRed: 0.98, green: 0.80, blue: 0.28, alpha: 1)
        let wood = NSColor(calibratedRed: 0.44, green: 0.25, blue: 0.12, alpha: 1)

        let barrel = SKNode()
        barrel.position = CGPoint(x: 0, y: 11)
        barrel.zRotation = aim
        barrel.addChild(xCircle(3.4, gold, CGPoint(x: -6.5, y: 0), z: 1))
        barrel.addChild(xFill(SKShapeNode(rectOf: CGSize(width: 24, height: 11), cornerRadius: 3.2),
                              red, CGPoint(x: 7, y: 0), z: 1, stroke: gold, lineWidth: 1.4))
        barrel.addChild(xFill(SKShapeNode(rectOf: CGSize(width: 5, height: 14), cornerRadius: 2),
                              gold, CGPoint(x: 19.5, y: 0), z: 1.2))
        barrel.addChild(xFill(SKShapeNode(circleOfRadius: 2.2),
                              NSColor(calibratedRed: 1, green: 0.92, blue: 0.42, alpha: 1),
                              CGPoint(x: -3, y: 7), z: 2))
        cannon.addChild(barrel)
        cannon.addChild(xFill(SKShapeNode(circleOfRadius: 7.5), wood,
                              CGPoint(x: -1, y: 7.5), z: 2, stroke: gold, lineWidth: 1.8))
        cannon.addChild(xCircle(2.5, gold, CGPoint(x: -1, y: 7.5), z: 2.2))
        return (cannon, barrel)
    }

    private func fireBurst(count: Int) {
        for _ in 0..<max(0, count) { fire() }
    }

    private func fire() {
        guard bodyTex != nil, speckTex != nil, rigs.count < Self.maxRigs,
              size.width > 100, let shooter = shooterProvider() else { return }
        // Upstream excludes the shooter itself and requires a visible distance.
        let candidates = targets().filter {
            let distance = abs($0.x - shooter.x)
            return distance > 75 && distance < 560
        }
        let destination = forcedTargets.isEmpty
            ? (candidates.randomElement() ?? CGPoint(x: shooter.x + (shooter.x < size.width * 0.5 ? 180 : -180),
                                                     y: shooter.y + 60))
            : forcedTargets.removeFirst()

        let dir: CGFloat = destination.x >= shooter.x ? 1 : -1
        shooterFacing?(shooter.index, dir)

        let cannonPos = CGPoint(x: shooter.x + dir * 26, y: shooter.y)
        let rawDx = max(60, abs(destination.x - cannonPos.x))
        let rawDy = destination.y - (cannonPos.y + 16)
        let aim = max(0.34, min(0.70, atan2(rawDy + rawDx * 0.42, rawDx)))
        let built = buildCannon(aim: aim)
        built.node.xScale = dir
        built.node.position = cannonPos
        built.node.setScale(0.1)
        built.node.run(.sequence([.scale(to: 1.12, duration: 0.14), .scale(to: 1.0, duration: 0.10)]))
        root.addChild(built.node)

        let muzzle = CGPoint(x: cannonPos.x + dir * cos(aim) * 22,
                             y: cannonPos.y + 11 + sin(aim) * 22)
        rigs.append(Rig(shooter: shooter.index, cannon: built.node, fuse: 0.5, life: 2.8,
                        muzzle: muzzle, target: destination, dir: dir))
        shooterFired?(shooter.index)
        fired += 1
        xBurst(in: root, at: CGPoint(x: cannonPos.x, y: cannonPos.y + 16),
               count: 7, radius: 2.2, z: 11)
    }

    private func launch(_ rig: Rig) {
        guard let bodyTex, let speckTex else { return }
        let dx = rig.target.x - rig.muzzle.x
        let dy = rig.target.y - rig.muzzle.y
        let flight = max(0.55, min(0.95, abs(dx) / 480 + 0.28))
        let vx = dx / flight
        let vy = (dy + 0.5 * 620 * flight * flight) / flight
        let ball = makeSnowballNode(radius: 10.5, bodyTex: bodyTex, speckTex: speckTex)
        ball.position = rig.muzzle
        ball.zPosition = 11
        root.addChild(ball)
        shots.append(Shot(node: ball, vx: vx, vy: vy,
                          targetX: rig.target.x, targetY: rig.target.y))
        xBurst(in: root, at: rig.muzzle, count: 8, radius: 2.6, z: 12)
        let recoil: CGFloat = rig.dir > 0 ? 4.5 : -4.5
        rig.cannon.run(.sequence([
            .moveBy(x: -recoil, y: 0, duration: 0.06),
            .moveBy(x: recoil, y: 0, duration: 0.16),
        ]))
    }

    func update(_ dt: TimeInterval, time: CGFloat) {
        guard enabled, !root.isHidden, size.width > 100 else { return }
        timer -= dt
        if timer <= 0, rigs.count < Self.maxRigs {
            fireBurst(count: Self.maxRigs - rigs.count)
            timer = 18
        }

        for index in rigs.indices.reversed() {
            var rig = rigs[index]
            if rig.fuse > 0 {
                rig.fuse -= dt
                if rig.fuse <= 0 { launch(rig) }
            }
            rig.life -= dt
            if rig.life <= 1.7, rig.life + dt > 1.7 {
                xBurst(in: root, at: rig.muzzle, count: 3, radius: 3.2,
                       tint: NSColor(calibratedWhite: 0.96, alpha: 0.7), z: 12)
            }
            if rig.life <= 0 {
                rig.cannon.run(.sequence([.group([.scale(to: 0.1, duration: 0.24),
                                                  .fadeOut(withDuration: 0.24)]),
                                          .removeFromParent()]))
                rigs.remove(at: index)
            } else {
                rigs[index] = rig
            }
        }

        let step = CGFloat(dt)
        var remaining: [Shot] = []
        for shot in shots {
            var current = shot
            current.node.position.x += current.vx * step
            current.node.position.y += current.vy * step
            current.vy -= 620 * step
            let reachedTarget = current.node.position.y <= current.targetY + 6 &&
                current.vy < 0 &&
                abs(current.node.position.x - current.targetX) < 26
            if reachedTarget {
                let point = current.node.position
                current.node.removeFromParent()
                if hitHandler?(point) ?? false { hits += 1 }
                continue
            }
            if current.node.position.y < -30 || current.node.position.x < -30 ||
               current.node.position.x > size.width + 30 {
                current.node.removeFromParent()
                continue
            }
            remaining.append(current)
        }
        shots = remaining
    }

    private var hitHandler: ((CGPoint) -> Bool)?
    func setHitHandler(_ handler: ((CGPoint) -> Bool)?) { hitHandler = handler }

    func snapshot() -> [String: Any] {
        ["enabled": enabled, "active": !rigs.isEmpty, "cannons": rigs.count,
         "shotsInFlight": shots.count, "fired": fired, "hits": hits]
    }

    func remove() {
        for rig in rigs {
            rig.cannon.removeAllActions(); rig.cannon.removeFromParent()
        }
        rigs.removeAll()
        for shot in shots { shot.node.removeAllActions(); shot.node.removeFromParent() }
        shots.removeAll()
        root.removeAllChildren()
        root.removeFromParent()
    }
}

// MARK: - Festive tree detection helper (used by the acceptance test snapshot)

enum SnowFestiveElements {
    static let garlandPresets = ["classic", "warm", "ice", "candy"]
}
