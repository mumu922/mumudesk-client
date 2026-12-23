use hbb_common::{config::Config, serde_json};
use std::{
    fs,
    io::{Read, Seek, SeekFrom},
    path::{Path, PathBuf},
    sync::Once,
    time::{Duration, SystemTime, UNIX_EPOCH},
};

const RETENTION: Duration = Duration::from_secs(7 * 24 * 60 * 60);
const MAX_FILE_BYTES: u64 = 768 * 1024;
const MAX_BUNDLE_BYTES: usize = 3 * 1024 * 1024;
static CRASH_HOOK: Once = Once::new();

fn now() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_secs()
}

fn log_dir() -> PathBuf {
    Config::log_path()
}

fn redact_line(line: &str) -> String {
    let mut output = line.to_owned();
    for marker in [
        "password=", "password:", "token=", "token:", "access_token=", "secret=",
        "authorization=", "authorization:", "api_key=", "api-key=",
    ] {
        let lower = output.to_ascii_lowercase();
        let mut offset = 0;
        while let Some(found) = lower[offset..].find(marker) {
            let start = offset + found + marker.len();
            let end = output[start..]
                .find(|c: char| c.is_whitespace() || c == ',' || c == ';')
                .map(|v| start + v)
                .unwrap_or(output.len());
            output.replace_range(start..end, "[REDACTED]");
            offset = start + 11;
            if offset >= output.len() { break; }
        }
    }
    output
}

fn prune_old_logs(dir: &Path) {
    let cutoff = SystemTime::now().checked_sub(RETENTION).unwrap_or(UNIX_EPOCH);
    let Ok(entries) = fs::read_dir(dir) else { return };
    for entry in entries.flatten() {
        let path = entry.path();
        if !path.is_file() { continue; }
        let Ok(meta) = entry.metadata() else { continue };
        if meta.modified().map(|time| time < cutoff).unwrap_or(false) {
            let _ = fs::remove_file(path);
        }
    }
}

fn collect_logs(dir: &Path) -> Vec<serde_json::Value> {
    prune_old_logs(dir);
    let cutoff = SystemTime::now().checked_sub(RETENTION).unwrap_or(UNIX_EPOCH);
    let mut paths = fs::read_dir(dir)
        .ok()
        .into_iter()
        .flatten()
        .flatten()
        .filter_map(|entry| {
            let meta = entry.metadata().ok()?;
            if !meta.is_file() || meta.modified().ok()? < cutoff { return None; }
            let name = entry.file_name().to_string_lossy().to_string();
            if !name.ends_with(".log") && !name.ends_with(".txt") { return None; }
            Some((entry.path(), meta.modified().ok(), meta.len()))
        })
        .collect::<Vec<_>>();
    paths.sort_by(|a, b| b.1.cmp(&a.1));
    let mut total = 0usize;
    paths.into_iter().filter_map(|(path, modified, size)| {
        if total >= MAX_BUNDLE_BYTES { return None; }
        let take = size.min(MAX_FILE_BYTES).min((MAX_BUNDLE_BYTES - total) as u64) as usize;
        let mut bytes = Vec::with_capacity(take);
        let mut file = fs::File::open(&path).ok()?;
        if size > take as u64 {
            file.seek(SeekFrom::End(-(take as i64))).ok()?;
        }
        file.take(take as u64).read_to_end(&mut bytes).ok()?;
        let text = String::from_utf8_lossy(&bytes)
            .lines()
            .map(redact_line)
            .collect::<Vec<_>>()
            .join("\n");
        total += text.len();
        Some(serde_json::json!({
            "file": path.file_name().and_then(|v| v.to_str()).unwrap_or("log"),
            "modified_at": modified.and_then(|v| v.duration_since(UNIX_EPOCH).ok()).map(|v| v.as_secs()),
            "bytes": text.len(),
            "content": text,
        }))
    }).collect()
}

