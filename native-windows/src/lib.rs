//! Windows provider for the OTools native view ABI v1.
//!
//! Renders a software-alpha snowfall overlay into a 32bpp DIB and presents it
//! with UpdateLayeredWindow. The host owns window policy (topmost/click-through);
//! this module owns the view contents, the animation timer and the tray icon.

use serde_json::{json, Value};
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::{Mutex, OnceLock};
use std::time::Instant;

use windows_sys::Win32::Foundation::{COLORREF, HWND, LPARAM, POINT, SIZE, WPARAM};
use windows_sys::Win32::Media::Multimedia::mciSendStringW;
use windows_sys::Win32::Media::Audio::{PlaySoundW, SND_ASYNC, SND_MEMORY};
use windows_sys::Win32::System::LibraryLoader::{GetModuleFileNameW, GetModuleHandleExW, GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS};
use windows_sys::Win32::Graphics::Gdi::{
    CreateCompatibleDC, CreateDIBSection, DeleteDC, DeleteObject, SelectObject, BITMAPINFO,
    BITMAPINFOHEADER, BLENDFUNCTION, DIB_RGB_COLORS, HBITMAP, HDC,
};
use windows_sys::Win32::UI::Shell::{
    Shell_NotifyIconW, NOTIFYICONDATAW, NIF_MESSAGE, NIF_TIP, NIM_ADD, NIM_DELETE,
    SHAppBarMessage, APPBARDATA, ABM_GETTASKBARPOS, ABE_BOTTOM,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    AppendMenuW, CreatePopupMenu, CreateWindowExW, DefWindowProcW, DestroyWindow,
    RegisterClassExW, SetForegroundWindow, SetWindowLongPtrW,
    ShowWindow, TrackPopupMenu, UpdateLayeredWindow, WNDCLASSEXW, GWLP_USERDATA,
    MF_STRING, SW_SHOW, TPM_RIGHTBUTTON, ULW_ALPHA, GetWindowLongPtrW, GetCursorPos, GWL_EXSTYLE, WM_LBUTTONDOWN, WM_LBUTTONUP, WM_MOUSEMOVE,
    WM_CLOSE, WM_COMMAND, WM_DESTROY, WM_RBUTTONUP, WM_TIMER, WM_USER, WS_EX_LAYERED, IsWindow, SW_HIDE,
    WS_EX_NOACTIVATE, WS_EX_TRANSPARENT, WS_POPUP,
};

pub type ViewHandle = usize;
pub type CreateViewFn = unsafe extern "C" fn(*const u8, usize, *const u8, usize) -> ViewHandle;
pub type DestroyViewFn = unsafe extern "C" fn(ViewHandle);
pub type LayoutViewFn = unsafe extern "C" fn(ViewHandle, u32, u32, f64);
pub type ViewEventFn = unsafe extern "C" fn(ViewHandle, *const u8, usize);
pub type HostCallFn = unsafe extern "C" fn(ViewHandle, *const u8, usize) -> u64;

#[repr(C)]
pub struct OtoolsPluginNativeViewApiV1 {
    pub version: u32,
    pub create_view: Option<CreateViewFn>,
    pub destroy_view: Option<DestroyViewFn>,
    pub layout_view: Option<LayoutViewFn>,
    pub view_event: Option<ViewEventFn>,
}

/// Native-plugin exports required by the host in addition to the native-view
/// ABI. The WebView settings page calls a small method set through this entry.
#[no_mangle]
pub extern "C" fn otools_plugin_invoke(input: *const u8, len: usize, out_len: *mut usize) -> *mut u8 {
    let response = std::panic::catch_unwind(|| {
        if out_len.is_null() {
            return Vec::new();
        }
        let request: Value = if input.is_null() || len == 0 {
            json!({})
        } else {
            serde_json::from_slice(unsafe { std::slice::from_raw_parts(input, len) }).unwrap_or(json!({}))
        };
        let method = request.get("method").and_then(Value::as_str).unwrap_or("");
        let value = match method {
            "ping" | "__otools_shutdown__" | "__otools_probe__" => json!({"ok": true, "data": "pong"}),
            "stats" => json!({"ok": true, "data": {}}),
            "settings" => json!({"ok": true, "data": settings_snapshot()}),
            "configure" => {
                let patch = request.get("payload").cloned().unwrap_or(json!({}));
                match settings_apply(&patch) {
                    Ok(snapshot) => json!({"ok": true, "data": snapshot}),
                    Err(error) => json!({"ok": false, "error": error}),
                }
            }
            "resetSettings" => json!({"ok": true, "data": settings_reset()}),
            "trigger" | "setLocalPaths" | "musicAction" | "openSettings" => json!({"ok": true, "data": {}}),
            "music" => json!({"ok": true, "data": {"tracks": [], "playing": false}}),
            _ => json!({"ok": false, "error": "unknownMethod"}),
        };
        serde_json::to_vec(&value).unwrap_or_default()
    })
    .unwrap_or_else(|_| br#"{"ok":false,"error":"panic"}"#.to_vec());

    if response.is_empty() {
        return std::ptr::null_mut();
    }
    let layout = std::alloc::Layout::from_size_align(response.len(), 1).expect("valid layout");
    let pointer = unsafe { std::alloc::alloc(layout) };
    if pointer.is_null() {
        return std::ptr::null_mut();
    }
    unsafe {
        std::ptr::copy_nonoverlapping(response.as_ptr(), pointer, response.len());
        *out_len = response.len();
    }
    pointer
}

#[no_mangle]
pub extern "C" fn otools_plugin_free(pointer: *mut u8, len: usize) {
    if pointer.is_null() || len == 0 {
        return;
    }
    if let Ok(layout) = std::alloc::Layout::from_size_align(len, 1) {
        unsafe { std::alloc::dealloc(pointer, layout) };
    }
}
#[no_mangle]
pub extern "C" fn otools_plugin_native_view_api_v1() -> *const OtoolsPluginNativeViewApiV1 {
    static API: OtoolsPluginNativeViewApiV1 = OtoolsPluginNativeViewApiV1 {
        version: 1,
        create_view: Some(create_view),
        destroy_view: Some(destroy_view),
        layout_view: Some(layout_view),
        view_event: Some(view_event),
    };
    &API
}

static HOST_CALL: OnceLock<Mutex<Option<HostCallFn>>> = OnceLock::new();

#[no_mangle]
pub extern "C" fn otools_plugin_native_view_set_host_call_v1(callback: Option<HostCallFn>) {
    let slot = HOST_CALL.get_or_init(|| Mutex::new(None));
    if let Ok(mut guard) = slot.lock() {
        *guard = callback;
    }
}

fn post_host_call(handle: ViewHandle, action: &str, payload: Value) -> u64 {
    let callback = HOST_CALL
        .get()
        .and_then(|slot| slot.lock().ok())
        .and_then(|guard| *guard);
    let Some(callback) = callback else { return 0 };
    let bytes = serde_json::to_vec(&json!({ "action": action, "payload": payload })).unwrap_or_default();
    unsafe { callback(handle, bytes.as_ptr(), bytes.len()) }
}

#[derive(Clone, Copy)]
struct Gift {
    x: f32,
    y: f32,
    vy: f32,
    color: (u8, u8, u8, u8),
}

#[derive(Clone, Copy)]
struct Ball {
    x: f32,
    y: f32,
    vx: f32,
    vy: f32,
    radius: f32,
    dragging: bool,
}

#[derive(Clone, Copy)]
struct TrackedWindow { rect: [f32; 4] }

#[derive(Clone, Copy)]
struct Flake {
    x: f32,
    y: f32,
    radius: f32,
    speed: f32,
    drift: f32,
    depth: f32,
    layer: u8, // 0=small soft, 1=mid soft, 2=large crystal (matches snowLayers)
}

struct ViewState {
    hwnd: usize,
    width: u32,
    height: u32,
    scale: f64,
    hdc: usize,
    dib: usize,
    bits: usize,
    flakes: Vec<Flake>,
    bank: Vec<f32>,
    dock: Option<[f32; 4]>,
    taskbar: Option<[f32; 4]>,
    taskbar_asked: bool,
    dock_bank: Vec<f32>,
    dock_request: u64,
    dock_asked: bool,
    time: f32,
    sleigh_x: f32,
    gifts: Vec<Gift>,
    gift_timer: f32,
    music_on: bool,
    music_index: usize,
    window_request: u64,
    window_asked: f32,
    tracked: Vec<TrackedWindow>,
    balls: Vec<Ball>,
    drag: Option<usize>,
    interactive: bool,
    last_mouse: Option<(f32, f32)>,
    last_impact: Instant,
    tray: bool,
    last_tick: Instant,
}

/// Query the taskbar rect directly via Win32 so snow placement never depends
/// on the host delivering `dock.rect`. Returns [x, y, width, height] in the
/// overlay's own top-left coordinates (the wallpaper window sits at 0,0).
fn query_taskbar_rect() -> Option<[f32; 4]> {
    unsafe {
        let mut data: APPBARDATA = std::mem::zeroed();
        data.cbSize = std::mem::size_of::<APPBARDATA>() as u32;
        if SHAppBarMessage(ABM_GETTASKBARPOS, &mut data) == 0 { return None; }
        if data.uEdge != ABE_BOTTOM { return None; }
        let rc = data.rc;
        let w = (rc.right - rc.left) as f32;
        let h = (rc.bottom - rc.top) as f32;
        if w <= 20.0 || h <= 6.0 { return None; }
        Some([rc.left as f32, rc.top as f32, w, h])
    }
}
// ---------------------------------------------------------------------------
// Settings store: defaults mirror macOS SnowSettings, patches are validated
// against the same ranges, and the whole snapshot is persisted as JSON next to
// the DLL so changes survive restarts (the panel only holds a transient copy).
// ---------------------------------------------------------------------------

fn settings_defaults() -> Value {
    json!({
        "flakes": 340, "wind": 0.0, "accumulation": true, "alpha": 1.0,
        "clickThrough": true, "alwaysOnTop": true, "follow": "none",
        "spaceBehavior": "desktop", "dockScene": true, "buddies": true,
        "garlands": true, "garlandPreset": 0, "flyingSleigh": true,
        "snowmen": true, "snowballFight": true, "snowplow": true,
        "windowTopSnow": false, "windowGarlands": false,
        "interactiveSnowballs": true, "impactSound": false,
        "flakeSize": 1.0, "driftDepth": 24, "buddyCounts": [1, 1, 1, 1, 1, 1],
        "treeEnabled": true, "treePlacement": 0, "plowStyle": 0,
        "plowSpeed": 1.0, "garlandTwinkle": 0.45, "reindeerInterval": 60,
        "santaWithReindeer": true, "saveBattery": false
    })
}

fn settings_path() -> PathBuf {
    // Keep the file next to the DLL so it travels with the installed plugin.
    unsafe {
        let mut buf = [0u16; 512];
        let n = GetModuleFileNameW(std::ptr::null_mut(), buf.as_mut_ptr(), buf.len() as u32);
        if n > 0 {
            let s = String::from_utf16_lossy(&buf[..n as usize]);
            if let Some(dir) = std::path::Path::new(&s).parent() {
                return dir.join("snowtale-settings.json");
            }
        }
    }
    std::env::temp_dir().join("snowtale-settings.json")
}

static SETTINGS: OnceLock<Mutex<Value>> = OnceLock::new();

fn settings() -> &'static Mutex<Value> {
    SETTINGS.get_or_init(|| {
        let mut merged = settings_defaults();
        if let Ok(text) = std::fs::read_to_string(settings_path()) {
            if let Ok(Value::Object(saved)) = serde_json::from_str::<Value>(&text) {
                if let Value::Object(base) = &mut merged {
                    for (k, v) in saved { if base.contains_key(&k) { base.insert(k, v); } }
                }
            }
        }
        Mutex::new(merged)
    })
}

