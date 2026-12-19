//! Any environment value must give settings or an error, never a panic.
#![no_main]

libfuzzer_sys::fuzz_target!(|value: &str| {
    // Every NAME gets the input; every NAME_FILE stays unset, so no file is read.
    let _ = config::Config::from_lookup(|name: &str| {
        Ok((!name.ends_with("_FILE")).then(|| value.to_owned()))
    });
});
