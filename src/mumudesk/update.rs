use hbb_common::{
    anyhow::{anyhow, bail},
    config::Config,
    log,
    sha2::{Digest, Sha256},
    ResultType,
};
use serde::Deserialize;
use serde_json::json;
use std::{
    fs::{self, File, OpenOptions},
    io::{Read, Write},
    path::Path,
    sync::Mutex,
    time::Duration,
};
use std::sync::atomic::{AtomicU64, Ordering};

const RELEASE_API: &str = "https://api.github.com/repos/mumu922/mumudesk-client/releases/latest";
const RELEASE_DOWNLOAD_PREFIX: &str =
    "https://github.com/mumu922/mumudesk-client/releases/download/";
const ASSET_PREFIX: &str = "MuMuDesk-";
const SUMS_ASSET: &str = "SHA256SUMS.txt";
const MAX_PACKAGE_SIZE: u64 = 512 * 1024 * 1024;
static UPDATE: Mutex<()> = Mutex::new(());
static DOWNLOADED: AtomicU64 = AtomicU64::new(0);

pub(crate) fn downloaded_bytes() -> u64 {
    DOWNLOADED.load(Ordering::Relaxed)
}

#[derive(Deserialize)]
struct Release {
    tag_name: String,
    name: Option<String>,
    body: Option<String>,
    html_url: String,
    published_at: Option<String>,
    assets: Vec<Asset>,
}

#[derive(Deserialize)]
struct Asset {
    name: String,
    browser_download_url: String,
    size: u64,
    digest: Option<String>,
}

fn client(url: &str) -> ResultType<reqwest::blocking::Client> {
    if !url.starts_with("https://api.github.com/") && !url.starts_with(RELEASE_DOWNLOAD_PREFIX) {
        bail!("更新地址不在 GitHub Release 白名单中");
    }
    Ok(crate::hbbs_http::create_http_client_with_url_strict(url)?)
}

fn latest_release() -> ResultType<Release> {
    let response = client(RELEASE_API)?
        .get(RELEASE_API)
        .header(reqwest::header::USER_AGENT, "MuMuDesk-Update")
        .timeout(Duration::from_secs(25))
        .send()?;
    if response.status() == reqwest::StatusCode::NOT_FOUND {
        bail!("GitHub 暂无可读取的正式版，请稍后再查");
    }
    if !response.status().is_success() {
        bail!("GitHub Release 查询失败：{}", response.status());
    }
    Ok(serde_json::from_reader(response.take(1024 * 1024))?)
}

fn release_version(tag: &str) -> ResultType<Vec<u64>> {
    let raw = tag.strip_prefix('v').unwrap_or(tag);
    let parts: Vec<_> = raw.split('.').collect();
    if parts.len() != 3
        || parts
            .iter()
            .any(|part| part.is_empty() || !part.bytes().all(|b| b.is_ascii_digit()))
    {
        bail!("GitHub Release 版本号无效");
    }
    Ok(parts
        .into_iter()
        .map(|part| part.parse::<u64>())
        .collect::<Result<Vec<_>, _>>()?)
}

fn current_version() -> ResultType<Vec<u64>> {
    release_version(option_env!("MUMUDESK_PRODUCT_VERSION").unwrap_or("1.1.7"))
}

fn windows_asset_name(version: &str, installed: bool) -> String {
    let kind = if installed { "install" } else { "portable" };
    let extension = if installed { "msi" } else { "exe" };
    format!("{ASSET_PREFIX}{version}-windows-x86_64-{kind}.{extension}")
}

fn windows_asset_candidates(version: &str, installed: bool) -> Vec<String> {
    let preferred = windows_asset_name(version, installed);
    if installed {
        // MSI is the transactional installer when a Release contains it. Keep
        // compatibility with existing MuMuDesk Releases whose install asset is
        // the signed portable-packer EXE and let its --update path handle the
        // replacement.
        vec![
            preferred,
            format!("{ASSET_PREFIX}{version}-windows-x86_64-install.exe"),
        ]
    } else {
        vec![preferred]
    }
}

fn current_package_is_installed() -> bool {
    #[cfg(windows)]
    {
        return crate::platform::windows::is_cur_exe_the_installed();
    }
    #[cfg(not(windows))]
    {
        crate::platform::is_installed()
    }
}

fn asset_url<'a>(asset: &'a Asset, tag: &str) -> ResultType<&'a str> {
    if asset.browser_download_url != format!("{RELEASE_DOWNLOAD_PREFIX}{tag}/{}", asset.name) {
        bail!("GitHub Release 文件地址无效");
    }
    Ok(&asset.browser_download_url)
}