fn settings_save(value: &Value) {
    if let Ok(text) = serde_json::to_string_pretty(value) {
        let _ = std::fs::write(settings_path(), text);
    }
}

fn settings_snapshot() -> Value {
    settings().lock().map(|g| g.clone()).unwrap_or_else(|_| settings_defaults())
}


fn validate_patch(patch: &Value) -> Result<Value, String> {
    let obj = patch.as_object().ok_or("invalidConfiguration")?;
    let allowed = settings_defaults();
    let allowed = allowed.as_object().ok_or("invalidConfiguration")?;
    for key in obj.keys() {
        if !allowed.contains_key(key) { return Err("invalidConfiguration".into()); }
    }
    let mut out = serde_json::Map::new();
    for (key, raw) in obj {
        let default = &allowed[key];
        let v = match (default, raw) {
            (Value::Bool(_), Value::Bool(b)) => json!(b),
            (Value::Number(_), Value::Number(n)) => {
                let f = n.as_f64().ok_or("invalidConfiguration")?;
                if !f.is_finite() { return Err("invalidConfiguration".into()); }
                json!(f)
            }
            (Value::String(_), Value::String(s)) => json!(s),
            (Value::Array(_), Value::Array(a)) => {
                if a.len() != 6 { return Err("invalidBuddyCounts".into()); }
                let mut sum = 0i64;
                for item in a {
                    let n = item.as_f64().ok_or("invalidBuddyCounts")?;
                    if !n.is_finite() || n.fract() != 0.0 || !(0.0..=3.0).contains(&n) {
                        return Err("invalidBuddyCounts".into());
                    }
                    sum += n as i64;
                }
                if sum > 14 { return Err("invalidBuddyCounts".into()); }
                json!(a.iter().map(|i| json!(i.as_f64().unwrap_or(0.0) as i64)).collect::<Vec<_>>())
            }
            _ => return Err("invalidConfiguration".into()),
        };
        out.insert(key.clone(), v);
    }
    // Range checks mirroring SnowSettings.apply.
    let range = |k: &str, lo: f64, hi: f64| -> Result<(), String> {
        if let Some(v) = out.get(k).and_then(Value::as_f64) {
            if v < lo || v > hi { return Err(format!("invalid{}", k)); }
        }
        Ok(())
    };
    range("flakes", 40.0, 950.0)?;
    range("wind", -1.0, 1.0)?;
    range("alpha", 0.05, 1.0)?;
    range("flakeSize", 0.55, 1.65)?;
    range("driftDepth", 10.0, 48.0)?;
    range("garlandPreset", 0.0, 3.0)?;
    range("treePlacement", 0.0, 2.0)?;
    range("plowStyle", 0.0, 3.0)?;
    range("plowSpeed", 0.5, 2.2)?;
    range("garlandTwinkle", 0.0, 1.0)?;
    range("reindeerInterval", 60.0, 1800.0)?;
    if let Some(Value::String(s)) = out.get("follow") {
        if !matches!(s.as_str(), "none" | "dock" | "frontmost") { return Err("invalidFollowTarget".into()); }
    }
    if let Some(Value::String(s)) = out.get("spaceBehavior") {
        if !matches!(s.as_str(), "desktop" | "all") { return Err("invalidSpaceBehavior".into()); }
    }
    Ok(Value::Object(out))
}

fn settings_apply(patch: &Value) -> Result<Value, String> {
    let validated = validate_patch(patch)?;
    let mut guard = settings().lock().map_err(|_| "settingsLockFailed".to_string())?;
    if let (Value::Object(base), Value::Object(next)) = (&mut *guard, &validated) {
        for (k, v) in next { base.insert(k.clone(), v.clone()); }
    }
    let snapshot = guard.clone();
    drop(guard);
    settings_save(&snapshot);
    Ok(snapshot)
}

fn settings_reset() -> Value {
    let defaults = settings_defaults();
    if let Ok(mut guard) = settings().lock() { *guard = defaults.clone(); }
    settings_save(&defaults);
    defaults
}
static VIEWS: OnceLock<Mutex<HashMap<ViewHandle, ViewState>>> = OnceLock::new();

fn views() -> &'static Mutex<HashMap<ViewHandle, ViewState>> {
    VIEWS.get_or_init(|| Mutex::new(HashMap::new()))
}

const TRAY_MESSAGE: u32 = WM_USER + 7;
const TRAY_SETTINGS: u16 = 1;
const TRAY_CLOSE: u16 = 2;
const TRAY_MUSIC: u16 = 3;
const TRAY_INTERACTIVE: u16 = 4;

unsafe extern "system" fn wnd_proc(hwnd: HWND, msg: u32, wparam: WPARAM, lparam: LPARAM) -> isize {
    match msg {
        WM_TIMER => {
            let handle = hwnd as ViewHandle;
            let ask = views().lock().ok().and_then(|map| map.get(&handle).map(|s| !s.dock_asked)).unwrap_or(false);
            if ask {
                let request = post_host_call(handle, "dock.rect", json!({}));
                if let Ok(mut map) = views().lock() {
                    if let Some(state) = map.get_mut(&handle) {
                        state.dock_asked = true;
                        state.dock_request = request;
                    }
                }
            }
            if let Ok(mut map) = views().lock() {
                if let Some(state) = map.get_mut(&handle) {
                    render(state);
                }
            }
            0
        }
        WM_DESTROY => 0,
        WM_CLOSE => {
            DestroyWindow(hwnd);
            0
        }
        WM_LBUTTONDOWN => {
            let x = (lparam as u32 & 0xffff) as i16 as f32;
            let y = ((lparam as u32 >> 16) & 0xffff) as i16 as f32;
            if let Ok(mut map) = views().lock() {
                if let Some(state) = map.get_mut(&(hwnd as ViewHandle)) {
                    if state.interactive {
                        let found = state.balls.iter().position(|ball| {
                            (ball.x - x).abs() < ball.radius + 10.0 && (ball.y - y).abs() < ball.radius + 10.0
                        });
                        let index = match found {
                            Some(index) => index,
                            None => {
                                state.balls.push(Ball { x, y, vx: 0.0, vy: 0.0, radius: 5.0, dragging: false });
                                state.balls.len() - 1
                            }
                        };
                        if let Some(ball) = state.balls.get_mut(index) {
                            ball.dragging = true;
                        }
                        state.drag = Some(index);
                        state.last_mouse = Some((x, y));
                    }
                }
            }
            0
        }
        WM_MOUSEMOVE => {
            let x = (lparam as u32 & 0xffff) as i16 as f32;
            let y = ((lparam as u32 >> 16) & 0xffff) as i16 as f32;
            if let Ok(mut map) = views().lock() {
                if let Some(state) = map.get_mut(&(hwnd as ViewHandle)) {
                    if let Some(index) = state.drag {
                        if let Some(ball) = state.balls.get_mut(index) {
                            ball.x = x;
                            ball.y = y;
                        }
                    }
                    state.last_mouse = Some((x, y));
                }
            }
            0
        }
        WM_LBUTTONUP => {
            if let Ok(mut map) = views().lock() {
                if let Some(state) = map.get_mut(&(hwnd as ViewHandle)) {
                    if let Some(index) = state.drag.take() {
                        if let Some(ball) = state.balls.get_mut(index) {
                            ball.dragging = false;
                            let delta = state.last_mouse.map(|(x, y)| (ball.x - x, ball.y - y)).unwrap_or((0.0, 0.0));
                            ball.vx = delta.0 * 9.0;
                            ball.vy = -70.0 + delta.1 * 4.0;
                        }
                    }
                }
            }
            0
        }        TRAY_MESSAGE if lparam as u32 == WM_RBUTTONUP || lparam as u32 == WM_LBUTTONUP => {
            let menu = CreatePopupMenu();
            if !menu.is_null() {
                AppendMenuW(menu, MF_STRING, TRAY_SETTINGS as usize, utf16("设置…").as_ptr());
                AppendMenuW(menu, MF_STRING, TRAY_MUSIC as usize, utf16("音乐 开/关").as_ptr());
                AppendMenuW(menu, MF_STRING, TRAY_INTERACTIVE as usize, utf16("互动模式 开/关").as_ptr());
                AppendMenuW(menu, MF_STRING, TRAY_CLOSE as usize, utf16("关闭飘雪").as_ptr());
                let mut point: POINT = std::mem::zeroed();
                windows_sys::Win32::UI::WindowsAndMessaging::GetCursorPos(&mut point);
                SetForegroundWindow(hwnd);
                TrackPopupMenu(menu, TPM_RIGHTBUTTON, point.x, point.y, 0, hwnd, std::ptr::null());
                windows_sys::Win32::UI::WindowsAndMessaging::DestroyMenu(menu);
            }
            0
        }
        WM_COMMAND => {
            let id = (wparam as usize & 0xffff) as u16;
            let handle = hwnd as ViewHandle;
            match id {
                TRAY_SETTINGS => {
                    post_host_call(handle, "plugin.openSettings", json!({}));
                }
                TRAY_INTERACTIVE => {
                    if let Ok(mut map) = views().lock() {
                        if let Some(state) = map.get_mut(&handle) {
                            state.interactive = !state.interactive;
                            let hwnd = state.hwnd as HWND;
                            let style = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
                            let next = if state.interactive {
                                style & !(WS_EX_TRANSPARENT as isize)
                            } else {
                                style | WS_EX_TRANSPARENT as isize
                            };
                            SetWindowLongPtrW(hwnd, GWL_EXSTYLE, next);
                        }
                    }
                }
                TRAY_MUSIC => {
                    if let Ok(mut map) = views().lock() {
                        if let Some(state) = map.get_mut(&handle) {
                            state.music_on = !state.music_on;
                            if state.music_on {
                                play_next_track(state.music_index);
                            } else {
                                stop_music();
                            }
                        }
                    }
                }
                TRAY_CLOSE => {
                    post_host_call(handle, "window.close", json!({}));
                }
                _ => {}
            }
            0
        }
        _ => DefWindowProcW(hwnd, msg, wparam, lparam),
    }
}

fn utf16(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(std::iter::once(0)).collect()
}

fn register_class() -> Result<(), String> {
    static REGISTERED: OnceLock<Result<(), String>> = OnceLock::new();
    REGISTERED
        .get_or_init(|| unsafe {
            let name = utf16("OToolsSnowTaleWin");
            let mut class: WNDCLASSEXW = std::mem::zeroed();
            class.cbSize = std::mem::size_of::<WNDCLASSEXW>() as u32;
            class.lpfnWndProc = Some(wnd_proc);
            class.hInstance = std::ptr::null_mut();
            class.lpszClassName = name.as_ptr();
            if RegisterClassExW(&class) == 0 {
                return Err("nativeViewClassRegisterFailed".into());
            }
            Ok(())
        })
        .clone()
}

fn create_dib(width: u32, height: u32) -> Result<(usize, usize, usize), String> {
    unsafe {
        let hdc = CreateCompatibleDC(std::ptr::null_mut());
        if hdc.is_null() {
            return Err("nativeViewDcFailed".into());
        }
        let mut info: BITMAPINFO = std::mem::zeroed();
        info.bmiHeader.biSize = std::mem::size_of::<BITMAPINFOHEADER>() as u32;
        info.bmiHeader.biWidth = width as i32;
        // Negative height gives a top-down DIB with (0,0) at the top-left.
        info.bmiHeader.biHeight = -(height as i32);
        info.bmiHeader.biPlanes = 1;
        info.bmiHeader.biBitCount = 32;
        info.bmiHeader.biCompression = 0;
        let mut bits: *mut std::ffi::c_void = std::ptr::null_mut();
        let dib = CreateDIBSection(hdc, &info, DIB_RGB_COLORS, &mut bits, std::ptr::null_mut(), 0);
        if dib.is_null() || bits.is_null() {
            DeleteDC(hdc);
            return Err("nativeViewDibFailed".into());
        }
        SelectObject(hdc, dib);
        Ok((hdc as usize, dib as usize, bits as usize))
    }
}

