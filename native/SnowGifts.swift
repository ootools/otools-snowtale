// Santa's sleigh drops wrapped gifts that fall onto the ground/Dock snow.
// Desktop buddies within reach pick them up, hop, and tuck them away.
// Procedural SKShapeNodes only; adapted from upstream SnowTale
// Sources/SnowScene+Festive.swift (makeChristmasGiftBox / stepSantaGifts).
import AppKit
import SpriteKit

@MainActor
private func makeDroppedGiftBox(style: Int) -> (node: SKNode, halfHeight: CGFloat) {
    let sizes: [CGSize] = [
        CGSize(width: 18, height: 16),
        CGSize(width: 21, height: 15),
        CGSize(width: 16, height: 19),
        CGSize(width: 20, height: 18),
    ]
    let sz = sizes[style % sizes.count]
    let themes: [(box: NSColor, lid: NSColor, ribbon: NSColor, dot: NSColor)] = [
        (NSColor(calibratedRed: 0.86, green: 0.14, blue: 0.18, alpha: 1),
         NSColor(calibratedRed: 0.94, green: 0.22, blue: 0.24, alpha: 1),
         NSColor(calibratedRed: 0.98, green: 0.80, blue: 0.24, alpha: 1), .white),
        (NSColor(calibratedRed: 0.11, green: 0.50, blue: 0.28, alpha: 1),
         NSColor(calibratedRed: 0.16, green: 0.58, blue: 0.34, alpha: 1),
         NSColor(calibratedRed: 0.90, green: 0.18, blue: 0.22, alpha: 1),
         NSColor(calibratedRed: 0.98, green: 0.86, blue: 0.40, alpha: 1)),
        (NSColor(calibratedRed: 0.96, green: 0.76, blue: 0.28, alpha: 1),
         NSColor(calibratedRed: 1.00, green: 0.84, blue: 0.38, alpha: 1),
         NSColor(calibratedRed: 0.84, green: 0.12, blue: 0.18, alpha: 1), .white),
        (NSColor(calibratedRed: 0.96, green: 0.95, blue: 0.92, alpha: 1),
         NSColor(calibratedRed: 0.90, green: 0.16, blue: 0.22, alpha: 1),
         NSColor(calibratedRed: 0.14, green: 0.56, blue: 0.32, alpha: 1),
         NSColor(calibratedRed: 0.90, green: 0.16, blue: 0.22, alpha: 1)),
    ]
    let th = themes[style % themes.count]
    let g = SKNode()

    func add(_ shape: SKShapeNode, _ fill: NSColor, _ pos: CGPoint, z: CGFloat = 0) {
        shape.fillColor = fill
        shape.strokeColor = NSColor(calibratedWhite: 0, alpha: 0.16)
        shape.lineWidth = 0.6
        shape.position = pos
        shape.zPosition = z
        g.addChild(shape)
    }

    add(SKShapeNode(rectOf: sz, cornerRadius: 2.5), th.box, .zero, z: 0)
    let lid = SKShapeNode(rectOf: CGSize(width: sz.width + 2.4, height: 4.5), cornerRadius: 1.5)
    add(lid, th.lid, CGPoint(x: 0, y: sz.height * 0.5 - 1.8), z: 0.5)

    for dx in [-sz.width * 0.26, sz.width * 0.26] {
        let dot = SKShapeNode(circleOfRadius: 1.4)
        dot.fillColor = th.dot.withAlphaComponent(0.75)
        dot.strokeColor = .clear
        dot.position = CGPoint(x: dx, y: -sz.height * 0.14)
        dot.zPosition = 0.6
        g.addChild(dot)
    }

    let vRib = SKShapeNode(rectOf: CGSize(width: 3.6, height: sz.height + 2.4))
    vRib.fillColor = th.ribbon
    vRib.strokeColor = .clear
    vRib.zPosition = 1
    g.addChild(vRib)
    let hRib = SKShapeNode(rectOf: CGSize(width: sz.width + 1.8, height: 3.2))
    hRib.fillColor = th.ribbon
    hRib.strokeColor = .clear
    hRib.position = CGPoint(x: 0, y: -1)
    hRib.zPosition = 1
    g.addChild(hRib)

    let topY = sz.height * 0.5 + 1.4
    for sx in [-1.0, 1.0] as [CGFloat] {
        let loop = SKShapeNode(ellipseOf: CGSize(width: 6.5, height: 4.2))
        loop.fillColor = th.ribbon
        loop.strokeColor = NSColor(calibratedWhite: 1, alpha: 0.35)
        loop.lineWidth = 0.5
        loop.position = CGPoint(x: sx * 3.5, y: topY + 1.2)
        loop.zRotation = sx * -0.35
        loop.zPosition = 1.4
        g.addChild(loop)
    }
    let knot = SKShapeNode(circleOfRadius: 2.0)
    knot.fillColor = th.ribbon
    knot.strokeColor = .clear
    knot.position = CGPoint(x: 0, y: topY + 0.4)
    knot.zPosition = 1.6
    g.addChild(knot)
    return (g, sz.height * 0.5)
}

@MainActor
final class SnowGiftField {
    private struct Gift {
        let node: SKNode
        let halfHeight: CGFloat
        var vx: CGFloat
        var vy: CGFloat
        var rotVel: CGFloat
        var resting = false
        var bounced = false
        var restAge: TimeInterval = 0
        var fadeStarted = false
    }

