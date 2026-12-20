//! Signed relay snapshots. No user setting or rendezvous reply can add a trust root.
use super::valid_address;
use crate::mumudesk::{API, PRIMARY_RELAY, PUBLIC_KEY, SERVER};
use hbb_common::{
    anyhow::{anyhow, bail, ensure},
    base64::{engine::general_purpose::STANDARD, Engine as _},
    config::{Config, RELAY_PORT, RENDEZVOUS_PORT},
    sodiumoxide::crypto::sign::{verify_detached, PublicKey, Signature},
    ResultType,
};
use reqwest::header::{ETAG, IF_NONE_MATCH};
use serde_derive::{Deserialize, Serialize};
use serde_json::Value;
use serde::de::{DeserializeSeed, MapAccess, SeqAccess, Visitor};
use serde::Deserializer as _;
use std::{
    collections::HashSet,
    fs,
    io::{Read, Write},
    path::Path,
    sync::Mutex,
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

const MAX_BYTES: usize = 256 * 1024;
const KEYS: &str = "directory-20261220:Medg7GZwv7SE+RMMzqq6nXs3h04ck0Jzr1h+RCnWtnI=";
const REFRESH_SECS: u64 = 290;

// This closed schema has ASCII member names in JCS order, no maps or floats.
// Deriving the structs also rejects duplicate and unknown members before signing.
#[derive(Clone, Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub(super) struct Node {
    pub bandwidth_mbps: u32,
    pub carrier: String,
    pub endpoint: String,
    pub kind: String,
    pub name: String,
    #[serde(rename = "node_id")]
    pub id: String,
    #[serde(
        default,
        skip_serializing_if = "Option::is_none",
        deserialize_with = "expiry"
    )]
    pub online_until: Option<u64>,
    pub public_key: String,
    pub region: String,
    pub shared: bool,
    pub weight: u8,
}

fn expiry<'de, D: serde::Deserializer<'de>>(d: D) -> Result<Option<u64>, D::Error> {
    <u64 as serde::Deserialize>::deserialize(d).map(Some)
}

#[derive(Clone, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Snapshot {
    #[serde(skip_serializing)]
    algorithm: String,
    config_revision: u64,
    expires_at: u64,
    issued_at: u64,
    #[serde(skip_serializing)]
    key_id: String,
    nodes: Vec<Node>,
    #[serde(skip_serializing)]
    public_key: String,
    revision: u64,
    schema: u8,
    #[serde(skip_serializing)]
    signature: String,
}

#[derive(Clone)]
struct Verified {
    snapshot: Snapshot,
    raw: Vec<u8>,
    etag: Option<String>,
}

#[derive(Clone)]
pub(super) struct View {
    pub nodes: Vec<Node>,
    pub revision: Option<u64>,
    pub config_revision: Option<u64>,
    pub expires: Option<u64>,
    pub source: &'static str,
    pub issue: Option<&'static str>,
}

static LAST: Mutex<Option<Verified>> = Mutex::new(None);
static CHECKED: Mutex<Option<Instant>> = Mutex::new(None);
static REFRESH: Mutex<()> = Mutex::new(());

pub(super) fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
}

fn key(value: &str) -> ResultType<PublicKey> {
    PublicKey::from_slice(&STANDARD.decode(value)?).ok_or_else(|| anyhow!("invalid public key"))
}

fn token(value: &str) -> bool {
    !value.is_empty()
        && value.len() <= 64
        && value
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"-_.".contains(&b))
}

fn label(value: &str) -> bool {
    !value.trim().is_empty()
        && value.chars().count() <= 64
        && !value.chars().any(|c| {
            c.is_control()
                || c == '|'
                || matches!(c, '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}')
        })
}