fn seed_flakes(count: usize, width: u32, height: u32) -> Vec<Flake> {
    // Three layers like upstream snowLayers: small/mid soft sprites and a
    // minority of large six-arm crystals that catch the light.
    (0..count)
        .map(|i| {
            let seed = (i as f32 * 37.17) % 1.0;
            let layer: u8 = (i % 9 / 3) as u8; // 0,1,2 evenly
            let (radius, speed, depth) = match layer {
                0 => (1.0 + ((i * 7) % 12) as f32 / 10.0, 24.0 + ((i * 13) % 17) as f32, 0.34 + ((i * 29) % 22) as f32 / 100.0),
                1 => (2.0 + ((i * 5) % 16) as f32 / 10.0, 44.0 + ((i * 11) % 27) as f32, 0.60 + ((i * 17) % 26) as f32 / 100.0),
                _ => (3.4 + ((i * 3) % 24) as f32 / 10.0, 75.0 + ((i * 19) % 41) as f32, 0.88 + ((i * 7) % 12) as f32 / 100.0),
            };
            Flake {
                x: seed * width as f32,
                y: ((i as f32 * 71.31) % height as f32),
                radius,
                speed,
                drift: -12.0 + ((i * 17) % 24) as f32,
                depth,
                layer,
            }
        })
        .collect()
}

/// Natural uneven drift, like upstream SnowPile.seedNaturalDrift(): the bank
/// starts as a soft wavy strip instead of a dead-flat line that takes ages to
/// grow. Deterministic so repeated runs look stable.
fn seed_bank(width: u32, depth: f32) -> Vec<f32> {
    (0..width.max(1) as usize)
        .map(|x| {
            let fx = x as f32;
            let wave = (fx / 130.0).sin() * 0.5 + (fx / 47.0).sin() * 0.3 + (fx / 19.0).sin() * 0.2;
            (12.0 + wave * 7.0).clamp(2.0, depth).max(3.0)
        })
        .collect()
}
// ---------------------------------------------------------------------------
// Premultiplied-alpha software raster core. The 32bpp top-down DIB is presented
// with UpdateLayeredWindow(ULW_ALPHA, AC_SRC_ALPHA), which expects RGB already
// multiplied by A. Every write keeps that invariant; source-over and additive
// blending reproduce SpriteKit's warm gradients and additive glows.
// ---------------------------------------------------------------------------

#[inline]
fn put_pixel(bits: &mut [u8], width: u32, x: i32, y: i32, pr: u8, pg: u8, pb: u8, a: u8) {
    if x < 0 || y < 0 || x >= width as i32 { return; }
    let idx = (y as usize * width as usize + x as usize) * 4;
    if idx + 3 >= bits.len() { return; }
    let sa = a as u32;
    let inv = 255 - sa;
    bits[idx]     = pb + ((bits[idx] as u32 * inv / 255) as u8);
    bits[idx + 1] = pg + ((bits[idx + 1] as u32 * inv / 255) as u8);
    bits[idx + 2] = pr + ((bits[idx + 2] as u32 * inv / 255) as u8);
    bits[idx + 3] = a  + ((bits[idx + 3] as u32 * inv / 255) as u8);
}

#[inline]
fn add_pixel(bits: &mut [u8], width: u32, x: i32, y: i32, pr: u8, pg: u8, pb: u8, a: u8) {
    if x < 0 || y < 0 || x >= width as i32 { return; }
    let idx = (y as usize * width as usize + x as usize) * 4;
    if idx + 3 >= bits.len() { return; }
    bits[idx]     = bits[idx].saturating_add(pb);
    bits[idx + 1] = bits[idx + 1].saturating_add(pg);
    bits[idx + 2] = bits[idx + 2].saturating_add(pr);
    bits[idx + 3] = bits[idx + 3].saturating_add(a);
}

fn blend_pixel(bits: &mut [u8], width: u32, x: i32, y: i32, color: (u8, u8, u8, u8)) {
    let a = color.3 as u32;
    if a == 0 { return; }
    let pr = (color.0 as u32 * a / 255) as u8;
    let pg = (color.1 as u32 * a / 255) as u8;
    let pb = (color.2 as u32 * a / 255) as u8;
    put_pixel(bits, width, x, y, pr, pg, pb, color.3);
}

fn blend_add(bits: &mut [u8], width: u32, x: i32, y: i32, color: (u8, u8, u8, u8)) {
    let a = color.3 as u32;
    if a == 0 { return; }
    let pr = (color.0 as u32 * a / 255) as u8;
    let pg = (color.1 as u32 * a / 255) as u8;
    let pb = (color.2 as u32 * a / 255) as u8;
    add_pixel(bits, width, x, y, pr, pg, pb, color.3);
}

// ---- precomputed gradient sprites: the SpriteKit SKTexture equivalent ----

struct Tex { w: u32, h: u32, data: Vec<u8> } // premultiplied BGRA

fn make_radial(size: u32, center: (f32, f32), radius: f32, stops: &[(f32, [f32; 4])]) -> Tex {
    let mut data = vec![0u8; size as usize * size as usize * 4];
    for y in 0..size {
        for x in 0..size {
            let dx = (x as f32 + 0.5) / size as f32 - center.0;
            let dy = (y as f32 + 0.5) / size as f32 - center.1;
            let d = (dx * dx + dy * dy).sqrt() / radius;
            let mut col = [0f32; 4];
            if d <= stops[0].0 {
                col = stops[0].1;
            } else {
                for i in 0..stops.len() - 1 {
                    let (p0, c0) = stops[i];
                    let (p1, c1) = stops[i + 1];
                    if d <= p1 {
                        let t = ((d - p0) / (p1 - p0).max(1e-6)).clamp(0.0, 1.0);
                        for k in 0..4 { col[k] = c0[k] + (c1[k] - c0[k]) * t; }
                        break;
                    }
                }
            }
            if col[3] <= 0.0 { continue; }
            let idx = (y as usize * size as usize + x as usize) * 4;
            let a = (col[3].clamp(0.0, 1.0) * 255.0) as u8;
            if a == 0 { continue; }
            data[idx]     = (col[2].clamp(0.0, 1.0) * a as f32) as u8;
            data[idx + 1] = (col[1].clamp(0.0, 1.0) * a as f32) as u8;
            data[idx + 2] = (col[0].clamp(0.0, 1.0) * a as f32) as u8;
            data[idx + 3] = a;
        }
    }
    Tex { w: size, h: size, data }
}

fn tex_line(t: &mut Tex, x0: f32, y0: f32, x1: f32, y1: f32, w: f32) {
    let steps = ((x1 - x0).abs().max((y1 - y0).abs()).ceil() as usize) + 1;
    for s in 0..steps {
        let f = s as f32 / steps as f32;
        let x = x0 + (x1 - x0) * f;
        let y = y0 + (y1 - y0) * f;
        for yy in (y - w) as i32..=(y + w) as i32 {
            for xx in (x - w) as i32..=(x + w) as i32 {
                if xx < 0 || yy < 0 || xx >= t.w as i32 || yy >= t.h as i32 { continue; }
                let ddx = xx as f32 - x; let ddy = yy as f32 - y;
                if ddx * ddx + ddy * ddy > w * w { continue; }
                let idx = (yy as usize * t.w as usize + xx as usize) * 4;
                let a = 242u8;
                t.data[idx]     = (250.0 / 255.0 * a as f32) as u8;
                t.data[idx + 1] = (249.0 / 255.0 * a as f32) as u8;
                t.data[idx + 2] = (240.0 / 255.0 * a as f32) as u8;
                t.data[idx + 3] = a;
            }
        }
    }
}

fn make_crystal(size: u32) -> Tex {
    let mut t = make_radial(size, (0.5, 0.5), 0.5, &[
        (0.0, [1.0, 0.99, 0.95, 1.0]),
        (0.32, [1.0, 0.96, 0.86, 0.72]),
        (0.62, [1.0, 0.84, 0.52, 0.22]),
        (1.0, [1.0, 0.80, 0.45, 0.0]),
    ]);
    let c = size as f32 / 2.0;
    for i in 0..6 {
        let ang = i as f32 * std::f32::consts::PI / 3.0;
        let dx = ang.cos(); let dy = ang.sin();
        tex_line(&mut t, c, c, c + dx * size as f32 * 0.45, c + dy * size as f32 * 0.45, 1.9);
        for (f, len) in [(0.20f32, 0.11f32), (0.33f32, 0.095f32)] {
            let px = c + dx * size as f32 * f;
            let py = c + dy * size as f32 * f;
            for side in [-1.0f32, 1.0f32] {
                let br = ang + side * (std::f32::consts::PI / 3.4);
                tex_line(&mut t, px, py, px + br.cos() * size as f32 * len, py + br.sin() * size as f32 * len, 1.3);
            }
        }
    }
    t
}

fn make_ball(size: u32) -> Tex {
    let mut data = vec![0u8; size as usize * size as usize * 4];
    for y in 0..size {
        for x in 0..size {
            let fx = (x as f32 + 0.5) / size as f32;
            let fy = (y as f32 + 0.5) / size as f32;
            let dc = ((fx - 0.5) * (fx - 0.5) + (fy - 0.5) * (fy - 0.5)).sqrt();
            if dc > 0.5 { continue; }
            let dh = ((fx - 0.36) * (fx - 0.36) + (fy - 0.30) * (fy - 0.30)).sqrt();
            let t = (dh / 0.78).clamp(0.0, 1.0);
            let edge = ((0.5 - dc) / 0.05).clamp(0.0, 1.0);
            let a = (255.0 * edge) as u8;
            let idx = (y as usize * size as usize + x as usize) * 4;
            data[idx]     = ((1.0 - 0.08 * t) * a as f32) as u8;
            data[idx + 1] = ((1.0 - 0.07 * t) * a as f32) as u8;
            data[idx + 2] = ((1.0 - 0.04 * t) * a as f32) as u8;
            data[idx + 3] = a;
        }
    }
    Tex { w: size, h: size, data }
}

struct Textures { soft: Tex, crystal: Tex, glow: Tex, ball: Tex, moon: Tex }
static TEX: OnceLock<Textures> = OnceLock::new();
fn textures() -> &'static Textures {
    TEX.get_or_init(|| {
        let soft = make_radial(32, (0.5, 0.5), 0.5, &[
            (0.0, [1.0, 0.99, 0.95, 1.0]),
            (0.32, [1.0, 0.96, 0.86, 0.72]),
            (0.62, [1.0, 0.84, 0.52, 0.22]),
            (1.0, [1.0, 0.80, 0.45, 0.0]),
        ]);
        let crystal = make_crystal(48);
        let glow = make_radial(32, (0.5, 0.5), 0.5, &[
            (0.0, [1.0, 0.95, 0.78, 0.95]),
            (0.28, [1.0, 0.82, 0.50, 0.32]),
            (1.0, [1.0, 0.70, 0.36, 0.0]),
        ]);
        let ball = make_ball(48);
        let moon = make_radial(64, (0.5, 0.5), 0.5, &[
            (0.0, [1.0, 0.98, 0.90, 1.0]),
            (0.30, [1.0, 0.94, 0.78, 0.85]),
            (0.70, [1.0, 0.85, 0.60, 0.25]),
            (1.0, [1.0, 0.80, 0.45, 0.0]),
        ]);
        Textures { soft, crystal, glow, ball, moon }
    })
}

