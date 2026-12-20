mod directory;

use directory::{Node, View};
use hbb_common::{
    config::{Config, RELAY_PORT},
    futures::{stream, StreamExt},
    socket_client::connect_tcp,
    tokio,
};
use std::{
    net::SocketAddr,
    time::{Duration, Instant},
};

fn valid_address(endpoint: &str, local: bool) -> bool {
    let Ok(SocketAddr::V4(addr)) = endpoint.parse() else {
        return false;
    };
    let ip = addr.ip();
    let [a, b, c, _] = ip.octets();
    addr.port() >= 1024
        && addr.to_string() == endpoint
        && !ip.is_loopback()
        && !ip.is_link_local()
        && !ip.is_documentation()
        && !matches!(
            (a, b, c),
            (0 | 224..=255, _, _)
                | (100, 64..=127, _)
                | (192, 0, 0)
                | (192, 88, 99)
                | (198, 18..=19, _)
        )
        && ip.is_private() == local
}

pub(crate) fn description(relay: &str) -> String {
    let endpoint = crate::check_port(relay, RELAY_PORT);
    let snapshot = directory::current();
    let revision = snapshot
        .revision
        .map(|rev| rev.to_string())
        .unwrap_or_default();
    match snapshot.nodes.iter().find(|n| n.endpoint == endpoint) {
        Some(n) => format!("{}:{} · {}|{endpoint}|{revision}", n.kind, n.name, n.id),
        None => format!("relay|{endpoint}"),
    }
}

fn allowed(n: &Node, shared: bool) -> bool {
    n.kind == "official" || shared && n.online_until.is_some_and(|t| directory::now() < t)
}

pub(crate) const PREFERRED_NODE_OPTION: &str = "mumudesk-relay-node";

fn preferred_node(view: &View, shared: bool) -> Option<Node> {
    let selected = crate::get_local_option(PREFERRED_NODE_OPTION);
    if selected.is_empty() || selected == "auto" {
        return None;
    }
    view.nodes
        .iter()
        .find(|node| node.id == selected && node.kind == "official" && allowed(node, shared))
        .cloned()
}

/// Return the user's selected official directory endpoint, if it is still
/// present in the last verified snapshot. An arbitrary endpoint is never
/// accepted from local settings.
pub(crate) fn selected_endpoint() -> Option<String> {
    let shared = Config::get_option("allow-mumudesk-shared-relay") == "Y";
    preferred_node(&directory::current(), shared).map(|node| node.endpoint)
}

pub(crate) fn bandwidth_mbps(relay: &str) -> Option<u32> {
    let endpoint = crate::check_port(relay, RELAY_PORT);
    directory::current()
        .nodes
        .into_iter()
        .find(|node| node.endpoint == endpoint)
        .map(|node| node.bandwidth_mbps)
        .filter(|value| *value > 0)
}

async fn directory() -> View {
    tokio::task::spawn_blocking(|| directory::load(false))
        .await
        .unwrap_or_else(|e| {
            hbb_common::throttled_log!(
                Duration::from_secs(60),
                warn,
                "Directory worker failed: {e}"
            );
            directory::current()
        })
}

pub(crate) async fn approved(endpoint: &str) -> bool {
    let endpoint = crate::check_port(endpoint, RELAY_PORT);
    let shared = Config::get_option("allow-mumudesk-shared-relay") == "Y";
    directory()
        .await
        .nodes
        .iter()
        .any(|n| n.endpoint == endpoint && allowed(n, shared))
}

fn rank(mut tests: Vec<(Node, Option<Duration>)>) -> Vec<String> {
    let fastest = tests.iter().filter_map(|(_, time)| *time).min();
    if fastest.is_some() {
        tests.retain(|(_, time)| time.is_some());
    }
    tests.sort_by_key(|(n, time)| {
        let near = time
            .zip(fastest)
            .is_some_and(|(t, best)| t <= best + Duration::from_millis(10));
        (
            time.is_none(),
            !near,
            if near { 100 - n.weight } else { 0 },
            *time,
            n.kind != "official",
        )
    });
    tests.into_iter().map(|(n, _)| n.endpoint).collect()
}

