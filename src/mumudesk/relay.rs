use hbb_common::{
    anyhow::bail,
    config::{Config, RELAY_PORT},
    futures::future::join_all,
    log,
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
        && (local || !ip.is_private())
}

async fn fetch() -> ResultType<Vec<Node>> {
    let response = crate::hbbs_http::create_mumudesk_account_client()?
        .get(format!("{API}/api/relay/nodes"))
        .timeout(Duration::from_millis(1600))
        .send()
        .await?
        .error_for_status()?;
    if response.content_length().unwrap_or(0) > 16384 {
        bail!("Relay directory too large");
    }
    let raw = response.bytes().await?;
    if raw.len() > 16384 {
        bail!("Relay directory too large");
    }
    let entries: Directory = serde_json::from_slice(&raw)?;
    Ok(entries.nodes)
}

async fn directory() -> Vec<Node> {
    let shared = Config::get_option("allow-mumudesk-shared-relay") == "Y";
    let mut nodes = vec![Node {
        endpoint: primary(),
        shared: false,
    }];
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
    let local =
        matches!(nodes[0].endpoint.parse(), Ok(SocketAddr::V4(addr)) if addr.ip().is_private());
    for node in list {
        if nodes.len() == 6 {
            break;
        }
        if (!node.shared || shared)
            && valid_address(&node.endpoint, local)
            && !nodes.iter().any(|n| n.endpoint == node.endpoint)
        {
            nodes.push(node);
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
    let mut tests = join_all(nodes.into_iter().map(|node| async move {
        let started = Instant::now();
        let elapsed = connect_tcp(node.endpoint.as_str(), 1100)
            .await
            .ok()
            .map(|_| started.elapsed());
        (node, elapsed)
    }))
    .await;
    // Failed TCP probes go last, but a transient loss cannot disable the only route.
    tests.sort_by_key(|(node, time)| (time.is_none(), time.unwrap_or(Duration::MAX), node.shared));
    for (i, (node, time)) in tests.iter().enumerate() {
        log::trace!(
            "Relay rank={} shared={} tcp_us={:?}",
            i,
            node.shared,
            time.map(|t| t.as_micros())
        );
    }
    tests.into_iter().map(|(node, _)| node.endpoint).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn mumudesk_directory_restricts_relay_destinations() {
        assert!(valid_address("1.1.1.1:21117", false));
        assert!(valid_address("192.168.64.1:32117", true));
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