#[inline]
fn blit_tex(bits: &mut [u8], w: u32, h: u32, tex: &Tex, cx: f32, cy: f32,
            size: f32, alpha: f32, additive: bool, tint: [f32; 3]) {
    if size <= 0.0 || alpha <= 0.0 { return; }
    // Iterate DESTINATION pixels and sample the texture, instead of walking the
    // whole texture: a 13px flake touches ~170 px, not the full 32x32 source.
    let side = size.round().max(1.0) as i32;
    let left = (cx - size * 0.5).round() as i32;
    let top = (cy - size * 0.5).round() as i32;
    let scale_x = tex.w as f32 / size;
    let scale_y = tex.h as f32 / size;
    let tw = tex.w as usize;
    let th = tex.h as usize;
    let mut y0 = 0;
    let mut y1 = side;
    if top < 0 { y0 = -top; }
    if top + side > h as i32 { y1 = h as i32 - top; }
    let mut x0 = 0;
    let mut x1 = side;
    if left < 0 { x0 = -left; }
    if left + side > w as i32 { x1 = w as i32 - left; }
    for dy in y0..y1 {
        let ty = ((dy as f32 + 0.5) * scale_y) as usize;
        if ty >= th { continue; }
        let row = (top + dy) as usize * w as usize;
        let trow = ty * tw;
        for dx in x0..x1 {
            let tx = ((dx as f32 + 0.5) * scale_x) as usize;
            if tx >= tw { continue; }
            let si = (trow + tx) * 4;
            let sa = tex.data[si + 3];
            if sa == 0 { continue; }
            let a = (sa as f32 * alpha) as u8;
            if a == 0 { continue; }
            let di = (row + (left + dx) as usize) * 4;
            let pr = (tex.data[si + 2] as f32 * alpha * tint[0]) as u8;
            let pg = (tex.data[si + 1] as f32 * alpha * tint[1]) as u8;
            let pb = (tex.data[si]     as f32 * alpha * tint[2]) as u8;
            if additive {
                bits[di]     = bits[di].saturating_add(pb);
                bits[di + 1] = bits[di + 1].saturating_add(pg);
                bits[di + 2] = bits[di + 2].saturating_add(pr);
                bits[di + 3] = bits[di + 3].saturating_add(a);
            } else {
                let inv = 255 - a as u32;
                bits[di]     = pb + ((bits[di] as u32 * inv / 255) as u8);
                bits[di + 1] = pg + ((bits[di + 1] as u32 * inv / 255) as u8);
                bits[di + 2] = pr + ((bits[di + 2] as u32 * inv / 255) as u8);
                bits[di + 3] = a  + ((bits[di + 3] as u32 * inv / 255) as u8);
            }
        }
    }
}
fn draw_disk(bits: &mut [u8], width: u32, height: u32, cx: f32, cy: f32, radius: f32, alpha: u8) {
    let t = textures();
    blit_tex(bits, width, height, &t.soft, cx, cy, radius * 5.0, alpha as f32 / 255.0, false, [1.0, 1.0, 1.0]);
}

fn draw_cdisk(bits: &mut [u8], width: u32, height: u32, cx: f32, cy: f32, radius: f32, color: (u8, u8, u8, u8)) {
    let r = radius.ceil() as i32 + 1;
    let r2 = radius * radius;
    // Only the outer 1.5px ring needs sqrt for the soft edge; the core is a
    // plain squared-distance test.
    let inner = (radius - 1.5).max(0.0);
    let inner2 = inner * inner;
    for y in (cy as i32 - r)..=(cy as i32 + r) {
        if y < 0 || y >= height as i32 { continue; }
        for x in (cx as i32 - r)..=(cx as i32 + r) {
            let dx = x as f32 - cx; let dy = y as f32 - cy;
            let d2 = dx * dx + dy * dy;
            if d2 > r2 { continue; }
            let a = if d2 <= inner2 {
                color.3
            } else {
                let edge = ((radius - d2.sqrt()) / 1.5).clamp(0.0, 1.0);
                (color.3 as f32 * edge) as u8
            };
            blend_pixel(bits, width, x, y, (color.0, color.1, color.2, a));
        }
    }
}

fn draw_line(bits: &mut [u8], width: u32, height: u32, x0: f32, y0: f32, x1: f32, y1: f32, thickness: f32, color: (u8, u8, u8, u8)) {
    let steps = ((x1 - x0).abs().max((y1 - y0).abs())).ceil() as usize + 1;
    for i in 0..steps {
        let t = i as f32 / steps as f32;
        let x = x0 + (x1 - x0) * t;
        let y = y0 + (y1 - y0) * t;
        draw_cdisk(bits, width, height, x, y, thickness * 0.5, color);
    }
}

fn draw_rect(bits: &mut [u8], width: u32, _height: u32, x: i32, y: i32, w: i32, h: i32, color: (u8, u8, u8, u8)) {
    for py in y..(y + h) {
        for px in x..(x + w) {
            blend_pixel(bits, width, px, py, color);
        }
    }
}

/// Snowball resting height: dock bank first (macOS snowballSurfaceY), then the
/// full-width ground bank. Window caps are intentionally excluded.
fn snow_surface(x: f32, width: u32, height: u32, dock: Option<[f32; 4]>, bank: &[f32], dock_bank: &[f32]) -> f32 {
    if let Some([dx, dy, dw, dh]) = dock {
        if dw > 20.0 && dh > 6.0 && dy > 0.0 && x >= dx && x <= dx + dw {
            let n = dock_bank.len().max(1);
            let index = (((x - dx) / dw) * n as f32) as usize;
            let h = dock_bank.get(index.min(n - 1)).copied().unwrap_or(0.0);
            return (dy + 2.0) - h;
        }
    }
    let n = bank.len().max(1);
    let index = ((x / width.max(1) as f32) * n as f32) as usize;
    (height as f32 - 2.0) - bank.get(index.min(n - 1)).copied().unwrap_or(0.0)
}
fn draw_bank(bits: &mut [u8], width: u32, height: u32, bank: &[f32], origin_x: f32, band_width: f32, base_y: f32) {
    if bank.is_empty() { return; }
    let step = band_width / bank.len() as f32;
    for (i, &h) in bank.iter().enumerate() {
        if h <= 0.2 { continue; }
        let x = (origin_x + i as f32 * step).round() as i32;
        let top = (base_y - h).round() as i32;
        let bot = base_y.round() as i32;
        let span = (bot - top).max(1) as f32;
        // Body is warm off-white all the way down (macOS body.fillColor
        // 1.0/0.985/0.955). Only a whisper of cool shading toward the base so
        // the drift still reads as snow, never as a blue band.
        for y in top..bot {
            if y < 0 || y >= height as i32 { continue; }
            let t = (y - top) as f32 / span;
            let r = (255.0 - 10.0 * t) as u8;
            let g = (252.0 - 6.0 * t) as u8;
            let b = (247.0 - 2.0 * t) as u8;
            blend_pixel(bits, width, x, y, (r, g, b, 250));
        }
        // Thin moonlit shadow at the very base, like macOS `shade` (a separate
        // layer offset 1.5pt below the body, so only a sliver shows).
        for y in (bot - 2).max(top)..bot {
            if y >= 0 && y < height as i32 {
                blend_pixel(bits, width, x, y, (206, 218, 240, 110));
            }
        }
        // Golden additive rim on the lit top edge.
        if h > 0.6 && top >= 0 && top < height as i32 {
            blend_add(bits, width, x, top, (255, 222, 150, 110));
            if top + 1 < height as i32 { blend_add(bits, width, x, top + 1, (255, 232, 180, 60)); }
        }
    }
}
fn draw_garland(bits: &mut [u8], width: u32, height: u32, left: f32, right: f32, base_y: f32, time: f32) {
    if right - left < 60.0 { return; }
    let t = textures();
    let swags = ((right - left) / 130.0).round().clamp(1.0, 6.0) as usize;
    let span = (right - left) / swags as f32;
    let colors: [(u8, u8, u8); 4] = [(240, 60, 70), (250, 200, 70), (90, 200, 120), (110, 170, 245)];
    for swag in 0..swags {
        let x0 = left + swag as f32 * span;
        for step in 0..12 {
            let a = step as f32 / 12.0;
            let b = (step + 1) as f32 / 12.0;
            let ya = base_y + (a * 3.14159).sin() * 9.0;
            let yb = base_y + (b * 3.14159).sin() * 9.0;
            draw_line(bits, width, height, x0 + a * span, ya, x0 + b * span, yb, 3.0, (60, 120, 80, 45));
            draw_line(bits, width, height, x0 + a * span, ya, x0 + b * span, yb, 1.4, (26, 58, 40, 205));
        }
        for bulb in 0..5 {
            let u = (bulb as f32 + 0.5) / 5.0;
            let bx = x0 + u * span;
            let by = base_y + (u * 3.14159).sin() * 9.0 + 3.0;
            let c = colors[(swag + bulb) % colors.len()];
            let tw = ((time * 2.2 + (swag * 5 + bulb) as f32 * 0.9).sin() + 1.0) * 0.5;
            blit_tex(bits, width, height, &t.glow, bx, by, 20.0 + tw * 9.0,
                     0.42 + tw * 0.30, true, [c.0 as f32 / 255.0, c.1 as f32 / 255.0, c.2 as f32 / 255.0]);
            draw_cdisk(bits, width, height, bx, by + 5.0, 1.6, (50, 46, 42, 235));
            draw_cdisk(bits, width, height, bx, by, 3.2 + tw * 0.8, (c.0, c.1, c.2, 238));
            draw_cdisk(bits, width, height, bx - 0.8, by - 0.8, 1.4 + tw * 0.5, (255, 250, 235, 250));
        }
    }
}

fn draw_snowman(bits: &mut [u8], width: u32, height: u32, cx: f32, base_y: f32, time: f32) {
    let t = textures();
    let hop = (time * 1.3).sin().abs() * 6.0;
    let y = base_y - hop;
    blit_tex(bits, width, height, &t.ball, cx, y - 10.0, 28.0, 1.0, false, [1.0, 1.0, 1.0]);
    blit_tex(bits, width, height, &t.ball, cx, y - 26.0, 20.0, 1.0, false, [1.0, 1.0, 1.0]);
    draw_line(bits, width, height, cx - 9.0, y - 16.0, cx - 20.0, y - 22.0, 1.2, (90, 62, 40, 235));
    draw_line(bits, width, height, cx + 9.0, y - 16.0, cx + 20.0, y - 21.0, 1.2, (90, 62, 40, 235));
    draw_cdisk(bits, width, height, cx, y - 20.0, 7.5, (190, 35, 50, 235));
    draw_line(bits, width, height, cx + 2.0, y - 19.0, cx + 11.0, y - 14.0, 3.0, (190, 35, 50, 235));
    for (ex, ey) in [(-3.0f32, -28.0f32), (3.0, -28.0), (0.0, -12.0), (0.0, -7.0)] {
        draw_cdisk(bits, width, height, cx + ex, y + ey, 1.3, (35, 38, 46, 245));
    }
    draw_line(bits, width, height, cx, y - 25.0, cx + 9.0, y - 23.0, 2.2, (235, 130, 45, 245));
    draw_rect(bits, width, height, cx as i32 - 10, (y - 34.0) as i32, 20, 4, (42, 40, 48, 245));
    draw_rect(bits, width, height, cx as i32 - 7, (y - 43.0) as i32, 14, 10, (42, 40, 48, 245));
    draw_rect(bits, width, height, cx as i32 - 7, (y - 36.0) as i32, 14, 3, (190, 35, 50, 245));
}