/// RFC 8785 JSON canonicalization for the closed directory payload.  The
/// service only emits integers, strings, booleans, arrays and objects.  We
/// reject floating point values instead of risking a different shortest-number
/// representation between runtimes.
fn canonical_json(value: &Value, out: &mut String) -> ResultType<()> {
    match value {
        Value::Null => out.push_str("null"),
        Value::Bool(value) => out.push_str(if *value { "true" } else { "false" }),
        Value::Number(number) => {
            ensure!(number.is_u64() || number.is_i64(), "non-integer number");
            let value = number
                .as_u64()
                .or_else(|| number.as_i64().and_then(|v| u64::try_from(v).ok()))
                .ok_or_else(|| anyhow!("invalid number"))?;
            ensure!(value <= 9_007_199_254_740_991, "unsafe number");
            out.push_str(&number.to_string());
        }
        Value::String(value) => out.push_str(&serde_json::to_string(value)?),
        Value::Array(values) => {
            out.push('[');
            for (index, value) in values.iter().enumerate() {
                if index != 0 {
                    out.push(',');
                }
                canonical_json(value, out)?;
            }
            out.push(']');
        }
        Value::Object(values) => {
            out.push('{');
            // JCS sorts member names lexicographically by UTF-16 code units.
            // Directory field names are ASCII today, while this also keeps the
            // implementation correct if a future payload adds a non-ASCII key.
            let mut keys = values.keys().collect::<Vec<_>>();
            keys.sort_by(|a, b| {
                a.encode_utf16()
                    .cmp(b.encode_utf16())
                    .then_with(|| a.cmp(b))
            });
            for (index, key) in keys.iter().enumerate() {
                if index != 0 {
                    out.push(',');
                }
                out.push_str(&serde_json::to_string(key)?);
                out.push(':');
                canonical_json(values.get(*key).ok_or_else(|| anyhow!("missing key"))?, out)?;
            }
            out.push('}');
        }
    }
    Ok(())
}

fn canonical_payload(snapshot: &Snapshot) -> ResultType<Vec<u8>> {
    let value = serde_json::to_value(snapshot)?;
    let mut output = String::new();
    canonical_json(&value, &mut output)?;
    Ok(output.into_bytes())
}

struct NoDuplicateKeys;

impl<'de> DeserializeSeed<'de> for NoDuplicateKeys {
    type Value = ();

    fn deserialize<D>(self, deserializer: D) -> Result<Self::Value, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        deserializer.deserialize_any(self)
    }
}

impl<'de> Visitor<'de> for NoDuplicateKeys {
    type Value = ();

    fn expecting(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter.write_str("a JSON value")
    }

    fn visit_map<M>(self, mut map: M) -> Result<Self::Value, M::Error>
    where
        M: MapAccess<'de>,
    {
        let mut keys = HashSet::new();
        while let Some(key) = map.next_key::<String>()? {
            if !keys.insert(key) {
                return Err(serde::de::Error::custom("duplicate JSON object key"));
            }
            map.next_value_seed(NoDuplicateKeys)?;
        }
        Ok(())
    }

    fn visit_seq<S>(self, mut sequence: S) -> Result<Self::Value, S::Error>
    where
        S: SeqAccess<'de>,
    {
        while sequence.next_element_seed(NoDuplicateKeys)?.is_some() {}
        Ok(())
    }

