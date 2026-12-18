// Pointer-driven snowball dragging, throwing and stacking.
// Adapted from SnowTale Sources/SnowScene.swift (`dragBall`, `stepDrag`,
// `stackTarget(for:)`) but intentionally local to this scene: it only reacts
// to mouse events delivered to the wallpaper SKView. When the host window is
// click-through, no mouse event reaches the scene and this module stays idle.
import AppKit
import SpriteKit

@MainActor
final class SnowInteractiveBalls {
    final class Ball {
        let node: SKNode
        let radius: CGFloat
        var vx: CGFloat = 0
        var vy: CGFloat = 0
        var below: Ball?
        var above: Ball?
        var dragging = false
        var frozen = false

        init(radius: CGFloat, node: SKNode) {
            self.radius = radius
            self.node = node
        }
    }

    let root = SKNode()
    private var balls: [Ball] = []
    private var drag: Ball?
    private var dragOffset = CGPoint.zero
    private var dragTarget = CGPoint.zero
    private var dragVel = CGVector.zero
    private var size: CGSize
    private var enabled = false
    private var bodyTex: SKTexture?
    private var speckTex: SKTexture?
    private var spawnAcc: TimeInterval = 0
    private var surfaceProvider: ((CGFloat) -> CGFloat)?
    private var dockRectProvider: (() -> CGRect?)?
    private(set) var formedSnowmen = 0
    private let maxBalls = 14

    init(size: CGSize) {
        self.size = size
        root.zPosition = 8
    }

    /// Resting surface in scene coordinates. The scene supplies the Dock bank
    /// first and the screen bottom elsewhere; window caps are never included.
    func setSurfaceProvider(_ provider: @escaping (CGFloat) -> CGFloat) {
        surfaceProvider = provider
    }

    /// Used only to seed a few initial balls on the Dock; falling balls follow
    /// `surfaceProvider` so they can cross between Dock and bottom surfaces.
    func setDockRectProvider(_ provider: @escaping () -> CGRect?) {
        dockRectProvider = provider
    }

    func setEnabled(_ value: Bool) {
        guard value != enabled else { return }
        enabled = value
        root.isHidden = !value
        if value {
            if bodyTex == nil {
                bodyTex = makeSnowballTexture()
                speckTex = makeSpeckTexture()
            }
            if balls.isEmpty { spawnInitial() }
        } else {
            drag = nil
            clearBalls()
        }
    }

    func resize(_ size: CGSize) {
        self.size = size
        for ball in balls where ball.below == nil {
            ball.node.position.x = min(max(ball.radius, ball.node.position.x),
                                       max(ball.radius, size.width - ball.radius))
        }
        realignToSurfaces()
    }

    /// Re-seats unbonded balls after Dock geometry or scene size changes. A
    /// newly higher Dock surface lifts them; a lower one lets gravity settle
    /// them naturally on the next frame.
    func realignToSurfaces() {
        guard let surfaceProvider else { return }
        for ball in balls where ball.below == nil && ball !== drag && !ball.frozen {
            let floor = surfaceProvider(ball.node.position.x) + ball.radius
            if ball.node.position.y < floor {
                ball.node.position.y = floor
                if ball.vy < 0 { ball.vy = 0 }
            }
        }
    }

    private func spawnInitial() {
        let count = min(8, max(3, Int(size.width / 180)))
        let dockCount = min(count - 1, max(1, Int((Double(count) / 3.0).rounded())))
        let dockRect = dockRectProvider?()
        for index in 0..<count {
            let radius = CGFloat.random(in: 9...14)
            let baseX: CGFloat
            if index < dockCount, let dockRect, dockRect.width > 80 {
                baseX = dockRect.minX
                    + dockRect.width * CGFloat(index + 1) / CGFloat(dockCount + 1)
            } else {
                baseX = size.width * CGFloat(index + 1) / CGFloat(count + 1)
            }
            let x = min(max(radius + 2, baseX + CGFloat.random(in: -12...12)),
                        size.width - radius - 2)
            let floor = surfaceProvider?(x) ?? 0
            let ball = makeBall(radius: radius,
                                at: CGPoint(x: x, y: floor + radius + CGFloat.random(in: 0...3)))
            balls.append(ball)
        }
    }

