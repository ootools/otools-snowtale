//! Mimics the host's native-view window setup and captures the rendered result.
//! Run: cargo run --example wallpaper_probe
use std::ffi::c_void;
use windows_sys::Win32::Foundation::{HWND, LPARAM, POINT, RECT, SIZE, WPARAM};
use windows_sys::Win32::Graphics::Gdi::{
    BitBlt, CreateCompatibleBitmap, CreateCompatibleDC, CreateDIBSection, DeleteDC, DeleteObject,
    GetDC, GetDIBits, ReleaseDC, SelectObject, BITMAPINFO, BITMAPINFOHEADER, DIB_RGB_COLORS,
    HBITMAP, HDC,
};
use windows_sys::Win32::System::LibraryLoader::{GetProcAddress, LoadLibraryW};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    DispatchMessageW, GetMessageW, GetWindowLongPtrW, GetWindowRect, IsWindowVisible,
    GetSystemMetrics, PeekMessageW, SetLayeredWindowAttributes, SetWindowLongPtrW, SetWindowPos, ShowWindow, SM_CXSCREEN, SM_CYSCREEN,
    TranslateMessage, GWL_EXSTYLE, GWL_STYLE, HWND_TOPMOST, LWA_ALPHA, PM_REMOVE, SWP_FRAMECHANGED,
    SWP_NOACTIVATE, SWP_SHOWWINDOW, SW_SHOW, WS_EX_LAYERED, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW,
    WS_EX_TRANSPARENT, WS_POPUP,
};

type ViewHandle = usize;
type CreateViewFn = unsafe extern "C" fn(*const u8, usize, *const u8, usize) -> ViewHandle;
type DestroyViewFn = unsafe extern "C" fn(ViewHandle);
type LayoutViewFn = unsafe extern "C" fn(ViewHandle, u32, u32, f64);
type ViewEventFn = unsafe extern "C" fn(ViewHandle, *const u8, usize);
#[repr(C)]
struct Vtable {
    version: u32,
    create_view: Option<CreateViewFn>,
    destroy_view: Option<DestroyViewFn>,
    layout_view: Option<LayoutViewFn>,
    view_event: Option<ViewEventFn>,
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(std::iter::once(0)).collect()
}

fn main() {
    let dll = std::env::var("SNOWTALE_DLL").unwrap_or_else(|_| "../lib/Windows.dll".into());
    let module = unsafe { LoadLibraryW(wide(&dll).as_ptr()) };
    assert!(!module.is_null(), "failed to load {dll}");
    let symbol = unsafe { GetProcAddress(module, b"otools_plugin_native_view_api_v1\0".as_ptr()) }
        .expect("missing API export");
    let api_fn: unsafe extern "C" fn() -> *const Vtable = unsafe { std::mem::transmute(symbol) };
    let api = unsafe { &*api_fn() };
    println!("api version={}", api.version);

    let width = unsafe { GetSystemMetrics(SM_CXSCREEN) } as u32;
    let height = unsafe { GetSystemMetrics(SM_CYSCREEN) } as u32;
    let options = format!(
        r#"{{"viewId":"snow-scene","width":{},"height":{},"windowType":"wallpaper","transparent":true}}"#,
        width, height
    );
    let handle = unsafe {
        (api.create_view.unwrap())(b"snow-scene".as_ptr(), 10, options.as_ptr(), options.len())
    };
    assert!(handle != 0, "create_view failed");
    let hwnd = handle as HWND;
    println!("create_view handle={handle} screen={width}x{height}");

    // Apply the same styles the Windows host adapter applies.
    unsafe {
        let ex = WS_EX_LAYERED | WS_EX_NOACTIVATE | WS_EX_TRANSPARENT | WS_EX_TOOLWINDOW;
        SetWindowLongPtrW(hwnd, GWL_EXSTYLE, ex as isize);
        SetWindowLongPtrW(hwnd, GWL_STYLE, WS_POPUP as isize);
        // probe: skip host-style SetLayeredWindowAttributes to test per-pixel alpha
        SetWindowPos(
            hwnd,
            HWND_TOPMOST,
            0,
            0,
            width as i32,
            height as i32,
            SWP_FRAMECHANGED | SWP_SHOWWINDOW | SWP_NOACTIVATE,
        );
        (api.layout_view.unwrap())(handle, width, height, 1.0);
        ShowWindow(hwnd, SW_SHOW);
    }

    // Pump messages for ~2s so WM_TIMER renders.
    let mut msg = unsafe { std::mem::zeroed() };
    for _ in 0..120 {
        while unsafe { PeekMessageW(&mut msg, std::ptr::null_mut(), 0, 0, PM_REMOVE) } != 0 {
            unsafe {
                TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }
        }
        std::thread::sleep(std::time::Duration::from_millis(16));
    }

    let mut rect: RECT = unsafe { std::mem::zeroed() };
    unsafe { GetWindowRect(hwnd, &mut rect) };
    println!(
        "visible={} rect=({}, {}, {}, {})",
        unsafe { IsWindowVisible(hwnd) },
        rect.left,
        rect.top,
        rect.right - rect.left,
        rect.bottom - rect.top
    );

    // Capture a 200x200 region of the screen near the bottom centre to a BMP.
    let sample_w = 1920i32;
    let sample_h = 1080i32;
    let x = 0;
    let y = 0;
    unsafe {
        let screen = GetDC(std::ptr::null_mut());
        let mem = CreateCompatibleDC(screen);
        let bmp = CreateCompatibleBitmap(screen, sample_w, sample_h);
        let old = SelectObject(mem, bmp);
        BitBlt(mem, 0, 0, sample_w, sample_h, screen, x, y, 0x00CC0020);
        let mut info: BITMAPINFO = unsafe { std::mem::zeroed() };
        info.bmiHeader.biSize = std::mem::size_of::<BITMAPINFOHEADER>() as u32;
        info.bmiHeader.biWidth = sample_w;
        info.bmiHeader.biHeight = -sample_h;
        info.bmiHeader.biPlanes = 1;
        info.bmiHeader.biBitCount = 32;
        info.bmiHeader.biCompression = 0;
        let mut pixels = vec![0u8; (sample_w * sample_h * 4) as usize];
        GetDIBits(mem, bmp, 0, sample_h as u32, pixels.as_mut_ptr() as *mut c_void, &mut info, DIB_RGB_COLORS);
        let path = "E:\\Temp\\snowtale-capture.bmp";
        let mut file = Vec::new();
        let data_size = pixels.len() as u32;
        file.extend_from_slice(b"BM");
        file.extend_from_slice(&(54 + data_size).to_le_bytes());
        file.extend_from_slice(&[0u8; 4]);
        file.extend_from_slice(&54u32.to_le_bytes());
        file.extend_from_slice(&40u32.to_le_bytes());
        file.extend_from_slice(&sample_w.to_le_bytes());
        file.extend_from_slice(&sample_h.to_le_bytes());
        file.extend_from_slice(&1u16.to_le_bytes());
        file.extend_from_slice(&32u16.to_le_bytes());
        file.extend_from_slice(&0u32.to_le_bytes());
        file.extend_from_slice(&data_size.to_le_bytes());
        file.extend_from_slice(&[0u8; 16]);
        file.extend_from_slice(&pixels);
        std::fs::write(path, &file).unwrap();
        println!("captured {path}");
        SelectObject(mem, old);
        DeleteObject(bmp);
        DeleteDC(mem);
        ReleaseDC(std::ptr::null_mut(), screen);
    }
    unsafe { (api.destroy_view.unwrap())(handle) };
}