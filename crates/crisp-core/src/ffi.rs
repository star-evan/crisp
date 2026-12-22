use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use std::slice;

use crate::engine::CrispEngine;
use crate::models::FilterTab;

pub struct CrispHandle {
    pub(crate) engine: CrispEngine,
}

fn cstr_to_str<'a>(ptr: *const c_char) -> &'a str {
    if ptr.is_null() {
        return "";
    }
    unsafe { CStr::from_ptr(ptr) }.to_str().unwrap_or("")
}

fn to_c_json<T: serde::Serialize>(val: &T) -> *mut c_char {
    match serde_json::to_string(val) {
        Ok(json) => CString::new(json)
            .unwrap_or_else(|_| CString::new("{}").unwrap())
            .into_raw(),
        Err(_) => std::ptr::null_mut(),
    }
}

#[no_mangle]
pub extern "C" fn crisp_engine_open(data_dir: *const c_char) -> *mut CrispHandle {
    let path = cstr_to_str(data_dir);
    if path.is_empty() {
        return std::ptr::null_mut();
    }
    match CrispEngine::open(path) {
        Ok(engine) => Box::into_raw(Box::new(CrispHandle { engine })),
        Err(_) => std::ptr::null_mut(),
    }
}

#[no_mangle]
pub unsafe extern "C" fn crisp_engine_close(handle: *mut CrispHandle) {
    if !handle.is_null() {
        drop(Box::from_raw(handle));
    }
}

#[no_mangle]
pub unsafe extern "C" fn crisp_string_free(ptr: *mut c_char) {
    if !ptr.is_null() {
        drop(CString::from_raw(ptr));
    }
}

#[no_mangle]
pub unsafe extern "C" fn crisp_engine_set_max_items(handle: *mut CrispHandle, max_items: usize) {
    if let Some(h) = handle.as_ref() {
        h.engine.set_max_items(max_items);
    }
}

#[no_mangle]
pub unsafe extern "C" fn crisp_engine_ingest_text(
    handle: *mut CrispHandle,
    text: *const c_char,
    source_app: *const c_char,
    source_bundle_id: *const c_char,
) -> *mut c_char {
    let Some(h) = handle.as_ref() else {
        return std::ptr::null_mut();
    };
    let res = h.engine.ingest_text(
        cstr_to_str(text),
        cstr_to_str(source_app),
        cstr_to_str(source_bundle_id),
    );
    match res {
        Ok(r) => to_c_json(&r),
        Err(_) => std::ptr::null_mut(),
    }
}

#[no_mangle]
pub unsafe extern "C" fn crisp_engine_ingest_files(
    handle: *mut CrispHandle,
    paths_newline_joined: *const c_char,
    source_app: *const c_char,
    source_bundle_id: *const c_char,
) -> *mut c_char {
    let Some(h) = handle.as_ref() else {
        return std::ptr::null_mut();
    };
    let raw = cstr_to_str(paths_newline_joined);
    let paths: Vec<String> = raw
        .lines()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .collect();
    match h.engine.ingest_files(
        &paths,
        cstr_to_str(source_app),
        cstr_to_str(source_bundle_id),
    ) {
        Ok(r) => to_c_json(&r),
        Err(_) => std::ptr::null_mut(),
    }
}

#[no_mangle]
pub unsafe extern "C" fn crisp_engine_ingest_image(
    handle: *mut CrispHandle,
    image_ptr: *const u8,
    image_len: usize,
    thumb_ptr: *const u8,
    thumb_len: usize,
    ext: *const c_char,
    width: u32,
    height: u32,
    dhash: u64,
    source_app: *const c_char,
    source_bundle_id: *const c_char,
) -> *mut c_char {
    let Some(h) = handle.as_ref() else {
        return std::ptr::null_mut();
    };
    if image_ptr.is_null() || image_len == 0 {
        return std::ptr::null_mut();
    }
    let image_bytes = slice::from_raw_parts(image_ptr, image_len);
    let thumb_bytes = if thumb_ptr.is_null() || thumb_len == 0 {
        &[]
    } else {
        slice::from_raw_parts(thumb_ptr, thumb_len)
    };

    match h.engine.ingest_image(
        image_bytes,
        thumb_bytes,
        cstr_to_str(ext),
        width,
        height,
        dhash,
        cstr_to_str(source_app),
        cstr_to_str(source_bundle_id),
    ) {
        Ok(r) => to_c_json(&r),
        Err(_) => std::ptr::null_mut(),
    }
}

#[no_mangle]
pub unsafe extern "C" fn crisp_engine_update_ocr(
    handle: *mut CrispHandle,
    item_id: i64,
    ocr_text: *const c_char,
) -> bool {
    let Some(h) = handle.as_ref() else {
        return false;
    };
    h.engine
        .update_ocr_text(item_id, cstr_to_str(ocr_text))
        .unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn crisp_engine_search(
    handle: *mut CrispHandle,
    query: *const c_char,
    filter_tab: u8,
    limit: usize,
) -> *mut c_char {
    let Some(h) = handle.as_ref() else {
        return std::ptr::null_mut();
    };
    let resp = h
        .engine
        .search(cstr_to_str(query), FilterTab::from_u8(filter_tab), limit);
    to_c_json(&resp)
}

#[no_mangle]
pub unsafe extern "C" fn crisp_engine_get_detail(
    handle: *mut CrispHandle,
    item_id: i64,
) -> *mut c_char {
    let Some(h) = handle.as_ref() else {
        return std::ptr::null_mut();
    };
    match h.engine.get_detail(item_id) {
        Ok(Some(detail)) => to_c_json(&detail),
        _ => std::ptr::null_mut(),
    }
}

#[no_mangle]
pub unsafe extern "C" fn crisp_engine_touch(handle: *mut CrispHandle, item_id: i64) -> bool {
    let Some(h) = handle.as_ref() else {
        return false;
    };
    h.engine.touch_item(item_id).unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn crisp_engine_toggle_pin(handle: *mut CrispHandle, item_id: i64) -> bool {
    let Some(h) = handle.as_ref() else {
        return false;
    };
    h.engine.toggle_pin(item_id).unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn crisp_engine_delete(handle: *mut CrispHandle, item_id: i64) -> bool {
    let Some(h) = handle.as_ref() else {
        return false;
    };
    h.engine.delete_item(item_id).unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn crisp_engine_clear_unpinned(handle: *mut CrispHandle) -> usize {
    let Some(h) = handle.as_ref() else {
        return 0;
    };
    h.engine.clear_unpinned().unwrap_or(0)
}

#[no_mangle]
pub unsafe extern "C" fn crisp_engine_stats(handle: *mut CrispHandle) -> *mut c_char {
    let Some(h) = handle.as_ref() else {
        return std::ptr::null_mut();
    };
    to_c_json(&h.engine.stats())
}

#[no_mangle]
pub unsafe extern "C" fn crisp_engine_import_maccy(
    handle: *mut CrispHandle,
    sqlite_path: *const c_char,
) -> *mut c_char {
    let Some(h) = handle.as_ref() else {
        return std::ptr::null_mut();
    };
    match h.engine.import_maccy_db(cstr_to_str(sqlite_path)) {
        Ok(report) => to_c_json(&report),
        Err(_) => std::ptr::null_mut(),
    }
}