    fn visit_bool<E>(self, _: bool) -> Result<Self::Value, E> where E: serde::de::Error { Ok(()) }
    fn visit_i64<E>(self, _: i64) -> Result<Self::Value, E> where E: serde::de::Error { Ok(()) }
    fn visit_u64<E>(self, _: u64) -> Result<Self::Value, E> where E: serde::de::Error { Ok(()) }
    fn visit_f64<E>(self, _: f64) -> Result<Self::Value, E> where E: serde::de::Error { Ok(()) }
    fn visit_str<E>(self, _: &str) -> Result<Self::Value, E> where E: serde::de::Error { Ok(()) }
    fn visit_borrowed_str<E>(self, _: &'de str) -> Result<Self::Value, E> where E: serde::de::Error { Ok(()) }
    fn visit_string<E>(self, _: String) -> Result<Self::Value, E> where E: serde::de::Error { Ok(()) }
    fn visit_bytes<E>(self, _: &[u8]) -> Result<Self::Value, E> where E: serde::de::Error { Ok(()) }
    fn visit_byte_buf<E>(self, _: Vec<u8>) -> Result<Self::Value, E> where E: serde::de::Error { Ok(()) }
    fn visit_none<E>(self) -> Result<Self::Value, E> where E: serde::de::Error { Ok(()) }
    fn visit_unit<E>(self) -> Result<Self::Value, E> where E: serde::de::Error { Ok(()) }
}

fn reject_duplicate_keys(raw: &[u8]) -> ResultType<()> {
    let mut deserializer = serde_json::Deserializer::from_slice(raw);
    deserializer.deserialize_any(NoDuplicateKeys)?;
    deserializer.end()?;
    Ok(())
}

impl Verified {
    fn parse(raw: Vec<u8>, etag: Option<String>, keys: &str, at: u64) -> ResultType<Self> {
        ensure!(raw.len() <= MAX_BYTES, "oversize");
        reject_duplicate_keys(&raw)?;
        let mut snapshot: Snapshot = serde_json::from_slice(&raw)?;
        let s = &mut snapshot;
        ensure!(
            s.schema == 2
                && (1..=9_007_199_254_740_991).contains(&s.revision)
                && s.config_revision <= 9_007_199_254_740_991,
            "schema"
        );
        ensure!(
            s.issued_at <= at
                && s.expires_at > s.issued_at
                && s.expires_at - s.issued_at <= 600
                && s.expires_at <= 9_007_199_254_740_991,
            "clock"
        );
        let root = keys
            .split(',')
            .filter_map(|pair| pair.trim().split_once(':'))
            .find(|(id, _)| *id == s.key_id && token(id))
            .ok_or_else(|| anyhow!("unknown key"))?
            .1;
        // The directory signer and the rendezvous server have independent keys.
        ensure!(s.algorithm == "Ed25519" && root == s.public_key, "unknown key");
        let sig = Signature::from_bytes(&STANDARD.decode(&s.signature)?)
            .map_err(|_| anyhow!("signature"))?;
        ensure!(
            verify_detached(&sig, &canonical_payload(s)?, &key(root)?),
            "signature"
        );
        let pinned = crate::check_port(SERVER, RENDEZVOUS_PORT);
        let local =
            matches!(pinned.parse(), Ok(std::net::SocketAddr::V4(addr)) if addr.ip().is_private());
        let mut ids = HashSet::new();
        let mut endpoints = HashSet::new();
        for node in &mut s.nodes {
            // An omitted port is part of the signed input. Normalize only after verification.
            node.endpoint = crate::check_port(&node.endpoint, RELAY_PORT);
            ensure!(
                token(&node.id)
                    && ids.insert(&node.id)
                    && endpoints.insert(&node.endpoint)
                    && valid_address(&node.endpoint, local)
                    && label(&node.name)
                    && (node.carrier.is_empty() || label(&node.carrier))
                    && label(&node.region)
                    && (1..=100).contains(&node.weight)
                    && node.bandwidth_mbps > 0,
                "node"
            );
            let _validated = key(&node.public_key)?;
            match node.kind.as_str() {
                "official" if !node.shared && node.online_until.is_none() => {}
                "contributor"
                    if node.shared
                        && node
                            .online_until
                            .is_some_and(|until| until > s.issued_at && until <= s.expires_at)
                        && node.endpoint != crate::check_port(PRIMARY_RELAY, RELAY_PORT) => {}
                _ => bail!("node kind"),
            }
        }
        Ok(Self {
            snapshot,
            raw,
            etag,
        })
    }

    fn fresh(&self, at: u64) -> bool {
        self.snapshot.issued_at <= at && at < self.snapshot.expires_at
    }

