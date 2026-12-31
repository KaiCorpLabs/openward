//! The Android Keystore, through the app's own `VaultKeystore` (Kotlin),
//! called over JNI. The Keystore keeps an AES key that never leaves the
//! secure hardware; with it `VaultKeystore` encrypts the 32-byte random key
//! that unlocks the vault, behind BiometricPrompt for [`super::native`] and
//! without a prompt for [`super::device`]. The key comes back here and never
//! crosses into Dart.
//!
//! `vaelik-ffi` hands over the Java VM and the class from `JNI_OnLoad`,
//! which runs when the activity loads the library (`MainActivity.kt`).
use super::native::{Error, Key};
use jni::objects::{JByteArray, JClass};
use jni::refs::Global;
use jni::strings::JNIStr;
use jni::{JValue, JavaVM, jni_sig, jni_str};
use std::sync::OnceLock;
use zeroize::Zeroizing;

/// The class the activity defines: `com.hesperialabs.vaelik.VaultKeystore`.
pub const CLASS: &JNIStr = jni_str!("com/hesperialabs/vaelik/VaultKeystore");

static BRIDGE: OnceLock<(JavaVM, Global<JClass<'static>>)> = OnceLock::new();

/// Called once, from `JNI_OnLoad`, with the class found on the loading
/// thread: other threads see only the system class loader.
pub fn init(vm: JavaVM, class: Global<JClass<'static>>) {
    let _ = BRIDGE.set((vm, class));
}

/// What `VaultKeystore` answers in one byte when there is no key.
fn failure(code: u8) -> Error {
    match code {
        1 => Error::Cancelled,
        2 => Error::Unavailable,
        3 => Error::Missing,
        _ => Error::Failed("Android Keystore".into()),
    }
}

/// Calls `VaultKeystore.<method>(id, biometric): byte[]`.
fn call(method: &JNIStr, id: &str, biometric: bool) -> Result<Zeroizing<Vec<u8>>, Error> {
    let (vm, class) = BRIDGE.get().ok_or(Error::Unavailable)?;
    vm.attach_current_thread_for_scope(|env| -> jni::errors::Result<_> {
        let id = env.new_string(id)?;
        let answer = env.call_static_method(
            &**class,
            method,
            jni_sig!("(Ljava/lang/String;Z)[B"),
            &[JValue::Object(&id), JValue::Bool(biometric)],
        )?;
        let array = JByteArray::cast_local(env, answer.l()?)?;
        Ok(Zeroizing::new(env.convert_byte_array(&array)?))
    })
    .map_err(|e| Error::Failed(format!("JNI: {e}")))
}

fn key(method: &JNIStr, id: &str, biometric: bool) -> Result<Key, Error> {
    let bytes = call(method, id, biometric)?;
    match bytes.len() {
        32 => {
            let mut key = Zeroizing::new([0; 32]);
            key.copy_from_slice(&bytes);
            Ok(key)
        }
        1 => Err(failure(bytes[0])),
        _ => Err(Error::Failed("Android Keystore: invalid key length".into())),
    }
}

/// Makes a new key for `id`: behind the fingerprint or the face when
/// `biometric`, which asks for it once to encrypt.
pub fn create(id: &str, biometric: bool) -> Result<Key, Error> {
    key(jni_str!("create"), id, biometric)
}

/// The key of `id`, asking for the fingerprint or the face when
/// `biometric`.
pub fn read(id: &str, biometric: bool) -> Result<Key, Error> {
    key(jni_str!("read"), id, biometric)
}

/// Forgets the key of `id` and its Keystore key. Missing is no error.
pub fn remove(id: &str, biometric: bool) -> Result<(), Error> {
    let bytes = call(jni_str!("remove"), id, biometric)?;
    match bytes.first() {
        None | Some(3) => Ok(()),
        Some(&code) => Err(failure(code)),
    }
}