fn draw_shaded_ellipse(bits: &mut [u8], width: u32, height: u32, cx: f32, cy: f32, rx: f32, ry: f32, color: (u8, u8, u8, u8)) {
    if rx <= 0.0 || ry <= 0.0 { return; }
    for y in (cy - ry) as i32..=(cy + ry) as i32 {
        if y < 0 || y >= height as i32 { continue; }
        for x in (cx - rx) as i32..=(cx + rx) as i32 {
            let dx = (x as f32 - cx) / rx;
            let dy = (y as f32 - cy) / ry;
            let d2 = dx * dx + dy * dy;
            if d2 > 1.0 { continue; }
            let hl = (-dx - dy) * 0.5;
            let shade = (0.86 + 0.22 * hl).clamp(0.62, 1.18);
            let edge = ((1.0 - d2.sqrt()) / 0.14).clamp(0.0, 1.0);
            let r = (color.0 as f32 * shade).clamp(0.0, 255.0) as u8;
            let g = (color.1 as f32 * shade).clamp(0.0, 255.0) as u8;
            let b = (color.2 as f32 * shade).clamp(0.0, 255.0) as u8;
            blend_pixel(bits, width, x, y, (r, g, b, (color.3 as f32 * edge) as u8));
        }
    }
}

fn draw_reindeer(bits: &mut [u8], width: u32, height: u32, x: f32, y: f32, lead: bool) {
    let fur = (132, 82, 48, 240);
    let dark = (88, 52, 30, 240);
    let cream = (232, 214, 186, 240);
    // tail
    draw_cdisk(bits, width, height, x - 12.5, y - 2.0, 2.4, (244, 240, 232, 240));
    // legs drawn first so the body overlaps their tops
    for lx in [-8.0f32, -4.0, 5.0, 9.0] {
        let swing = if lx < 0.0 { 1.0 } else { -1.0 };
        draw_line(bits, width, height, x + lx, y + 4.0, x + lx + swing * 2.5, y + 13.0, 2.0, dark);
    }
    // elongated body + lighter belly
    draw_shaded_ellipse(bits, width, height, x, y, 13.0, 7.0, fur);
    draw_shaded_ellipse(bits, width, height, x + 1.0, y + 3.0, 8.0, 3.0, cream);
    // neck + head + snout
    draw_line(bits, width, height, x + 9.0, y - 2.0, x + 15.0, y - 8.0, 5.0, fur);
    draw_shaded_ellipse(bits, width, height, x + 17.0, y - 9.0, 6.0, 4.6, fur);
    draw_shaded_ellipse(bits, width, height, x + 21.5, y - 7.5, 3.4, 2.6, cream);
    // antlers
    draw_line(bits, width, height, x + 15.0, y - 12.0, x + 13.0, y - 20.0, 1.6, dark);
    draw_line(bits, width, height, x + 13.0, y - 20.0, x + 9.5, y - 17.0, 1.4, dark);
    draw_line(bits, width, height, x + 13.0, y - 20.0, x + 15.0, y - 23.0, 1.4, dark);
    draw_line(bits, width, height, x + 18.0, y - 12.0, x + 19.5, y - 20.0, 1.6, dark);
    draw_line(bits, width, height, x + 19.5, y - 20.0, x + 23.0, y - 17.0, 1.4, dark);
    // eye
    draw_cdisk(bits, width, height, x + 18.5, y - 10.0, 1.0, (28, 28, 32, 250));
    // nose: glowing red on the lead deer
    if lead {
        draw_cdisk(bits, width, height, x + 24.5, y - 7.5, 1.9, (255, 58, 58, 245));
        blit_tex(bits, width, height, &textures().glow, x + 24.5, y - 7.5, 12.0, 0.5, true, [1.0, 0.25, 0.25]);
    } else {
        draw_cdisk(bits, width, height, x + 24.5, y - 7.5, 1.3, (60, 40, 30, 245));
    }
}

fn draw_sleigh(bits: &mut [u8], width: u32, height: u32, x: f32, y: f32, time: f32) {
    let red = (198, 38, 48, 245);
    let dark_red = (146, 24, 34, 245);
    let gold = (246, 190, 62, 245);
    let white = (250, 250, 250, 245);
    let skin = (240, 200, 165, 245);
    // runners behind the body
    draw_line(bits, width, height, x - 26.0, y + 12.0, x + 26.0, y + 12.0, 2.2, gold);
    draw_line(bits, width, height, x + 26.0, y + 12.0, x + 33.0, y + 5.0, 2.2, gold);
    draw_line(bits, width, height, x - 14.0, y + 4.0, x - 14.0, y + 12.0, 1.8, gold);
    draw_line(bits, width, height, x + 12.0, y + 4.0, x + 12.0, y + 12.0, 1.8, gold);
    // sleigh body with a raised back
    draw_shaded_ellipse(bits, width, height, x, y, 22.0, 10.0, red);
    draw_shaded_ellipse(bits, width, height, x - 15.0, y - 7.0, 9.0, 10.0, dark_red);
    draw_line(bits, width, height, x - 22.0, y + 3.0, x + 22.0, y + 3.0, 1.8, gold);
    // Santa
    draw_shaded_ellipse(bits, width, height, x + 2.0, y - 8.0, 8.0, 9.0, red);
    draw_line(bits, width, height, x - 5.0, y - 6.0, x + 9.0, y - 6.0, 2.2, (40, 36, 34, 245));
    draw_shaded_ellipse(bits, width, height, x + 2.0, y - 19.0, 5.2, 5.2, skin);
    draw_shaded_ellipse(bits, width, height, x + 3.5, y - 15.5, 4.6, 4.0, white);
    draw_shaded_ellipse(bits, width, height, x + 1.5, y - 23.5, 5.8, 3.6, red);
    draw_cdisk(bits, width, height, x + 6.5, y - 25.5, 2.1, (255, 255, 255, 250));
    // Reindeer team pulls from the FRONT (right side, direction of travel).
    for i in 0..4 {
        let dx = x + 48.0 + i as f32 * 40.0;
        let dy = y + (time * 1.6 + i as f32 * 0.8).sin() * 5.0;
        draw_line(bits, width, height, x + 22.0, y - 4.0, dx - 10.0, dy - 6.0, 1.0, (120, 80, 50, 170));
        draw_reindeer(bits, width, height, dx, dy, i == 3);
    }
}
// ---------------------------------------------------------------------------
// Desktop buddies (macOS SnowBuddyCast): six kinds strolling along the snow
// bank, bobbing as they walk. Simplified silhouettes, same palette.
// ---------------------------------------------------------------------------

fn draw_buddy(bits: &mut [u8], w: u32, h: u32, kind: usize, x: f32, y: f32, time: f32) {
    let red = (224, 41, 56, 245);
    let green = (41, 158, 87, 245);
    let gold = (250, 204, 66, 245);
    let dark = (31, 31, 31, 245);
    let cheek = (255, 158, 179, 190);
    let bob = (time * 5.2 + x * 0.05).sin().abs() * 2.4;
    let by = y - bob;
    match kind {
        // puppy
        0 => {
            let fur = (250, 250, 250, 245);
            let shade = (227, 235, 247, 245);
            let ear = (237, 207, 173, 245);
            draw_shaded_ellipse(bits, w, h, x - 12.0, by - 12.0, 4.5, 6.0, shade);
            draw_shaded_ellipse(bits, w, h, x - 6.0, by - 3.0, 4.0, 2.6, shade);
            draw_shaded_ellipse(bits, w, h, x + 6.0, by - 3.0, 4.0, 2.6, fur);
            draw_shaded_ellipse(bits, w, h, x - 1.0, by - 10.0, 11.0, 8.5, fur);
            draw_line(bits, w, h, x - 7.0, by - 17.0, x + 10.0, by - 17.0, 5.0, red);
            draw_line(bits, w, h, x - 4.0, by - 16.0, x - 6.0, by - 11.0, 4.0, green);
            draw_shaded_ellipse(bits, w, h, x - 7.5, by - 24.0, 3.8, 5.5, ear);
            draw_shaded_ellipse(bits, w, h, x + 13.5, by - 24.0, 3.8, 5.5, ear);
            draw_shaded_ellipse(bits, w, h, x + 3.0, by - 24.0, 11.0, 9.5, fur);
            draw_cdisk(bits, w, h, x - 0.5, by - 22.2, 2.4, cheek);
            draw_cdisk(bits, w, h, x + 11.5, by - 22.2, 2.4, cheek);
            draw_cdisk(bits, w, h, x + 0.2, by - 25.5, 1.5, dark);
            draw_cdisk(bits, w, h, x + 6.8, by - 25.5, 1.5, dark);
            draw_cdisk(bits, w, h, x + 4.0, by - 23.4, 1.7, dark);
            draw_shaded_ellipse(bits, w, h, x + 2.0, by - 35.0, 6.5, 5.0, red);
            draw_line(bits, w, h, x - 5.0, by - 32.0, x + 9.0, by - 32.0, 4.5, fur);
            draw_cdisk(bits, w, h, x + 2.0, by - 40.0, 3.2, fur);
        }
        // penguin
        1 => {
            let navy = (36, 54, 92, 245);
            let white = (252, 252, 252, 245);
            let orange = (250, 148, 36, 245);
            draw_shaded_ellipse(bits, w, h, x - 4.0, by - 2.0, 4.0, 2.0, orange);
            draw_shaded_ellipse(bits, w, h, x + 6.0, by - 2.0, 4.0, 2.0, orange);
            draw_shaded_ellipse(bits, w, h, x, by - 15.0, 12.0, 13.0, navy);
            draw_shaded_ellipse(bits, w, h, x + 2.0, by - 13.0, 8.0, 9.0, white);
            let flap = (time * 6.0 + x * 0.03).sin() * 0.3;
            draw_line(bits, w, h, x + 8.0, by - 17.0, x + 12.0 + flap * 6.0, by - 9.0, 5.0, navy);
            draw_line(bits, w, h, x - 8.0, by - 22.0, x + 10.0, by - 22.0, 4.5, red);
            draw_line(bits, w, h, x - 4.0, by - 21.0, x - 5.0, by - 16.0, 4.0, gold);
            draw_shaded_ellipse(bits, w, h, x + 1.0, by - 29.0, 10.0, 9.0, navy);
            draw_shaded_ellipse(bits, w, h, x + 3.5, by - 30.5, 7.5, 6.0, white);
            draw_cdisk(bits, w, h, x - 0.5, by - 31.5, 2.1, cheek);
            draw_cdisk(bits, w, h, x + 8.5, by - 31.5, 2.1, cheek);
            draw_cdisk(bits, w, h, x + 1.5, by - 33.0, 1.4, dark);
            draw_cdisk(bits, w, h, x + 7.5, by - 33.0, 1.4, dark);
            draw_line(bits, w, h, x + 6.0, by - 30.8, x + 12.5, by - 31.6, 3.0, orange);
            draw_cdisk(bits, w, h, x - 8.0, by - 30.0, 4.2, red);
        }
        // reindeer
        2 => {
            let caramel = (148, 87, 46, 245);
            let cream = (237, 209, 168, 245);
            let antler = (235, 199, 107, 245);
            draw_cdisk(bits, w, h, x - 11.0, by - 13.0, 4.2, cream);
            draw_shaded_ellipse(bits, w, h, x - 6.0, by - 3.0, 3.0, 3.3, dark);
            draw_shaded_ellipse(bits, w, h, x + 6.0, by - 3.0, 3.0, 3.3, dark);
            draw_shaded_ellipse(bits, w, h, x - 1.0, by - 11.0, 11.5, 8.5, caramel);
            draw_shaded_ellipse(bits, w, h, x + 1.0, by - 9.0, 6.5, 4.5, cream);
            draw_line(bits, w, h, x - 7.0, by - 18.0, x + 9.0, by - 18.0, 4.5, red);
            draw_shaded_ellipse(bits, w, h, x + 6.0, by - 23.0, 8.5, 7.5, caramel);
            draw_shaded_ellipse(bits, w, h, x + 9.5, by - 21.5, 4.5, 3.5, cream);
            draw_line(bits, w, h, x + 2.0, by - 29.0, x - 1.0, by - 38.0, 2.2, antler);
            draw_line(bits, w, h, x - 1.0, by - 38.0, x - 6.0, by - 35.0, 2.0, antler);
            draw_line(bits, w, h, x + 8.0, by - 29.0, x + 11.0, by - 38.0, 2.2, antler);
            draw_line(bits, w, h, x + 11.0, by - 38.0, x + 16.0, by - 35.0, 2.0, antler);
            draw_cdisk(bits, w, h, x + 5.0, by - 24.5, 1.4, dark);
            draw_cdisk(bits, w, h, x + 13.0, by - 21.0, 2.0, (255, 58, 58, 245));
        }
        // gingerbread
        3 => {
            let cookie = (176, 108, 58, 245);
            let icing = (250, 250, 250, 245);
            draw_shaded_ellipse(bits, w, h, x - 5.0, by - 3.0, 3.2, 4.0, cookie);
            draw_shaded_ellipse(bits, w, h, x + 5.0, by - 3.0, 3.2, 4.0, cookie);
            draw_shaded_ellipse(bits, w, h, x - 11.0, by - 14.0, 4.5, 3.0, cookie);
            draw_shaded_ellipse(bits, w, h, x + 11.0, by - 14.0, 4.5, 3.0, cookie);
            draw_shaded_ellipse(bits, w, h, x, by - 13.0, 7.5, 8.5, cookie);
            draw_shaded_ellipse(bits, w, h, x, by - 26.0, 8.0, 7.5, cookie);
            draw_cdisk(bits, w, h, x - 3.0, by - 27.0, 1.3, dark);
            draw_cdisk(bits, w, h, x + 3.0, by - 27.0, 1.3, dark);
            draw_line(bits, w, h, x - 3.0, by - 23.0, x + 3.0, by - 23.0, 1.6, icing);
            draw_cdisk(bits, w, h, x, by - 15.0, 1.6, red);
            draw_cdisk(bits, w, h, x, by - 10.0, 1.6, green);
            draw_line(bits, w, h, x - 6.0, by - 19.0, x + 6.0, by - 19.0, 2.0, icing);
        }
        // polar bear
        4 => {
            let fur = (248, 250, 253, 245);
            let shade = (222, 231, 244, 245);
            draw_shaded_ellipse(bits, w, h, x - 7.0, by - 3.0, 4.2, 3.4, shade);
            draw_shaded_ellipse(bits, w, h, x + 7.0, by - 3.0, 4.2, 3.4, fur);
            draw_shaded_ellipse(bits, w, h, x - 1.0, by - 12.0, 12.5, 10.0, fur);
            draw_cdisk(bits, w, h, x - 7.5, by - 33.0, 3.6, fur);
            draw_cdisk(bits, w, h, x + 7.5, by - 33.0, 3.6, fur);
            draw_shaded_ellipse(bits, w, h, x + 1.0, by - 26.0, 10.5, 9.0, fur);
            draw_shaded_ellipse(bits, w, h, x + 4.5, by - 23.5, 5.0, 3.8, shade);
            draw_cdisk(bits, w, h, x + 5.0, by - 23.0, 1.7, dark);
            draw_cdisk(bits, w, h, x - 2.0, by - 28.0, 1.4, dark);
            draw_cdisk(bits, w, h, x + 6.0, by - 28.0, 1.4, dark);
            draw_line(bits, w, h, x - 8.0, by - 18.0, x + 10.0, by - 18.0, 4.5, red);
        }
        // elf
        _ => {
            let green2 = (52, 158, 92, 245);
            let skin = (244, 205, 172, 245);
            draw_shaded_ellipse(bits, w, h, x - 4.5, by - 2.5, 3.4, 2.8, dark);
            draw_shaded_ellipse(bits, w, h, x + 4.5, by - 2.5, 3.4, 2.8, dark);
            draw_shaded_ellipse(bits, w, h, x, by - 12.0, 8.0, 9.5, green2);
            draw_line(bits, w, h, x - 7.0, by - 10.0, x + 7.0, by - 10.0, 2.2, gold);
            draw_shaded_ellipse(bits, w, h, x + 1.0, by - 25.0, 8.5, 8.0, skin);
            draw_shaded_ellipse(bits, w, h, x - 6.5, by - 25.0, 2.6, 4.0, skin);
            draw_shaded_ellipse(bits, w, h, x + 8.5, by - 25.0, 2.6, 4.0, skin);
            draw_cdisk(bits, w, h, x - 2.0, by - 26.0, 1.4, dark);
            draw_cdisk(bits, w, h, x + 4.5, by - 26.0, 1.4, dark);
            draw_cdisk(bits, w, h, x - 3.5, by - 23.0, 2.2, cheek);
            draw_cdisk(bits, w, h, x + 6.0, by - 23.0, 2.2, cheek);
            draw_shaded_ellipse(bits, w, h, x + 1.0, by - 35.0, 8.0, 5.5, green2);
            draw_line(bits, w, h, x - 6.0, by - 32.0, x + 8.0, by - 32.0, 3.6, red);
            draw_cdisk(bits, w, h, x + 8.5, by - 40.0, 2.6, gold);
        }
    }
}

