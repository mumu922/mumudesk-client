use hbb_common::{
    anyhow::{anyhow, bail},
    base64::{engine::general_purpose::STANDARD, Engine as _},
    config::Config,
    log,
    sha2::{Digest, Sha256},
    sodiumoxide::{self, crypto::sign},
    ResultType,
};
use serde::Deserialize;
use serde_json::{json, Value};
use std::{
    fs::{self, File, OpenOptions},
    io::{Read, Seek, SeekFrom, Write},
    path::{Path, PathBuf},
    sync::Mutex,
    time::Duration,
};

const LIMIT: usize = 1024 * 1024;
static UPDATE: Mutex<()> = Mutex::new(());

#[derive(Deserialize)]
struct Envelope {
    payload: String,
    signature: String,
}

#[derive(Deserialize)]
struct Chunk {
    size: usize,
    hash: String,
    offset: Option<u64>,
}

#[derive(Deserialize)]
struct Manifest {
    format: String,
    build: u64,
    size: u64,
    sha256: String,
    base: Option<String>,
    chunks: Vec<Chunk>,
}

fn digest(data: &[u8]) -> String {
    format!("{:x}", Sha256::digest(data))
}

fn verify(data: &[u8], public: &str) -> ResultType<Manifest> {
    sodiumoxide::init().map_err(|_| anyhow!("签名校验无法初始化"))?;
    let envelope: Envelope = serde_json::from_slice(data)?;
    let bytes = STANDARD.decode(envelope.payload)?;
    let key = sign::PublicKey::from_slice(&STANDARD.decode(public)?)
        .ok_or_else(|| anyhow!("更新公钥无效"))?;
    let signature = sign::Signature::from_bytes(&STANDARD.decode(envelope.signature)?)
        .map_err(|_| anyhow!("更新签名格式错误"))?;
    if !sign::verify_detached(&signature, &bytes, &key) {
        bail!("更新签名不匹配");
    }
    let info: Manifest = serde_json::from_slice(&bytes)?;
    let hash_ok = |s: &str| s.len() == 64 && s.bytes().all(|b| b.is_ascii_hexdigit());
    if info.format != "mumudesk-win-x64-v1"
        || !hash_ok(&info.sha256)
        || info.base.as_deref().is_some_and(|s| !hash_ok(s))
        || !(1..=256 * LIMIT as u64).contains(&info.size)
        || info.chunks.len() > 4096
        || info
            .chunks
            .iter()
            .any(|c| !(1..=LIMIT).contains(&c.size) || !hash_ok(&c.hash))
        || info.chunks.iter().map(|c| c.size as u64).sum::<u64>() != info.size
    {
        bail!("更新清单不符合当前客户端");
    }
    Ok(info)
}

fn verified(path: &Path, hash: &str) -> bool {
    let Ok(mut file) = File::open(path) else {
        return false;
    };
    let Ok(meta) = file.metadata() else {
        return false;
    };
    if !meta.is_file() || meta.len() > 256 * LIMIT as u64 {
        return false;
    }
    let mut hasher = Sha256::new();
    std::io::copy(&mut file, &mut hasher).is_ok() && format!("{:x}", hasher.finalize()) == hash
}

fn baseline(dir: &Path, info: &Manifest) -> Option<File> {
    let hash = info.base.as_deref()?;
    let cached = dir.join(format!("{hash}.exe"));
    let launcher = std::env::var_os("MUMUDESK_LAUNCH_PACKAGE").map(PathBuf::from);
    std::iter::once(cached).chain(launcher).find_map(|p| {
        if verified(&p, hash) {
            File::open(p).ok()
        } else {
            None
        }
    })
}

fn assemble(
    info: &Manifest,
    mut previous: Option<File>,
    dest: &mut File,
    mut download: impl FnMut(&str) -> ResultType<Vec<u8>>,
) -> ResultType<u64> {
    let mut downloaded = 0;
    let mut hasher = Sha256::new();
    for chunk in &info.chunks {
        let mut data = vec![0; chunk.size];
        let reuse = match (&mut previous, chunk.offset) {
            (Some(file), Some(offset)) => {
                file.seek(SeekFrom::Start(offset)).is_ok()
                    && file.read_exact(&mut data).is_ok()
                    && digest(&data) == chunk.hash
            }
            _ => false,
        };
        if !reuse {
            data = download(&chunk.hash)?;
            if data.len() != chunk.size || digest(&data) != chunk.hash {
                bail!("更新数据校验失败");
            }
            downloaded += chunk.size as u64;
        }
        hasher.update(&data);
        dest.write_all(&data)?;
    }
    if format!("{:x}", hasher.finalize()) != info.sha256 {
        bail!("安装包校验失败");
    }
    dest.sync_all()?;
    Ok(downloaded)
}