    fn check_revision(&self, previous: &Self) -> ResultType<()> {
        let next = &self.snapshot;
        let old = &previous.snapshot;
        // The service renews timestamps and the signature even without a node change.
        ensure!(
            next.config_revision >= old.config_revision
                && next.issued_at >= old.issued_at
                && (next.revision > old.revision
                    || (next.revision == old.revision
                        && next.config_revision == old.config_revision
                        && next.nodes == old.nodes
                        && next.expires_at >= old.expires_at)),
            "rollback"
        );
        Ok(())
    }
}

fn bounded(reader: impl Read) -> ResultType<Vec<u8>> {
    let mut bytes = Vec::new();
    reader
        .take((MAX_BYTES + 1) as u64)
        .read_to_end(&mut bytes)?;
    ensure!(bytes.len() <= MAX_BYTES, "oversize");
    Ok(bytes)
}

fn disk(path: &Path, at: u64) -> ResultType<Verified> {
    Verified::parse(bounded(fs::File::open(path)?)?, None, KEYS, at)
}

fn store(path: &Path, value: &Verified) -> ResultType<()> {
    let dir = path.parent().ok_or_else(|| anyhow!("cache path"))?;
    fs::create_dir_all(dir)?;
    #[cfg(windows)]
    let _guard = {
        use std::os::windows::fs::OpenOptionsExt;
        fs::OpenOptions::new()
            .create(true)
            .write(true)
            .truncate(false)
            .share_mode(0)
            .open(path.with_extension("lock"))?
    };
    if let Ok(previous) = disk(path, now()) {
        value.check_revision(&previous)?;
    }
    let temp = path.with_extension(format!("{}.tmp", uuid::Uuid::new_v4()));
    let mut file = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&temp)?;
    let result = file.write_all(&value.raw).and_then(|_| file.sync_all());
    drop(file);
    if let Err(e) = result.and_then(|_| fs::rename(&temp, path)) {
        if let Err(cleanup) = fs::remove_file(&temp) {
            hbb_common::log::trace!("Directory temp cleanup failed: {cleanup}");
        }
        return Err(e.into());
    }
    Ok(())
}

fn download(previous: Option<&Verified>) -> ResultType<Verified> {
    ensure!(!KEYS.trim().is_empty(), "no signing key");
    let client = crate::hbbs_http::create_mumudesk_directory_client()?;
    let mut tag = previous
        .filter(|v| v.fresh(now()))
        .and_then(|v| v.etag.as_ref());
    let started = Instant::now();
    for _ in 0..2 {
        let budget = Duration::from_millis(3000).saturating_sub(started.elapsed());
        ensure!(!budget.is_zero(), "timeout");
        let mut request = client
            .get(format!("{API}/api/relay/nodes?schema=2"))
            .timeout(budget);
        if let Some(value) = tag {
            request = request.header(IF_NONE_MATCH, value);
        }
        let response = request.send()?;
        if response.status() == 304 {
            if let Some(value) = previous.filter(|v| v.fresh(now()) && tag.is_some()) {
                return Ok(value.clone());
            }
            tag = None;
            continue;
        }
        ensure!(
            response.status() == 200,
            "http {}",
            response.status().as_u16()
        );
        let etag = response
            .headers()
            .get(ETAG)
            .and_then(|h| h.to_str().ok())
            .filter(|s| {
                let tag = s.strip_prefix("W/").unwrap_or(s);
                s.len() <= 128 && tag.len() >= 2 && tag.starts_with('"') && tag.ends_with('"')
            })
            .map(str::to_owned);
        let value = Verified::parse(bounded(response)?, etag, KEYS, now())?;
        ensure!(value.fresh(now()), "expired");
        if let Some(old) = previous {
            value.check_revision(old)?;
        }
        return Ok(value);
    }
    bail!("empty response")
}

fn fallback() -> Node {
    Node {
        id: "qclaw".into(),
        kind: "official".into(),
        name: "腾讯 QClaw".into(),
        endpoint: crate::check_port(PRIMARY_RELAY, RELAY_PORT),
        public_key: PUBLIC_KEY.into(),
        region: String::new(),
        carrier: String::new(),
        bandwidth_mbps: 0,
        weight: 1,
        shared: false,
        online_until: None,
    }
}

