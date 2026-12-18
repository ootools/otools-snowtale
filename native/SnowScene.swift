// Snowfall motion adapted from SnowTale Sources/SnowScene.swift at
// 55524ebb2b6dee7c82551109753477957b56e139; MIT, see ../LICENSE.
// This bounded host-local scene never reads NSApp.delegate, global mouse state,
// other applications, UserDefaults, or screen/Dock geometry.
import AppKit
import SpriteKit

@MainActor final class OToolsSnowScene: SKScene {
    private var flakes: [SnowFlake] = []
    private var softTexture: SKTexture?
    private var crystalTexture: SKTexture?
    private var pile: SnowPile?
    private var backdrop: SnowBackdrop?
    private var dockScene: SnowDockScene?
    private var garland: SnowGarland?
    private var reindeerTeam: SnowReindeerTeam?
    private var snowmen: SnowmanFight?
    private var plow: SnowPlowRun?
    private var cannon: SnowCannonBattery?
    private var buddies: SnowBuddyCast?
    private var windowOverlay: SnowWindowOverlay?
    private var interactiveBalls: SnowInteractiveBalls?
    private var gifts: SnowGiftField?
    private var settingsListener: Int?
    private var lastTime: TimeInterval?
    private var time: CGFloat = 0
    private(set) var frames: UInt64 = 0
    private(set) var clicks: UInt64 = 0
    private(set) var landed: UInt64 = 0
    private(set) var stopped = false
    private var targetFlakes: Int = 220
    private var appliedDriftDepth: Int = 24
    private var windBias: CGFloat = 0
    private let world = SKNode()
    private var settingsButton: SKLabelNode?
    private var started = false
    private var dockGeometryRequested = false
    private var windowSettingsSynced = false
    private var mouseCapturing = false
    var wallpaperMode = false