fn checksum(sums: &str, name: &str) -> ResultType<String> {
    for line in sums.lines() {
        let mut fields = line.split_whitespace();
        let Some(hash) = fields.next() else { continue };
        let Some(file) = fields.next() else { continue };
        if file.trim_start_matches('*') == name
            && hash.len() == 64
            && hash.bytes().all(|b| b.is_ascii_hexdigit())
        {
            return Ok(hash.to_ascii_lowercase());
        }
    }
    bail!("SHA256SUMS.txt 缺少安装包校验值");
}

fn verified(path: &Path, hash: &str, size: u64) -> bool {
    let Ok(mut file) = File::open(path) else {
        return false;
    };
    let Ok(meta) = file.metadata() else {
        return false;
    };
    if !meta.is_file() || meta.len() != size || size == 0 || size > MAX_PACKAGE_SIZE {
        return false;
    }
    let mut hasher = Sha256::new();
    std::io::copy(&mut file, &mut hasher).is_ok() && format!("{:x}", hasher.finalize()) == hash
}

fn download_verified(url: &str, path: &Path, hash: &str, size: u64) -> ResultType<()> {
    let response = client(url)?
        .get(url)
        .header(reqwest::header::USER_AGENT, "MuMuDesk-Update")
        .timeout(Duration::from_secs(900))
        .send()?;
    if !response.status().is_success() {
        bail!("GitHub Release 下载失败：{}", response.status());
    }
    if response
        .content_length()
        .is_some_and(|length| length != size)
    {
        bail!("更新文件大小与 Release 不一致");
    }
    let parent = path.parent().ok_or_else(|| anyhow!("更新目录无效"))?;
    fs::create_dir_all(parent)?;
    let tmp = parent.join(format!("{}.part", uuid::Uuid::new_v4()));
    let result = (|| -> ResultType<()> {
        let mut file = OpenOptions::new().write(true).create_new(true).open(&tmp)?;
        let mut input = response.take(size + 1);
        let mut buffer = [0; 64 * 1024];
        let mut total = 0;
        loop {
            let count = input.read(&mut buffer)?;
            if count == 0 { break; }
            total += count as u64;
            if total > size { bail!("更新包超出 Release 声明的大小"); }
            file.write_all(&buffer[..count])?;
            DOWNLOADED.store(total, Ordering::Relaxed);
        }
        if total != size { bail!("下载未完成，请重试"); }
        file.sync_all()?;
        drop(file);
        if !verified(&tmp, hash, size) {
            bail!("下载文件 SHA-256 校验失败");
        }
        fs::rename(&tmp, path)?;
        Ok(())
    })();
    if result.is_err() && tmp.is_file() {
        hbb_common::allow_err!(fs::remove_file(&tmp));
    }
    DOWNLOADED.store(0, Ordering::Relaxed);
    result
}

fn with_state(mut value: serde_json::Value, state: &str) -> serde_json::Value {
    if let Some(object) = value.as_object_mut() {
        object.insert(
            "state".to_owned(),
            serde_json::Value::String(state.to_owned()),
        );
    }
    value
}