pub(crate) async fn ranked() -> Vec<String> {
    let shared = Config::get_option("allow-mumudesk-shared-relay") == "Y";
    let view = directory().await;
    let mut nodes: Vec<_> = view
        .nodes
        .iter()
        .cloned()
        .filter(|n| allowed(n, shared))
        .collect();
    nodes.sort_by_key(|n| (n.kind != "official", std::cmp::Reverse(n.weight)));
    let mut tests = Vec::new();
    let mut pending = stream::iter(nodes)
        .map(|node| async move {
            let started = Instant::now();
            let elapsed = connect_tcp(node.endpoint.as_str(), 1100)
                .await
                .ok()
                .map(|_| started.elapsed());
            (node, elapsed)
        })
        .buffer_unordered(8);
    let deadline = tokio::time::Instant::now() + Duration::from_millis(1200);
    while let Ok(Some(result)) = tokio::time::timeout_at(deadline, pending.next()).await {
        if allowed(&result.0, shared) {
            tests.push(result);
        }
    }
    if view.expires.is_some_and(|t| directory::now() >= t) {
        return Vec::new();
    }
    let mut ranked = rank(tests);
    if let Some(preferred) = preferred_node(&view, shared) {
        let endpoint = preferred.endpoint;
        ranked.retain(|candidate| candidate != &endpoint);
        ranked.insert(0, endpoint);
    }
    ranked
}

pub(crate) async fn inbound(requested: String, initiate: bool) -> hbb_common::ResultType<String> {
    if initiate {
        return ranked()
            .await
            .into_iter()
            .next()
            .ok_or_else(|| hbb_common::anyhow::anyhow!("No approved relay available"));
    }
    hbb_common::anyhow::ensure!(
        approved(&requested).await,
        "Relay not approved for this session"
    );
    Ok(requested)
}

// This is called on the Flutter bridge's background worker. Never bypass a configured
// proxy or probe a contributor before the user has opted in.
#[cfg(all(windows, feature = "flutter"))]
pub(crate) fn report(force: bool) -> String {
    use serde_json::json;
    use std::{net::TcpStream, thread};
    let view = directory::load(force);
    let shared = Config::get_option("allow-mumudesk-shared-relay") == "Y";
    let proxy = Config::is_proxy();
    let mut rows = Vec::new();
    let start = Instant::now();
    for chunk in view.nodes.chunks(8) {
        thread::scope(|scope| {
            let workers: Vec<_> = chunk
                .iter()
                .map(|n| {
                    if proxy || !allowed(n, shared) || start.elapsed() >= Duration::from_secs(6) {
                        return None;
                    }
                    let addr = n.endpoint.parse::<SocketAddr>().ok()?;
                    thread::Builder::new()
                        .spawn_scoped(scope, move || {
                            let since = Instant::now();
                            TcpStream::connect_timeout(&addr, Duration::from_millis(1100))
                                .ok()
                                .map(|_| since.elapsed().as_millis().max(1) as u64)
                        })
                        .ok()
                })
                .collect();
            for (n, worker) in chunk.iter().zip(workers) {
                let result = worker.and_then(|job| job.join().ok());
                rows.push(json!({
                    "id": n.id, "kind": n.kind, "name": n.name, "endpoint": n.endpoint,
                    "region": n.region, "carrier": n.carrier, "bandwidth_mbps": n.bandwidth_mbps,
                    "weight": n.weight, "online_until": n.online_until, "measured": result.is_some(),
                    "latency_ms": result.flatten(), "measured_at": directory::now(),
                }));
            }
        });
    }
    json!({
        "nodes": rows, "source": view.source, "revision": view.revision, "expires_at": view.expires,
        "config_revision": view.config_revision,
        "issue": view.issue, "proxy": proxy, "shared": shared, "checked_at": directory::now()
    })
    .to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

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
            "100.64.0.1:21117",
            "192.0.2.1:21117",
            "224.0.0.1:21117",
            "198.19.1.1:21117",
        ] {
            assert!(!valid_address(address, false));
        }
    }
}