    override func didMove(to view: SKView) {
        guard !started else { return }
        started = true
        backgroundColor = .clear
        isUserInteractionEnabled = true
        addChild(world)
        let backdrop = SnowBackdrop(size: size)
        backdrop.setWallpaperMode(wallpaperMode)
        self.backdrop = backdrop
        world.addChild(backdrop.root)
        softTexture = makeSnowTexture(crystal: false)
        crystalTexture = makeSnowTexture(crystal: true)
        rebuildPile()
        if wallpaperMode {
            // The desktop overlay is click-through; settings live in the menu
            // bar status item. Dock/sleigh visuals replace the small-window UI.
            let dock = SnowDockScene(size: size)
            let lights = SnowGarland(size: size)
            let team = SnowReindeerTeam(size: size)
            let men = SnowmanFight(size: size)
            let snowPlow = SnowPlowRun(size: size, pile: pile)
            let battery = SnowCannonBattery(size: size)
            let cast = SnowBuddyCast(size: size)
            let overlay = SnowWindowOverlay(size: size)
            let balls = SnowInteractiveBalls(size: size)
            let giftField = SnowGiftField(size: size)
            dockScene = dock
            garland = lights
            reindeerTeam = team
            snowmen = men
            plow = snowPlow
            cannon = battery
            buddies = cast
            windowOverlay = overlay
            interactiveBalls = balls
            gifts = giftField
            giftField.setSurfaceProvider { [weak self] x in
                self?.snowballSurfaceY(at: x) ?? 0
            }
            giftField.setOcclusionProvider { [weak self] point in
                self?.windowOverlay?.contains(point) ?? false
            }
            giftField.setPickupProvider { [weak cast] point in
                cast?.tryCollectGift(at: point) ?? false
            }
            balls.setSurfaceProvider { [weak self] x in
                self?.snowballSurfaceY(at: x) ?? 0
            }
            balls.setDockRectProvider { [weak dock] in
                guard let dock, !dock.root.isHidden else { return nil }
                let rect = dock.currentDockRect()
                return rect.width > 40 ? rect : nil
            }
            // Ordered like upstream: Dock first, then the full-width ground.
            // Each surface carries its own height map so rolling balls can
            // attach, absorb snow, and chain-push in scene coordinates.
            balls.setSurfacesProvider { [weak self] in
                guard let self else { return [] }
                var result: [SnowInteractiveBalls.Surface] = []
                if let dock = self.dockScene, !dock.root.isHidden,
                   let dockPile = dock.dockPile(), dockPile.width > 40 {
                    result.append(SnowInteractiveBalls.Surface(
                        id: 1, pile: dockPile,
                        minX: dock.dockPileOriginX(), topY: dock.dockPileTopY(),
                        isGround: false))
                }
                if let ground = self.pile {
                    result.append(SnowInteractiveBalls.Surface(
                        id: 2, pile: ground, minX: 0, topY: 0, isGround: true))
                }
                return result
            }
            syncDockGeometry()
            snowPlow.setSweepObserver { [weak men, weak cast] x, y, _ in
                men?.dodge(near: x, surfaceY: y)
                _ = cast?.dodge(near: x, surfaceY: y)
            }
            battery.setTargets { [weak men, weak cast] in
                (men?.targetPoints() ?? []) + (cast?.targetPoints() ?? [])
            }
            // Upstream cannon is raised by a real buddy, not a fixed reindeer
            // prop; wire the existing cast and let it choose the shooter.
            battery.setShooterProvider { [weak cast] in cast?.cannonShooter() }
            battery.setShooterCallbacks(
                facing: { [weak cast] index, dir in cast?.faceCannonShooter(index, dir: dir) },
                fired: { [weak cast] index in cast?.animateCannonShooter(index) }
            )
            battery.setHitHandler { [weak men, weak cast] point in
                // Evaluate both: a cannonball can clip a buddy and a snowman
                // in the same frame, and the hit sound should play once.
                let hitSnowman = men?.hit(at: point) ?? false
                let hitBuddy = cast?.hit(at: point) ?? false
                if hitSnowman || hitBuddy { SnowImpactAudio.shared.playHit() }
                return hitSnowman || hitBuddy
            }
            world.addChild(dock.root)
            world.addChild(lights.root)
            world.addChild(team.root)
            world.addChild(men.root)
            world.addChild(snowPlow.root)
            world.addChild(battery.root)
            world.addChild(cast.root)
            world.addChild(giftField.root)
            world.addChild(overlay.root)
            world.addChild(balls.root)
        } else {
            let button = SKLabelNode(text: "⚙ 设置")
            button.name = "otools-settings-button"
            button.fontSize = 12
            button.fontColor = NSColor(calibratedRed: 1, green: 0.88, blue: 0.66, alpha: 0.95)
            button.verticalAlignmentMode = .center
            button.zPosition = 1_000
            settingsButton = button
            addChild(button)
            positionSettingsButton()
        }
        apply(SnowSettings.shared)
        settingsListener = SnowSettings.shared.addListener { [weak self] settings in
            self?.apply(settings)
        }
    }

    private func positionSettingsButton() {
        settingsButton?.position = CGPoint(x: max(28.0, size.width - 32.0), y: max(14.0, size.height - 18.0))
    }

    /// Requests the host's unified Dock geometry (logical, top-left origin).
    /// The result is cached in SnowRuntime and consumed by DockGeometry.sceneRect.
    private func requestDockGeometryFromHost() {
        _ = SnowRuntime.requestHostData(action: "dock.rect", payload: [:]) { [weak self] result in
            guard let self else { return }
            guard result["ok"] as? Bool == true,
                  let data = result["data"] as? [String: Any],
                  data["available"] as? Bool == true,
                  let x = (data["x"] as? NSNumber)?.doubleValue,
                  let y = (data["y"] as? NSNumber)?.doubleValue,
                  let width = (data["width"] as? NSNumber)?.doubleValue,
                  let height = (data["height"] as? NSNumber)?.doubleValue,
                  width > 20, height > 6 else { return }
            // Host rect is logical top-left; scene size is also logical. Cache it
            // and rebuild dock-relative actors so snow piles align to the real Dock.
            SnowRuntime.hostDockRect = CGRect(x: x, y: y, width: width, height: height)
            self.dockScene?.resize(self.size)
            self.syncDockGeometry()
        }
    }