fn draw_buddies(bits: &mut [u8], state: &mut ViewState, _ground_base_y: f32) {
    let cfg = settings_snapshot();
    let counts: Vec<i64> = cfg.get("buddyCounts")
        .and_then(Value::as_array)
        .map(|a| a.iter().map(|v| v.as_i64().unwrap_or(0)).collect())
        .unwrap_or_else(|| vec![1, 1, 1, 1, 1, 1]);
    let mut slot = 0u32;
    for (kind, &n) in counts.iter().enumerate() {
        for i in 0..n.max(0) {
            // Stagger buddies along the bank so they never overlap.
            let phase = slot as f32 * 1.37;
            let span = state.width as f32 - 120.0;
            let raw = (slot as f32 * 0.173 + phase * 0.05) % 1.0;
            let x = 60.0 + raw * span;
            let walk = (state.time * 0.35 + phase).sin() * 26.0;
            let bx = (x + walk).clamp(30.0, state.width as f32 - 30.0);
            let surface = snow_surface(bx, state.width, state.height, state.dock.or(state.taskbar), &state.bank, &state.dock_bank);
            let _ = i;
            draw_buddy(bits, state.width, state.height, kind, bx, surface, state.time);
            slot += 1;
        }
    }
}

/// Snowplow (macOS SnowPlowRun): sweeps across the bank flattening snow.
fn draw_plow(bits: &mut [u8], state: &mut ViewState, ground_base_y: f32) {
    let cfg = settings_snapshot();
    let speed = cfg.get("plowSpeed").and_then(Value::as_f64).unwrap_or(1.0) as f32;
    let style = cfg.get("plowStyle").and_then(Value::as_i64).unwrap_or(0);
    let body = match style {
        1 => (238, 150, 44, 245),
        2 => (58, 130, 196, 245),
        3 => (86, 170, 110, 245),
        _ => (214, 52, 60, 245),
    };
    let x = ((state.time * 42.0 * speed) % (state.width as f32 + 160.0)) - 80.0;
    // Flatten the bank under the blade so the pass is visible.
    let blade_x = x + 22.0;
    let ground_len = state.bank.len().max(1);
    let idx = ((blade_x / state.width as f32) * ground_len as f32) as usize;
    for k in idx.saturating_sub(6)..(idx + 6).min(ground_len) {
        if let Some(v) = state.bank.get_mut(k) { *v = (*v * 0.55).max(1.0); }
    }
    let y = ground_base_y;
    let t = textures();
    // blade
    draw_shaded_ellipse(bits, state.width, state.height, x + 20.0, y - 7.0, 7.0, 9.0, (206, 210, 220, 245));
    draw_line(bits, state.width, state.height, x + 16.0, y - 15.0, x + 24.0, y - 1.0, 3.0, (250, 190, 66, 245));
    // chassis + cab
    draw_shaded_ellipse(bits, state.width, state.height, x, y - 8.0, 17.0, 8.5, body);
    draw_shaded_ellipse(bits, state.width, state.height, x - 4.0, y - 19.0, 10.0, 8.0, body);
    draw_shaded_ellipse(bits, state.width, state.height, x - 2.0, y - 20.0, 6.0, 5.0, (200, 228, 246, 235));
    // beacon
    blit_tex(bits, state.width, state.height, &t.glow, x - 4.0, y - 29.0, 14.0, 0.55, true, [1.0, 0.75, 0.25]);
    draw_cdisk(bits, state.width, state.height, x - 4.0, y - 28.0, 2.4, (255, 196, 60, 250));
    // wheels
    draw_cdisk(bits, state.width, state.height, x - 10.0, y - 3.0, 5.0, (34, 36, 42, 250));
    draw_cdisk(bits, state.width, state.height, x + 8.0, y - 3.0, 5.0, (34, 36, 42, 250));
    draw_cdisk(bits, state.width, state.height, x - 10.0, y - 3.0, 2.0, (190, 196, 206, 250));
    draw_cdisk(bits, state.width, state.height, x + 8.0, y - 3.0, 2.0, (190, 196, 206, 250));
}
fn draw_backdrop(bits: &mut [u8], width: u32, height: u32, time: f32) {
    let t = textures();
    let mx = width as f32 * 0.78;
    let my = height as f32 * 0.24;
    blit_tex(bits, width, height, &t.moon, mx, my, height as f32 * 0.055, 0.22, true, [1.0, 1.0, 1.0]);
    blit_tex(bits, width, height, &t.moon, mx, my, height as f32 * 0.030, 0.34, false, [1.0, 1.0, 1.0]);
    for i in 0..18 {
        let fx = (i as f32 * 0.061 + 0.03) % 1.0;
        let fy = 0.10 + ((i as f32 * 0.37).fract()) * 0.35;
        let tw = 0.5 + 0.5 * (time * 0.8 + i as f32 * 1.7).sin();
        blit_tex(bits, width, height, &t.glow, fx * width as f32, fy * height as f32,
                 6.0, 0.10 + tw * 0.12, true, [1.0, 0.93, 0.80]);
    }
}
const TRACKS: [&str; 5] = [
    "Dance Of The Sugar Plum Fairies.mp3",
    "Deck the Halls B.mp3",
    "Jingle Bells.mp3",
    "Silent Night.mp3",
    "We Wish You.mp3",
];

fn music_directory() -> Option<PathBuf> {
    unsafe {
        let mut module = std::ptr::null_mut();
        if GetModuleHandleExW(
            GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS,
            create_view as *const () as *const u16,
            &mut module,
        ) == 0 {
            return None;
        }
        let mut buffer = [0u16; 260];
        let length = GetModuleFileNameW(module, buffer.as_mut_ptr(), buffer.len() as u32) as usize;
        if length == 0 || length >= buffer.len() {
            return None;
        }
        PathBuf::from(String::from_utf16_lossy(&buffer[..length]))
            .parent()
            .and_then(|lib| lib.parent())
            .map(|path| path.to_path_buf())
    }
}

fn mci(command: &str) {
    let wide = utf16(command);
    unsafe {
        mciSendStringW(wide.as_ptr(), std::ptr::null_mut(), 0, std::ptr::null_mut());
    }
}

fn stop_music() {
    mci("stop otools_snow");
    mci("close otools_snow");
}

fn play_track(index: usize) {
    let Some(directory) = music_directory() else { return };
    let file = directory.join("assets").join("music").join(TRACKS[index % TRACKS.len()]);
    if !file.exists() {
        return;
    }
    let path = file.to_string_lossy().replace('"', "");
    stop_music();
    mci(&format!("open \"{}\" type mpegvideo alias otools_snow", path));
    mci("play otools_snow");
}

