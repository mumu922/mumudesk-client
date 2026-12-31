use serde_derive::{Deserialize, Serialize};
use std::{
    fs::{self, File, OpenOptions},
    io::{self, Read},
    path::{Path, PathBuf},
};
use uuid::Uuid;

const LIMIT: usize = 200;

#[derive(Serialize, Deserialize)]
pub(super) struct Record {
    peer: String,
    kind: String,
    incoming: bool,
    direct: Option<bool>,
    started: i64,
    seconds: Option<u64>,
    key: String,
}

impl Record {
    pub(super) fn new(id: &str, kind: &str, incoming: bool, direct: Option<bool>) -> Self {
        let id = id.split(['@', '?', '#', '/']).next().unwrap_or_default();
        let peer = if id.len() <= 64
            && (id.parse::<std::net::IpAddr>().is_ok()
                || id
                    .bytes()
                    .all(|c| c.is_ascii_alphanumeric() || matches!(c, b'-' | b'_' | b'.')))
        {
            id.to_owned()
        } else {
            String::new()
        };
        Self {
            peer,
            kind: kind.to_owned(),
            incoming,
            direct,
            started: chrono::Utc::now().timestamp_millis(),
            seconds: None,
            key: String::new(),
        }
    }

    pub(super) fn save(&self, dir: &Path) -> io::Result<PathBuf> {
        fs::create_dir_all(dir)?;
        let path = dir.join(format!(
            "{:016}-{}.open",
            self.started,
            Uuid::new_v4().simple()
        ));
        let file = OpenOptions::new()
            .create_new(true)
            .write(true)
            .open(&path)?;
        serde_json::to_writer(file, self)?;
        for old in files(dir)?.into_iter().skip(LIMIT) {
            remove(&old)?;
        }
        Ok(path)
    }
}

// A session has its own file, since the controller and connection manager
// can be separate processes. Finishing only renames it. Clearing an open
// record during the session must not bring it back on disconnect.
pub(super) fn finish(path: &Path, seconds: u64) -> io::Result<()> {
    missing_ok(fs::rename(path, path.with_extension(seconds.to_string())))
}

fn missing_ok(result: io::Result<()>) -> io::Result<()> {
    match result {
        Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(()),
        result => result,
    }
}

fn remove(path: &Path) -> io::Result<()> {
    missing_ok(fs::remove_file(path))
}

fn files(dir: &Path) -> io::Result<Vec<PathBuf>> {
    let mut paths = Vec::new();
    let entries = match fs::read_dir(dir) {
        Ok(entries) => entries,
        Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(paths),
        Err(error) => return Err(error),
    };
    for entry in entries {
        let entry = entry?;
        let path = entry.path();
        let Some((time, uuid)) = path
            .file_stem()
            .and_then(|s| s.to_str())
            .and_then(|s| s.split_once('-'))
        else {
            continue;
        };
        let Some(ext) = path.extension().and_then(|s| s.to_str()) else {
            continue;
        };
        if time.len() == 16
            && time.bytes().all(|c| c.is_ascii_digit())
            && uuid.len() == 32
            && uuid.bytes().all(|c| c.is_ascii_hexdigit())
            && (ext == "open" || ext.parse::<u64>().is_ok())
            && entry.file_type()?.is_file()
        {
            paths.push(path);
        }
    }
    paths.sort_unstable_by(|a, b| b.cmp(a));
    Ok(paths)
}

pub(super) fn read(dir: &Path) -> io::Result<Vec<Record>> {
    let mut records = Vec::new();
    for path in files(dir)?.into_iter().take(LIMIT) {
        let file = match File::open(&path) {
            Ok(file) => file,
            Err(error) if error.kind() == io::ErrorKind::NotFound => continue,
            Err(error) => return Err(error),
        };
        // A record may still be in the middle of its first write.
        if let Ok(mut item) = serde_json::from_reader::<_, Record>(file.take(1024)) {
            item.seconds = path
                .extension()
                .and_then(|s| s.to_str())
                .and_then(|s| s.parse().ok());
            if let Some(stem) = path.file_stem() {
                item.key = stem.to_string_lossy().into_owned();
                records.push(item);
            }
        }
    }
    Ok(records)
}

pub(super) fn clear(dir: &Path, key: &str) -> io::Result<()> {
    for path in files(dir)? {
        if key == "all" || path.file_stem().and_then(|s| s.to_str()) == Some(key) {
            remove(&path)?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn separate_sessions_keep_order_duration_direction_and_only_peer_id() {
        let dir = std::env::temp_dir().join(Uuid::new_v4().to_string());
        let mut first = Record::new("deviceA@server?key=test", "desktop", false, Some(true));
        first.started -= 1000;
        let path = first.save(&dir).unwrap();
        Record::new("deviceA", "file", true, None)
            .save(&dir)
            .unwrap();
        finish(&path, 64).unwrap();
        let records = read(&dir).unwrap();
        assert_eq!(records.len(), 2);
        assert!(records[0].incoming);
        assert_eq!(records[0].seconds, None);
        assert_eq!(records[1].seconds, Some(64));
        assert_eq!(records[1].peer, "deviceA");
        assert_eq!(records[1].direct, Some(true));
        assert!(!serde_json::to_string(&records)
            .unwrap()
            .contains("key=test"));
        clear(&dir, &records[1].key).unwrap();
        assert_eq!(read(&dir).unwrap().len(), 1);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn clearing_live_sessions_is_permanent_and_only_touches_history_files() {
        let dir = std::env::temp_dir().join(Uuid::new_v4().to_string());
        let path = Record::new("deviceB", "desktop", false, Some(false))
            .save(&dir)
            .unwrap();
        let other = dir.join("other.txt");
        fs::write(&other, "keep").unwrap();
        clear(&dir, "all").unwrap();
        finish(&path, 12).unwrap();
        assert!(read(&dir).unwrap().is_empty());
        assert_eq!(fs::read_to_string(&other).unwrap(), "keep");
        fs::remove_dir_all(dir).unwrap();
    }
}