    /// Rebinds every Dock-relative actor after a resize, tree/pile rebuild or
    /// drift-depth change. Dock geometry is read once from SnowDockScene.
    private func syncDockGeometry() {
        let rect = dockScene?.currentDockRect() ?? .zero
        snowmen?.setDockRect(rect)
        plow?.setDockPile(dockScene?.dockPile(),
                          rect: rect,
                          originX: dockScene?.dockPileOriginX() ?? 0)
        buddies?.setDockRect(rect)
        buddies?.setDockPile(dockScene?.dockPile(),
                             originX: dockScene?.dockPileOriginX() ?? 0)
        // Upstream caps the ground bank under the Dock to the physical
        // screen-edge gap. Without it, flakes landing on the Dock also feed
        // the ground pile at the same x and build a flat white band there.
        let gap: SnowPile.DockGapZone? = rect.width > 40
            ? SnowPile.DockGapZone(minX: rect.minX, maxX: rect.maxX,
                                   maxH: max(5.5, rect.minY + 0.5))
            : nil
        if let pile, pile.dockGapZone != gap {
            pile.dockGapZone = gap
            // Recomputes the base caps, then re-applies the new gap cap.
            pile.updateMaxHeight(pile.maxHeight)
        }
        interactiveBalls?.realignToSurfaces()
    }

    /// Snowball resting height: the Dock bank first, otherwise the full-width
    /// ground snow bank. Window caps are intentionally excluded—they previously
    /// pulled every ball to the top edge.
    private func snowballSurfaceY(at x: CGFloat) -> CGFloat {
        if let dock = dockScene, !dock.root.isHidden,
           let dockY = dock.surfaceY(at: x), dockY > 0 {
            return dockY
        }
        return pile?.surface(at: x) ?? 0
    }

    /// Upstream keeps its overlay click-through except while the pointer is
    /// over a draggable snowball. Only the local view/window is consulted; no
    /// global event tap or accessibility permission is used.
    private func updateMouseCapture() {
        guard wallpaperMode, let window = view?.window else { return }
        // An explicit "click-through off" setting means the user wants the
        // whole overlay interactive, so do not override it.
        guard SnowSettings.shared.clickThrough else { return }
        let screenPoint = NSEvent.mouseLocation
        let local = window.convertFromScreen(NSRect(origin: screenPoint, size: .zero)).origin
        let point = CGPoint(x: local.x, y: local.y)
        let hovering = interactiveBalls?.hitTest(at: point) == true
        let capturing = hovering || (interactiveBalls?.isDragging == true)
        guard capturing != mouseCapturing else { return }
        mouseCapturing = capturing
        _ = SnowRuntime.postMainSceneHostCall(
            action: "window.clickThrough",
            payload: ["enabled": !capturing]
        )
    }

    override func didChangeSize(_ oldSize: CGSize) {
        guard started, !stopped else { return }
        backdrop?.resize(size)
        dockScene?.resize(size)
        garland?.resize(size)
        reindeerTeam?.resize(size)
        windowOverlay?.resize(size)
        interactiveBalls?.resize(size)
        gifts?.resize(size)
        rebuildPile()
        plow?.setPile(pile)
        buddies?.resize(size)
        syncDockGeometry()
        if !wallpaperMode { positionSettingsButton() }
        for flake in flakes {
            flake.node.position.x = min(max(0, flake.node.position.x), size.width)
            flake.node.position.y = min(flake.node.position.y, size.height + 20)
        }
    }

    private func rebuildPile() {
        let old = pile
        old?.remove()
        // Upstream resetGround(): a full-screen-width Pile that starts empty
        // and grows naturally. Hiding it in wallpaper mode left the user with
        // a clipped bottom strip instead of the continuous ground snow bank.
        let next = SnowPile(width: max(1, size.width),
                            maxHeight: CGFloat(appliedDriftDepth),
                            parent: world)
        next.allowMoundGrowth = true
        if let old {
            next.copySnow(from: old)
        } else {
            // Start from a natural, uneven drift instead of a dead-flat strip.
            next.seedNaturalDrift()
        }
        pile = next
    }

    /// Drift depth changes in place (upstream `updateMaxH`): scale the existing
    /// bank to the new depth instead of rebuilding. Rebuild + raw copy keeps a
    /// stale seed profile at one end and reads as two joined pieces.
    private func setPileDepth(_ depth: Int) {
        appliedDriftDepth = depth
        if let pile {
            pile.updateMaxHeight(CGFloat(depth))
        } else {
            rebuildPile()
        }
    }

