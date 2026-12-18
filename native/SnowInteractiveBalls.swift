// Pointer-driven snowball rolling, dragging, throwing and stacking.
// Adapted from SnowTale Sources/SnowScene.swift (`updateRolling`, `roll`,
// `push`, `stepDrag`, `stackTarget(for:)`). The mouse position is supplied by
// the scene from the global `NSEvent.mouseLocation`, so rolling into snow works
// even while the wallpaper overlay is click-through; plain dragging仍需 view 事件。
import AppKit
import SpriteKit

@MainActor
final class SnowInteractiveBalls {
    /// A surface a ball can rest on and roll across. Mirrors upstream `Pile`:
    /// the height map plus the scene-space origin of its left edge and base.
    @MainActor
    struct Surface {
        let id: Int
        let pile: SnowPile
        let minX: CGFloat
        let topY: CGFloat
        let isGround: Bool

        var width: CGFloat { pile.width }
        func column(at x: CGFloat) -> Int? { pile.column(at: x - minX) }
        func height(at column: Int) -> CGFloat { pile.heights[column] }
        func surfaceY(at x: CGFloat) -> CGFloat { topY + pile.surface(at: x - minX) }
        /// Is scene point inside the snow band of this surface? Upstream `mouseOver`.
        func contains(point: CGPoint) -> Bool {
            guard let c = column(at: point.x) else { return false }
            return point.y >= topY - 6 && point.y <= topY + height(at: c) + 14
        }
        /// Upstream `roll()`: take a fraction of snow across [x0, x1], return amount.
        @discardableResult
        func take(from x0: CGFloat, to x1: CGFloat, fraction: CGFloat) -> CGFloat {
            pile.take(from: x0 - minX, to: x1 - minX, fraction: fraction)
        }
    }

    @MainActor
    final class Ball {
        let node: SKNode
        let specks: SKSpriteNode?
        var radius: CGFloat
        var vx: CGFloat = 0
        var vy: CGFloat = 0
        var slideVx: CGFloat = 0
        var below: Ball?
        var above: Ball?
        var surface: Surface?          // nil while falling or dragging
        var dragging = false
        var frozen = false

        init(node: SKNode, specks: SKSpriteNode?, radius: CGFloat) {
            self.node = node
            self.specks = specks
            self.radius = radius
        }

        /// Upstream `layout()`: keep the drawn sprite in sync with a grown radius.
        func relayout() {
            let size = CGSize(width: radius * 2, height: radius * 2)
            for case let sprite as SKSpriteNode in node.children { sprite.size = size }
        }
    }

    let root = SKNode()
    private var balls: [Ball] = []
    private var drag: Ball?
    private var activeBall: Ball?
    private var dragOffset = CGPoint.zero
    private var dragTarget = CGPoint.zero
    private var dragVel = CGVector.zero
    private var lastMouse: CGPoint?
    private var size: CGSize
    private var enabled = false
    private var bodyTex: SKTexture?
    private var speckTex: SKTexture?
    private var spawnAcc: TimeInterval = 0
    private var surfaceProvider: ((CGFloat) -> CGFloat)?
    private var surfacesProvider: (() -> [Surface])?
    private var dockRectProvider: (() -> CGRect?)?
    private(set) var formedSnowmen = 0
    private let maxBalls = 20
    private let ballStartRadius: CGFloat = 3
    private let ballMaxRadius: CGFloat = 28

    init(size: CGSize) {
        self.size = size
        root.zPosition = 8
    }

    /// Resting surface in scene coordinates (Dock first, screen bottom else).
    /// Kept for falling-ball fallback and initial placement.
    func setSurfaceProvider(_ provider: @escaping (CGFloat) -> CGFloat) {
        surfaceProvider = provider
    }