    let root = SKNode()
    private var gifts: [Gift] = []
    private var size: CGSize = .zero
    private var dropTimer: TimeInterval = 0
    private var surfaceY: (CGFloat) -> CGFloat = { _ in 0 }
    private var isOccluded: (CGPoint) -> Bool = { _ in false }
    private var tryPickup: (CGPoint) -> Bool = { _ in false }
    private(set) var dropped: UInt64 = 0
    private(set) var collected: UInt64 = 0

    init(size: CGSize) {
        self.size = size
        root.zPosition = 9
    }

    func resize(_ next: CGSize) { size = next }

    func setSurfaceProvider(_ provider: @escaping (CGFloat) -> CGFloat) {
        surfaceY = provider
    }

    func setOcclusionProvider(_ provider: @escaping (CGPoint) -> Bool) {
        isOccluded = provider
    }

    func setPickupProvider(_ provider: @escaping (CGPoint) -> Bool) {
        tryPickup = provider
    }

    /// Called every frame with the sleigh position when Santa is visible.
    func emit(dt: TimeInterval, from point: CGPoint?, direction: CGFloat) {
        guard let point, point.x > 10, point.x < size.width - 10 else {
            dropTimer = min(dropTimer, 0.15)
            return
        }
        dropTimer += dt
        guard dropTimer >= 0.30 else { return }
        dropTimer = 0
        let batch = Int.random(in: 1...2)
        for _ in 0..<batch where gifts.count < 48 {
            let style = Int.random(in: 0...3)
            let (node, halfHeight) = makeDroppedGiftBox(style: style)
            node.position = CGPoint(x: point.x + CGFloat.random(in: -16...16),
                                    y: point.y - CGFloat.random(in: 0...10))
            node.zRotation = CGFloat.random(in: -0.3...0.3)
            root.addChild(node)
            gifts.append(Gift(
                node: node, halfHeight: halfHeight,
                vx: -direction * CGFloat.random(in: 8...42) + CGFloat.random(in: -22...22),
                vy: CGFloat.random(in: -12...34),
                rotVel: CGFloat.random(in: -3.2...3.2)))
            dropped += 1
        }
        xBurst(in: root, at: point, count: 4, radius: 1.7,
               tint: NSColor(calibratedRed: 1, green: 0.86, blue: 0.45, alpha: 0.95), z: 3)
    }

    func update(dt: TimeInterval, time: CGFloat) {
        let step = CGFloat(dt)
        var index = gifts.count - 1
        while index >= 0 {
            var gift = gifts[index]
            if !gift.resting {
                let prevY = gift.node.position.y
                gift.vy -= 520 * step
                var next = CGPoint(x: gift.node.position.x + gift.vx * step,
                                   y: gift.node.position.y + gift.vy * step)
                gift.node.zRotation += gift.rotVel * step
                if gift.vy < 0 {
                    let surf = surfaceY(next.x)
                    if prevY - gift.halfHeight >= surf - 2,
                       next.y - gift.halfHeight <= surf {
                        let landY = surf + gift.halfHeight - 1
                        if !gift.bounced, abs(gift.vy) > 95 {
                            gift.bounced = true
                            gift.vy = abs(gift.vy) * 0.28
                            gift.vx *= 0.45
                            gift.rotVel *= 0.25
                            next.y = max(next.y, landY)
                        } else {
                            gift.resting = true
                            gift.vx = 0
                            gift.vy = 0
                            gift.rotVel = 0
                            next.y = landY
                            gift.node.run(.rotate(toAngle: 0, duration: 0.14))
                            xBurst(in: root,
                                   at: CGPoint(x: next.x, y: landY - gift.halfHeight),
                                   count: 4, radius: 1.5, z: 3)
                        }
                    }
                }
                gift.node.position = next
                if next.y < -50 || next.x < -60 || next.x > size.width + 60 {
                    gift.node.removeFromParent()
                    gifts.remove(at: index)
                    index -= 1
                    continue
                }
                gift.node.isHidden = isOccluded(gift.node.position)
            } else {
                gift.node.isHidden = isOccluded(gift.node.position)
                gift.restAge += dt
                if !gift.node.isHidden,
                   tryPickup(CGPoint(x: gift.node.position.x, y: gift.node.position.y)) {
                    collected += 1
                    // Tuck the gift away: lift briefly, shrink and fade out.
                    gift.node.run(.sequence([
                        .group([
                            .moveBy(x: 0, y: 18, duration: 0.26),
                            .scale(to: 0.25, duration: 0.26),
                            .fadeOut(withDuration: 0.26),
                        ]),
                        .removeFromParent(),
                    ]))
                    gifts.remove(at: index)
                    index -= 1
                    continue
                }
                if gift.restAge > 26, !gift.fadeStarted {
                    gift.fadeStarted = true
                    gift.node.run(.sequence([.fadeOut(withDuration: 0.8), .removeFromParent()]))
                    gifts.remove(at: index)
                    index -= 1
                    continue
                }
            }
            gifts[index] = gift
            index -= 1
        }
    }

    func snapshot() -> [String: Any] {
        ["dropped": dropped, "collected": collected, "resting": gifts.count,
         "onScreen": gifts.filter { !$0.node.isHidden }.count]
    }

    func remove() {
        for gift in gifts { gift.node.removeAllActions(); gift.node.removeFromParent() }
        gifts.removeAll()
        root.removeAllChildren()
        root.removeFromParent()
    }
}