    private func randomSpawnX() -> CGFloat {
        if let dockRect = dockRectProvider?(),
           dockRect.width > 100,
           Bool.random() {
            return dockRect.minX + CGFloat.random(in: 14...max(15, dockRect.width - 14))
        }
        return CGFloat.random(in: 30...max(31, size.width - 30))
    }

    private func makeBall(radius: CGFloat, at point: CGPoint) -> Ball {
        let node = makeSnowballNode(radius: radius, bodyTex: bodyTex!, speckTex: speckTex!)
        node.position = point
        node.zPosition = 8
        root.addChild(node)
        return Ball(radius: radius, node: node)
    }

    func update(dt: TimeInterval, ground: @escaping (CGFloat) -> CGFloat) {
        guard enabled, !root.isHidden else { return }
        surfaceProvider = ground
        let step = CGFloat(min(1.0 / 20.0, max(0, dt)))
        spawnAcc += dt
        if spawnAcc >= 7, balls.count < maxBalls {
            spawnAcc = 0
            let radius = CGFloat.random(in: 9...14)
            let x = randomSpawnX()
            // Spawn just above the ground instead of at the menu bar: top
            // spawning made fresh balls visible along every window top edge.
            let floor = ground(x) + radius
            let y = max(radius + 8, floor + CGFloat.random(in: 70...150))
            let ball = makeBall(radius: radius, at: CGPoint(x: x, y: y))
            ball.vy = -20
            balls.append(ball)
        }
        for ball in balls {
            if ball === drag { continue }
            if let below = ball.below {
                ball.node.position = CGPoint(x: below.node.position.x,
                                             y: below.node.position.y
                                                + below.radius + ball.radius * 0.82)
                continue
            }
            if ball.frozen { continue }
            ball.vy -= 900 * step
            var point = ball.node.position
            point.x += ball.vx * step
            point.y += ball.vy * step
            if point.x < ball.radius {
                point.x = ball.radius
                ball.vx = abs(ball.vx) * 0.4
            }
            if point.x > size.width - ball.radius {
                point.x = size.width - ball.radius
                ball.vx = -abs(ball.vx) * 0.4
            }
            let floor = ground(point.x) + ball.radius
            if point.y <= floor {
                point.y = floor
                ball.vy = 0
                ball.vx *= 0.55
                if abs(ball.vx) < 5 { ball.vx = 0 }
            }
            ball.node.position = point
        }
        if let ball = drag {
            let target = CGPoint(x: dragTarget.x + dragOffset.x,
                                 y: dragTarget.y + dragOffset.y)
            if step > 0 {
                let blend = 1 - pow(0.7, step * 60)
                let vx = (target.x - ball.node.position.x) / step
                let vy = (target.y - ball.node.position.y) / step
                dragVel = CGVector(dx: dragVel.dx * (1 - blend) + vx * blend,
                                   dy: dragVel.dy * (1 - blend) + vy * blend)
            }
            ball.node.position = target
        }
    }

    private func stackHeight(_ ball: Ball) -> Int {
        var count = 1
        var current = ball
        while let above = current.above, count < 10 { count += 1; current = above }
        return count
    }

    private func base(of ball: Ball) -> Ball {
        var current = ball
        while let below = current.below { current = below }
        return current
    }

    private func stack(from base: Ball) -> [Ball] {
        var result = [base]
        while let above = result.last!.above, result.count < 10 { result.append(above) }
        return result
    }

