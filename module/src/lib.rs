use android_logger::Config;
use jni::EnvUnowned;
use log::{debug, error, info, LevelFilter};
use std::os::unix::net::UnixStream;
use zygisk_api::{
    api::{v4::ZygiskOption, ZygiskApi, V4},
    raw::ZygiskRaw,
    register_companion, register_module, ZygiskModule,
};

mod config;
use config::XMSF_PACKAGE_NAME;
mod hook;
mod protocol;
mod server;

#[derive(Default)]
struct MiPushZygiskModule;

impl ZygiskModule for MiPushZygiskModule {
    type Api = V4;

    fn pre_app_specialize<'a>(
        &self,
        mut api: ZygiskApi<'a, V4>,
        mut env: EnvUnowned<'a>,
        args: &'a mut <V4 as ZygiskRaw<'_>>::AppSpecializeArgs,
    ) {
        // Until this process is confirmed as a hook target the module may be
        // unloaded below, so nothing may leave a TLS destructor pointing into it.
        tls::strip_destructors();

        android_logger::init_once(
            Config::default()
                .with_max_level(LevelFilter::Debug)
                .with_tag("MiPushZygisk"),
        );

        // Read through the raw JNIEnv: jni's AttachGuard touches thread_local!
        // state (see `tls`).
        let raw_env = env.as_raw();
        let process_name = jstring_to_string_raw(raw_env, args.nice_name);
        let app_data_dir = jstring_to_string_raw(raw_env, args.app_data_dir);
        if process_name.is_empty() || app_data_dir.is_empty() {
            api.set_option(ZygiskOption::DlCloseModuleLibrary);
            return;
        }

        let package_name = parse_package_name(&app_data_dir);
        debug!("pre_app_specialize pkg={package_name} process={process_name}");

        let runtime_config = if package_name == XMSF_PACKAGE_NAME {
            None
        } else {
            query_runtime_config(&mut api, package_name, &process_name)
        };
        let should_hook = package_name == XMSF_PACKAGE_NAME
            || runtime_config
                .as_ref()
                .is_some_and(|config| config.should_hook);

        if !should_hook {
            api.set_option(ZygiskOption::DlCloseModuleLibrary);
            return;
        }

        // Staying resident: jni's TLS destructors are valid and useful from here on.
        tls::keep_destructors();
        info!("spoof Xiaomi props for pkg={package_name} process={process_name}");

        let profile = runtime_config
            .as_ref()
            .map_or(config::Profile::Miui14, |config| {
                config::Profile::from_wire(config.profile)
            });
        let device_config = runtime_config
            .as_ref()
            .and_then(|config| std::str::from_utf8(&config.device_config).ok());
        let props = config::get_properties_for_package(package_name, profile, device_config);
        let observe = runtime_config
            .as_ref()
            .is_some_and(|config| config.observe);

        env.with_env_no_catch(|env| {
            if !props.build_properties.is_empty() || !props.build_version_properties.is_empty() {
                hook::hook_build(env, props.build_properties, props.build_version_properties);
            }

            if !props.system_properties.is_empty() {
                let unowned = unsafe { EnvUnowned::from_raw(env.get_raw()) };
                hook::hook_system_properties(
                    &mut api,
                    unowned,
                    props.system_properties,
                    observe,
                );
            }
            Ok::<_, jni::errors::Error>(())
        })
        .into_outcome();
    }

    fn pre_server_specialize<'a>(
        &self,
        mut api: ZygiskApi<'a, V4>,
        _env: EnvUnowned<'a>,
        _args: &'a mut <V4 as ZygiskRaw<'_>>::ServerSpecializeArgs,
    ) {
        tls::strip_destructors();
        api.set_option(ZygiskOption::DlCloseModuleLibrary);
    }
}

