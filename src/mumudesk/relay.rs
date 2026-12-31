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
    use std::collections::HashSet;

    let fastest = tests.iter().filter_map(|(_, time)| *time).min();
    // Keep nodes whose probe timed out or was refused as fallback candidates.
    // A probe runs from this client and can fail because of its local route,
    // proxy, or firewall even while the relay is serving other clients.  The
    // connection attempt remains the authority for availability.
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
    // A signed directory can temporarily contain the same endpoint under
    // more than one node record. Keep the best result after sorting, while
    // retaining one failed probe as a fallback when no successful record
    // exists for that endpoint.
    let mut seen = HashSet::new();
    tests
        .into_iter()
        .filter_map(|(n, _)| seen.insert(n.endpoint.clone()).then_some(n.endpoint))
        .collect()
}

pub(crate) async fn ranked() -> Vec<String> {
    use std::collections::HashSet;

    let shared = Config::get_option("allow-mumudesk-shared-relay") == "Y";
    let view = directory().await;
    let mut nodes: Vec<_> = view
        .nodes
        .iter()
        .cloned()
        .filter(|n| allowed(n, shared))
        .collect();
    nodes.sort_by_key(|n| (n.kind != "official", std::cmp::Reverse(n.weight)));
    let candidates = nodes.clone();
    let mut tests = Vec::new();
    let mut tested_endpoints = HashSet::new();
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
            tested_endpoints.insert(result.0.endpoint.clone());
            tests.push(result);
        }
    }
    // The aggregate deadline bounds route selection. A slow local path must
    // not erase a signed node from the fallback list just because its probe
    // did not finish before that deadline.
    for node in candidates {
        if !tested_endpoints.contains(&node.endpoint) && allowed(&node, shared) {
            tests.push((node, None));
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
    #[derive(Clone, Copy)]
    struct ProbeResult {
        latency_ms: Option<u64>,
        status: &'static str,
    }
    fn probe(addr: &SocketAddr) -> ProbeResult {
        const ATTEMPTS: usize = 2;
        const ATTEMPT_TIMEOUT: Duration = Duration::from_millis(600);
        let since = Instant::now();
        let mut status = "timeout";
        for _ in 0..ATTEMPTS {
            match TcpStream::connect_timeout(addr, ATTEMPT_TIMEOUT) {
                Ok(_) => {
                    return ProbeResult {
                        latency_ms: Some(since.elapsed().as_millis().max(1) as u64),
                        status: "reachable",
                    };
                }
                Err(error) => {
                    status = match error.kind() {
                        std::io::ErrorKind::TimedOut => "timeout",
                        std::io::ErrorKind::ConnectionRefused => "refused",
                        _ => "error",
                    };
                    // A refused port is a deterministic result. Retrying it
                    // only delays selection of another relay.
                    if status == "refused" {
                        break;
                    }
                }
            }
        }
        ProbeResult {
            latency_ms: None,
            status,
        }
    }
    fn probe_endpoint(endpoint: &str) -> ProbeResult {
        let endpoint = crate::check_port(endpoint, RELAY_PORT);
        match endpoint.parse::<SocketAddr>() {
            Ok(addr) => probe(&addr),
            Err(_) => ProbeResult {
                latency_ms: None,
                status: "invalid-endpoint",
            },
        }
    }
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
                        return thread::Builder::new()
                            .spawn_scoped(scope, move || ProbeResult {
                                latency_ms: None,
                                status: "not-tested",
                            })
                            .ok();
                    }
                    let endpoint = n.endpoint.clone();
                    thread::Builder::new()
                        .spawn_scoped(scope, move || probe_endpoint(&endpoint))
                        .ok()
                })
                .collect();
            for (n, worker) in chunk.iter().zip(workers) {
                let result = worker
                    .and_then(|job| job.join().ok())
                    .unwrap_or(ProbeResult {
                        latency_ms: None,
                        status: "not-tested",
                    });
                rows.push(json!({
                    "id": n.id, "kind": n.kind, "name": n.name, "endpoint": n.endpoint,
                    "region": n.region, "carrier": n.carrier, "bandwidth_mbps": n.bandwidth_mbps,
                    "weight": n.weight, "online_until": n.online_until,
                    "measured": result.latency_ms.is_some(), "latency_ms": result.latency_ms,
                    "probe_status": result.status, "measured_at": directory::now(),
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

    #[test]
    fn relay_rank_keeps_unprobed_nodes_as_fallbacks() {
        let node = |id: &str, endpoint: &str, weight| Node {
            id: id.into(),
            kind: "official".into(),
            name: id.into(),
            endpoint: endpoint.into(),
            public_key: String::new(),
            region: String::new(),
            carrier: String::new(),
            bandwidth_mbps: 1,
            shared: false,
            online_until: None,
            weight,
        };
        let ranked = rank(vec![
            (
                node("online", "1.1.1.1:21117", 100),
                Some(Duration::from_millis(14)),
            ),
            (node("unprobed", "1.1.1.2:21117", 100), None),
        ]);
        assert_eq!(ranked, vec!["1.1.1.1:21117", "1.1.1.2:21117"]);
    }
}