    func mouseDown(at point: CGPoint) -> Bool {
        guard enabled, !root.isHidden else { return false }
        guard let hit = balls.reversed().first(where: { ball in
            !ball.frozen
                && hypot(ball.node.position.x - point.x,
                         ball.node.position.y - point.y) <= ball.radius + 5
        }) else { return false }

        // Grabbing the base moves the whole stack. Grabbing an upper ball
        // unstacks whatever sits above it and drops those balls.
        if let above = hit.above, hit.below != nil {
            var current: Ball? = above
            while let ball = current {
                let next = ball.above
                ball.below = nil
                ball.vy = 40
                current = next
            }
            hit.above = nil
        }
        hit.below = nil
        hit.vx = 0
        hit.vy = 0
        hit.dragging = true
        drag = hit
        dragOffset = CGPoint(x: hit.node.position.x - point.x,
                             y: hit.node.position.y - point.y)
        dragTarget = point
        dragVel = .zero
        var level = 0
        var node: Ball? = hit
        while let ball = node {
            ball.node.zPosition = 16 + CGFloat(level)
            level += 1
            node = ball.above
        }
        return true
    }

    /// Hit test used by the scene to switch the overlay between click-through
    /// and interactive exactly when the pointer is over a snowball.
    func hitTest(at point: CGPoint) -> Bool {
        guard enabled, !root.isHidden else { return false }
        return balls.contains { ball in
            !ball.frozen
                && hypot(ball.node.position.x - point.x,
                         ball.node.position.y - point.y) <= ball.radius + 5
        }
    }

    var isDragging: Bool { drag != nil }

    func mouseDragged(at point: CGPoint) {
        guard drag != nil else { return }
        dragTarget = point
    }

    @discardableResult
    func mouseUp(at point: CGPoint) -> Bool {
        guard let ball = drag else { return false }
        drag = nil
        ball.dragging = false
        var node: Ball? = ball
        while let current = node {
            current.node.zPosition = 8
            node = current.above
        }
        if ball.above == nil, let target = stackTarget(for: ball) {
            ball.below = target
            target.above = ball
            ball.vx = 0
            ball.vy = 0
            ball.node.position = CGPoint(x: target.node.position.x,
                                         y: target.node.position.y
                                            + target.radius + ball.radius * 0.82)
            let stacked = stack(from: base(of: ball))
            for (index, item) in stacked.enumerated() {
                item.node.zPosition = 6.5 + CGFloat(index) * 0.3
            }
            if stacked.count == 3 { formSnowman(stacked) }
        } else {
            ball.vx = max(-600, min(600, dragVel.dx * 0.5))
            ball.vy = max(-400, min(400, dragVel.dy * 0.5))
        }
        return true
    }

    private func stackTarget(for ball: Ball) -> Ball? {
        var best: Ball?
        var bestDx = CGFloat.greatestFiniteMagnitude
        for candidate in balls where candidate !== ball && !candidate.frozen && candidate.above == nil {
            let dx = abs(ball.node.position.x - candidate.node.position.x)
            let dy = ball.node.position.y - candidate.node.position.y
            guard dx < candidate.radius * 0.9 + ball.radius * 0.3,
                  dy > 0, dy < candidate.radius + ball.radius + 30,
                  stackHeight(base(of: candidate)) < 3, dx < bestDx else { continue }
            best = candidate
            bestDx = dx
        }
        return best
    }

    /// Upstream turns three stacked balls into a snowman with a face on the
    /// head. The two static Dock snowmen stay two-ball per the plugin's visual
    /// convention; this interactive one follows the upstream three-ball rule.
    private func formSnowman(_ stacked: [Ball]) {
        guard stacked.count == 3 else { return }
        let head = stacked[2]
        let face = makeSnowmanFace(headRadius: head.radius).0
        face.position = .zero
        face.zPosition = 2
        head.node.addChild(face)
        for ball in stacked {
            ball.frozen = true
            ball.vx = 0
            ball.vy = 0
        }
        formedSnowmen += 1
    }

    func snapshot() -> [String: Any] {
        ["enabled": enabled, "balls": balls.count, "formedSnowmen": formedSnowmen,
         "dragging": drag != nil, "stacked": balls.filter { $0.below != nil }.count]
    }

    private func clearBalls() {
        for ball in balls {
            ball.node.removeAllChildren()
            ball.node.removeFromParent()
        }
        balls.removeAll()
    }

    func remove() {
        clearBalls()
        root.removeAllChildren()
        root.removeFromParent()
    }
}