/// Read a Java String through the raw JNIEnv without `jni`'s `AttachGuard`.
/// Process and package names are ASCII, so modified UTF-8 needs no decoding.
fn jstring_to_string_raw(env: *mut jni::sys::JNIEnv, jstr: &jni::objects::JString<'_>) -> String {
    if jstr.as_raw().is_null() {
        return String::new();
    }
    // SAFETY: `env` is the loader-provided JNIEnv for the current thread and
    // `jstr` is a live local reference for the duration of the call.
    unsafe {
        let table = &**env;
        let mut is_copy = jni::sys::JNI_FALSE;
        let ptr = (table.v1_1.GetStringUTFChars)(env, jstr.as_raw(), &mut is_copy);
        if ptr.is_null() {
            return String::new();
        }
        let value = std::ffi::CStr::from_ptr(ptr).to_string_lossy().into_owned();
        (table.v1_1.ReleaseStringUTFChars)(env, jstr.as_raw(), ptr);
        value
    }
}

fn parse_package_name(app_data_dir: &str) -> &str {
    app_data_dir
        .rsplit('/')
        .find(|part| !part.is_empty())
        .unwrap_or("")
}

fn query_runtime_config(
    api: &mut ZygiskApi<'_, V4>,
    package_name: &str,
    process_name: &str,
) -> Option<protocol::RuntimeConfig> {
    let result = api.with_companion(|stream| send_query(stream, package_name, process_name));
    match result {
        Ok(Ok(config)) => Some(config),
        Ok(Err(err)) => {
            error!("companion query failed: {err:?}");
            None
        }
        Err(err) => {
            error!("companion unavailable: {err:?}");
            None
        }
    }
}

fn send_query(
    stream: &mut UnixStream,
    package_name: &str,
    process_name: &str,
) -> std::io::Result<protocol::RuntimeConfig> {
    if let Err(err) = protocol::configure(stream).and_then(|_| {
        protocol::write_frame(
            stream,
            protocol::QUERY,
            &protocol::encode_query(package_name, process_name),
        )
    }) {
        error!("send companion query failed: {err}");
        return Err(err);
    }
    protocol::read_frame(stream).and_then(|(kind, payload)| {
        if kind != protocol::RESPONSE {
            return Err(std::io::Error::new(
                std::io::ErrorKind::InvalidData,
                "unexpected response",
            ));
        }
        protocol::decode_response(&payload)
    })
}

/// Rust on Android backs `thread_local!` with pthread keys and, for every one
/// of them, registers a destructor that lives inside this .so (`jni` alone
/// touches two per `AttachGuard`). Once the loader `dlclose`s the module those
/// destructors dangle: root detectors report them as Zygisk residue, and bionic
/// would jump into unmapped memory on `pthread_exit`. `build.rs` routes every
/// `pthread_key_create` in this image through `__wrap_pthread_key_create`, which
/// drops the destructor while the module may still be unloaded. Once a hook
/// target is confirmed the module stays resident and `keep_destructors` restores
/// the normal behaviour, so TLS values on app threads are freed at thread exit.
#[cfg(target_os = "android")]
mod tls {
    use std::sync::atomic::{AtomicBool, Ordering};

    use libc::{c_int, c_void, pthread_key_t};

    // The companion process never unloads the module, so it keeps destructors.
    static STRIP_DESTRUCTORS: AtomicBool = AtomicBool::new(false);

    pub fn strip_destructors() {
        STRIP_DESTRUCTORS.store(true, Ordering::Relaxed);
    }

    pub fn keep_destructors() {
        STRIP_DESTRUCTORS.store(false, Ordering::Relaxed);
    }

    extern "C" {
        fn __real_pthread_key_create(
            key: *mut pthread_key_t,
            destructor: Option<unsafe extern "C" fn(*mut c_void)>,
        ) -> c_int;
    }

    #[unsafe(no_mangle)]
    unsafe extern "C" fn __wrap_pthread_key_create(
        key: *mut pthread_key_t,
        destructor: Option<unsafe extern "C" fn(*mut c_void)>,
    ) -> c_int {
        let destructor = if STRIP_DESTRUCTORS.load(Ordering::Relaxed) {
            None
        } else {
            destructor
        };
        unsafe { __real_pthread_key_create(key, destructor) }
    }
}

#[cfg(not(target_os = "android"))]
mod tls {
    pub fn strip_destructors() {}

    pub fn keep_destructors() {}
}

register_module!(MiPushZygiskModule);
register_companion!(server::companion_handler);
