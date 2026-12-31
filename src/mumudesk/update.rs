use hbb_common::{
    anyhow::{anyhow, bail},
    config::Config,
    log,
    sha2::{Digest, Sha256},
    tokio,
    tokio_util::sync::CancellationToken,
    ResultType,
};
use serde::Deserialize;
use serde_json::{json, Value};
use std::{
    fs::File,
    io::Read,
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicU64, Ordering},
        Arc, Mutex,
    },
    time::Duration,
};

const RELEASE_LIST_API: &str =
    "https://api.github.com/repos/mumu922/mumudesk-client/releases?per_page=50";
const RELEASE_DOWNLOAD_PREFIX: &str =
    "https://github.com/mumu922/mumudesk-client/releases/download/";
const ASSET_PREFIX: &str = "MuMuDesk-";
const SUMS_ASSET: &str = "SHA256SUMS.txt";
const MAX_PACKAGE_SIZE: u64 = 512 * 1024 * 1024;
const CHECK_TIMEOUT: Duration = Duration::from_secs(25);
static UPDATE: Mutex<Option<Arc<Task>>> = Mutex::new(None);
static NEXT_TASK_ID: AtomicU64 = AtomicU64::new(1);

struct Task {
    id: u64,
    phase: Mutex<&'static str>,
    bytes: Arc<AtomicU64>,
    token: CancellationToken,
}

impl Task {
    fn new() -> Arc<Self> {
        Arc::new(Self {
            id: NEXT_TASK_ID.fetch_add(1, Ordering::Relaxed),
            phase: Mutex::new("pending"),
            bytes: Arc::new(AtomicU64::new(0)),
            token: CancellationToken::new(),
        })
    }

    fn phase(&self) -> &'static str {
        *self.phase.lock().unwrap()
    }

    fn set_phase(&self, phase: &'static str) {
        *self.phase.lock().unwrap() = phase;
    }

    fn start_install(&self) -> ResultType<()> {
        // Cancellation and the point of no return must take the same lock.
        let mut phase = self.phase.lock().unwrap();
        if self.token.is_cancelled() {
            bail!("更新已取消");
        }
        *phase = "apply";
        Ok(())
    }

    fn cancel(&self) -> &'static str {
        let phase = self.phase.lock().unwrap();
        if *phase == "apply" {
            return "installing";
        }
        self.token.cancel();
        "requested"
    }

    async fn interruptible<T>(
        &self,
        future: impl std::future::Future<Output = reqwest::Result<T>>,
    ) -> ResultType<T> {
        tokio::select! {
            biased;
            _ = self.token.cancelled() => bail!("更新已取消"),
            result = future => result.map_err(|err| {
                if err.is_timeout() {
                    anyhow!("连接 GitHub 或读取数据超时，请检查网络后重试")
                } else if err.is_connect() {
                    anyhow!("无法连接 GitHub，请检查网络和代理设置")
                } else if err.is_redirect() {
                    anyhow!("GitHub 下载地址重定向失败，请重新检查更新")
                } else {
                    anyhow!("读取 GitHub 数据失败，{}", err.without_url())
                }
            }),
        }
    }
}

// Reserve before dispatch so a cancel arriving before the FFI worker starts is not lost.
pub(crate) fn begin() -> String {
    let mut slot = UPDATE.lock().unwrap();
    if slot
        .as_ref()
        .is_some_and(|task| task.phase() != "pending" || !task.token.is_cancelled())
    {
        return String::new();
    }
    let task = Task::new();
    let id = task.id.to_string();
    *slot = Some(task);
    id
}

pub(crate) fn cancel(id: &str) -> &'static str {
    let slot = UPDATE.lock().unwrap();
    let Some(task) = slot.as_ref().filter(|task| id.parse() == Ok(task.id)) else {
        return "not-active";
    };
    task.cancel()
}

pub(crate) fn progress(id: &str) -> String {
    let slot = UPDATE.lock().unwrap();
    match slot.as_ref().filter(|task| id.parse() == Ok(task.id)) {
        Some(task) => json!({"phase":task.phase(),"bytes":task.bytes.load(Ordering::Relaxed)}),
        None => json!({"phase":"idle","bytes":0}),
    }
    .to_string()
}