fn play_next_track(index: usize) {
    play_track(index.wrapping_add(1));
}
fn play_impact() {
    const RATE: u32 = 44_100;
    const DURATION: f32 = 0.19;
    let frames = (RATE as f32 * DURATION) as usize;
    let mut pcm = Vec::with_capacity(frames * 2);
    for i in 0..frames {
        let time = i as f64 / RATE as f64;
        let envelope = (-17.0 * time).exp();
        let pitch = 210.0 - 110.0 * (time / 0.16).min(1.0);
        let thump = (std::f64::consts::PI * 2.0 * pitch * time).sin() * 0.30;
        let crack = ((i as u32 * 1103515245 + 12345) % 2048) as f64 / 1024.0 - 1.0;
        let crack = crack * 0.15 * (-30.0 * time).exp();
        let bell = (std::f64::consts::PI * 2.0 * 1760.0 * time).sin() * 0.06 * (-24.0 * time).exp();
        let value = ((thump + crack + bell) * envelope).clamp(-0.85, 0.85);
        pcm.extend_from_slice(&((value * 32767.0) as i16).to_le_bytes());
    }
    let data_size = pcm.len() as u32;
    let mut wav = Vec::with_capacity(44 + pcm.len());
    wav.extend_from_slice(b"RIFF");
    wav.extend_from_slice(&(36 + data_size).to_le_bytes());
    wav.extend_from_slice(b"WAVE");
    wav.extend_from_slice(b"fmt ");
    wav.extend_from_slice(&16u32.to_le_bytes());
    wav.extend_from_slice(&1u16.to_le_bytes());
    wav.extend_from_slice(&1u16.to_le_bytes());
    wav.extend_from_slice(&RATE.to_le_bytes());
    wav.extend_from_slice(&(RATE * 2).to_le_bytes());
    wav.extend_from_slice(&2u16.to_le_bytes());
    wav.extend_from_slice(&16u16.to_le_bytes());
    wav.extend_from_slice(b"data");
    wav.extend_from_slice(&data_size.to_le_bytes());
    wav.extend_from_slice(&pcm);
    unsafe {
        PlaySoundW(wav.as_ptr() as *const u16, std::ptr::null_mut(), SND_MEMORY | SND_ASYNC);
    }
}
fn debug_line(message: &str) {
    // Opt-in only: no per-frame disk I/O unless explicitly enabled.
    if let Ok(path) = std::env::var("SNOWTALE_DEBUG_LOG") {
        if let Ok(mut file) = std::fs::OpenOptions::new().create(true).append(true).open(path) {
            use std::io::Write;
            let _ = writeln!(file, "{}", message);
        }
    }
}
fn render(state: &mut ViewState) {
    if state.bits == 0 || state.width == 0 || state.height == 0 {
        return;
    }
    let width = state.width as usize;
    let height = state.height as usize;
    let bits = unsafe { std::slice::from_raw_parts_mut(state.bits as *mut u8, width * height * 4) };
    bits.fill(0);
    draw_backdrop(bits, state.width, state.height, state.time);

    let now = Instant::now();
    let dt = now.duration_since(state.last_tick).as_secs_f32().min(0.05);
    state.last_tick = now;
    state.time += dt;

    // Settings are read once per frame; the panel patches them live.
    let cfg = settings_snapshot();
    let cfg_f = |k: &str, d: f64| cfg.get(k).and_then(Value::as_f64).unwrap_or(d);
    let cfg_b = |k: &str, d: bool| cfg.get(k).and_then(Value::as_bool).unwrap_or(d);
    let flake_size = cfg_f("flakeSize", 1.0) as f32;
    let wind_bias = cfg_f("wind", 0.0) as f32;
    let drift_depth = cfg_f("driftDepth", 24.0) as f32;
    let accumulating = cfg_b("accumulation", true);
    let wind = (state.time * 0.7).sin() * 8.0 + wind_bias * 60.0;

    for flake in state.flakes.iter_mut() {
        flake.y += flake.speed * flake.depth * dt;
        flake.x += (flake.drift + wind) * flake.depth * dt;
        if flake.y > state.height as f32 + 4.0 {
            flake.y = -4.0;
            flake.x = (flake.x + state.width as f32) % state.width as f32;
        }
        if flake.x < -4.0 {
            flake.x = state.width as f32 + 4.0;
        } else if flake.x > state.width as f32 + 4.0 {
            flake.x = -4.0;
        }
        let occluded = state.tracked.iter().any(|window| {
            let [x, y, w, h] = window.rect;
            flake.x >= x && flake.x <= x + w && flake.y >= y && flake.y <= y + h
        });
        if !occluded {
            let t = textures();
            let tex = if flake.layer == 2 { &t.crystal } else { &t.soft };
            let size = flake.radius * flake.depth * 5.0 * flake_size;
            let alpha = (0.42 + 0.55 * flake.depth) as f32;
            blit_tex(bits, state.width, state.height, tex, flake.x, flake.y, size, alpha, false, [1.0, 1.0, 1.0]);
        }
    }

    // Two independent snow banks, like upstream/macOS: a full-width ground
    // bank at the screen bottom AND a Dock/taskbar bank on its top edge.
    if !state.taskbar_asked {
        state.taskbar_asked = true;
        state.taskbar = query_taskbar_rect();
    }
    let dock = state.dock.or(state.taskbar);
    let dock_band = dock.filter(|[_, y, w, h]| *w > 20.0 && *h > 6.0 && *y > 0.0);
    let (band_left, band_right) = match dock_band {
        Some([x, _, w, _]) => (x, x + w),
        None => (0.0, state.width as f32),
    };
    if state.bank.len() != state.width as usize {
        state.bank = seed_bank(state.width, 26.0);
    }
    if let Some([_, _, w, _]) = dock_band {
        let bank_w = w.round().max(1.0) as usize;
        if state.dock_bank.len() != bank_w {
            state.dock_bank = seed_bank(bank_w as u32, 26.0);
        }
    }
    let ground_len = state.bank.len().max(1);
    let dock_len = state.dock_bank.len().max(1);
    for flake in state.flakes.iter() {
        let gx = ((flake.x / state.width as f32) * ground_len as f32) as usize;
        if let Some(value) = state.bank.get_mut(gx.min(ground_len - 1)) {
            if accumulating { *value = (*value + 0.12).min(drift_depth.max(8.0)); }
        }
        if let Some([dx, _, dw, _]) = dock_band {
            if flake.x >= dx && flake.x <= dx + dw {
                let d = (((flake.x - dx) / dw) * dock_len as f32) as usize;
                if let Some(value) = state.dock_bank.get_mut(d.min(dock_len - 1)) {
                    if accumulating { *value = (*value + 0.12).min(drift_depth.max(8.0)); }
                }
            }
        }
    }
    // The full-width ground bank rests on top of the taskbar edge when a
    // bottom taskbar is present (otherwise it would be hidden behind it),
    // exactly like macOS where the ground bank sits along the screen bottom.
    let ground_base = if let Some([_, dy, _, _]) = dock_band { dy + 2.0 } else { state.height as f32 - 2.0 };
    draw_bank(bits, state.width, state.height, &state.bank, 0.0, state.width as f32, ground_base);
    if let Some([dx, dy, dw, _]) = dock_band {
        draw_bank(bits, state.width, state.height, &state.dock_bank, dx, dw, dy + 2.0);
    }

    // Interactive snowballs: the global cursor rolls settled balls even while
    // the wallpaper is click-through; drag mode lets the user pick them up.
    let mut cursor: POINT = unsafe { std::mem::zeroed() };
    unsafe { GetCursorPos(&mut cursor) };
    let mouse = (cursor.x as f32, cursor.y as f32);
    let delta = state.last_mouse.map(|(x, y)| (mouse.0 - x, mouse.1 - y)).unwrap_or((0.0, 0.0));
    state.last_mouse = Some(mouse);
    let bank_copy = state.bank.clone();
    let dock_bank_copy = state.dock_bank.clone();
    let view_height = state.height as f32;
    for ball in state.balls.iter_mut() {
        if !ball.dragging {
            ball.vy += 320.0 * dt;
            ball.y += ball.vy * dt;
            ball.x += ball.vx * dt;
            ball.vx *= 0.992;
            let surface = snow_surface(ball.x, state.width, state.height, dock_band, &bank_copy, &dock_bank_copy);
            if ball.y + ball.radius >= surface {
                ball.y = surface - ball.radius;
                if ball.vy > 40.0 {
                    ball.vy *= -0.25;
                    if state.last_impact.elapsed() >= std::time::Duration::from_millis(90) {
                        play_impact();
                        state.last_impact = Instant::now();
                    }
                } else {
                    ball.vy = 0.0;
                }
                if (mouse.0 - ball.x).abs() < ball.radius + 26.0
                    && (mouse.1 - (ball.y + ball.radius)).abs() < 46.0
                {
                    ball.x += delta.0 * 0.55;
                    ball.radius = (ball.radius + delta.0.abs() * 0.02).min(20.0);
                    if let Some([dx, _, dw, _]) = dock_band {
                        if ball.x >= dx && ball.x <= dx + dw {
                            let target = (((ball.x - dx) / dw) * dock_len as f32) as usize;
                            if let Some(value) = state.dock_bank.get_mut(target.min(dock_len - 1)) {
                                *value = (*value + 0.1).min(30.0);
                            }
                        }
                    } else {
                        let target = ((ball.x / state.width as f32) * ground_len as f32) as usize;
                        if let Some(value) = state.bank.get_mut(target.min(ground_len - 1)) {
                            *value = (*value + 0.1).min(30.0);
                        }
                    }
                }
            }
            if ball.x < -40.0 || ball.x > state.width as f32 + 40.0 {
                ball.x = ball.x.clamp(0.0, state.width as f32);
                ball.vx = 0.0;
            }
        }
        draw_disk(bits, state.width, state.height, ball.x, ball.y, ball.radius, 238);
    }
    state.balls.retain(|ball| ball.y < view_height + 40.0);
    if state.balls.len() > 64 {
        state.balls.drain(0..state.balls.len() - 64);
    }

    for window in state.tracked.iter() {
        let [x, y, w, _] = window.rect;
        let cap_len = w.min(400.0).max(20.0) as usize;
        let mut cap = vec![0.0f32; cap_len];
        for flake in state.flakes.iter() {
            if flake.x >= x && flake.x <= x + w && flake.y <= y + 2.0 && flake.y >= y - 12.0 {
                let index = (((flake.x - x) / w) * cap_len as f32) as usize;
                if let Some(value) = cap.get_mut(index.min(cap_len - 1)) {
                    *value = (*value + 0.6).min(12.0);
                }
            }
        }
        draw_bank(bits, state.width, state.height, &cap, x, w, y);
    }

    // macOS: garland spans the top edge (size.height - 26, SpriteKit origin at
    // bottom-left => near top of screen). Snowman sits on the ground bank.
    let ground_base_y = dock_band.map(|[_, dy, _, _]| dy + 2.0).unwrap_or(state.height as f32 - 2.0);
    if cfg_b("garlands", true) {
        draw_garland(bits, state.width, state.height, 22.0, state.width as f32 - 22.0, 10.0, state.time);
    }
    if cfg_b("snowmen", true) {
        draw_snowman(bits, state.width, state.height, (band_left + band_right) * 0.5, ground_base_y - 3.0, state.time);
    }
    if cfg_b("buddies", true) {
        draw_buddies(bits, state, ground_base_y);
    }
    if cfg_b("snowplow", true) {
        draw_plow(bits, state, ground_base_y);
    }
    state.sleigh_x += 92.0 * dt;
    if state.sleigh_x > state.width as f32 + 260.0 {
        state.sleigh_x = -260.0;
    }
    // macOS: sleigh rig is at size.height * 0.80 (SpriteKit bottom-left origin)
    // => 20% down from the top in our top-left DIB coordinates.
    let sleigh_y = state.height as f32 * 0.20 + (state.time * 1.1).sin() * 7.0;
    if cfg_b("flyingSleigh", true) {
        draw_sleigh(bits, state.width, state.height, state.sleigh_x, sleigh_y, state.time);
    }

    state.gift_timer += dt;
    if state.gift_timer >= 1.4 && state.sleigh_x > 0.0 && state.sleigh_x < state.width as f32 {
        state.gift_timer = 0.0;
        let colors = [(210, 45, 60, 235), (245, 200, 70, 235), (90, 170, 120, 235)];
        state.gifts.push(Gift {
            x: state.sleigh_x + 12.0,
            y: sleigh_y + 8.0,
            vy: 18.0,
            color: colors[state.music_index % colors.len()],
        });
    }
    let view_width = state.width;
    let view_height = state.height;
    for gift in state.gifts.iter_mut() {
        gift.vy += 130.0 * dt;
        gift.y += gift.vy * dt;
        draw_rect(bits, view_width, view_height, gift.x as i32 - 4, gift.y as i32 - 4, 9, 9, gift.color);
        draw_line(bits, view_width, view_height, gift.x - 4.0, gift.y, gift.x + 4.0, gift.y, 1.2, (255, 235, 180, 235));
        draw_line(bits, view_width, view_height, gift.x, gift.y - 4.0, gift.x, gift.y + 4.0, 1.2, (255, 235, 180, 235));
    }
    state.gifts.retain(|gift| gift.y < view_height as f32 + 20.0);    unsafe {
        let size = SIZE {
            cx: state.width as i32,
            cy: state.height as i32,
        };
        let src = POINT { x: 0, y: 0 };
        let blend = BLENDFUNCTION {
            BlendOp: 0,       // AC_SRC_OVER
            BlendFlags: 0,
            SourceConstantAlpha: 255,
            AlphaFormat: 1,   // AC_SRC_ALPHA
        };
        let _ulw = UpdateLayeredWindow(
            state.hwnd as HWND,
            std::ptr::null_mut(),
            std::ptr::null(),
            &size,
            state.hdc as HDC,
            &src,
            0 as COLORREF,
            &blend,
            ULW_ALPHA,
        );
    }
}

