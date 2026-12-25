// Rust on Android registers a destructor inside this .so for every
// `thread_local!` (see `tls` in src/lib.rs); `-Wl,--wrap=pthread_key_create`
// lets the module drop it while it may still be unloaded. Emitting the flag
// from build.rs keeps it in effect regardless of RUSTFLAGS precedence and only
// for Android targets, so host `cargo test` builds link without it.
fn main() {
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("android") {
        println!("cargo:rustc-link-arg=-Wl,--wrap=pthread_key_create");
    }
}
