// Swift adapter for the runtime-neutral OTools native view ABI.
// No @main/NSApplication.run/NSWindow/NSStatusItem or global input hooks.
import AppKit
import Foundation
import SpriteKit

public typealias NativeHostCall = @convention(c) (UInt, UnsafePointer<UInt8>?, Int) -> UInt64

private final class HostCallBridge {
    static let shared = HostCallBridge()
    private let lock = NSLock()
    private var callback: NativeHostCall?

    func install(_ callback: NativeHostCall?) {
        lock.lock(); self.callback = callback; lock.unlock()
    }

    func call(handle: UInt, pointer: UnsafePointer<UInt8>, length: Int) -> UInt64 {
        lock.lock(); let callback = self.callback; lock.unlock()
        guard let callback else { return 0 }
        return callback(handle, pointer, length)
    }
}

@_cdecl("otools_plugin_native_view_set_host_call_v1")
public func setNativeHostCall(_ callback: NativeHostCall?) {
    HostCallBridge.shared.install(callback)
}

/// Generic request/response correlation for host capabilities that answer
/// asynchronously (file picker, window list). The host echoes requestId in
/// `view_event`; no plugin state is shared with other views or generations.
private final class PendingHostCalls {
    static let shared = PendingHostCalls()
    private let lock = NSLock()
    private var handlers: [UInt64: ([String: Any]) -> Void] = [:]

    func install(_ id: UInt64, _ handler: @escaping ([String: Any]) -> Void) {
        guard id != 0 else { return }
        lock.lock(); handlers[id] = handler; lock.unlock()
    }

    func take(_ id: UInt64) -> (([String: Any]) -> Void)? {
        lock.lock(); defer { lock.unlock() }
        return handlers.removeValue(forKey: id)
    }

    func clear() {
        lock.lock(); handlers.removeAll(); lock.unlock()
    }
}

private enum ThreadDiagnostics {
    private static let lock = NSLock()
    private static var violations: UInt64 = 0
    static func allowViewCallback() -> Bool {
        if Thread.isMainThread { return true }
        lock.lock(); violations += 1; lock.unlock()
        return false
    }
    static func count() -> UInt64 {
        lock.lock(); defer { lock.unlock() }
        return violations
    }
}

final class WeakView {
    weak var value: NSView?
    init(_ value: NSView) { self.value = value }
}
final class WeakScene {
    weak var value: OToolsSnowScene?
    init(_ value: OToolsSnowScene) { self.value = value }
}

/// Menu-bar entry for the desktop wallpaper. The scene itself is click-through,
/// so settings and teardown need a low-interruption AppKit surface. This is a
/// plugin-local status item, not a host settings panel or a global event tap.
@MainActor
final class SnowStatusController: NSObject {
    static let shared = SnowStatusController()
    private var item: NSStatusItem?

