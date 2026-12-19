use hbb_common::{
    anyhow::bail,
    config::{Config, RELAY_PORT},
    futures::future::join_all,
    socket_client::connect_tcp,
    ResultType,
};
use serde::Deserialize;
use std::{
    net::SocketAddr,
    sync::Mutex,
    time::{Duration, Instant},
};

use super::{API, PRIMARY_RELAY};

// Only the pinned account service can extend the built-in relay list.
// A peer's rendezvous response never supplies a new destination on its own.
#[derive(Clone, Deserialize)]
struct Node {
    endpoint: String,
    shared: bool,
}

#[derive(Deserialize)]
struct Directory {
    nodes: Vec<Node>,
}

static DIRECTORY: Mutex<Option<(Instant, Vec<Node>)>> = Mutex::new(None);

pub(crate) fn description(relay: &str) -> String {
    let endpoint = crate::check_port(relay, RELAY_PORT);
    let provider = if endpoint == primary() {
        "qclaw"
    } else {
        let directory = DIRECTORY.lock().unwrap();
        match directory.as_ref().and_then(|(_, list)| list.iter().find(|n| n.endpoint == endpoint)) {
            Some(n) if n.shared => "shared",
            Some(_) => "shanghai",
            None => "relay",
        }
    };
    format!("{provider}|{endpoint}")
}

fn primary() -> String {
    crate::check_port(PRIMARY_RELAY, RELAY_PORT)
}

fn valid_address(endpoint: &str, local: bool) -> bool {
    let Ok(SocketAddr::V4(addr)) = endpoint.parse() else {
        return false;
    };
    let ip = addr.ip();
    addr.port() >= 1024
        && !ip.is_loopback()
        && !ip.is_unspecified()
        && !ip.is_link_local()
        && !ip.is_multicast()
        && !ip.is_broadcast()
        && ip.is_private() == local
}

async fn fetch() -> ResultType<Vec<Node>> {
    let mut response = crate::hbbs_http::create_mumudesk_account_client()?
        .get(format!("{API}/api/relay/nodes"))
        .timeout(Duration::from_millis(1600))
        .send()
        .await?
        .error_for_status()?;
    if response.content_length().unwrap_or(0) > 16384 {
        bail!("Relay directory too large");
    }
    let mut raw = Vec::new();
    while let Some(chunk) = response.chunk().await? {
        if raw.len() + chunk.len() > 16384 {
            bail!("Relay directory too large");
        }
        raw.extend_from_slice(&chunk);
    }
    let entries: Directory = serde_json::from_slice(&raw)?;
    Ok(entries.nodes)
}

async fn directory() -> Vec<Node> {
    let cached = DIRECTORY
        .lock()
        .unwrap()
        .as_ref()
        .filter(|(at, _)| at.elapsed() < Duration::from_secs(30))
        .map(|(_, list)| list.clone());
    let list = match cached {
        Some(list) => list,
        None => {
            let list = match fetch().await {
                Ok(list) => list,
                Err(err) => {
                    hbb_common::throttled_log!(
                        Duration::from_secs(60),
                        warn,
                        "Relay directory unavailable, using built-in relay: {}",
                        err
                    );
                    Vec::new()
                }
            };
            *DIRECTORY.lock().unwrap() = Some((Instant::now(), list.clone()));
            list
        }
    };
    candidates(
        primary(),
        list,
        option_env!("MUMUDESK_SECONDARY_RELAY"),
        Config::get_option("allow-mumudesk-shared-relay") == "Y",
    )
}

fn candidates(primary: String, list: Vec<Node>, backup: Option<&str>, shared: bool) -> Vec<Node> {
    let local = matches!(primary.parse(), Ok(SocketAddr::V4(addr)) if addr.ip().is_private());
    let mut nodes = vec![Node {
        endpoint: primary,
        shared: false,
    }];
    // Prefer the current official endpoint. The packaged fallback also works
    // on first launch if the directory is unreachable.
    if let Some(endpoint) = list
        .iter()
        .filter(|n| !n.shared)
        .map(|n| n.endpoint.as_str())
        .chain(backup.map(str::trim))
        .find(|ep| *ep != nodes[0].endpoint && valid_address(ep, local))
    {
        nodes.push(Node {
            endpoint: endpoint.to_owned(),
            shared: false,
        });
    }
    if shared {
        for node in list.into_iter().filter(|n| n.shared).take(4) {
            if valid_address(&node.endpoint, local)
                && !nodes.iter().any(|n| n.endpoint == node.endpoint)
            {
                nodes.push(node);
            }
        }
    }
    nodes
}

pub(crate) async fn approved(endpoint: &str) -> bool {
    let endpoint = crate::check_port(endpoint, RELAY_PORT);
    endpoint == primary() || directory().await.iter().any(|n| n.endpoint == endpoint)
}

pub(crate) async fn ranked() -> Vec<String> {
    let nodes = directory().await;
    if nodes.len() == 1 {
        return vec![primary()];
    }
    let mut tests = join_all(
        nodes
            .into_iter()
            .enumerate()
            .map(|(index, node)| async move {
                let started = Instant::now();
                let elapsed = connect_tcp(node.endpoint.as_str(), 1100)
                    .await
                    .ok()
                    .map(|_| started.elapsed());
                (index, node, elapsed)
            }),
    )
    .await;
    // Failed TCP probes go last, but a transient loss cannot disable the only route.
    tests.sort_by_key(|(_, node, time)| {
        (time.is_none(), time.unwrap_or(Duration::MAX), node.shared)
    });
    hbb_common::throttled_log!(
        Duration::from_secs(30),
        info,
        "MuMuDesk relay preference (directory index, shared, TCP us): {:?}",
        tests
            .iter()
            .map(|(i, n, t)| (*i, n.shared, t.map(|v| v.as_micros())))
            .collect::<Vec<_>>()
    );
    tests
        .into_iter()
        .map(|(_, node, _)| node.endpoint)
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn mumudesk_fallback_keeps_official_and_opt_in_routes_separate() {
        let first = "192.168.64.1:36117";
        let backup = "192.168.64.1:36217";
        let node = |port, shared| Node {
            endpoint: format!("192.168.64.1:{port}"),
            shared,
        };
        let list = vec![node(36317, true), node(36117, false), node(36417, false)];
        let routes = |input, opt_in| {
            candidates(first.into(), input, Some(backup), opt_in)
                .into_iter()
                .map(|n| n.endpoint)
                .collect::<Vec<_>>()
        };
        assert_eq!(routes(vec![], false), [first, backup]);
        assert_eq!(routes(list.clone(), false), [first, "192.168.64.1:36417"]);
        assert_eq!(
            routes(list, true),
            [first, "192.168.64.1:36417", "192.168.64.1:36317"]
        );
    }

    #[test]
    fn mumudesk_directory_restricts_relay_destinations() {
        assert!(valid_address("1.1.1.1:21117", false));
        assert!(valid_address("192.168.64.1:32117", true));
        assert!(!valid_address("1.1.1.1:21117", true));
        for address in [
            "127.0.0.1:21117",
            "192.168.1.1:21117",
            "169.254.169.254:21117",
            "0.0.0.0:21117",
            "1.1.1.1:80",
            "example.org:21117",
        ] {
            assert!(!valid_address(address, false));
        }
    }
}