unsafe extern "C" fn create_view(
    view_id: *const u8,
    view_id_len: usize,
    options: *const u8,
    options_len: usize,
) -> ViewHandle {
    if view_id.is_null() || view_id_len == 0 {
        return 0;
    }
    let id = std::slice::from_raw_parts(view_id, view_id_len);
    let view_name = std::str::from_utf8(id).unwrap_or("");
    if view_name != "snow-scene" {
        return 0;
    }
    let opts: Value = if options.is_null() || options_len == 0 {
        json!({})
    } else {
        serde_json::from_slice(std::slice::from_raw_parts(options, options_len)).unwrap_or(json!({}))
    };
    let width = opts.get("width").and_then(Value::as_f64).unwrap_or(1920.0).round().max(1.0) as u32;
    let height = opts.get("height").and_then(Value::as_f64).unwrap_or(1080.0).round().max(1.0) as u32;
    if register_class().is_err() {
        return 0;
    }
    let name = utf16("OTools SnowTale");
    let hwnd = CreateWindowExW(
        WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_NOACTIVATE,
        utf16("OToolsSnowTaleWin").as_ptr(),
        name.as_ptr(),
        WS_POPUP,
        0,
        0,
        width as i32,
        height as i32,
        std::ptr::null_mut(),
        std::ptr::null_mut(),
        std::ptr::null_mut(),
        std::ptr::null(),
    );
    if hwnd.is_null() {
        return 0;
    }
    let Ok((hdc, dib, bits)) = create_dib(width, height) else {
        DestroyWindow(hwnd);
        return 0;
    };
    let (flakes, bank, dock_bank) = {
        let count = (width as usize * height as usize / 24000).clamp(120, 320);
        (seed_flakes(count, width, height), seed_bank(width, 26.0), vec![0.0; width as usize])
    };
    let handle = hwnd as ViewHandle;
    debug_line(&format!("create_view handle={handle} {width}x{height}"));
    let state = ViewState {
        hwnd: handle,
        width,
        height,
        scale: 1.0,
        hdc,
        dib,
        bits,
        flakes,
        bank,
        dock_bank,
        dock: None,
        taskbar: None,
        taskbar_asked: false,
        dock_request: 0,
        dock_asked: false,
        time: 0.0,
        sleigh_x: -160.0,
        gifts: Vec::new(),
        gift_timer: 0.0,
        music_on: true,
        music_index: 0,
        window_request: 0,
        window_asked: 0.0,
        tracked: Vec::new(),
        balls: Vec::new(),
        drag: None,
        interactive: false,
        last_mouse: None,
        last_impact: Instant::now() - std::time::Duration::from_millis(200),
        tray: false,
        last_tick: Instant::now(),
    };
    if let Ok(mut map) = views().lock() {
        map.insert(handle, state);
    }
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, handle as isize);
    // 宿主的事件循环（tao/wry）不会为插件创建的 HWND 分发 WM_TIMER，
    // 因此用后台线程驱动渲染；线程在 view 被销毁（从 map 移除）后自动退出。
    std::thread::spawn(move || loop {
        std::thread::sleep(std::time::Duration::from_millis(100));
        // Host calls happen OUTSIDE the views() lock: the host callback may need
        // the UI thread, and the UI thread can block on views() (view_event /
        // layout_view). Calling in-lock would deadlock the whole app.
        let (ask_dock, ask_windows) = views()
            .lock()
            .ok()
            .and_then(|map| map.get(&handle).map(|s| (!s.dock_asked, s.window_request == 0 && s.time - s.window_asked > 2.0)))
            .unwrap_or((false, false));
        if ask_dock {
            let request = post_host_call(handle, "dock.rect", json!({}));
            if let Ok(mut map) = views().lock() {
                if let Some(state) = map.get_mut(&handle) {
                    state.dock_asked = true;
                    state.dock_request = request;
                }
            }
        }
        if ask_windows {
            let request = post_host_call(handle, "window.list", json!({}));
            if let Ok(mut map) = views().lock() {
                if let Some(state) = map.get_mut(&handle) {
                    state.window_asked = state.time;
                    state.window_request = request;
                }
            }
        }
        let mut map = match views().lock() { Ok(g) => g, Err(e) => e.into_inner() };
        let Some(state) = map.get_mut(&handle) else { break };
        render(state);
    });
    ShowWindow(hwnd, SW_SHOW);

    let mut icon: NOTIFYICONDATAW = std::mem::zeroed();
    icon.cbSize = std::mem::size_of::<NOTIFYICONDATAW>() as u32;
    icon.hWnd = hwnd;
    icon.uID = 1;
    icon.uFlags = NIF_MESSAGE | NIF_TIP;
    icon.uCallbackMessage = TRAY_MESSAGE;
    let tip = utf16("SnowTale 桌面飘雪");
    for (slot, unit) in icon.szTip.iter_mut().zip(tip.iter()) {
        *slot = *unit;
    }
    Shell_NotifyIconW(NIM_ADD, &icon);
    if let Ok(mut map) = views().lock() {
        if let Some(state) = map.get_mut(&handle) {
            state.tray = true;
        }
    }
    handle
}

unsafe extern "C" fn destroy_view(handle: ViewHandle) {
    // Poison-tolerant: a panic in the render thread must never block teardown,
    // otherwise the overlay stays frozen on screen forever.
    let state = {
        let mut map = match views().lock() { Ok(g) => g, Err(e) => e.into_inner() };
        map.remove(&handle)
    };
    if let Some(state) = state {
        if state.tray {
            let mut icon: NOTIFYICONDATAW = std::mem::zeroed();
            icon.cbSize = std::mem::size_of::<NOTIFYICONDATAW>() as u32;
            icon.hWnd = state.hwnd as HWND;
            icon.uID = 1;
            Shell_NotifyIconW(NIM_DELETE, &icon);
        }
        if state.dib != 0 { DeleteObject(state.dib as HBITMAP); }
        if state.hdc != 0 { DeleteDC(state.hdc as HDC); }
    }
    // Always hide + destroy, even when the state was already gone, so a stale
    // overlay can never linger.
    let hwnd = handle as HWND;
    if !hwnd.is_null() && IsWindow(hwnd) != 0 {
        ShowWindow(hwnd, SW_HIDE);
        DestroyWindow(hwnd);
    }
}

unsafe extern "C" fn layout_view(handle: ViewHandle, width: u32, height: u32, scale: f64) {
    let mut map = match views().lock() { Ok(g) => g, Err(e) => e.into_inner() };
    let Some(state) = map.get_mut(&handle) else { return };
    // Host create_window calls SetLayeredWindowAttributes, which per MSDN makes
    // every later UpdateLayeredWindow fail until the layering style bit is
    // cleared and set again. layout_view runs after that call, so reset it here.
    let hwnd = state.hwnd as HWND;
    let ex = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
    SetWindowLongPtrW(hwnd, GWL_EXSTYLE, ex & !(WS_EX_LAYERED as isize));
    SetWindowLongPtrW(hwnd, GWL_EXSTYLE, ex);
    debug_line("layout_view: reset WS_EX_LAYERED");
    if width == 0 || height == 0 || (width == state.width && height == state.height) {
        state.scale = scale;
        return;
    }
    if state.dib != 0 {
        DeleteObject(state.dib as HBITMAP);
    }
    if state.hdc != 0 {
        DeleteDC(state.hdc as HDC);
    }
    let Ok((hdc, dib, bits)) = create_dib(width, height) else { return };
    state.width = width;
    state.height = height;
    state.scale = scale;
    state.hdc = hdc;
    state.dib = dib;
    state.bits = bits;
    state.bank = seed_bank(width, 26.0);
    state.dock_bank = vec![0.0; width as usize];
    state.flakes = seed_flakes((width as usize * height as usize / 24000).clamp(120, 320), width, height);
    state.gifts.clear();
    state.balls.clear();
}

unsafe extern "C" fn view_event(handle: ViewHandle, bytes: *const u8, len: usize) {
    if bytes.is_null() || len == 0 {
        return;
    }
    let value: Value = match serde_json::from_slice(std::slice::from_raw_parts(bytes, len)) {
        Ok(value) => value,
        Err(_) => return,
    };
    if value.get("type").and_then(Value::as_str) != Some("hostCallResult") {
        return;
    }
    let request_id = value.get("requestId").and_then(Value::as_u64).unwrap_or(0);
    let mut map = match views().lock() { Ok(g) => g, Err(e) => e.into_inner() };
    let Some(state) = map.get_mut(&handle) else { return };

    if state.dock_request != 0 && request_id == state.dock_request {
        state.dock_request = 0;
        let data = &value["data"];
        if value.get("ok").and_then(Value::as_bool) == Some(true)
            && data.get("available").and_then(Value::as_bool) == Some(true)
        {
            let number = |name: &str| data.get(name).and_then(Value::as_f64).unwrap_or(0.0) as f32;
            state.dock = Some([number("x"), number("y"), number("width"), number("height")]);
        }
        return;
    }

    if state.window_request != 0 && request_id == state.window_request {
        state.window_request = 0;
        let mut tracked = Vec::new();
        if value.get("ok").and_then(Value::as_bool) == Some(true) {
            if let Some(list) = value["data"]["windows"].as_array() {
                for entry in list.iter() {
                    let rect = entry["rect"].as_array();
                    let Some(rect) = rect else { continue };
                    if rect.len() < 4 { continue; }
                    let number = |index: usize| rect[index].as_f64().unwrap_or(0.0) as f32;
                    let x = number(0);
                    let y = number(1);
                    let w = number(2);
                    let h = number(3);
                    if w > 40.0 && h > 20.0 {
                        tracked.push(TrackedWindow { rect: [x, y, w, h] });
                    }
                }
            }
        }
        state.tracked = tracked;
    }
}