struct Running(Arc<Task>);

impl Running {
    fn claim(id: Option<u64>, phase: &'static str) -> ResultType<Self> {
        let mut slot = UPDATE.lock().unwrap();
        let task = match (&*slot, id) {
            (Some(task), Some(id)) if task.id == id && task.phase() == "pending" => {
                Arc::clone(task)
            }
            (None, None) => Task::new(),
            (Some(task), _) if task.phase() != "pending" => bail!("更新任务尚未结束"),
            _ => bail!("更新任务编号已失效，请重新检查"),
        };
        task.set_phase(phase);
        *slot = Some(Arc::clone(&task));
        Ok(Self(task))
    }
}

impl Drop for Running {
    fn drop(&mut self) {
        *UPDATE.lock().unwrap() = None;
    }
}

#[derive(Deserialize)]
struct Release {
    tag_name: String,
    name: Option<String>,
    body: Option<String>,
    html_url: String,
    published_at: Option<String>,
    #[serde(default)]
    draft: bool,
    assets: Vec<Asset>,
}

#[derive(Deserialize)]
struct Asset {
    name: String,
    browser_download_url: String,
    size: u64,
    digest: Option<String>,
}

fn get(url: &str, timeout: Duration) -> ResultType<reqwest::RequestBuilder> {
    if url != RELEASE_LIST_API && !url.starts_with(RELEASE_DOWNLOAD_PREFIX) {
        bail!("更新地址不在 GitHub Release 白名单中");
    }
    Ok(crate::hbbs_http::create_mumudesk_update_client()?
        .get(url)
        .header(reqwest::header::USER_AGENT, "MuMuDesk-Update")
        .timeout(timeout))
}

async fn response(task: &Task, request: reqwest::RequestBuilder) -> ResultType<reqwest::Response> {
    let response = task.interruptible(request.send()).await?;
    if response.status() == reqwest::StatusCode::TOO_MANY_REQUESTS
        || (response.status() == reqwest::StatusCode::FORBIDDEN
            && response
                .headers()
                .get("x-ratelimit-remaining")
                .is_some_and(|v| v == "0"))
    {
        bail!(
            "GitHub 请求次数已达上限，请稍后重试（HTTP {}）",
            response.status().as_u16()
        );
    }
    if response.status() == reqwest::StatusCode::NOT_FOUND {
        bail!("GitHub 找不到此版本或文件（HTTP 404），请重新检查更新");
    }
    if !response.status().is_success() {
        bail!("GitHub 返回 HTTP {}", response.status());
    }
    Ok(response)
}

async fn read_limited(
    task: &Task,
    request: reqwest::RequestBuilder,
    limit: usize,
) -> ResultType<Vec<u8>> {
    let mut response = response(task, request).await?;
    let mut data = Vec::new();
    while let Some(chunk) = task.interruptible(response.chunk()).await? {
        if data.len() + chunk.len() > limit {
            bail!("GitHub 返回的数据过大");
        }
        data.extend_from_slice(&chunk);
    }
    Ok(data)
}

fn select_release(channel: &str, releases: Vec<Release>) -> ResultType<Release> {
    let (rank, label) = match channel {
        "stable" => (2, "正式版"),
        "rc" => (1, "RC 测试版"),
        "beta" => (0, "Beta 版"),
        _ => bail!("更新通道无效，请选择正式版、RC 或 Beta"),
    };
    releases
        .into_iter()
        // The tag is the canonical channel identifier. GitHub's `prerelease`
        // flag can be wrong or can be changed after publication, which would
        // otherwise make an otherwise valid RC/Beta invisible to the client.
        .filter(|r| !r.draft)
        .filter_map(|r| {
            if !r.tag_name.starts_with('v') {
                return None;
            }
            let version = release_version(&r.tag_name).ok()?;
            (version[3] == rank).then_some((version, r))
        })
        .max_by_key(|(version, _)| *version)
        .map(|(_, release)| release)
        .ok_or_else(|| {
            if channel == "stable" {
                anyhow!("GitHub 暂无更高正式版。若要安装 RC，请切换到 RC 测试版后再检查")
            } else {
                anyhow!("GitHub 暂无可用的{label}，请稍后再查")
            }
        })
}

