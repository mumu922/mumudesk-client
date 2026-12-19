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
    io::Read,
    path::Path,
    sync::Mutex,
    time::Duration,
};

const RELEASE_API: &str = "https://api.github.com/repos/mumu922/mumudesk-client/releases/latest";
const RELEASE_DOWNLOAD_PREFIX: &str =
    "https://github.com/mumu922/mumudesk-client/releases/download/";
const INSTALL_ASSET_SUFFIX: &str = "-windows-x86_64-install.exe";
const SUMS_ASSET: &str = "SHA256SUMS.txt";
const MAX_PACKAGE_SIZE: u64 = 512 * 1024 * 1024;
static UPDATE: Mutex<()> = Mutex::new(());

#[derive(Deserialize)]
struct Release {
    tag_name: String,
    name: String,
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
    if !response.status().is_success() {
        bail!("GitHub Release 查询失败：{}", response.status());
    }
    Ok(response.json()?)
}

fn release_version(tag: &str) -> ResultType<Vec<u64>> {
    let raw = tag.strip_prefix('v').unwrap_or(tag);
    let parts: Vec<_> = raw.split('.').collect();
    if parts.len() != 3 || parts.iter().any(|part| part.parse::<u64>().is_err()) {
        bail!("GitHub Release 版本号无效");
    }
    Ok(parts
        .into_iter()
        .map(|part| part.parse::<u64>())
        .collect::<Result<Vec<_>, _>>()?)
}

fn current_version() -> ResultType<Vec<u64>> {
    release_version(option_env!("MUMUDESK_PRODUCT_VERSION").unwrap_or("1.0.0"))
}

fn asset_url(asset: &Asset, tag: &str) -> ResultType<String> {
    if !asset
        .browser_download_url
        .starts_with(RELEASE_DOWNLOAD_PREFIX)
        || !asset.browser_download_url.contains(&format!("/{tag}/"))
    {
        bail!("GitHub Release 文件地址无效");
    }
    Ok(asset.browser_download_url.clone())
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

fn verified(path: &Path, hash: &str) -> bool {
    let Ok(mut file) = File::open(path) else {
        return false;
    };
    let Ok(meta) = file.metadata() else {
        return false;
    };
    if !meta.is_file() || meta.len() > MAX_PACKAGE_SIZE {
        return false;
    }
    let mut hasher = Sha256::new();
    std::io::copy(&mut file, &mut hasher).is_ok() && format!("{:x}", hasher.finalize()) == hash
}

fn download_verified(url: &str, path: &Path, hash: &str, size: u64) -> ResultType<()> {
    let response = client(url)?
        .get(url)
        .header(reqwest::header::USER_AGENT, "MuMuDesk-Update")
        .timeout(Duration::from_secs(120))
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
    let mut file = OpenOptions::new().write(true).create_new(true).open(&tmp)?;
    let mut limited = response.take(MAX_PACKAGE_SIZE + 1);
    std::io::copy(&mut limited, &mut file)?;
    file.sync_all()?;
    drop(file);
    if !verified(&tmp, hash) {
        hbb_common::allow_err!(fs::remove_file(&tmp));
        bail!("下载文件 SHA-256 校验失败");
    }
    fs::rename(tmp, path)?;
    Ok(())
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
    let release = latest_release()?;
    let version = release_version(&release.tag_name)?;
    let current = current_version()?;
    let install = release
        .assets
        .iter()
        .find(|asset| asset.name.ends_with(INSTALL_ASSET_SUFFIX))
        .ok_or_else(|| anyhow!("Release 没有 Windows 安装包"))?;
    let sums_asset = release
        .assets
        .iter()
        .find(|asset| asset.name == SUMS_ASSET)
        .ok_or_else(|| anyhow!("Release 没有 SHA256SUMS.txt"))?;
    let sums_url = asset_url(sums_asset, &release.tag_name)?;
    let sums_response = client(&sums_url)?
        .get(&sums_url)
        .header(reqwest::header::USER_AGENT, "MuMuDesk-Update")
        .timeout(Duration::from_secs(25))
        .send()?;
    if !sums_response.status().is_success() {
        bail!("无法读取 Release 校验清单");
    }
    let expected_hash = checksum(&sums_response.text()?, &install.name)?;
    let install_url = asset_url(install, &release.tag_name)?;
    let dir = Config::path("updates");
    let path = dir.join(format!("{expected_hash}.exe"));
    let ready = verified(&path, &expected_hash);
    let notes = release.body.clone().unwrap_or_default();
    let base = json!({
        "build": release.tag_name,
        "version": release.tag_name,
        "release_name": release.name,
        "notes": notes,
        "source": release.html_url,
        "published_at": release.published_at,
        "size": install.size,
        "hash": expected_hash,
        "path": path,
        "installed": crate::platform::is_installed(),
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
            download_verified(&install_url, &path, &expected_hash, install.size)?;
        }
        return Ok(with_state(base, "ready"));
    }
    if let Some(hash) = action.strip_prefix("apply/") {
        if hash != expected_hash || !verified(&path, &expected_hash) {
            bail!("更新文件已变化，请重新检查并下载");
        }
        if !crate::platform::is_installed() {
            bail!("便携版请退出后手动打开已下载的安装包");
        }
        let status: serde_json::Value = serde_json::from_str(&super::host::read())?;
        if status["server"]["idle"] != true
            || !crate::updater::has_no_active_conns()
            || !crate::flutter::sessions::get_sessions().is_empty()
        {
            bail!("仍有活动会话或服务未确认空闲，安装已延后");
        }
        crate::platform::windows::update_to_verified(
            path.to_str().ok_or_else(|| anyhow!("更新路径无效"))?,
            &expected_hash,
            install.size,
        )?;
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
