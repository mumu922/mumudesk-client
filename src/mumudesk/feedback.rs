use hbb_common::{config::Config, regex, serde_json};
use std::{
    fs,
    io::{Read, Seek, SeekFrom},
    path::{Path, PathBuf},
    sync::{LazyLock, Once},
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
    const MASK: &str = "[REDACTED]";
    static FIELD: LazyLock<Result<regex::Regex, regex::Error>> = LazyLock::new(|| {
        regex::Regex::new(r#"(?i)(password|token|secret|api[-_]key|authorization)["']?\s*[:=]\s*"#)
    });
    // The OIDC debug value includes both a login code and its URL.
    if line.contains("Request oidc auth result:") {
        return format!("Request oidc auth result: {MASK}");
    }
    let Ok(field) = &*FIELD else { return MASK.to_owned() };
    let mut output = String::new();
    let mut offset = 0;
    for key in field.find_iter(line) {
        if key.start() < offset { continue; }
        let value = &line[key.end()..];
        let auth = key.as_str().get(.."authorization".len()).is_some_and(|s| s.eq_ignore_ascii_case("authorization"));
        if key.as_str().ends_with(char::is_whitespace)
            && (value.starts_with("route=") || field.find(value).is_some_and(|m| m.start() == 0))
        {
            continue;
        }
        let Some(first) = value.chars().next() else { break };
        let end = if matches!(first, '"' | '\'') {
            let mut escaped = false;
            value.char_indices().skip(1).find_map(|(i, c)| {
                if !escaped && c == first { return Some(i + 1); }
                escaped = !escaped && c == '\\';
                None
            }).unwrap_or(value.len())
        } else if auth {
            value.find([',', ';']).unwrap_or(value.len())
                .min(value.find(" route=").unwrap_or(value.len()))
        } else {
            value.find(|c: char| c.is_whitespace() || matches!(c, ',' | ';'))
                .unwrap_or(value.len())
        };
        if end == 0 { continue; }
        output.push_str(&line[offset..key.end()]);
        output.push_str(MASK);
        offset = key.end() + end;
    }
    output.push_str(&line[offset..]);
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
        let truncated = size > take as u64;
        let read_len = take + usize::from(truncated);
        let mut bytes = Vec::with_capacity(read_len);
        let mut file = fs::File::open(&path).ok()?;
        if truncated {
            file.seek(SeekFrom::Start(size - read_len as u64)).ok()?;
        }
        file.take(read_len as u64).read_to_end(&mut bytes).ok()?;
        // One byte of lookbehind preserves a complete first line but never a bare secret suffix.
        let start = if truncated { bytes.iter().position(|b| *b == b'\n')? + 1 } else { 0 };
        let text = String::from_utf8_lossy(&bytes[start..])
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

fn bundle_from(dir: &Path) -> serde_json::Result<String> {
    let mut payload = serde_json::json!({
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
        "logs": [],
        "diagnostic_lines": [],
    });
    // The API re-serializes JSON with spaces. Pretty JSON bounds that cost, including
    // escapes and separators, without counting duplicated diagnostic lines as free.
    let mut remaining = MAX_BUNDLE_BYTES.saturating_sub(serde_json::to_vec_pretty(&payload)?.len());
    let mut retained = Vec::new();
    for mut entry in collect_logs(dir) {
        let mut cost = serde_json::to_vec_pretty(&entry)?.len() + 2;
        if cost > remaining && !retained.is_empty() { break; }
        // Control characters can expand a single log beyond the entire upload limit.
        if cost > remaining {
            let text = entry["content"].as_str().unwrap_or_default();
            let Some((_, last)) = text.rsplit_once('\n') else { continue };
            let tail = last.to_owned();
            entry["bytes"] = tail.len().into();
            entry["content"] = tail.into();
            cost = serde_json::to_vec_pretty(&entry)?.len() + 2;
        }
        if cost > remaining { continue; }
        remaining -= cost;
        retained.push(entry);
    }
    let mut diagnostics = Vec::new();
    for line in diagnostic_lines(&retained) {
        let cost = serde_json::to_vec(&line)?.len() + 2;
        if cost > remaining { continue; }
        remaining -= cost;
        diagnostics.push(line);
    }
    payload["logs"] = retained.into();
    payload["diagnostic_lines"] = diagnostics.into();
    serde_json::to_string(&payload)
}

pub(crate) fn collect_bundle() -> String {
    bundle_from(&log_dir()).unwrap_or_else(|_| "{\"schema\":1,\"error\":\"serialize_failed\"}".to_owned())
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
    use super::{bundle_from, collect_logs, redact_line, serde_json, MAX_BUNDLE_BYTES, MAX_FILE_BYTES};
    use std::{fs, time::{SystemTime, UNIX_EPOCH}};
    // Assemble credential-shaped fixtures at runtime so static secret scanners never see a complete fixture.
    fn fixture(parts: &[&str]) -> String {
        parts.concat()
    }

    #[test]
    fn feedback_redacts_credentials() {
        let value = redact_line(&fixture(&["pass", "word=hello ", "token:", "secret route=direct"]));
        assert!(value.contains("password=[REDACTED]"));
        assert!(value.contains("token:[REDACTED]"));
        assert!(!value.contains("hello"));
    }

    #[test]
    fn feedback_redacts_spaced_and_repeated_credentials() {
        assert_eq!(redact_line("token: test route=direct"), "token: [REDACTED] route=direct");
        assert_eq!(redact_line(&fixture(&["Authori", "zation: Bearer ", "test"])), "Authorization: [REDACTED]");
        assert_eq!(redact_line("token=a token=二"), "token=[REDACTED] token=[REDACTED]");
        assert_eq!(redact_line("token: x=y"), "token: [REDACTED]");
        assert_eq!(redact_line("token= route=direct"), "token= route=direct");
        assert_eq!(redact_line("token= token=foo"), "token= token=[REDACTED]");
    }

    #[test]
    fn feedback_masks_structured_values_without_losing_route() {
        let value = redact_line(&fixture(&["decode {\"access_token\":\"", "private", "\"} Pass", "word = \"one, two\" X-Api-", "Key: key", "123"]));
        let key = fixture(&["key", "123"]);
        for secret in ["private", "one", "two", key.as_str()] {
            assert!(!value.contains(secret));
        }
        assert!(!redact_line(r#"Request oidc auth result: OidcAuthUrl { code: "private" }"#).contains("private"));
        assert_eq!(redact_line(&fixture(&["Authori", "zation: Bearer ", "abc route=direct"])), "Authorization: [REDACTED] route=direct");
    }

    #[test]
    fn bundle_excludes_partial_credentials_and_fits_upload_limit() {
        let dir = std::env::temp_dir().join(format!(
            "mumudesk-feedback-{}-upload", SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_nanos()
        ));
        fs::create_dir_all(&dir).unwrap();
        let row = format!("capture {}\n", "\"".repeat(3900));
        let mut tail = format!("private\n{}latest\n", row.repeat(200));
        tail.push_str(&"z".repeat(MAX_FILE_BYTES as usize - tail.len()));
        fs::write(dir.join("test.log"), format!("older token={tail}")).unwrap();
        let data = bundle_from(&dir).unwrap();
        fs::remove_dir_all(dir).unwrap();
        assert!(!data.contains("private"));
        let payload: serde_json::Value = serde_json::from_str(&data).unwrap();
        assert!(payload["logs"][0]["content"].as_str().unwrap().contains("latest"));
        assert!(serde_json::to_vec_pretty(&payload).unwrap().len() <= MAX_BUNDLE_BYTES);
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

    #[test]
    fn empty_log_directory_still_returns_feedback_metadata() {
        let dir = std::env::temp_dir().join(format!(
            "mumudesk-feedback-{}-empty",
            SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        fs::create_dir_all(&dir).unwrap();
        let data = bundle_from(&dir).unwrap();
        let payload: serde_json::Value = serde_json::from_str(&data).unwrap();
        fs::remove_dir_all(dir).unwrap();
        assert_eq!(payload["schema"], 1);
        assert_eq!(payload["redacted"], true);
        assert!(payload["created_at"].as_u64().unwrap_or_default() > 0);
        assert!(payload["product_version"].as_str().is_some());
        assert!(payload["logs"].as_array().is_some_and(Vec::is_empty));
        assert!(payload["diagnostic_lines"]
            .as_array()
            .is_some_and(Vec::is_empty));
    }
}