fn view(value: Option<&Verified>, at: u64, live: bool, issue: Option<&'static str>) -> View {
    if let Some(saved) = value.filter(|v| v.fresh(at)) {
        let s = &saved.snapshot;
        let nodes = s
            .nodes
            .iter()
            .filter(|n| n.online_until.map_or(true, |t| at < t))
            .cloned()
            .collect();
        return View {
            nodes,
            revision: Some(s.revision),
            config_revision: Some(s.config_revision),
            expires: Some(s.expires_at),
            source: if live { "online" } else { "cache" },
            issue,
        };
    }
    // A stale snapshot is never a source of addresses. Do honor a known revocation.
    let primary = fallback();
    let revoked = value.is_some_and(|v| {
        !v.snapshot
            .nodes
            .iter()
            .any(|n| n.endpoint == primary.endpoint && n.kind == "official")
    });
    View {
        nodes: if revoked { Vec::new() } else { vec![primary] },
        revision: None,
        config_revision: None,
        expires: None,
        source: "builtin",
        issue,
    }
}

pub(super) fn current() -> View {
    view(LAST.lock().unwrap().as_ref(), now(), false, None)
}

pub(super) fn load(force: bool) -> View {
    let _refresh = REFRESH.lock().unwrap();
    let path = Config::path("relay-directory-v2.json");
    let mut saved = LAST.lock().unwrap().clone();
    if let Ok(disk) = disk(&path, now()) {
        if saved.as_ref().map_or(true, |old| {
            disk.check_revision(old).is_ok() && disk.snapshot.signature != old.snapshot.signature
        }) {
            saved = Some(disk);
        }
    }
    let mut live = false;
    let mut issue = None;
    let at = now();
    let elapsed = CHECKED.lock().unwrap().map(|t| t.elapsed().as_secs());
    let stale = saved.as_ref().map_or(true, |s| {
        !s.fresh(at)
            || s.snapshot
                .nodes
                .iter()
                .any(|n| n.online_until.is_some_and(|t| t <= at))
    });
    if force || elapsed.map_or(true, |secs| secs >= REFRESH_SECS || (stale && secs >= 10)) {
        match download(saved.as_ref()) {
            Ok(value) => {
                let unchanged = saved
                    .as_ref()
                    .is_some_and(|p| p.snapshot.signature == value.snapshot.signature);
                if !unchanged {
                    if let Err(e) = store(&path, &value) {
                        hbb_common::log::trace!("Relay cache write failed: {e}");
                        issue = Some("cache-write");
                        if let Ok(newer) = disk(&path, now()) {
                            if newer.snapshot.revision >= value.snapshot.revision {
                                saved = Some(newer);
                                *LAST.lock().unwrap() = saved.clone();
                                return view(saved.as_ref(), now(), false, issue);
                            }
                        }
                    }
                }
                live = true;
                saved = Some(value);
            }
            Err(e) => {
                let reason = match e.to_string().as_str() {
                    "no signing key" => "missing-key",
                    "rollback" => "rollback",
                    "expired" | "clock" => "expired",
                    "signature" | "unknown key" => "signature",
                    s if s.starts_with("http ") => "http",
                    _ if e.is::<reqwest::Error>() => "offline",
                    _ => "invalid",
                };
                issue = Some(reason);
                hbb_common::throttled_log!(
                    Duration::from_secs(60),
                    warn,
                    "MuMuDesk directory: {reason}"
                );
            }
        }
        *CHECKED.lock().unwrap() = Some(Instant::now());
    }
    *LAST.lock().unwrap() = saved.clone();
    view(saved.as_ref(), now(), live, issue)
}

#[cfg(test)]
mod tests {
    use super::*;
    use hbb_common::sodiumoxide::{self, crypto::sign};
    use serde_json::json;