    /// Ordered snow surfaces (Dock first, ground last) for rolling/stacking.
    func setSurfacesProvider(_ provider: @escaping () -> [Surface]) {
        surfacesProvider = provider
    }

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
            activeBall = nil
            clearBalls()
        }
    }

    /// Re-seat balls on their current surface after Dock geometry/size changes.
    /// The per-frame `update` also re-seats them, but geometry callbacks can
    /// arrive between frames; keeping this makes the transition immediate.
    func realignToSurfaces() {
        for ball in balls where ball.below == nil && ball.surface != nil && !ball.frozen {
            guard let p = ball.surface else { continue }
            ball.node.position.y = p.surfaceY(at: ball.node.position.x) + ball.radius - 1.5
        }
    }

    func resize(_ size: CGSize) {
        self.size = size
        for ball in balls where ball.below == nil && ball.surface == nil {
            ball.node.position.x = min(max(ball.radius, ball.node.position.x),
                                       max(ball.radius, size.width - ball.radius))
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
            ball.surface = attachableSurface(at: x, y: ball.node.position.y)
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
        let specks = node.children.compactMap { $0 as? SKSpriteNode }.last
        node.position = point
        node.zPosition = 8
        root.addChild(node)
        return Ball(node: node, specks: specks, radius: radius)
    }

    // MARK: - Surfaces

    private var surfaces: [Surface] { surfacesProvider?() ?? [] }

    /// Which surface is the pointer hovering over? Dock first then ground; a
    /// resting ball counts as its surface (upstream `surfaceUnderMouse`).
    private func surfaceUnderMouse(_ m: CGPoint) -> Surface? {
        for b in balls where b.surface != nil && b.below == nil && !b.frozen && !b.dragging {
            guard let p = b.surface, abs(m.x - b.node.position.x) < b.radius + 8 else { continue }
            if m.y >= p.topY - 6 && m.y <= p.topY + 2 * b.radius + 8 { return p }
        }
        for p in surfaces where p.contains(point: m) { return p }
        return nil
    }

    private func attachableSurface(at x: CGFloat, y: CGFloat) -> Surface? {
        for p in surfaces where p.contains(point: CGPoint(x: x, y: y)) { return p }
        return nil
    }

    /// First surface a falling ball crosses this frame. Dock first, ground last.
    private func landingSurface(x: CGFloat, from top: CGFloat, to bottom: CGFloat) -> Surface? {
        for p in surfaces {
            guard let c = p.column(at: x) else { continue }
            let s = p.height(at: c)
            if top >= s && bottom < s { return p }
        }
        return nil
    }

    // MARK: - Rolling (upstream updateRolling / roll / push)

    /// Called every frame with the pointer in scene coordinates. Horizontal
    /// movement over snow spawns/grows/rolls balls and pushes the ones ahead.
    func roll(at mouse: CGPoint) {
        guard enabled, !root.isHidden, drag == nil else { lastMouse = mouse; return }
        let previous = lastMouse ?? mouse
        lastMouse = mouse
        let dx = mouse.x - previous.x

        // Keep rolling across a surface rim while actively pushing a ball.
        let p: Surface
        if let cur = activeBall, let cp = cur.surface, cur.below == nil,
           abs(mouse.y - cp.surfaceY(at: cur.node.position.x)) < max(42, cur.radius * 2 + 12),
           abs(mouse.x - (cur.node.position.x - dx)) < cur.radius + 36 {
            p = cp
        } else if let found = surfaceUnderMouse(mouse) {
            p = found
        } else {
            activeBall = nil
            return
        }
        guard abs(dx) > 0.2 else { return }

        // Keep the current ball, pick a resting one, or seed a new one from snow.
        let ball: Ball
        if let cur = activeBall, cur.surface?.id == p.id, cur.below == nil,
           abs(cur.node.position.x - (mouse.x - dx)) < cur.radius + 32 {
            ball = cur
        } else if let found = balls.first(where: {
            $0.surface?.id == p.id && $0.below == nil && $0.above == nil && !$0.frozen
                && abs($0.node.position.x - mouse.x) < $0.radius + 10
        }) {
            guard found.above == nil else { activeBall = nil; return }
            ball = found
        } else if let c = p.column(at: mouse.x), p.height(at: c) > 1.5, balls.count < maxBalls {
            let r = ballStartRadius
            let b = makeBall(radius: r,
                             at: CGPoint(x: mouse.x, y: p.surfaceY(at: mouse.x) + r - 1.5))
            b.surface = p
            balls.append(b)
            ball = b
        } else {
            activeBall = nil
            return
        }
        activeBall = ball

        let oldX = ball.node.position.x
        if p.isGround {
            let lo = p.minX + ball.radius
            let hi = p.minX + p.width - ball.radius
            let newX = lo < hi ? min(max(mouse.x, lo), hi) : ball.node.position.x
            let moved = newX - ball.node.position.x
            guard abs(moved) > 0.01 else { return }
            roll(ball, on: p, to: newX)
            push(from: ball, oldX: oldX, dir: moved > 0 ? 1 : -1, on: p)
        } else {
            // Dock/window surfaces let a ball roll off the edge and drop.
            let rollX = min(max(mouse.x, p.minX - 2), p.minX + p.width + 2)
            let moved = rollX - ball.node.position.x
            let dir: CGFloat = abs(moved) > 0.01 ? (moved > 0 ? 1 : -1) : (dx > 0 ? 1 : -1)
            if abs(moved) > 0.01 {
                roll(ball, on: p, to: rollX)
                push(from: ball, oldX: oldX, dir: dir, on: p)
            }
            if mouse.x < p.minX + 1 || mouse.x > p.minX + p.width - 1 {
                let offLeft = mouse.x < p.minX + 1
                ball.node.position.x = offLeft ? p.minX - 2 : p.minX + p.width + 2
                ball.surface = nil
                activeBall = nil
                ball.vx = max(-220, min(220, dx * 20)) + (offLeft ? -45 : 45)
                ball.vy = 8
            }
        }
    }

    /// Roll a ball to `newX`, absorbing snow over the swept span so it grows.
    private func roll(_ ball: Ball, on p: Surface, to newX: CGFloat) {
        let moved = newX - ball.node.position.x
        guard abs(moved) > 0.01 else { return }
        if ball.radius < ballMaxRadius {
            let from = min(ball.node.position.x, newX) - ball.radius * 0.8
            let to = max(ball.node.position.x, newX) + ball.radius * 0.8
            let frac = min(0.6, 0.6 * abs(moved) / (1.6 * ball.radius))
            let collected = p.take(from: from, to: to, fraction: frac)
            let area = .pi * ball.radius * ball.radius + collected * SnowPile.columnWidth * 0.8
            ball.radius = min(ballMaxRadius, (area / .pi).squareRoot())
            ball.relayout()
        }
        ball.node.position.x = newX
        ball.specks?.zRotation -= moved / ball.radius
    }

    /// A moving ball pushes every ball it touches ahead of it, in a chain.
    private func push(from ball: Ball, oldX: CGFloat, dir: CGFloat, on p: Surface) {
        let ahead = balls
            .filter { $0 !== ball && $0.surface?.id == p.id && $0.below == nil && $0.above == nil
                && !$0.frozen && !$0.dragging && ($0.node.position.x - oldX) * dir > 0 }
            .sorted { abs($0.node.position.x - oldX) < abs($1.node.position.x - oldX) }
        var pusher = ball
        for other in ahead {
            let need = pusher.node.position.x + dir * (pusher.radius + other.radius)
            guard (need - other.node.position.x) * dir > 0 else { break }
            let lo = p.isGround ? p.minX + other.radius : p.minX
            let hi = p.isGround ? p.minX + p.width - other.radius : p.minX + p.width
            if need < lo || need > hi {
                other.node.position.x = need
                other.surface = nil
                other.vx = dir * 140
                other.vy = 25
            } else {
                roll(other, on: p, to: need)
            }
            pusher = other
        }
    }

    // MARK: - Physics

    func update(dt: TimeInterval, ground: @escaping (CGFloat) -> CGFloat) {
        guard enabled, !root.isHidden else { return }
        surfaceProvider = ground
        let step = CGFloat(min(1.0 / 20.0, max(0, dt)))
        spawnAcc += dt
        if spawnAcc >= 9, balls.count < 8 {
            spawnAcc = 0
            let radius = ballStartRadius + 6
            let x = randomSpawnX()
            let y = max(radius + 8, (surfaceProvider?(x) ?? 0) + radius + 90)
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
            if let p = ball.surface {
                // Rest on the surface: apply rolling momentum with friction.
                if abs(ball.slideVx) > 2 {
                    let newX = ball.node.position.x + ball.slideVx * step
                    ball.specks?.zRotation -= (newX - ball.node.position.x) / ball.radius
                    ball.node.position.x = newX
                    ball.slideVx *= max(0, 1 - 6.5 * step)
                } else {
                    ball.slideVx = 0
                }
                if !p.isGround && (ball.node.position.x < p.minX || ball.node.position.x > p.minX + p.width) {
                    // Rolled off a Dock/window rim onto whatever is below.
                    ball.surface = nil
                    ball.vx = ball.slideVx
                    ball.vy = 5
                } else {
                    if p.isGround {
                        ball.node.position.x = min(max(ball.node.position.x, p.minX + ball.radius),
                                                   p.minX + p.width - ball.radius)
                    }
                    ball.node.position.y = p.surfaceY(at: ball.node.position.x) + ball.radius - 1.5
                }
                continue
            }

            // Falling ball: gravity, then land on the first crossed surface.
            let previousY = ball.node.position.y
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
            if ball.vy < 0, let p = landingSurface(x: point.x, from: previousY, to: point.y) {
                ball.surface = p
                ball.vx = 0
                ball.vy = 0
                ball.node.position = CGPoint(x: point.x, y: p.surfaceY(at: point.x) + ball.radius - 1.5)
                continue
            }
            let floor = ground(point.x) + ball.radius
            if point.y <= floor {
                point.y = floor
                ball.vy = 0
                ball.vx *= 0.55
                if abs(ball.vx) < 5 { ball.vx = 0 }
                ball.surface = attachableSurface(at: point.x, y: point.y)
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

    // MARK: - Dragging & stacking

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
        hit.surface = nil
        hit.slideVx = 0
        hit.vx = 0
        hit.vy = 0
        hit.dragging = true
        drag = hit
        activeBall = nil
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
            // Upstream `drop(keepStack:)`: let go with inertia; it will reattach
            // to the first surface it crosses and slide to a stop.
            ball.vx = max(-600, min(600, dragVel.dx * 0.5))
            ball.vy = max(-400, min(400, dragVel.dy * 0.5))
            ball.slideVx = 0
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
            ball.slideVx = 0
        }
        formedSnowmen += 1
    }

    func snapshot() -> [String: Any] {
        ["enabled": enabled, "balls": balls.count, "formedSnowmen": formedSnowmen,
         "dragging": drag != nil, "stacked": balls.filter { $0.below != nil }.count,
         "onSurface": balls.filter { $0.surface != nil }.count]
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
