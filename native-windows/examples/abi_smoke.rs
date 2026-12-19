//! Runtime smoke test for the ABI v1 exports of lib/Windows.dll.
//! Run from the crate root: cargo run --example abi_smoke
use windows_sys::Win32::System::LibraryLoader::{GetProcAddress, LoadLibraryW};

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
    let path = wide(&dll);
    let module = unsafe { LoadLibraryW(path.as_ptr()) };
    if module.is_null() {
        panic!("failed to load {dll}");
    }
    println!("loaded DLL");

    let api_name = b"otools_plugin_native_view_api_v1\0";
    let symbol = unsafe { GetProcAddress(module, api_name.as_ptr()) }
        .expect("missing otools_plugin_native_view_api_v1 export");
    let api_fn: unsafe extern "C" fn() -> *const Vtable = unsafe { std::mem::transmute(symbol) };
    let table = unsafe { api_fn() };
    if table.is_null() {
        panic!("api vtable is null");
    }
    let table = unsafe { &*table };
    assert_eq!(table.version, 1, "unexpected ABI version");
    let create = table.create_view.expect("create_view missing");
    let destroy = table.destroy_view.expect("destroy_view missing");
    let layout = table.layout_view.expect("layout_view missing");
    println!("vtable ok: version={}", table.version);

    let view_id = b"snow-scene";
    let options = br#"{"viewId":"snow-scene","width":320,"height":240,"windowType":"wallpaper"}"#;
    let handle = unsafe { create(view_id.as_ptr(), view_id.len(), options.as_ptr(), options.len()) };
    if handle == 0 {
        panic!("create_view returned 0");
    }
    println!("create_view ok: handle={}", handle);
    unsafe { layout(handle, 320, 240, 1.0) };
    println!("layout_view ok");
    unsafe { destroy(handle) };
    println!("destroy_view ok");

    println!("ABI smoke test passed");
}