//! Hands the Java VM to the core when `MainActivity` loads this library
//! with `System.loadLibrary`, before Flutter opens it: the Android Keystore
//! is reached through the app's `VaultKeystore` (openward-app's
//! `security::android`).
use jni::JavaVM;
use jni::sys::{JNI_VERSION_1_6, jint};
use std::ffi::c_void;

/// Called by the VM on `System.loadLibrary`. The class is looked up here,
/// on the loading thread, the one that sees the app's class loader. Without
/// it the library still loads: the Keystore is then "unavailable".
///
/// # Safety
/// Android passes the live VM pointer when it loads this library.
#[unsafe(no_mangle)]
pub unsafe extern "system" fn JNI_OnLoad(raw: *mut jni::sys::JavaVM, _: *mut c_void) -> jint {
    // SAFETY: the VM owns this pointer for the lifetime of the library.
    let vm = unsafe { JavaVM::from_raw(raw) };
    let class = vm.attach_current_thread_for_scope(|env| {
        let class = env.find_class(openward_app::security::android::CLASS)?;
        env.new_global_ref(class)
    });
    if let Ok(class) = class {
        openward_app::security::android::init(vm, class);
    }
    JNI_VERSION_1_6
}
