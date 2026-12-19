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
};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    AppendMenuW, CreatePopupMenu, CreateWindowExW, DefWindowProcW, DestroyWindow,
    KillTimer, PostQuitMessage, RegisterClassExW, SetForegroundWindow, SetWindowLongPtrW,
    ShowWindow, TrackPopupMenu, UpdateLayeredWindow, WNDCLASSEXW, GWLP_USERDATA,
    MF_STRING, SW_SHOW, TPM_RIGHTBUTTON, ULW_ALPHA, GetWindowLongPtrW, GetCursorPos, GWL_EXSTYLE, WM_LBUTTONDOWN, WM_LBUTTONUP, WM_MOUSEMOVE,
    WM_CLOSE, WM_COMMAND, WM_DESTROY, WM_RBUTTONUP, WM_TIMER, WM_USER, WS_EX_LAYERED,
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
            "settings" => json!({"ok": true, "data": {"enabled": true}}),
            "configure" | "setLocalPaths" | "trigger" | "resetSettings" | "musicAction" | "openSettings" => {
                json!({"ok": true, "data": {}})
            }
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
        WM_DESTROY => {
            PostQuitMessage(0);
            0
        }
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
    (0..count)
        .map(|i| {
            let seed = (i as f32 * 37.17) % 1.0;
            Flake {
                x: seed * width as f32,
                y: ((i as f32 * 71.31) % height as f32),
                radius: 1.0 + ((i * 7) % 23) as f32 / 10.0,
                speed: 18.0 + ((i * 13) % 60) as f32,
                drift: -12.0 + ((i * 17) % 24) as f32,
                depth: 0.35 + ((i * 29) % 100) as f32 / 100.0 * 0.65,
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
fn blend_pixel(bits: &mut [u8], width: u32, x: i32, y: i32, color: (u8, u8, u8, u8)) {
    if x < 0 || y < 0 || x >= width as i32 {
        return;
    }
    let index = (y as usize * width as usize + x as usize) * 4;
    if index + 3 >= bits.len() {
        return;
    }
    let (r, g, b, a) = color;
    if a >= bits[index + 3] {
        bits[index] = b;
        bits[index + 1] = g;
        bits[index + 2] = r;
        bits[index + 3] = a;
    }
}

fn draw_disk(bits: &mut [u8], width: u32, height: u32, cx: f32, cy: f32, radius: f32, alpha: u8) {
    let r = radius.ceil() as i32 + 1;
    for y in (cy as i32 - r)..=(cy as i32 + r) {
        if y < 0 || y >= height as i32 {
            continue;
        }
        for x in (cx as i32 - r)..=(cx as i32 + r) {
            let dx = x as f32 - cx;
            let dy = y as f32 - cy;
            if dx * dx + dy * dy <= radius * radius {
                blend_pixel(bits, width, x, y, (255, 252, 244, alpha));
            }
        }
    }
}

fn draw_bank(bits: &mut [u8], width: u32, height: u32, bank: &[f32], origin_x: f32, band_width: f32, base_y: f32) {
    if bank.is_empty() {
        return;
    }
    let step = band_width / bank.len() as f32;
    for (i, value) in bank.iter().enumerate() {
        let x = (origin_x + i as f32 * step) as i32;
        for y in (base_y - *value) as i32..=base_y as i32 {
            if y >= 0 && y < height as i32 {
                blend_pixel(bits, width, x, y, (252, 252, 255, 248));
            }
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

fn draw_line(bits: &mut [u8], width: u32, height: u32, x0: f32, y0: f32, x1: f32, y1: f32, thickness: f32, color: (u8, u8, u8, u8)) {
    let steps = ((x1 - x0).abs().max((y1 - y0).abs())).ceil() as usize + 1;
    for i in 0..steps {
        let t = i as f32 / steps as f32;
        let x = x0 + (x1 - x0) * t;
        let y = y0 + (y1 - y0) * t;
        draw_disk(bits, width, height, x, y, thickness * 0.5, color.3);
    }
}

fn draw_ellipse(bits: &mut [u8], width: u32, _height: u32, cx: f32, cy: f32, rx: f32, ry: f32, color: (u8, u8, u8, u8)) {
    if rx <= 0.0 || ry <= 0.0 { return; }
    for y in (cy - ry) as i32..=(cy + ry) as i32 {
        for x in (cx - rx) as i32..=(cx + rx) as i32 {
            let dx = (x as f32 - cx) / rx;
            let dy = (y as f32 - cy) / ry;
            if dx * dx + dy * dy <= 1.0 {
                blend_pixel(bits, width, x, y, color);
            }
        }
    }
}

fn draw_rect(bits: &mut [u8], width: u32, _height: u32, x: i32, y: i32, w: i32, h: i32, color: (u8, u8, u8, u8)) {
    for py in y..(y + h) {
        for px in x..(x + w) {
            blend_pixel(bits, width, px, py, color);
        }
    }
}

fn draw_garland(bits: &mut [u8], width: u32, height: u32, left: f32, right: f32, base_y: f32, time: f32) {
    if right - left < 60.0 { return; }
    let wire = (26, 58, 40, 190);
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
            draw_line(bits, width, height, x0 + a * span, ya, x0 + b * span, yb, 1.5, wire);
        }
        for bulb in 0..5 {
            let t = (bulb as f32 + 0.5) / 5.0;
            let bx = x0 + t * span;
            let by = base_y + (t * 3.14159).sin() * 9.0 + 3.0;
            let twinkle = ((time * 2.2 + (swag * 5 + bulb) as f32 * 0.9).sin() + 1.0) * 0.5;
            let c = colors[(swag + bulb) % colors.len()];
            draw_ellipse(bits, width, height, bx, by, 6.0 + twinkle, 6.0 + twinkle, (c.0, c.1, c.2, 45));
            draw_ellipse(bits, width, height, bx, by, 3.0 + twinkle, 3.0 + twinkle, (c.0, c.1, c.2, 220));
        }
    }
}

fn draw_snowman(bits: &mut [u8], width: u32, height: u32, cx: f32, base_y: f32, time: f32) {
    let hop = (time * 1.3).sin().abs() * 6.0;
    let y = base_y - hop;
    let white = (252, 252, 255, 240);
    let dark = (40, 44, 52, 240);
    draw_ellipse(bits, width, height, cx, y - 9.0, 12.0, 11.0, white);
    draw_ellipse(bits, width, height, cx, y - 25.0, 8.0, 8.0, white);
    draw_rect(bits, width, height, cx as i32 - 9, (y - 33.0) as i32, 18, 3, dark);
    draw_rect(bits, width, height, cx as i32 - 6, (y - 41.0) as i32, 12, 9, dark);
    draw_line(bits, width, height, cx - 7.0, y - 18.0, cx + 7.0, y - 18.0, 3.0, (190, 35, 50, 235));
    draw_ellipse(bits, width, height, cx - 3.0, y - 27.0, 1.3, 1.3, dark);
    draw_ellipse(bits, width, height, cx + 3.0, y - 27.0, 1.3, 1.3, dark);
    draw_ellipse(bits, width, height, cx, y - 19.0, 1.2, 1.2, dark);
    draw_ellipse(bits, width, height, cx, y - 13.0, 1.2, 1.2, dark);
    draw_line(bits, width, height, cx + 1.0, y - 24.0, cx + 9.0, y - 22.0, 2.0, (235, 130, 45, 240));
}

fn draw_sleigh(bits: &mut [u8], width: u32, height: u32, x: f32, y: f32, time: f32) {
    let red = (186, 30, 44, 235);
    let gold = (244, 188, 60, 235);
    let brown = (110, 58, 28, 235);
    let white = (250, 248, 242, 220);
    // Reindeer team: four simple silhouettes with antlers.
    for i in 0..4 {
        let dx = x - 34.0 - i as f32 * 22.0;
        let dy = y + (time * 1.6 + i as f32 * 0.8).sin() * 5.0;
        draw_ellipse(bits, width, height, dx, dy, 7.0, 4.0, brown);
        draw_ellipse(bits, width, height, dx + 6.0, dy - 5.0, 3.0, 3.0, brown);
        draw_line(bits, width, height, dx - 4.0, dy + 2.0, dx - 6.0, dy + 9.0, 1.5, brown);
        draw_line(bits, width, height, dx + 3.0, dy + 2.0, dx + 5.0, dy + 9.0, 1.5, brown);
        draw_line(bits, width, height, dx + 5.0, dy - 7.0, dx + 8.0, dy - 12.0, 1.2, brown);
        draw_line(bits, width, height, dx + 8.0, dy - 12.0, dx + 11.0, dy - 9.0, 1.2, brown);
    }
    // Sleigh body and runners.
    draw_rect(bits, width, height, x as i32 - 18, y as i32 - 10, 36, 16, red);
    draw_line(bits, width, height, x - 24.0, y + 8.0, x + 22.0, y + 8.0, 2.0, gold);
    draw_line(bits, width, height, x + 18.0, y - 12.0, x + 26.0, y - 20.0, 2.0, gold);
    // Santa.
    draw_ellipse(bits, width, height, x, y - 18.0, 7.0, 8.0, red);
    draw_ellipse(bits, width, height, x, y - 27.0, 4.0, 4.0, (240, 200, 165, 235));
    draw_ellipse(bits, width, height, x, y - 31.0, 5.0, 3.0, white);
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
    debug_line("render called");

    if state.bits == 0 || state.width == 0 || state.height == 0 {
        return;
    }
    let width = state.width as usize;
    let height = state.height as usize;
    let bits = unsafe { std::slice::from_raw_parts_mut(state.bits as *mut u8, width * height * 4) };
    bits.fill(0);

    let now = Instant::now();
    let dt = now.duration_since(state.last_tick).as_secs_f32().min(0.05);
    state.last_tick = now;
    state.time += dt;
    if state.window_request == 0 && state.time - state.window_asked > 2.0 {
        state.window_asked = state.time;
        state.window_request = post_host_call(state.hwnd as ViewHandle, "window.list", json!({}));
    }
    let wind = (state.time * 0.7).sin() * 8.0;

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
            draw_disk(bits, state.width, state.height, flake.x, flake.y, flake.radius * flake.depth, (150.0 + 105.0 * flake.depth) as u8);
        }
    }

    // Two independent snow banks, like upstream/macOS: a full-width ground
    // bank at the screen bottom AND a Dock/taskbar bank on its top edge.
    let dock = state.dock;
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
            *value = (*value + 0.12).min(34.0);
        }
        if let Some([dx, _, dw, _]) = dock_band {
            if flake.x >= dx && flake.x <= dx + dw {
                let d = (((flake.x - dx) / dw) * dock_len as f32) as usize;
                if let Some(value) = state.dock_bank.get_mut(d.min(dock_len - 1)) {
                    *value = (*value + 0.12).min(34.0);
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
    draw_garland(bits, state.width, state.height, 22.0, state.width as f32 - 22.0, 10.0, state.time);
    draw_snowman(bits, state.width, state.height, (band_left + band_right) * 0.5, ground_base_y - 3.0, state.time);
    state.sleigh_x += 92.0 * dt;
    if state.sleigh_x > state.width as f32 + 180.0 {
        state.sleigh_x = -180.0;
    }
    // macOS: sleigh rig is at size.height * 0.80 (SpriteKit bottom-left origin)
    // => 20% down from the top in our top-left DIB coordinates.
    let sleigh_y = state.height as f32 * 0.20 + (state.time * 1.1).sin() * 7.0;
    draw_sleigh(bits, state.width, state.height, state.sleigh_x, sleigh_y, state.time);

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
        std::thread::sleep(std::time::Duration::from_millis(66));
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
        let Ok(mut map) = views().lock() else { continue };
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
    let state = views().lock().ok().and_then(|mut map| map.remove(&handle));
    if let Some(state) = state {
        if state.tray {
            let mut icon: NOTIFYICONDATAW = std::mem::zeroed();
            icon.cbSize = std::mem::size_of::<NOTIFYICONDATAW>() as u32;
            icon.hWnd = state.hwnd as HWND;
            icon.uID = 1;
            Shell_NotifyIconW(NIM_DELETE, &icon);
        }
        KillTimer(state.hwnd as HWND, 1);
        if state.dib != 0 {
            DeleteObject(state.dib as HBITMAP);
        }
        if state.hdc != 0 {
            DeleteDC(state.hdc as HDC);
        }
        DestroyWindow(state.hwnd as HWND);
    }
}

unsafe extern "C" fn layout_view(handle: ViewHandle, width: u32, height: u32, scale: f64) {
    let Ok(mut map) = views().lock() else { return };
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
    let Ok(mut map) = views().lock() else { return };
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