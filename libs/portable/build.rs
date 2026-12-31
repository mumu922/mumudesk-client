fn main() -> Result<(), Box<dyn std::error::Error>> {
    #[cfg(windows)]
    {
        use std::io::Write;
        let mut res = winres::WindowsResource::new();
        // winres drops prerelease ordinals. Reuse the checked runner tuple.
        const RUNNER: &str = "../../flutter/windows/runner/Runner.rc";
        println!("cargo:rerun-if-changed={RUNNER}");
        println!("cargo:rerun-if-changed=Cargo.toml");
        let resource = std::fs::read_to_string(RUNNER)?;
        let parts = resource
            .lines()
            .find_map(|line| line.strip_prefix("#define VERSION_AS_NUMBER "))
            .ok_or("Missing numeric Windows version")?
            .split(',')
            .map(|part| part.trim().parse::<u16>())
            .collect::<Result<Vec<_>, _>>()?;
        if parts.len() != 4
            || !resource.contains(&format!(
                "#define VERSION_AS_STRING \"{}\"",
                env!("CARGO_PKG_VERSION")
            ))
        {
            return Err("MuMuDesk portable version does not match the Windows application".into());
        }
        let version = parts
            .iter()
            .fold(0u64, |v, part| (v << 16) | u64::from(*part));
        res.set_version_info(winres::VersionInfo::FILEVERSION, version)
            .set_version_info(winres::VersionInfo::PRODUCTVERSION, version);
        res.set_icon("../../res/icon.ico")
            .set_language(winapi::um::winnt::MAKELANGID(
                winapi::um::winnt::LANG_ENGLISH,
                winapi::um::winnt::SUBLANG_ENGLISH_US,
            ))
            .set_manifest_file("../../res/manifest.xml");
        match res.compile() {
            Err(e) => {
                write!(std::io::stderr(), "{}", e).unwrap();
                std::process::exit(1);
            }
            Ok(_) => {}
        }
    }
    Ok(())
}