    #[test]
    fn pinned_directory_key_accepts_signed_snapshot_independently_of_hbbs() {
        sodiumoxide::init().unwrap();
        let sample = include_bytes!("directory-v2-signed.json");
        let issued = 1_797_721_298;
        let verified = Verified::parse(sample.to_vec(), None, KEYS, issued).unwrap();
        let cached = view(Some(&verified), issued + 599, false, None);
        assert_eq!(cached.source, "cache");
        assert_eq!(cached.revision, Some(1));
        assert_eq!(cached.nodes[0].id, "qclaw-shanghai");
        assert_eq!(view(Some(&verified), issued + 600, false, None).source, "builtin");
        let mut changed: Value = serde_json::from_slice(sample).unwrap();
        changed["public_key"] = json!(PUBLIC_KEY);
        assert!(Verified::parse(changed.to_string().into_bytes(), None, KEYS, issued).is_err());
    }

    #[test]
    fn signed_directory_denies_tampering_and_honors_expiry_and_revocation() {
        sodiumoxide::init().unwrap();
        let (pk, sk) = sign::gen_keypair();
        let keys = format!("test:{}", STANDARD.encode(pk.0));
        let fixture = |revision: u64, enabled: bool, issued_at: u64| {
            let mut data = json!({
                "config_revision":1, "expires_at":issued_at+600,
                "issued_at":issued_at,
                "nodes": if enabled { vec![json!({"bandwidth_mbps":3, "carrier":"",
                    "endpoint":PRIMARY_RELAY, "node_id":"relay-a", "kind":"official",
                    "name":"节点甲", "public_key":PUBLIC_KEY, "region":"华东",
                    "shared":false, "weight":70})] } else {vec![]},
                "revision":revision, "schema":2
            });
            let mut canonical = String::new();
            canonical_json(&data, &mut canonical).unwrap();
            let sig = sign::sign_detached(canonical.as_bytes(), &sk);
            data["signature"] = json!(STANDARD.encode(sig.to_bytes()));
            data["key_id"] = json!("test");
            data["algorithm"] = json!("Ed25519");
            data["public_key"] = json!(STANDARD.encode(pk.0));
            data.to_string()
        };
        let parse = |s: String| Verified::parse(s.into_bytes(), None, &keys, 1100);
        let good = fixture(7, true, 1000);
        let verified = parse(good.clone()).unwrap();
        assert_eq!(
            view(Some(&verified), 1100, true, None).nodes[0].name,
            "节点甲"
        );
        assert_eq!(view(Some(&verified), 1600, false, None).source, "builtin");
        assert!(parse(good.replace("节点甲", "节点乙")).is_err());
        assert!(parse(good.replace("\"schema\":2", "\"schema\":2,\"schema\":2")).is_err());
        assert!(parse(fixture(6, true, 1000))
            .unwrap()
            .check_revision(&verified)
            .is_err());
        assert!(parse(fixture(7, false, 1000))
            .unwrap()
            .check_revision(&verified)
            .is_err());
        let renewed = parse(fixture(7, true, 1010)).unwrap();
        assert!(renewed.check_revision(&verified).is_ok());
        assert!(verified.check_revision(&renewed).is_err());
        let revoked = parse(fixture(8, false, 1000)).unwrap();
        assert!(view(Some(&revoked), 1600, false, None).nodes.is_empty());
    }

    #[test]
    fn eligible_additional_official_node_can_win_and_contributors_require_opt_in() {
        let primary = fallback();
        let mut extra = primary.clone();
        extra.endpoint = "192.0.2.10:21117".into();
        extra.weight = 100;
        let mut shared = extra.clone();
        shared.kind = "contributor".into();
        shared.online_until = Some(now() + 30);
        assert!(!super::super::allowed(&shared, false));
        assert!(super::super::allowed(&shared, true));
        shared.online_until = Some(now());
        assert!(!super::super::allowed(&shared, true));
        let winner = super::super::rank(vec![
            (primary.clone(), None),
            (primary, Some(Duration::from_millis(14))),
            (extra, Some(Duration::from_millis(19))),
        ]);
        assert_eq!(winner.len(), 2);
        assert_eq!(winner[0], "192.0.2.10:21117");
    }
}