    private func reset(_ flake: SnowFlake, y: CGFloat? = nil) {
        let r = CGFloat.random(in: 0...1)
        let index = r < 0.28 ? 0 : (r < 0.62 ? 1 : 2)
        let layer = snowLayers[index]
        flake.radius = CGFloat.random(in: layer.size)
        flake.speed = CGFloat.random(in: layer.speed) * 1.65
        flake.sway = CGFloat.random(in: layer.sway)
        flake.frequency = CGFloat.random(in: 0.6...1.6)
        flake.phase = CGFloat.random(in: 0...(2 * .pi))
        flake.wind = layer.wind
        let crystal = (index == 2 && CGFloat.random(in: 0...1) < 0.75)
            || (index == 1 && CGFloat.random(in: 0...1) < 0.35)
        flake.node.texture = crystal ? crystalTexture : softTexture
        let visual = flake.radius * 2.2 * (crystal ? 2.15 : 1.35)
            * CGFloat(SnowSettings.shared.flakeSize)
        flake.node.size = CGSize(width: visual, height: visual)
        flake.node.alpha = CGFloat.random(in: layer.alpha)
        flake.node.blendMode = crystal && index == 2 ? .add : .alpha
        flake.node.zPosition = layer.z
        flake.node.zRotation = crystal ? CGFloat.random(in: 0...1.05) : 0
        flake.node.position = CGPoint(x: CGFloat.random(in: 0...max(1, size.width)),
                                      y: y ?? size.height + CGFloat.random(in: 2...30))
        flake.node.isHidden = false
    }

    private func spawn(y: CGFloat? = nil) {
        let flake = SnowFlake()
        reset(flake, y: y)
        flakes.append(flake)
        world.addChild(flake.node)
    }

    override func update(_ currentTime: TimeInterval) {
        guard !stopped else { return }
        // `didMove(to:)` runs before the host registers the view handle, so any
        // host call made there is dropped. Ask on the first rendered frame.
        if wallpaperMode, !dockGeometryRequested {
            dockGeometryRequested = true
            requestDockGeometryFromHost()
        }
        // Host calls made in didMove are dropped before the handle registers;
        // sync the initial Space behaviour (default: desktop only) on frame 1.
        if wallpaperMode, !windowSettingsSynced {
            windowSettingsSynced = true
            SnowControlBridge.applyWindowSettings(changed: ["spaceBehavior"])
        }
        let dt = CGFloat(min(1.0 / 20.0, max(0, currentTime - (lastTime ?? currentTime))))
        lastTime = currentTime
        time += dt
        frames += 1
        backdrop?.update(time: time, wind: windBias)
        dockScene?.update(time: time, wind: windBias)
        garland?.update(time: time)
        reindeerTeam?.update(TimeInterval(dt), time: time)
        if let sleigh = reindeerTeam?.activeSleigh(), sleigh.santa {
            gifts?.emit(dt: TimeInterval(dt),
                        from: CGPoint(x: sleigh.position.x, y: sleigh.position.y - 12),
                        direction: sleigh.direction)
        } else {
            gifts?.emit(dt: TimeInterval(dt), from: nil, direction: 1)
        }
        gifts?.update(dt: TimeInterval(dt), time: time)
        snowmen?.update(TimeInterval(dt), time: time)
        plow?.update(TimeInterval(dt), time: time)
        cannon?.update(TimeInterval(dt), time: time)
        buddies?.update(TimeInterval(dt), time: time)
        windowOverlay?.poll(currentTime: currentTime)
        windowOverlay?.update(time: time)
        interactiveBalls?.update(dt: TimeInterval(dt)) { [weak self] x in
            self?.snowballSurfaceY(at: x) ?? 0
        }
        // Upstream reads the global pointer each frame: rolling into snow works
        // even while the overlay is click-through (no view mouse events).
        if let window = view?.window {
            let screenPoint = NSEvent.mouseLocation
            let local = window.convertFromScreen(NSRect(origin: screenPoint, size: .zero)).origin
            interactiveBalls?.roll(at: local)
        }
        updateMouseCapture()
        let gust = 14 * sin(time * 0.11) + 9 * sin(time * 0.37 + 1.3) + 6 * sin(time * 0.9 + 0.4)
        // Upstream stops depositing while a cleanup run is active and for a
        // short grace period afterwards. Otherwise falling snow immediately
        // repaints the columns the truck just cleared, leaving a thin white
        // strip behind it.
        let accumulate = SnowSettings.shared.accumulation && (plow?.allowsSnowDeposition ?? true)
        for flake in flakes {
            var point = flake.node.position
            let previousY = point.y
            let sway = sin(time * flake.frequency + flake.phase) * flake.sway
            point.x += ((windBias * 150 + gust) * flake.wind + sway) * dt
            point.y -= flake.speed * dt
            if point.x < -40 { point.x = size.width + 20 }
            if point.x > size.width + 40 { point.x = -20 }
            // Upstream lands on the Dock before the ground: without this,
            // the Dock bank is seeded once and then only ever plowed away.
            if let dock = dockScene, !dock.root.isHidden,
               let dockY = dock.surfaceY(at: point.x), point.y <= dockY {
                // Upstream Cfg.dockGain = 3.0: Dock snow must build visibly
                // from the empty height map instead of a hairline.
                if accumulate {
                    dock.addSnow(at: point.x, amount: flake.radius * 0.16 * 3.0)
                    // Upstream also drops a little snow through the gap under
                    // the Dock onto the ground bank at the same x. Without
                    // this, the whole Dock span — including under the trash
                    // icon — stays empty on the screen-bottom bank.
                    if let column = pile?.column(at: point.x) {
                        pile?.add(at: column, amount: flake.radius * 0.15)
                    }
                }
                landed += 1
                reset(flake)
                continue
            }
            // A window cap is a thin landing strip crossed once, not a sink.
            // Resetting here used to recycle every flake to the top as soon as
            // a window list arrived, which visually froze the snowfall along
            // the window/menu-bar edge. Keep the flake falling and hide it
            // only while it is behind a tracked window body.
            if let windowY = windowOverlay?.surfaceY(at: point.x),
               previousY > windowY, point.y <= windowY {
                if accumulate { windowOverlay?.addSnow(at: point.x, amount: flake.radius * 0.16) }
                landed += 1
            }
            flake.node.isHidden = wallpaperMode && (windowOverlay?.contains(point) ?? false)
            let groundY = pile?.surface(at: point.x) ?? 0
            if point.y <= groundY {
                if accumulate, let column = pile?.column(at: point.x) {
                    pile?.add(at: column, amount: flake.radius * 0.16)
                    landed += 1
                }
                reset(flake)
                continue
            }
            flake.node.position = point
        }
        pile?.redraw()
    }

