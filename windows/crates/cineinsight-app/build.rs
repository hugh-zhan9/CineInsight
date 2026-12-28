fn main() {
    println!("cargo:rerun-if-changed=../../assets/cineinsight.exe.manifest");
    println!("cargo:rerun-if-changed=../../../build/windows/icon.ico");

    #[cfg(target_os = "windows")]
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows") {
        let manifest_dir = std::path::PathBuf::from(
            std::env::var("CARGO_MANIFEST_DIR").expect("CARGO_MANIFEST_DIR"),
        );
        let to_rc_path = |p: &std::path::Path| -> String {
            let resolved = std::fs::canonicalize(p).unwrap_or_else(|_| p.to_path_buf());
            let s = resolved.to_string_lossy();
            s.strip_prefix(r"\\?\").unwrap_or(&s).replace('\\', "/")
        };

        let mut res = winresource::WindowsResource::new();
        let icon_path = manifest_dir.join("../../../build/windows/icon.ico");
        if icon_path.exists() {
            // Embeds icon as resource ordinal 1, matching `tray.rs` `Icon::from_resource(1, None)`.
            res.set_icon_with_id(&to_rc_path(&icon_path), "1");
        }
        let app_manifest = manifest_dir.join("../../assets/cineinsight.exe.manifest");
        if app_manifest.exists() {
            res.set_manifest_file(&to_rc_path(&app_manifest));
        }
        res.set("ProductName", "析微影策");
        res.set("InternalName", "CineInsight");
        res.set("OriginalFilename", "CineInsight.exe");
        res.set("FileDescription", "析微影策 (CineInsight) Windows Native Client");
        res.set("CompanyName", "CineInsight");
        res.set("LegalCopyright", "MIT License");
        res.compile_for("CineInsight")
            .expect("failed to compile Windows resource");
    }
}