fn request(action: &str) -> ResultType<serde_json::Value> {
    let _guard = UPDATE
        .try_lock()
        .map_err(|_| anyhow!("已有更新操作正在进行"))?;
    DOWNLOADED.store(0, Ordering::Relaxed);
    let release = latest_release()?;
    let version = release_version(&release.tag_name)?;
    let current = current_version()?;
    // An installed copy may exist while a portable copy is running. Select the
    // asset from the process that owns this update session, not from registry
    // state left by another copy.
    let installed = current_package_is_installed();
    let number = release.tag_name.trim_start_matches('v');
    let candidates = windows_asset_candidates(number, installed);
    let install = candidates
        .iter()
        .find_map(|name| release.assets.iter().find(|asset| asset.name == *name))
        .ok_or_else(|| anyhow!("Release 没有 Windows 安装包"))?;
    let name = install.name.clone();
    if install.size == 0 || install.size > MAX_PACKAGE_SIZE {
        bail!("Windows 更新包大小无效");
    }
    let sums_asset = release
        .assets
        .iter()
        .find(|asset| asset.name == SUMS_ASSET)
        .ok_or_else(|| anyhow!("Release 没有 SHA256SUMS.txt"))?;
    let sums_url = asset_url(sums_asset, &release.tag_name)?;
    let sums_response = client(sums_url)?
        .get(sums_url)
        .header(reqwest::header::USER_AGENT, "MuMuDesk-Update")
        .timeout(Duration::from_secs(25))
        .send()?;
    if !sums_response.status().is_success() {
        bail!("无法读取 Release 校验清单");
    }
    let mut sums = String::new();
    sums_response.take(65537).read_to_string(&mut sums)?;
    if sums.len() > 65536 {
        bail!("Release 校验清单过大");
    }
    let expected_hash = checksum(&sums, &install.name)?;
    if let Some(digest) = &install.digest {
        if *digest != format!("sha256:{expected_hash}") {
            bail!("GitHub 的文件摘要与校验清单不一致");
        }
    }
    let install_url = asset_url(install, &release.tag_name)?;
    let dir = Config::path("updates");
    let path = dir.join(&expected_hash).join(&name);
    let ready = verified(&path, &expected_hash, install.size);
    let notes = release.body.clone().unwrap_or_default();
    let base = json!({
        "current": option_env!("MUMUDESK_PRODUCT_VERSION").unwrap_or("1.1.7"),
        "version": release.tag_name,
        "release_name": release.name,
        "notes": notes,
        "source": release.html_url,
        "published_at": release.published_at,
        "size": install.size,
        "hash": expected_hash,
        "path": path,
        "installed": installed,
    });
    if version <= current {
        return Ok(with_state(base, "current"));
    }
    if action == "check" {
        return Ok(with_state(base, if ready { "ready" } else { "available" }));
    }
    if let Some(hash) = action.strip_prefix("stage/") {
        if hash != expected_hash {
            bail!("可用版本已变化，请重新检查");
        }
        if !ready {
            download_verified(install_url, &path, &expected_hash, install.size)?;
        }
        return Ok(with_state(base, "ready"));
    }
    if let Some(hash) = action.strip_prefix("apply/") {
        if hash != expected_hash || !ready {
            bail!("更新文件已变化，请重新检查并下载");
        }
        if !installed {
            #[cfg(windows)]
            {
                crate::platform::windows::update_portable_to_verified(
                    path.to_str().ok_or_else(|| anyhow!("更新路径无效"))?,
                    &expected_hash,
                    install.size,
                )?;
                return Ok(with_state(base, "launched"));
            }
            #[cfg(not(windows))]
            bail!("当前平台不支持便携版自动更新");
        }
        let status: serde_json::Value = serde_json::from_str(&super::host::read())?;
        if status["server"]["idle"] != true
            || !crate::updater::has_no_active_conns()
            || !crate::flutter::sessions::get_sessions().is_empty()
        {
            bail!("仍有活动会话或服务未确认空闲，安装已延后");
        }
        let update_path = path.to_str().ok_or_else(|| anyhow!("更新路径无效"))?;
        // The verified updater handles both signed EXE and MSI assets. MSI is
        // launched through msiexec with the same hash/size verification and
        // staged handoff, so it never gets executed as a normal process.
        crate::platform::windows::update_to_verified(update_path, &expected_hash, install.size)?;
        return Ok(with_state(base, "launched"));
    }
    bail!("未知更新操作")
}

pub(crate) fn run(action: &str) -> String {
    request(action)
        .unwrap_or_else(|err| {
            log::debug!("GitHub Release 更新失败：{}", err);
            json!({"state":"error","message":err.to_string()})
        })
        .to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn windows_release_uses_msi_for_installed_and_exe_for_portable() {
        assert_eq!(
            windows_asset_name("1.1.7", true),
            "MuMuDesk-1.1.7-windows-x86_64-install.msi"
        );
        assert_eq!(
            windows_asset_name("1.1.7", false),
            "MuMuDesk-1.1.7-windows-x86_64-portable.exe"
        );
        assert_eq!(
            windows_asset_candidates("1.1.7", true),
            vec![
                "MuMuDesk-1.1.7-windows-x86_64-install.msi",
                "MuMuDesk-1.1.7-windows-x86_64-install.exe"
            ]
        );
        assert_eq!(
            windows_asset_candidates("1.1.7", false),
            vec!["MuMuDesk-1.1.7-windows-x86_64-portable.exe"]
        );
    }

    #[test]
    fn stable_release_points_at_the_versioned_windows_asset() {
        assert!(release_version("v1.10.0").unwrap() > release_version("v1.9.9").unwrap());
        assert!(release_version("build-1234").is_err());
        let name = "MuMuDesk-1.1.7-windows-x86_64-install.msi";
        let hash = "ab".repeat(32);
        assert_eq!(checksum(&format!("{hash}  {name}"), name).unwrap(), hash);
        let asset = Asset {
            name: name.into(),
            browser_download_url: format!("{RELEASE_DOWNLOAD_PREFIX}v1.1.7/{name}"),
            digest: None,
            size: 64,
        };
        assert!(asset_url(&asset, "v1.1.7").is_ok());
        assert!(asset_url(&asset, "v1.0.0").is_err());
    }
}