    override func mouseDown(with event: NSEvent) {
        guard !stopped else { return }
        clicks += 1
        let point = event.location(in: self)
        if nodes(at: point).contains(where: { $0.name == "otools-settings-button" }) {
            _ = SnowRuntime.requestSettings(from: self)
            return
        }
        // When click-through is disabled the wallpaper receives mouse events;
        // grab a snowball first, otherwise fall back to scattering snow.
        if interactiveBalls?.mouseDown(at: point) == true { return }
        // A local scene interaction, not a process-wide event monitor.
        for _ in 0..<12 {
            if flakes.count < 950 { spawn(y: min(size.height, point.y + 70)) }
        }
        if let column = pile?.column(at: point.x) { pile?.add(at: column, amount: 8) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !stopped else { return }
        interactiveBalls?.mouseDragged(at: event.location(in: self))
    }

    override func mouseUp(with event: NSEvent) {
        guard !stopped else { return }
        _ = interactiveBalls?.mouseUp(at: event.location(in: self))
    }

    override func rightMouseDown(with event: NSEvent) {
        guard !stopped else { return }
        clicks += 1
        pile?.clear()
    }

    func apply(_ settings: SnowSettings) {
        guard !stopped else { return }
        targetFlakes = min(settings.flakes, settings.saveBattery ? 140 : 950)
        windBias = settings.wind
        dockScene?.root.isHidden = !settings.dockScene
        dockScene?.setBuddiesVisible(settings.buddies)
        dockScene?.setTrees(enabled: settings.treeEnabled, placement: settings.treePlacement)
        dockScene?.setDriftDepth(settings.driftDepth)
        if appliedDriftDepth != settings.driftDepth {
            setPileDepth(settings.driftDepth)
            plow?.setPile(pile)
        }
        syncDockGeometry()
        garland?.root.isHidden = !settings.garlands
        garland?.setPreset(settings.garlandPreset)
        garland?.setTwinkle(settings.garlandTwinkle)
        windowOverlay?.setEnabled(settings.windowTopSnow || settings.windowGarlands,
                                  snow: settings.windowTopSnow,
                                  garlands: settings.windowGarlands)
        windowOverlay?.setPreset(settings.garlandPreset)
        windowOverlay?.setTwinkle(settings.garlandTwinkle)
        interactiveBalls?.setEnabled(settings.interactiveSnowballs)
        reindeerTeam?.setEnabled(settings.flyingSleigh)
        reindeerTeam?.setInterval(settings.reindeerInterval)
        reindeerTeam?.setSanta(settings.santaWithReindeer)
        snowmen?.setEnabled(settings.snowmen && settings.snowballFight)
        cannon?.setEnabled(settings.snowmen && settings.snowballFight)
        plow?.setEnabled(settings.snowplow)
        plow?.setStyle(settings.plowStyle)
        plow?.setSpeedScale(settings.plowSpeed)
        buddies?.setEnabled(settings.buddies)
        buddies?.apply(counts: settings.buddyCounts)
        for flake in flakes { reset(flake) }
        while flakes.count > targetFlakes { flakes.removeLast().node.removeFromParent() }
        while flakes.count < targetFlakes { spawn() }
    }

    /// Compatibility wrapper for the original two-parameter business method.
    func configure(count: Int?, wind: CGFloat?) {
        var patch: [String: Any] = [:]
        if let count { patch["flakes"] = count }
        if let wind { patch["wind"] = Double(wind) }
        _ = SnowSettings.shared.apply(patch)
    }

    func snapshot() -> [String: Any] {
        ["frames": frames, "clicks": clicks, "landed": landed, "flakes": flakes.count,
         "snowMass": pile?.heights.reduce(0, +) ?? 0,
         "dockGap": pile?.dockGapZone.map { [$0.minX, $0.maxX, $0.maxH] } ?? [],
         "size": [size.width, size.height], "wind": windBias, "stopped": stopped,
         "backdrop": backdrop != nil, "wallpaper": wallpaperMode,
         "dock": dockScene?.snapshot() ?? [:] ,
         "garland": garland?.snapshot() ?? [:],
         "reindeerTeam": reindeerTeam?.snapshot() ?? [:],
         "gifts": gifts?.snapshot() ?? [:],
         "snowmen": snowmen?.snapshot() ?? [:],
         "plow": plow?.snapshot() ?? [:],
         "cannon": cannon?.snapshot() ?? [:],
         "buddies": buddies?.snapshot() ?? [:],
         "windowOverlay": windowOverlay?.snapshot() ?? [:],
         "interactiveBalls": interactiveBalls?.snapshot() ?? [:],
         "settings": SnowSettings.shared.snapshot()]
    }

    /// Deterministic hooks used by the acceptance harness and the Panel's
    /// debug affordances; they only start the same autonomous animations.
    func trigger(_ effect: String) {
        switch effect {
        case "plow": plow?.trigger()
        case "cannon":
            if let target = snowmen?.targetPoints().first {
                cannon?.trigger(at: target)
            } else {
                cannon?.trigger()
            }
        case "snowfight": snowmen?.triggerToss()
        case "reindeer": reindeerTeam?.trigger()
        default: break
        }
    }

    func stop() {
        stopped = true
        if mouseCapturing {
            _ = SnowRuntime.postMainSceneHostCall(
                action: "window.clickThrough", payload: ["enabled": true]
            )
            mouseCapturing = false
        }
        isPaused = true
        if let settingsListener {
            SnowSettings.shared.removeListener(settingsListener)
            self.settingsListener = nil
        }
        removeAllActions()
        for flake in flakes { flake.node.removeAllActions(); flake.node.removeFromParent() }
        flakes.removeAll()
        pile?.remove(); pile = nil
        dockScene?.remove(); dockScene = nil
        garland?.remove(); garland = nil
        reindeerTeam?.remove(); reindeerTeam = nil
        snowmen?.remove(); snowmen = nil
        plow?.remove(); plow = nil
        cannon?.remove(); cannon = nil
        buddies?.remove(); buddies = nil
        windowOverlay?.remove(); windowOverlay = nil
        interactiveBalls?.remove(); interactiveBalls = nil
        gifts?.remove(); gifts = nil
        backdrop?.remove(); backdrop = nil
        world.removeAllActions(); world.removeAllChildren(); world.removeFromParent()
        removeAllChildren()
        settingsButton = nil
        softTexture = nil; crystalTexture = nil
    }
}
