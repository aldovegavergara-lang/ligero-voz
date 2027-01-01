use serde_json::{json, Value};
use std::{ffi::CString, os::raw::c_char, ptr, slice};
use tokenizers::Tokenizer;
#[no_mangle]
pub unsafe extern "C" fn lex_load(data: *const u8, n: usize) -> *mut Tokenizer {
    std::panic::catch_unwind(|| {
        tokenizers::utils::parallelism::set_parallelism(false);
        Tokenizer::from_bytes(slice::from_raw_parts(data, n))
            .map(|t| Box::into_raw(Box::new(t)))
            .unwrap_or(ptr::null_mut())
    })
    .unwrap_or(ptr::null_mut())
}
#[no_mangle]
pub unsafe extern "C" fn lex_run(t: *const Tokenizer, data: *const u8, n: usize) -> *mut c_char {
    std::panic::catch_unwind(|| -> Option<*mut c_char> {
        let t = t.as_ref()?;
        let q: Value = serde_json::from_slice(slice::from_raw_parts(data, n)).ok()?;
        let r = if let Some(s) = q["encode"].as_str() {
            json!(t.encode(s, false).ok()?.get_ids())
        } else if let Some(s) = q["id"].as_str() {
            json!(t.token_to_id(s))
        } else {
            let ids: Vec<u32> = serde_json::from_value(q["decode"].clone()).ok()?;
            json!(t.decode(&ids, true).ok()?)
        };
        Some(CString::new(r.to_string()).ok()?.into_raw())
    })
    .ok()
    .flatten()
    .unwrap_or(ptr::null_mut())
}
#[no_mangle]
pub unsafe extern "C" fn lex_free(p: *mut c_char) {
    drop(CString::from_raw(p))
}
#[no_mangle]
pub unsafe extern "C" fn lex_drop(t: *mut Tokenizer) {
    drop(Box::from_raw(t))
}