async fn latest_release(
    task: &Task,
    channel: &str,
    query: reqwest::RequestBuilder,
) -> ResultType<Release> {
    let data = read_limited(task, query, 4 * 1024 * 1024).await?;
    let releases =
        serde_json::from_slice(&data).map_err(|_| anyhow!("无法解析 GitHub Release 列表"))?;
    select_release(channel, releases)
}

fn release_version(tag: &str) -> ResultType<[u64; 5]> {
    let invalid = || anyhow!("GitHub Release 版本号无效");
    let parse = |s: &str| -> ResultType<u64> {
        if s.is_empty()
            || (s.len() > 1 && s.starts_with('0'))
            || !s.bytes().all(|b| b.is_ascii_digit())
        {
            return Err(invalid());
        }
        s.parse().map_err(|_| invalid())
    };
    let (base, rank, number) = match tag.strip_prefix('v').unwrap_or(tag).split_once('-') {
        None => (tag.strip_prefix('v').unwrap_or(tag), 2, 0),
        Some((base, suffix)) => {
            if let Some(n) = suffix.strip_prefix("rc") {
                (base, 1, parse(n)?)
            } else if let Some(n) = suffix.strip_prefix("beta") {
                (base, 0, parse(n)?)
            } else {
                return Err(invalid());
            }
        }
    };
    let mut parts = base.split('.');
    let major = parse(parts.next().ok_or_else(invalid)?)?;
    let minor = parse(parts.next().ok_or_else(invalid)?)?;
    let patch = parse(parts.next().ok_or_else(invalid)?)?;
    if parts.next().is_some()
        || (rank < 2 && number == 0)
        || (rank == 1 && number > 398)
        || (rank == 0 && number > 499)
        || major > 255
        || minor > 255
        || patch > 64
    {
        return Err(invalid());
    }
    Ok([major, minor, patch, rank, number])
}