    func install() {
        guard item == nil else { return }
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = status.button {
            if let image = NSImage(systemSymbolName: "snowflake", accessibilityDescription: "SnowTale") {
                button.image = image
            } else {
                button.title = "❄"
            }
            button.target = self
            button.action = #selector(statusTapped)
        }
        let menu = NSMenu()
        let title = NSMenuItem(title: "SnowTale · 桌面飘雪", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        let settings = NSMenuItem(title: "⚙ 设置…", action: #selector(openSettings), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)
        let close = NSMenuItem(title: "关闭飘雪", action: #selector(closeSnow), keyEquivalent: "")
        close.target = self
        menu.addItem(close)
        status.menu = menu
        item = status
    }

    func remove() {
        guard let item else { return }
        NSStatusBar.system.removeStatusItem(item)
        self.item = nil
    }

    @objc private func statusTapped() {}

    @objc private func openSettings() {
        // The plugin's main surface is its own Panel page. The panel starts
        // the wallpaper native view through the generic openNative bridge.
        guard let url = URL(string: "otools://plugin/otools-live-wallpaper/panel") else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func closeSnow() {
        _ = SnowRuntime.postMainSceneHostCall(action: "window.close", payload: [:])
    }
}

@MainActor enum SnowRuntime {
    static var views: [UInt: NSView] = [:]
    static var retiredViews: [WeakView] = []
    static var retiredScenes: [WeakScene] = []
    static var created: UInt64 = 0
    static var destroyed: UInt64 = 0
    static var layouts: UInt64 = 0
    static var lastLayout: [Double] = []
    static var hostCallRequests: UInt64 = 0
    static var hostCallResults: UInt64 = 0
    static var lastHostCallResult: [String: Any] = [:]
    /// Host-provided Dock geometry (logical pixels, top-left origin), refreshed
    /// via the `dock.rect` host call. Nil until the host answers or on old hosts.
    static var hostDockRect: CGRect?

    static func create(id: String, options: [String: Any]) -> UInt {
        guard id == "snow-scene" || id == "snow-settings", views.count < 8 else { return 0 }
        let width = (options["width"] as? NSNumber)?.doubleValue ?? 320
        let height = (options["height"] as? NSNumber)?.doubleValue ?? 240
        guard width.isFinite, height.isFinite, (1...16_384).contains(width), (1...16_384).contains(height) else { return 0 }
        let size = CGSize(width: width, height: height)
        let view: NSView
        if id == "snow-settings" {
            view = SnowSettingsView(frame: CGRect(origin: .zero, size: size))
        } else {
            let wallpaper = (options["windowType"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased() == "wallpaper"
            let sprite = SKView(frame: CGRect(origin: .zero, size: size))
            sprite.allowsTransparency = true
            sprite.preferredFramesPerSecond = wallpaper ? 60 : 30
            sprite.ignoresSiblingOrder = true
            let scene = OToolsSnowScene(size: size)
            scene.scaleMode = .resizeFill
            scene.wallpaperMode = wallpaper
            sprite.presentScene(scene)
            view = sprite
            if wallpaper { SnowStatusController.shared.install() }
        }
        let pointer = Unmanaged.passRetained(view).toOpaque()
        let handle = UInt(bitPattern: pointer)
        views[handle] = view
        created += 1
        return handle
    }

    static func layout(handle: UInt, width: UInt32, height: UInt32, scale: Double) {
        guard let view = views[handle], width > 0, height > 0, width <= 16_384, height <= 16_384,
              scale.isFinite, scale > 0 else { return }
        let size = CGSize(width: Int(width), height: Int(height))
        view.frame = CGRect(origin: .zero, size: size)
        (view as? SKView)?.scene?.size = size
        view.needsLayout = true
        layouts += 1
        lastLayout = [Double(width), Double(height), scale]
    }

    static func destroy(handle: UInt) {
        // Never dereference a caller-provided handle until ownership is checked.
        guard let view = views.removeValue(forKey: handle) else { return }
        var wasWallpaper = false
        if let settings = view as? SnowSettingsView { settings.detach() }
        if let sprite = view as? SKView {
            sprite.isPaused = true
            if let scene = sprite.scene as? OToolsSnowScene {
                wasWallpaper = scene.wallpaperMode
                retiredScenes.append(WeakScene(scene))
                scene.stop()
            }
            sprite.presentScene(nil)
        }
        view.removeFromSuperview()
        if wasWallpaper, firstSceneView() == nil {
            SnowStatusController.shared.remove()
        }
        retiredViews.append(WeakView(view))
        if retiredViews.count > 256 { retiredViews.removeAll { $0.value == nil } }
        if retiredScenes.count > 256 { retiredScenes.removeAll { $0.value == nil } }
        Unmanaged<NSView>.fromOpaque(UnsafeRawPointer(bitPattern: handle)!).release()
        destroyed += 1
    }

    static func handle(for view: NSView) -> UInt? {
        views.first(where: { $0.value === view })?.key
    }

    static func firstSceneView() -> SKView? {
        views.values.compactMap { $0 as? SKView }.first
    }

    static func firstSettingsView() -> SnowSettingsView? {
        views.values.compactMap { $0 as? SnowSettingsView }.first
    }

    static func postHostCall(from view: NSView, action: String, payload: [String: Any]) -> UInt64 {
        guard let handle = handle(for: view),
              let data = try? JSONSerialization.data(withJSONObject: [
                  "action": action, "payload": payload
              ], options: [.sortedKeys]) else { return 0 }
        hostCallRequests += 1
        return data.withUnsafeBytes { raw in
            guard let pointer = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
            return HostCallBridge.shared.call(handle: handle, pointer: pointer, length: data.count)
        }
    }

    static func postHostCall(from scene: SKScene, action: String, payload: [String: Any]) -> UInt64 {
        guard let view = scene.view else { return 0 }
        return postHostCall(from: view, action: action, payload: payload)
    }

    static func postMainSceneHostCall(action: String, payload: [String: Any]) -> UInt64 {
        guard let view = firstSceneView() else { return 0 }
        return postHostCall(from: view, action: action, payload: payload)
    }

    /// Posts a view-scoped host call and routes its later `view_event` result
    /// to `completion`. Callers must not assume the callback is synchronous.
    static func requestHostData(action: String, payload: [String: Any],
                                completion: @escaping ([String: Any]) -> Void) -> UInt64 {
        let id = postMainSceneHostCall(action: action, payload: payload)
        PendingHostCalls.shared.install(id, completion)
        return id
    }

    /// The scene button opens the plugin's own settings view. If that window is
    /// already alive, only re-show it instead of replacing the live NSView.
    static func requestSettings(from scene: SKScene) -> UInt64 {
        guard let view = scene.view else { return 0 }
        return requestSettings(from: view)
    }

    static func requestSettings(from view: NSView) -> UInt64 {
        if let settings = firstSettingsView() {
            return postHostCall(from: settings, action: "window.show", payload: [:])
        }
        return postHostCall(from: view, action: "nativeView.open", payload: [
            "viewId": "snow-settings",
            "windowId": "settings",
            "title": "SnowTale · 设置",
            "width": 420,
            "height": 640,
            "transparent": false,
            "decorations": true,
            "shadow": true,
            "resizable": true,
            "windowType": "workspace",
            "clickThrough": false,
        ])
    }

    static func requestClose(from view: NSView) -> UInt64 {
        postHostCall(from: view, action: "window.close", payload: [:])
    }

    static func requestSettingsFromFirstView() -> UInt64 {
        guard let view = firstSceneView() else { return 0 }
        return requestSettings(from: view)
    }

    static func requestHostSettingsFromFirstView() -> UInt64 {
        guard let view = firstSceneView() else { return 0 }
        return postHostCall(from: view, action: "plugin.openSettings", payload: [:])
    }

    static func requestWindowInfoFromFirstView() -> UInt64 {
        guard let view = firstSceneView() else { return 0 }
        return postHostCall(from: view, action: "window.info", payload: [
            "owner": "ignored", "windowId": "ignored"
        ])
    }

    static func triggerFromFirstScene(_ effect: String) -> Bool {
        guard let scene = firstSceneView()?.scene as? OToolsSnowScene else { return false }
        scene.trigger(effect)
        return true
    }

    static func requestResizeFromFirstView(width: Double, height: Double) -> UInt64 {
        guard let view = firstSceneView() else { return 0 }
        return postHostCall(from: view, action: "window.resize", payload: [
            "owner": "ignored", "windowId": "ignored", "width": width, "height": height
        ])
    }

    static func recordHostCallResult(handle: UInt, result: [String: Any]) {
        guard views[handle] != nil else { return }
        hostCallResults += 1
        lastHostCallResult = result
    }

    static var moduleToken: String {
        String(reflecting: SnowSettings.self)
            .split(separator: ".")
            .dropLast()
            .joined(separator: ".")
    }

    static func stats() -> [String: Any] {
        let scene = firstSceneView()?.scene as? OToolsSnowScene
        return ["live": views.count, "created": created, "destroyed": destroyed, "layouts": layouts, "offMain": ThreadDiagnostics.count(),
                "lastLayout": lastLayout, "retainedClosedViews": retiredViews.filter { $0.value != nil }.count,
                "retainedClosedScenes": retiredScenes.filter { $0.value != nil }.count,
                "hostCallRequests": hostCallRequests, "hostCallResults": hostCallResults,
                "lastHostCallResult": lastHostCallResult,
                "settingsOpen": firstSettingsView() != nil,
                "settings": SnowSettings.shared.snapshot(),
                "music": SnowMusic.shared.snapshot(),
                "impactSfx": SnowImpactAudio.shared.snapshot(),
                "scene": scene?.snapshot() ?? [:], "module": moduleToken,
                "hotReplacement": "versioned-classes"]
    }
}

/// Applies one validated patch to both the scene store and the host window.
/// Window actions are always posted from the main scene view handle so the
/// host scopes them to the main window, never to the settings window.
@MainActor
enum SnowControlBridge {
    static func apply(_ patch: [String: Any]) -> SnowApplyResult {
        switch SnowSettings.shared.apply(patch) {
        case .failure(let error):
            return .failure(error)
        case .success(let result):
            applyWindowSettings(changed: result.changed)
            return .success(result)
        }
    }

    static func applyWindowSettings(changed: Set<String>) {
        let settings = SnowSettings.shared
        if changed.contains("alpha") {
            _ = SnowRuntime.postMainSceneHostCall(action: "window.alpha", payload: ["alpha": settings.alpha])
        }
        if changed.contains("clickThrough") {
            _ = SnowRuntime.postMainSceneHostCall(action: "window.clickThrough",
                                                   payload: ["enabled": settings.clickThrough])
        }
        if changed.contains("alwaysOnTop") {
            _ = SnowRuntime.postMainSceneHostCall(action: "window.alwaysOnTop",
                                                   payload: ["enabled": settings.alwaysOnTop])
        }
        if changed.contains("follow") {
            _ = SnowRuntime.postMainSceneHostCall(action: "window.follow", payload: [
                "target": settings.follow.rawValue, "enabled": settings.follow != .none
            ])
        }
        if changed.contains("spaceBehavior") {
            _ = SnowRuntime.postMainSceneHostCall(action: "window.spaceBehavior",
                                                   payload: ["mode": settings.spaceBehavior.rawValue])
        }
    }

    static func statusText() -> String {
        let result = SnowRuntime.lastHostCallResult
        guard !result.isEmpty else { return "设置会立即应用到场景与宿主窗口。" }
        if result["ok"] as? Bool == true {
            return "已同步宿主 · 最近请求完成"
        }
        let error = result["error"] as? String ?? "unknown"
        return "宿主拒绝最近请求：\(error)"
    }
}

private func main<T>(_ body: @MainActor () -> T) -> T {
    if Thread.isMainThread { return MainActor.assumeIsolated { body() } }
    return DispatchQueue.main.sync { MainActor.assumeIsolated { body() } }
}

private func bytes(_ pointer: UnsafePointer<UInt8>?, _ count: Int) -> Data? {
    guard let pointer, count >= 0, count <= 1_048_576 else { return nil }
    return Data(bytes: pointer, count: count)
}

@_cdecl("otools_snowtale_create_view")
public func createView(_ id: UnsafePointer<UInt8>?, _ idLength: Int,
                _ options: UnsafePointer<UInt8>?, _ optionsLength: Int) -> UInt {
    guard ThreadDiagnostics.allowViewCallback(), let name = bytes(id, idLength),
          let id = String(data: name, encoding: .utf8), let data = bytes(options, optionsLength),
          let config = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return 0 }
    return MainActor.assumeIsolated { SnowRuntime.create(id: id, options: config) }
}

@_cdecl("otools_snowtale_destroy_view")
public func destroyView(_ handle: UInt) {
    guard ThreadDiagnostics.allowViewCallback() else { return }
    MainActor.assumeIsolated { SnowRuntime.destroy(handle: handle) }
}

@_cdecl("otools_snowtale_layout_view")
public func layoutView(_ handle: UInt, _ width: UInt32, _ height: UInt32, _ scale: Double) {
    guard ThreadDiagnostics.allowViewCallback() else { return }
    MainActor.assumeIsolated { SnowRuntime.layout(handle: handle, width: width, height: height, scale: scale) }
}

@_cdecl("otools_snowtale_view_event")
public func viewEvent(_ handle: UInt, _ pointer: UnsafePointer<UInt8>?, _ length: Int) {
    guard ThreadDiagnostics.allowViewCallback(), let data = bytes(pointer, length),
          let value = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          value["type"] as? String == "hostCallResult" else { return }
    let requestId = (value["requestId"] as? NSNumber)?.uint64Value ?? 0
    if let handler = PendingHostCalls.shared.take(requestId) {
        main { handler(value) }
    }
    MainActor.assumeIsolated { SnowRuntime.recordHostCallResult(handle: handle, result: value) }
}

// A C-imported struct fixes padding/function pointer layout for Rust/Swift parity.
// This table, like the provider image itself, lives until process exit.
private let nativeViewTable: UnsafeMutablePointer<OtoolsPluginNativeViewApiV1> = {
    let table = UnsafeMutablePointer<OtoolsPluginNativeViewApiV1>.allocate(capacity: 1)
    table.initialize(to: OtoolsPluginNativeViewApiV1(version: 1, create_view: createView,
        destroy_view: destroyView, layout_view: layoutView, view_event: viewEvent))
    return table
}()

@_cdecl("otools_plugin_native_view_api_v1")
public func nativeViewAPI() -> UnsafePointer<OtoolsPluginNativeViewApiV1>? {
    UnsafePointer(nativeViewTable)
}

private func bridgeResult(_ result: SnowApplyResult) -> [String: Any] {
    switch result {
    case .success(let data): return ["ok": true, "data": data.snapshot]
    case .failure(let error): return ["ok": false, "error": error]
    }
}

private func dispatch(_ request: [String: Any]) -> [String: Any] {
    let method = request["method"] as? String ?? ""
    let payload = request["payload"] as? [String: Any] ?? [:]
    switch method {
    case "ping": return ["ok": true, "data": "pong"]
    case "stats": return ["ok": true, "data": main { SnowRuntime.stats() }]
    case "configure":
        return bridgeResult(main { SnowControlBridge.apply(payload) })
    case "settings":
        return ["ok": true, "data": main { SnowSettings.shared.snapshot() }]
    case "resetSettings":
        return ["ok": true, "data": main { SnowSettings.shared.reset() }]
    case "music":
        return ["ok": true, "data": main { () -> [String: Any] in
            SnowMusic.shared.configure(pluginDir: request["pluginDir"] as? String)
            return SnowMusic.shared.snapshot()
        }]
    case "musicAction":
        return main { () -> [String: Any] in
            SnowMusic.shared.configure(pluginDir: request["pluginDir"] as? String)
            if payload["action"] as? String == "addLocal" {
                return SnowMusic.shared.addLocal(paths: (payload["paths"] as? [String]) ?? [])
            }
            return SnowMusic.shared.action(payload)
        }
    case "setLocalPaths":
        // The Panel owns persistence and file selection; the native provider
        // only receives the resulting paths to build in-memory tracks.
        return ["ok": true, "data": main { () -> [String: Any] in
            SnowMusic.shared.configure(pluginDir: request["pluginDir"] as? String)
            SnowMusic.shared.setLocalPaths((payload["paths"] as? [String]) ?? [])
            return SnowMusic.shared.snapshot()
        }]
    case "openSettings":
        return ["ok": true, "data": ["requestId": main { SnowRuntime.requestSettingsFromFirstView() }]]
    case "openHostSettings":
        return ["ok": true, "data": ["requestId": main { SnowRuntime.requestHostSettingsFromFirstView() }]]
    case "closeSettings":
        return ["ok": true, "data": ["requestId": main {
            SnowRuntime.firstSettingsView().map { SnowRuntime.requestClose(from: $0) } ?? 0
        }]]
    case "windowInfo":
        return ["ok": true, "data": ["requestId": main { SnowRuntime.requestWindowInfoFromFirstView() }]]
    case "windowAction":
        let allowed = [
            "window.alpha", "window.alwaysOnTop", "window.clickThrough",
            "window.spaceBehavior", "window.follow", "window.info", "window.show",
        ]
        guard let action = payload["action"] as? String, allowed.contains(action) else {
            return ["ok": false, "error": "invalidWindowAction"]
        }
        let args = payload["payload"] as? [String: Any] ?? [:]
        return ["ok": true, "data": ["requestId": main {
            SnowRuntime.postMainSceneHostCall(action: action, payload: args)
        }]]
    case "trigger":
        guard let effect = payload["effect"] as? String else {
            return ["ok": false, "error": "invalidEffect"]
        }
        return ["ok": true, "data": ["triggered": main {
            SnowRuntime.triggerFromFirstScene(effect)
        }]]
    case "hostResize":
        guard let width = (payload["width"] as? NSNumber)?.doubleValue,
              let height = (payload["height"] as? NSNumber)?.doubleValue,
              width.isFinite, height.isFinite, (1...16_384).contains(width), (1...16_384).contains(height) else {
            return ["ok": false, "error": "invalidSize"]
        }
        return ["ok": true, "data": ["requestId": main {
            SnowRuntime.requestResizeFromFirstView(width: width, height: height)
        }]]
    case "__otools_deep_link__":
        // The preview does not claim acceptance for business routes it cannot apply.
        guard payload["action"] as? String == "open",
              payload["route"] == nil || payload["route"] is NSNull else {
            return ["ok": false, "error": "nativeDeepLinkRouteUnsupported"]
        }
        return ["ok": true, "data": ["accepted": true]]
    case "__otools_shutdown__":
        // The host closes every view before shutdown. Each build has a unique
        // Swift module name, so a fresh generation can register its own classes
        // while this image stays resident. Stop only this image's background
        // work; never touch another generation's state.
        PendingHostCalls.shared.clear()
        main { SnowRuntime.hostDockRect = nil }
        let state = main { () -> [String: Any] in
            guard SnowRuntime.views.isEmpty else {
                return ["stopped": false, "live": SnowRuntime.views.count,
                        "module": SnowRuntime.moduleToken]
            }
            SnowStatusController.shared.remove()
            _ = SnowMusic.shared.action(["action": "stop"])
            SnowImpactAudio.shared.shutdown()
            return ["stopped": true, "live": 0, "module": SnowRuntime.moduleToken]
        }
        guard (state["stopped"] as? Bool) == true else {
            return ["ok": false, "error": "nativeViewLiveViews", "data": state]
        }
        return ["ok": true, "data": state]
    default: return ["ok": false, "error": "unknownMethod"]
    }
}

@_cdecl("otools_plugin_invoke")
public func pluginInvoke(_ input: UnsafePointer<UInt8>?, _ length: Int,
                  _ outputLength: UnsafeMutablePointer<Int>?) -> UnsafeMutablePointer<UInt8>? {
    guard let outputLength else { return nil }
    outputLength.pointee = 0
    return autoreleasepool {
        let response: [String: Any]
        if let data = bytes(input, length),
           let value = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            response = dispatch(value)
        } else {
            response = ["ok": false, "error": "invalidRequest"]
        }
        guard let encoded = try? JSONSerialization.data(withJSONObject: response, options: [.sortedKeys]) else { return nil }
        let pointer = UnsafeMutablePointer<UInt8>.allocate(capacity: encoded.count)
        encoded.copyBytes(to: pointer, count: encoded.count)
        outputLength.pointee = encoded.count
        return pointer
    }
}

@_cdecl("otools_plugin_free")
public func pluginFree(_ pointer: UnsafeMutablePointer<UInt8>?, _ length: Int) {
    pointer?.deallocate()
}
