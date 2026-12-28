fn main() {
    println!("cargo:rerun-if-changed=../../assets/cineinsight.exe.manifest");
    println!("cargo:rerun-if-changed=../../../build/windows/icon.ico");

    #[cfg(target_os = "windows")]
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows") {
        let mut res = winresource::WindowsResource::new();
        let icon_path = std::path::Path::new("../../../build/windows/icon.ico");
        if icon_path.exists() {
            res.set_icon(icon_path.to_str().expect("utf-8 icon path"));
        }
        res.set_manifest_file("../../assets/cineinsight.exe.manifest");
        res.set("ProductName", "CineInsight");
        res.set("FileDescription", "析微影策 Native Desktop Client");
        res.set("CompanyName", "CineInsight");
        res.set("LegalCopyright", "MIT License");
        res.compile().expect("failed to compile Windows resource");
    }
}