fn diagnostic_lines(logs: &[serde_json::Value]) -> Vec<String> {
    const MARKERS: &[&str] = &[
        "video pipeline", "video ABR", "hardware encoder", "D3D texture encoder",
        "pixelbuffer", "capture", "decode", "frame pacing", "mouse", "clipboard",
    ];
    let mut lines = Vec::new();
    for entry in logs {
        let Some(content) = entry.get("content").and_then(|v| v.as_str()) else { continue };
        for line in content.lines() {
            let lower = line.to_ascii_lowercase();
            if MARKERS.iter().any(|marker| lower.contains(&marker.to_ascii_lowercase())) {
                lines.push(line.to_owned());
                if lines.len() >= 200 { return lines; }
            }
        }
    }
    lines
}

pub(crate) fn collect_bundle() -> String {
    let dir = log_dir();
    let logs = collect_logs(&dir);
    let payload = serde_json::json!({
        "schema": 1,
        "redacted": true,
        "created_at": now(),
        "product_version": crate::PRODUCT_VERSION,
        "build_commit": crate::BUILD_COMMIT,
        "build_date": crate::BUILD_DATE,
        "channel": if crate::PRODUCT_VERSION.contains("-beta") { "beta" } else if crate::PRODUCT_VERSION.contains("-rc") { "rc" } else { "stable" },
        "device": {
            "os": std::env::consts::OS,
            "arch": std::env::consts::ARCH,
            "logical_cpus": std::thread::available_parallelism().map(|v| v.get()).unwrap_or(0),
        },
        "log_retention_days": 7,
        "log_dir": "[LOCAL_LOG_DIRECTORY]",
        "logs": logs,
        "diagnostic_lines": diagnostic_lines(&logs),
    });
    serde_json::to_string(&payload).unwrap_or_else(|_| "{\"schema\":1,\"error\":\"serialize_failed\"}".to_owned())
}

pub(crate) fn install_crash_hook() {
    CRASH_HOOK.call_once(|| {
        let dir = log_dir();
        let _ = fs::create_dir_all(&dir);
        std::panic::set_hook(Box::new(move |info| {
            let path = dir.join(format!("mumudesk-crash-{}.log", now()));
            let backtrace = std::backtrace::Backtrace::force_capture();
            let content = format!("version={}\nbuild_commit={}\nbuild_date={}\npanic={}\nbacktrace={backtrace}\n", crate::PRODUCT_VERSION, crate::BUILD_COMMIT, crate::BUILD_DATE, redact_line(&info.to_string()));
            let _ = fs::write(path, content);
        }));
    });
}

#[cfg(test)]
mod tests {
    use super::{collect_logs, redact_line, MAX_FILE_BYTES};
    use std::{fs, time::{SystemTime, UNIX_EPOCH}};

    #[test]
    fn feedback_redacts_credentials() {
        let value = redact_line("password=hello token:secret route=direct");
        assert!(value.contains("password=[REDACTED]"));
        assert!(value.contains("token:[REDACTED]"));
        assert!(!value.contains("hello"));
    }

    #[test]
    fn large_log_tail_contains_latest_entries() {
        let dir = std::env::temp_dir().join(format!(
            "mumudesk-feedback-{}-large.log",
            SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_nanos()
        ));
        fs::create_dir_all(&dir).unwrap();
        let old = "old-entry\n".repeat(100);
        let latest = "latest-entry\n".repeat((MAX_FILE_BYTES / 12 + 100) as usize);
        let path = dir.join("large.log");
        fs::write(&path, format!("{old}{latest}")).unwrap();
        let logs = collect_logs(&dir);
        let content = logs.iter().find_map(|entry| entry.get("content").and_then(|v| v.as_str())).unwrap_or("");
        assert!(content.contains("latest-entry"));
        assert!(!content.contains("old-entry"));
        let _ = fs::remove_dir_all(dir);
    }
}