fn request(action: &str) -> ResultType<Value> {
    let _guard = UPDATE
        .try_lock()
        .map_err(|_| anyhow!("已有更新操作正在进行"))?;
    let public = option_env!("MUMUDESK_UPDATE_PUBLIC_KEY")
        .unwrap_or("")
        .trim();
    let current = option_env!("MUMUDESK_BUILD_NUMBER").and_then(|s| s.parse::<u64>().ok());
    if public.is_empty() || current.is_none() {
        bail!("此版本未配置更新签名或构建号");
    }
    let root = format!("{}/api/updates/windows", super::API);
    let http = crate::hbbs_http::create_http_client_with_url_strict(&root)?;
    let read = |path: &str| -> ResultType<Vec<u8>> {
        let r = http
            .get(format!("{root}/{path}"))
            .timeout(Duration::from_secs(25))
            .send()?;
        if !r.status().is_success() || r.url().as_str() != format!("{root}/{path}") {
            bail!("更新源不可用");
        }
        let mut buf = Vec::new();
        r.take(LIMIT as u64 + 1).read_to_end(&mut buf)?;
        if buf.len() > LIMIT {
            bail!("更新数据过大");
        }
        Ok(buf)
    };
    let info = verify(&read("manifest.json")?, public)?;
    if Some(info.build) <= current {
        return Ok(json!({"state":"current"}));
    }
    let dir = Config::path("updates");
    let path = dir.join(format!("{}.exe", info.sha256));
    let ready = verified(&path, &info.sha256);
    if let Some(hash) = action.strip_prefix("apply/") {
        if hash != info.sha256 || !ready {
            bail!("更新已变化，请重新检查");
        }
        if !crate::platform::is_installed() {
            bail!("便携版请退出后手动打开已下载的文件");
        }
        let status: Value = serde_json::from_str(&super::host::read())?;
        // The server's IPC count can lag a newly opened controller window.
        if status["server"]["idle"] != true
            || !crate::updater::has_no_active_conns()
            || !crate::flutter::sessions::get_sessions().is_empty()
        {
            bail!("仍有活动会话或服务未确认空闲，安装已延后");
        }
        crate::platform::windows::update_to_verified(
            path.to_str().ok_or_else(|| anyhow!("更新路径无效"))?,
            &info.sha256,
            info.size,
        )?;
        return Ok(json!({"state":"launched"}));
    }
    let mut old = baseline(&dir, &info);
    let mut transfer = info
        .chunks
        .iter()
        .filter(|c| old.is_none() || c.offset.is_none())
        .map(|c| c.size as u64)
        .sum::<u64>();
    let stage = action.strip_prefix("stage/");
    if let Some(hash) = stage {
        if hash != info.sha256 {
            bail!("可用版本已变化，请重新检查");
        }
        if !ready {
            fs::create_dir_all(&dir)?;
            let tmp = dir.join(format!("{}.part", uuid::Uuid::new_v4()));
            let mut file = OpenOptions::new().write(true).create_new(true).open(&tmp)?;
            let result = assemble(&info, old.take(), &mut file, |h| {
                read(&format!("chunks/{h}"))
            });
            drop(file);
            let saved = result.and_then(|bytes| {
                fs::rename(&tmp, &path)?;
                Ok(bytes)
            });
            if saved.is_err() {
                hbb_common::allow_err!(fs::remove_file(tmp));
            }
            transfer = saved?;
        }
    }
    Ok(json!({
        "state": if ready || stage.is_some() { "ready" } else { "available" },
        "build": info.build, "size": info.size, "hash": info.sha256,
        "transfer": if ready { 0 } else { transfer }, "path": path,
        "installed": crate::platform::is_installed(),
    }))
}

pub(crate) fn run(action: &str) -> String {
    request(action)
        .unwrap_or_else(|err| {
            log::debug!("Update operation failed: {}", err);
            json!({"state":"error","message":err.to_string()})
        })
        .to_string()
}
