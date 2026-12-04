// License: GNU AGPL, version 3 or later; http://www.gnu.org/licenses/agpl.html

//! A C interface over Anki's backend, modelled on vendor/anki/pylib/rsbridge.
//!
//! The backend speaks protobuf: every call is (service index, method index,
//! encoded request) -> encoded response, or an encoded `BackendError`. This
//! file only moves bytes across the boundary; the Swift side encodes and
//! decodes the messages.

use std::panic::catch_unwind;
use std::panic::AssertUnwindSafe;
use std::ptr;
use std::slice;

use anki::backend::init_backend;
use anki::backend::Backend;

/// Bytes owned by Rust. Free with `anki_buffer_free`.
#[repr(C)]
pub struct AnkiBuffer {
    pub ptr: *mut u8,
    pub len: usize,
}

impl AnkiBuffer {
    fn from_vec(bytes: Vec<u8>) -> Self {
        let boxed = bytes.into_boxed_slice();
        let len = boxed.len();
        AnkiBuffer {
            ptr: Box::into_raw(boxed) as *mut u8,
            len,
        }
    }
}

/// Result codes of `anki_backend_run`.
const RUN_OK: i32 = 0;
/// The output buffer holds an encoded `anki.backend.BackendError`.
const RUN_BACKEND_ERROR: i32 = 1;
/// Rust panicked. The output buffer holds a UTF-8 message.
const RUN_PANIC: i32 = 2;

unsafe fn input_slice<'a>(ptr: *const u8, len: usize) -> &'a [u8] {
    if ptr.is_null() || len == 0 {
        &[]
    } else {
        slice::from_raw_parts(ptr, len)
    }
}

fn panic_message(payload: Box<dyn std::any::Any + Send>) -> String {
    if let Some(s) = payload.downcast_ref::<&str>() {
        s.to_string()
    } else if let Some(s) = payload.downcast_ref::<String>() {
        s.clone()
    } else {
        "Rust panic".to_string()
    }
}

/// Creates a backend from an encoded `anki.backend.BackendInit`.
///
/// Returns NULL on failure, with a UTF-8 message in `out_error`.
#[no_mangle]
pub unsafe extern "C" fn anki_backend_open(
    init: *const u8,
    init_len: usize,
    out_error: *mut AnkiBuffer,
) -> *mut Backend {
    let init = input_slice(init, init_len);
    let result = catch_unwind(|| init_backend(init)).unwrap_or_else(|p| Err(panic_message(p)));
    match result {
        Ok(backend) => Box::into_raw(Box::new(backend)),
        Err(message) => {
            if !out_error.is_null() {
                *out_error = AnkiBuffer::from_vec(message.into_bytes());
            }
            ptr::null_mut()
        }
    }
}

/// Frees a backend. Close the collection first.
#[no_mangle]
pub unsafe extern "C" fn anki_backend_free(backend: *mut Backend) {
    if !backend.is_null() {
        drop(Box::from_raw(backend));
    }
}

/// Runs one backend method. Safe to call from any thread; the backend
/// serialises access to the collection itself.
///
/// Returns `RUN_OK`, `RUN_BACKEND_ERROR` or `RUN_PANIC`, with the response,
/// encoded error or panic message in `out`.
#[no_mangle]
pub unsafe extern "C" fn anki_backend_run(
    backend: *const Backend,
    service: u32,
    method: u32,
    input: *const u8,
    input_len: usize,
    out: *mut AnkiBuffer,
) -> i32 {
    let backend = &*backend;
    let input = input_slice(input, input_len);
    let result = catch_unwind(AssertUnwindSafe(|| {
        backend.run_service_method(service, method, input)
    }));
    let (code, bytes) = match result {
        Ok(Ok(bytes)) => (RUN_OK, bytes),
        Ok(Err(error_bytes)) => (RUN_BACKEND_ERROR, error_bytes),
        Err(payload) => (RUN_PANIC, panic_message(payload).into_bytes()),
    };
    *out = AnkiBuffer::from_vec(bytes);
    code
}

/// Runs one request of Anki's database proxy, a JSON-encoded `DbRequest`
/// (rslib/src/backend/dbproxy.rs), as pylib's rsbridge `db_command` does.
///
/// Returns `RUN_OK`, `RUN_BACKEND_ERROR` or `RUN_PANIC`, with the JSON
/// result, encoded error or panic message in `out`.
#[no_mangle]
pub unsafe extern "C" fn anki_backend_db_command(
    backend: *const Backend,
    input: *const u8,
    input_len: usize,
    out: *mut AnkiBuffer,
) -> i32 {
    let backend = &*backend;
    let input = input_slice(input, input_len);
    let result = catch_unwind(AssertUnwindSafe(|| backend.run_db_command_bytes(input)));
    let (code, bytes) = match result {
        Ok(Ok(bytes)) => (RUN_OK, bytes),
        Ok(Err(error_bytes)) => (RUN_BACKEND_ERROR, error_bytes),
        Err(payload) => (RUN_PANIC, panic_message(payload).into_bytes()),
    };
    *out = AnkiBuffer::from_vec(bytes);
    code
}

/// Frees bytes returned by the functions above.
#[no_mangle]
pub unsafe extern "C" fn anki_buffer_free(buffer: AnkiBuffer) {
    if !buffer.ptr.is_null() {
        drop(Box::from_raw(ptr::slice_from_raw_parts_mut(
            buffer.ptr, buffer.len,
        )));
    }
}

/// Git hash of the Anki source the core was built from. Returns a
/// NUL-terminated string that the caller must free with `anki_buffer_free`
/// (the length includes the NUL).
#[no_mangle]
pub extern "C" fn anki_buildhash() -> AnkiBuffer {
    let mut bytes = anki::version::buildhash().as_bytes().to_vec();
    bytes.push(0);
    AnkiBuffer::from_vec(bytes)
}