fn current_version() -> ResultType<[u64; 5]> {
    release_version(crate::PRODUCT_VERSION)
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

async fn verified(task: &Task, path: &Path, hash: &str, size: u64) -> ResultType<bool> {
    let bytes = Arc::clone(&task.bytes);
    bytes.store(0, Ordering::Relaxed);
    task.set_phase("verify");
    let token = task.token.clone();
    let path = path.to_owned();
    let digest = tokio::task::spawn_blocking(move || -> ResultType<Option<String>> {
        let mut file = match File::open(path) {
            Ok(file) => file,
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => return Ok(None),
            Err(err) => return Err(err.into()),
        };
        let meta = file.metadata()?;
        if !meta.is_file() || meta.len() != size || size == 0 || size > MAX_PACKAGE_SIZE {
            return Ok(None);
        }
        let mut hasher = Sha256::new();
        let mut buffer = [0; 64 * 1024];
        loop {
            if token.is_cancelled() {
                bail!("更新已取消");
            }
            let n = file.read(&mut buffer)?;
            if n == 0 {
                break;
            }
            hasher.update(&buffer[..n]);
            bytes.fetch_add(n as u64, Ordering::Relaxed);
        }
        Ok(Some(format!("{:x}", hasher.finalize())))
    })
    .await??;
    Ok(digest.as_deref() == Some(hash))
}

async fn download_verified(
    task: &Task,
    request: reqwest::RequestBuilder,
    path: &Path,
    hash: &str,
    size: u64,
) -> ResultType<()> {
    use tokio::{fs, io::AsyncWriteExt};

    task.bytes.store(0, Ordering::Relaxed);
    task.set_phase("download");
    let mut response = response(task, request).await?;
    if response
        .content_length()
        .is_some_and(|length| length != size)
    {
        bail!("更新文件大小与 Release 不一致");
    }
    let parent = path.parent().ok_or_else(|| anyhow!("更新目录无效"))?;
    fs::create_dir_all(parent).await?;
    let tmp = parent.join(format!("{}.part", uuid::Uuid::new_v4()));
    let mut file = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&tmp)
        .await?;
    let result: ResultType<()> = async {
        let mut total = 0;
        while let Some(chunk) = task.interruptible(response.chunk()).await? {
            total += chunk.len() as u64;
            if total > size {
                bail!("更新包超出 Release 声明的大小");
            }
            file.write_all(&chunk).await?;
            task.bytes.store(total, Ordering::Relaxed);
        }
        if total != size {
            bail!("下载未完成，请重试");
        }
        file.flush().await?;
        file.sync_all().await?;
        Ok(())
    }
    .await;
    // Wait for any outstanding Windows write before the partial file is unlinked.
    let flushed = file.flush().await;
    drop(file);
    let result = async {
        result?;
        flushed?;
        if !verified(task, &tmp, hash, size).await? {
            bail!("下载文件 SHA-256 校验失败");
        }
        if task.token.is_cancelled() {
            bail!("更新已取消");
        }
        fs::rename(&tmp, path).await?;
        Ok(())
    }
    .await;
    if result.is_err() {
        if let Err(err) = fs::remove_file(&tmp).await {
            task.set_phase("cleanup");
            bail!("清理未完成的下载失败，{err}");
        }
    }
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

struct Install {
    path: PathBuf,
    hash: String,
    size: u64,
    installed: bool,
}

fn update_idle_guard(status: &Value, no_active_conns: bool, sessions_empty: bool) -> ResultType<()> {
    let server_idle = status
        .get("server")
        .and_then(|server| server.get("idle"))
        .and_then(Value::as_bool)
        .unwrap_or(false);
    if !server_idle || !no_active_conns || !sessions_empty {
        bail!("仍有活动会话或服务未确认空闲，安装已延后");
    }
    Ok(())
}

impl Install {
    fn launch(self, task: &Task) -> ResultType<()> {
        task.set_phase("prepare");
        let path = self.path.to_str().ok_or_else(|| anyhow!("更新路径无效"))?;
        let status: Value = serde_json::from_str(&super::host::read())?;
        update_idle_guard(
            &status,
            crate::updater::has_no_active_conns(),
            crate::flutter::sessions::get_sessions().is_empty(),
        )?;
        task.start_install()?;
        if self.installed {
            crate::platform::windows::update_to_verified(path, &self.hash, self.size)
        } else {
            crate::platform::windows::update_portable_to_verified(path, &self.hash, self.size)
        }
    }
}

async fn request(
    task: &Task,
    channel: &str,
    action: &str,
    query: reqwest::RequestBuilder,
) -> ResultType<(Value, Option<Install>)> {
    let release = latest_release(task, channel, query).await?;
    if release_version(&release.tag_name)? <= current_version()? {
        return Ok((
            json!({
                "state":"current", "current": crate::PRODUCT_VERSION,
                "channel":channel, "version":release.tag_name
            }),
            None,
        ));
    }
    task.set_phase("manifest");
    // A portable copy may be running alongside a separate installation.
    let installed = current_package_is_installed();
    let candidates = windows_asset_candidates(release.tag_name.trim_start_matches('v'), installed);
    let install = candidates
        .iter()
        .find_map(|name| release.assets.iter().find(|asset| asset.name == *name))
        .ok_or_else(|| anyhow!("Release 没有匹配的 Windows 更新包"))?;
    if install.size == 0 || install.size > MAX_PACKAGE_SIZE {
        bail!("Windows 更新包大小无效");
    }
    let sums_asset = release
        .assets
        .iter()
        .find(|a| a.name == SUMS_ASSET)
        .ok_or_else(|| anyhow!("Release 没有 SHA256SUMS.txt"))?;
    let sums_url = asset_url(sums_asset, &release.tag_name)?;
    let sums = read_limited(task, get(sums_url, CHECK_TIMEOUT)?, 65536).await?;
    let hash = checksum(std::str::from_utf8(&sums)?, &install.name)?;
    task.set_phase("verify");
    if let Some(digest) = &install.digest {
        if *digest != format!("sha256:{hash}") {
            bail!("GitHub 的文件摘要与校验清单不一致");
        }
    }
    if action
        .split_once('/')
        .is_some_and(|(_, expected)| expected != hash)
    {
        bail!("可用版本已变化，请重新检查");
    }
    let url = asset_url(install, &release.tag_name)?;
    let path = Config::path("updates").join(&hash).join(&install.name);
    let ready = verified(task, &path, &hash, install.size).await?;
    let base = json!({
        "current":crate::PRODUCT_VERSION, "channel":channel,
        "version":release.tag_name, "release_name":release.name,
        "notes":release.body.unwrap_or_default(), "source":release.html_url,
        "published_at":release.published_at, "size":install.size,
        "hash":hash, "path":path, "installed":installed,
    });
    if action == "check" {
        return Ok((
            with_state(base, if ready { "ready" } else { "available" }),
            None,
        ));
    }
    if action.starts_with("stage/") {
        if !ready {
            task.set_phase("download");
            download_verified(
                task,
                get(url, Duration::from_secs(900))?,
                &path,
                &hash,
                install.size,
            )
            .await?;
        }
        return Ok((with_state(base, "ready"), None));
    }
    if !ready {
        bail!("更新文件已变化，请重新检查并下载");
    }
    Ok((
        base,
        Some(Install {
            path,
            hash,
            size: install.size,
            installed,
        }),
    ))
}

fn failure(phase: &str, err: impl std::fmt::Display) -> Value {
    log::debug!("MuMuDesk 更新失败 ({phase})：{err}");
    let phase = if phase == "prepare" { "apply" } else { phase };
    json!({"state":"error", "phase":phase, "message":err.to_string()})
}

pub(crate) fn run(key: &str) -> String {
    let (id, key) = match key.split_once('/') {
        Some((id, rest)) if id.parse::<u64>().is_ok() => (id.parse().ok(), rest),
        _ => (None, key),
    };
    let (channel, action) = key.split_once('/').unwrap_or(("stable", key));
    let phase = match action.split('/').next() {
        Some("stage") => "download",
        Some("apply") => "prepare",
        _ => "check",
    };
    let running = match Running::claim(id, phase) {
        Ok(running) => running,
        Err(err) => return failure(phase, err).to_string(),
    };
    let task = &running.0;
    // The FFI entry is synchronous. Keep the network runtime on its own thread
    // and run the Windows IPC and installer handoff outside that runtime.
    let result = std::thread::scope(|scope| -> ResultType<Value> {
        let worker = std::thread::Builder::new().name("mumudesk-update".into())
            .spawn_scoped(scope, || -> ResultType<Value> {
                if task.token.is_cancelled() { bail!("更新已取消"); }
                let url = match channel {
                    "stable" | "rc" | "beta" => RELEASE_LIST_API,
                    _ => bail!("更新通道无效，请选择正式版、RC 或 Beta"),
                };
                if action != "check" && !matches!(action.split_once('/'),
                    Some(("stage" | "apply", hash)) if hash.len() == 64 && hash.bytes().all(|b| b.is_ascii_hexdigit())) {
                    bail!("更新操作或文件指纹无效，请重新检查");
                }
                let rt = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
                let result = rt.block_on(async {
                    request(task, channel, action, get(url, CHECK_TIMEOUT)?).await
                });
                // The OS DNS resolver may outlive a cancelled request. All file
                // writers and hashing jobs have already been joined here.
                rt.shutdown_background();
                let (base, install) = result?;
                if let Some(install) = install {
                    install.launch(task)?;
                    return Ok(with_state(base, "launched"));
                }
                Ok(base)
            })?;
        worker
            .join()
            .map_err(|_| anyhow!("更新任务意外终止，请重试"))?
    });
    let phase = task.phase();
    let token = task.token.clone();
    drop(running);
    if token.is_cancelled() && phase != "cleanup" {
        return json!({"state":"cancelled","phase":"cancel"}).to_string();
    }
    result.unwrap_or_else(|err| failure(phase, err)).to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn windows_release_uses_msi_for_installed_and_exe_for_portable() {
        assert_eq!(
            windows_asset_name("1.1.12", true),
            "MuMuDesk-1.1.12-windows-x86_64-install.msi"
        );
        assert_eq!(
            windows_asset_name("1.1.12", false),
            "MuMuDesk-1.1.12-windows-x86_64-portable.exe"
        );
        assert_eq!(
            windows_asset_candidates("1.1.12", true),
            vec![
                "MuMuDesk-1.1.12-windows-x86_64-install.msi",
                "MuMuDesk-1.1.12-windows-x86_64-install.exe"
            ]
        );
        assert_eq!(
            windows_asset_candidates("1.1.12", false),
            vec!["MuMuDesk-1.1.12-windows-x86_64-portable.exe"]
        );
    }

    #[test]
    fn stable_release_points_at_the_versioned_windows_asset() {
        assert!(release_version("v1.10.0").unwrap() > release_version("v1.9.9").unwrap());
        assert!(release_version("v1.1.13-rc1").unwrap() > release_version("v1.1.12").unwrap());
        assert!(release_version("v1.1.13").unwrap() > release_version("v1.1.13-rc1").unwrap());
        assert!(release_version("build-1234").is_err());
        let name = "MuMuDesk-1.1.12-windows-x86_64-install.msi";
        let hash = "ab".repeat(32);
        assert_eq!(checksum(&format!("{hash}  {name}"), name).unwrap(), hash);
        let asset = Asset {
            name: name.into(),
            browser_download_url: format!("{RELEASE_DOWNLOAD_PREFIX}v1.1.12/{name}"),
            digest: None,
            size: 64,
        };
        assert!(asset_url(&asset, "v1.1.12").is_ok());
        assert!(asset_url(&asset, "v1.0.0").is_err());
    }

    static SERIAL: Mutex<()> = Mutex::new(());

    #[test]
    fn run_routes_errors_by_action_with_or_without_task_id() {
        let _guard = SERIAL.lock().unwrap();
        for (action, phase) in [
            ("rc/stage/bad", "download"),
            ("rc/apply/bad", "apply"),
            ("beta/stage/bad", "download"),
            ("stable/apply/bad", "apply"),
            ("rc/invalid", "check"),
        ] {
            for numbered in [false, true] {
                let key = if numbered {
                    format!("{}/{action}", begin())
                } else {
                    action.to_owned()
                };
                let result: Value = serde_json::from_str(&run(&key)).unwrap();
                assert_eq!(result["phase"], phase, "{result}");
                assert_eq!(result["state"], "error");
                assert!(
                    result["message"].as_str().unwrap().contains("指纹"),
                    "{result}"
                );
            }
        }
        // A second valid command must be rejected by the owning task without
        // overwriting that task's phase or applying its cancellation.
        let id = begin();
        let _running = Running::claim(Some(id.parse().unwrap()), "check").unwrap();
        for (action, phase) in [("stage", "download"), ("apply", "apply")] {
            let key = format!("rc/{action}/{}", "a5".repeat(32));
            let reply: Value = serde_json::from_str(&run(&key)).unwrap();
            assert_eq!(reply["phase"], phase);
            assert_eq!(reply["message"], "更新任务尚未结束");
        }
        assert_eq!(
            progress(&id),
            json!({"phase":"check","bytes":0}).to_string()
        );
    }

    #[test]
    fn pending_and_running_tasks_cannot_lose_cancellation_or_cancel_the_next_one() {
        let _guard = SERIAL.lock().unwrap();
        let first = begin();
        assert!(begin().is_empty());
        assert_eq!(cancel(&first), "requested");
        let result: Value = serde_json::from_str(&run(&format!("{first}/rc/check"))).unwrap();
        assert_eq!(result["state"], "cancelled");
        let second = begin();
        let running = Running::claim(Some(second.parse().unwrap()), "download").unwrap();
        assert_eq!(cancel(&first), "not-active");
        assert!(begin().is_empty());
        assert!(Running::claim(None, "check").is_err());
        assert_eq!(cancel(&second), "requested");
        assert!(running.0.start_install().is_err());
        drop(running);
        assert_eq!(
            progress(&second),
            json!({"phase":"idle","bytes":0}).to_string()
        );
    }

    #[test]
    fn install_and_cancel_have_exactly_one_winner() {
        let _guard = SERIAL.lock().unwrap();
        for _ in 0..24 {
            let id = begin();
            let running = Running::claim(Some(id.parse().unwrap()), "verify").unwrap();
            let start = std::sync::Barrier::new(2);
            std::thread::scope(|scope| {
                let request = scope.spawn(|| {
                    start.wait();
                    cancel(&id)
                });
                start.wait();
                let launched = running.0.start_install().is_ok();
                assert_eq!(
                    request.join().unwrap(),
                    if launched { "installing" } else { "requested" }
                );
            });
        }
        let id = begin();
        let installing = Running::claim(Some(id.parse().unwrap()), "prepare").unwrap();
        installing.0.start_install().unwrap();
        assert_eq!(cancel(&id), "installing");
        assert_eq!(
            progress(&id),
            json!({"phase":"apply","bytes":0}).to_string()
        );
    }

    #[test]
    fn portable_and_installed_updates_share_the_idle_session_guard() {
        let idle = json!({"server": {"idle": true}});
        assert!(update_idle_guard(&idle, true, true).is_ok());
        for (status, no_active_conns, sessions_empty) in [
            (json!({"server": {"idle": false}}), true, true),
            (idle.clone(), false, true),
            (idle.clone(), true, false),
            (json!({"server": {}}), true, true),
        ] {
            assert!(update_idle_guard(&status, no_active_conns, sessions_empty).is_err());
        }
    }

    #[test]
    fn channels_select_only_canonical_tags_and_sort_numeric_sequences() {
        let releases = || {
            [
                ("v1.0.0", false, false),
                ("v1.1.0-beta2", true, false),
                ("v1.1.0-beta11", true, false),
                ("v1.1.0-rc4", true, false),
                ("v1.1.0-rc9", true, true),
                ("v2.0.0-rc2", false, false),
                ("v2.0.0", true, false),
                ("v2.1.0-Beta4", true, false),
                ("v1.1.0-rc05", true, false),
            ]
            .into_iter()
            .map(|(tag, prerelease, draft)| {
                serde_json::from_value(json!({
                    "tag_name":tag,"prerelease":prerelease,"draft":draft,"assets":[],"html_url":""
                }))
                .unwrap()
            })
            .collect()
        };
        for (channel, tag) in [
            ("stable", "v2.0.0"),
            ("rc", "v2.0.0-rc2"),
            ("beta", "v1.1.0-beta11"),
        ] {
            assert_eq!(select_release(channel, releases()).unwrap().tag_name, tag);
        }
        for bad in [
            "v1.0.0-rc0",
            "v1.0.0-beta",
            "v1.0.0-beta.2",
            "vv1.0.0",
            "v01.2.3",
            "v1.0.0-rc1-beta2",
            "v1.0.0-rc399",
        ] {
            assert!(release_version(bad).is_err(), "{bad}");
        }
    }

    #[test]
    fn channels_follow_tag_suffix_when_github_prerelease_flag_is_wrong() {
        let releases = || {
            vec![
                serde_json::from_value(json!({
                    "tag_name":"v1.1.14-rc1",
                    "prerelease":false,
                    "draft":false,
                    "assets":[],
                    "html_url":""
                }))
                .unwrap(),
                serde_json::from_value(json!({
                    "tag_name":"v1.1.13",
                    "prerelease":false,
                    "draft":false,
                    "assets":[],
                    "html_url":""
                }))
                .unwrap(),
            ]
        };
        assert_eq!(
            select_release("stable", releases()).unwrap().tag_name,
            "v1.1.13"
        );
        assert_eq!(
            select_release("rc", releases()).unwrap().tag_name,
            "v1.1.14-rc1"
        );
    }

    async fn local_request() -> (tokio::net::TcpListener, reqwest::RequestBuilder) {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let request = reqwest::Client::builder()
            .no_proxy()
            .build()
            .unwrap()
            .get(format!("http://{}/", listener.local_addr().unwrap()));
        (listener, request)
    }

    #[tokio::test]
    async fn current_version_exits_before_any_manifest_or_asset_lookup() {
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        let (server, query) = local_request().await;
        let reply = async {
            let (mut stream, _) = server.accept().await.unwrap();
            stream.read(&mut [0; 2048]).await.unwrap();
            let body = r#"[{"tag_name":"v1.0.0","html_url":"","assets":[]}]"#;
            stream
                .write_all(
                    format!(
                        "HTTP/1.1 200 OK\r\nContent-Length: {}\r\n\r\n{body}",
                        body.len()
                    )
                    .as_bytes(),
                )
                .await
                .unwrap();
        };
        let task = Task::new();
        let (result, _) = tokio::join!(request(&task, "stable", "check", query), reply);
        assert_eq!(result.unwrap().0["state"], "current");
    }

    #[tokio::test]
    async fn cancelled_check_interrupts_an_unanswered_http_request() {
        use tokio::io::AsyncReadExt;
        let (server, query) = local_request().await;
        let task = Task::new();
        let pending = async {
            let (mut stream, _) = server.accept().await.unwrap();
            assert!(stream.read(&mut [0; 2048]).await.unwrap() > 0);
            assert_eq!(task.cancel(), "requested");
            assert_eq!(stream.read(&mut [0; 1024]).await.unwrap_or(0), 0);
        };
        let (result, _) = tokio::time::timeout(Duration::from_secs(3), async {
            tokio::join!(latest_release(&task, "rc", query), pending)
        })
        .await
        .unwrap();
        assert_eq!(result.err().unwrap().to_string(), "更新已取消");
    }

    #[tokio::test]
    async fn cancellation_mid_download_removes_partial_file_before_return() {
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        let (server, query) = local_request().await;
        let task = Task::new();
        let parent = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        let path = parent.join("package.msi");
        let pending = async {
            let (mut stream, _) = server.accept().await.unwrap();
            stream.read(&mut [0; 2048]).await.unwrap();
            stream
                .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 12\r\n\r\npart")
                .await
                .unwrap();
            while task.bytes.load(Ordering::Relaxed) != 4 {
                tokio::task::yield_now().await;
            }
            let file = parent.read_dir().unwrap().next().unwrap().unwrap().path();
            assert_eq!(file.extension().unwrap(), "part");
            task.cancel();
            let _ = stream.read(&mut [0; 1]).await;
        };
        let (result, _) = tokio::time::timeout(Duration::from_secs(3), async {
            tokio::join!(download_verified(&task, query, &path, "", 12), pending)
        })
        .await
        .unwrap();
        assert_eq!(result.unwrap_err().to_string(), "更新已取消");
        std::fs::remove_dir(parent).unwrap();
    }

    #[tokio::test]
    async fn download_publishes_only_the_verified_payload_and_removes_bad_digests() {
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        let parent = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        let path = parent.join("package.msi");
        for valid in [false, true] {
            let (server, query) = local_request().await;
            let task = Task::new();
            let body = b"candidate";
            let hash = if valid {
                format!("{:x}", Sha256::digest(body))
            } else {
                "0".repeat(64)
            };
            let send = async {
                let (mut stream, _) = server.accept().await.unwrap();
                assert!(stream.read(&mut [0; 2048]).await.unwrap() > 0);
                stream
                    .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 9\r\n\r\ncandidate")
                    .await
                    .unwrap();
            };
            let (result, _) = tokio::join!(
                download_verified(&task, query, &path, &hash, body.len() as u64),
                send
            );
            if valid {
                result.unwrap();
                assert_eq!(std::fs::read(&path).unwrap(), body);
                std::fs::remove_file(&path).unwrap();
            } else {
                assert_eq!(result.unwrap_err().to_string(), "下载文件 SHA-256 校验失败");
                assert_eq!(task.phase(), "verify");
            }
            assert_eq!(parent.read_dir().unwrap().count(), 0);
        }
        std::fs::remove_dir(parent).unwrap();
    }

    #[tokio::test]
    async fn verification_can_be_interrupted_after_hashing_has_started() {
        let task = Task::new();
        let path = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        let size = 64 * 1024 * 1024;
        File::create(&path).unwrap().set_len(size).unwrap();
        let cancel = async {
            while task.bytes.load(Ordering::Relaxed) == 0 {
                tokio::task::yield_now().await;
            }
            task.cancel();
        };
        let (result, _) = tokio::time::timeout(Duration::from_secs(3), async {
            tokio::join!(verified(&task, &path, "", size), cancel)
        })
        .await
        .unwrap();
        std::fs::remove_file(path).unwrap();
        assert_eq!(result.unwrap_err().to_string(), "更新已取消");
        assert!(task.bytes.load(Ordering::Relaxed) < size);
    }
}
