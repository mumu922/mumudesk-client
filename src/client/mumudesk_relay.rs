use super::{retry_direct_handshake, Client, ConnectionTransport, Interface, KcpStream};
use hbb_common::{
    anyhow::{anyhow, Error},
    bail,
    config::{use_ws, RELAY_PORT},
    log,
    rendezvous_proto::ConnType,
    ResultType, Stream,
};

pub(super) fn failure_reason(err: &Error, forced: bool) -> &'static str {
    if forced {
        "forced-relay"
    } else if err.is::<hbb_common::tokio::time::error::Elapsed>() {
        "timeout"
    } else if let Some(io) = err.downcast_ref::<std::io::Error>() {
        match io.kind() {
            std::io::ErrorKind::ConnectionRefused => "refused",
            std::io::ErrorKind::ConnectionReset => "reset",
            std::io::ErrorKind::TimedOut => "timeout",
            _ => "io",
        }
    } else {
        "no-transport"
    }
}

impl Client {
    // Each alternative must negotiate a fresh UUID with the peer through hbbs.
    // Only transport failures can advance to another relay.
    pub(super) async fn mumudesk_relay(
        peer: &str,
        signed_id: &[u8],
        rendezvous: &str,
        key: &str,
        token: &str,
        kind: ConnType,
        interface: impl Interface,
        failed: Option<(&str, Error)>,
    ) -> ResultType<(
        Stream,
        bool,
        Option<Vec<u8>>,
        Option<KcpStream>,
        ConnectionTransport,
    )> {
        interface.update_direct(Some(false));
        if signed_id.is_empty() {
            bail!("Handshake failed: unverified peer identity");
        }
        let switch_code = interface.get_switch_code();
        let (skip, mut last) = match failed {
            Some((endpoint, err)) => (crate::check_port(endpoint, RELAY_PORT), err),
            None => (String::new(), anyhow!("No relay available")),
        };
        for endpoint in crate::mumudesk::relay::ranked().await {
            if endpoint == skip {
                continue;
            }
            let attempt = Self::request_relay(
                peer,
                endpoint.clone(),
                rendezvous,
                true,
                key,
                token,
                kind,
                &switch_code,
            )
            .await;
            match attempt {
                Ok(mut stream) => {
                    match Self::secure_connection(peer, signed_id.to_vec(), key, &mut stream).await
                    {
                        Ok(identity) => {
                            let transport = if use_ws() { "WebSocket" } else { "Relay" };
                            let selected = ConnectionTransport::selected(transport, false, false, &endpoint);
                            return Ok((stream, false, identity, None, selected));
                        }
                        Err(error) if retry_direct_handshake(&error) => last = error,
                        Err(error) => return Err(error),
                    }
                }
                Err(error)
                    if error.to_string() == "Failed to connect to relay server"
                        || error.to_string() == "Timeout"
                        || retry_direct_handshake(&error) =>
                {
                    last = error
                }
                Err(error) => return Err(error),
            }
            if !switch_code.is_empty() {
                break;
            }
            log::info!(
                "MuMuDesk relay transport failed: {}",
                failure_reason(&last, false)
            );
        }
        bail!("Failed to connect via relay server: {}", last);
    }
}
