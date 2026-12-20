//! One authenticated gateway invitation, followed by the ordinary Windows
//! identity handshake and connection-manager approval.
use crate::server::{create_tcp_connection, ConnectionMeta, ServerPtr};
use base::message_proto::{message, Message};
use hbb_common::{
    anyhow::{anyhow, bail, ensure},
    bytes_codec::BytesCodec,
    config::{self, Config, CONNECT_TIMEOUT},
    futures::{SinkExt, StreamExt},
    protobuf::Message as _,
    rendezvous_proto::{control_permissions::Permission, ControlPermissions},
    sodiumoxide::crypto::{box_, secretbox},
    tcp::{DynTcpStream, FramedStream, KX_VERSION_LATEST},
    tokio::{
        self,
        io::{self, AsyncRead, AsyncWrite, DuplexStream},
        time::{interval, timeout, Duration},
    },
    tokio_util::codec::Framed,
    webrtc::WebRTCStream,
    ResultType, Stream,
};
use serde::Deserialize;
use serde_json::{json, Value};
use std::{net::SocketAddr, sync::Arc};
use tokio_tungstenite::{
    client_async_tls_with_config,
    tungstenite::{protocol::WebSocketConfig, Message as WsMessage},
    Connector, MaybeTlsStream, WebSocketStream,
};

type Gateway = WebSocketStream<MaybeTlsStream<DynTcpStream>>;
const MAX_SIGNAL: usize = 64 * 1024;
const MAX_RELAY: usize = 16 * 1024 * 1024;

// Construct only from the authenticated account response. In particular the
// address used by admission, whitelist and audit must never come from the SDP.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Invitation {
    pub session_id: String,
    pub peer_id: String,
    pub peer_addr: SocketAddr,
    pub signal_ticket: String,
    #[serde(default)]
    pub relay_ticket: Option<String>,
    #[serde(default)]
    pub direct_only: bool,
}

impl Invitation {
    fn validate(&self, local_id: &str) -> ResultType<()> {
        ensure!(
            !local_id.is_empty() && self.peer_id == local_id,
            "Web invitation target mismatch"
        );
        ensure!(
            !self.session_id.is_empty()
                && self.session_id.len() <= 128
                && self
                    .session_id
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_')),
            "Invalid Web session ID"
        );
        let ip = hbb_common::try_into_v4(self.peer_addr).ip();
        ensure!(
            self.peer_addr.port() != 0
                && !ip.is_unspecified()
                && !ip.is_loopback()
                && !ip.is_multicast()
                && !matches!(ip, std::net::IpAddr::V4(v4) if v4.is_broadcast()),
            "Web controller address not confirmed"
        );
        let valid =
            |t: &str| !t.is_empty() && t.len() <= 4096 && t.bytes().all(|b| b.is_ascii_graphic());
        ensure!(valid(&self.signal_ticket), "Missing Web signal ticket");
        if let Some(ticket) = &self.relay_ticket {
            ensure!(
                valid(ticket) && ticket != &self.signal_ticket,
                "Invalid Web relay ticket"
            );
        }
        Ok(())
    }

    fn check_host(&self) -> ResultType<()> {
        ensure!(
            super::is_windows_client()
                && crate::common::is_server_running()
                && !config::is_outgoing_only()
                && !config::option2bool("stop-service", &Config::get_option("stop-service"))
                && !crate::platform::installing_service(),
            "Web hosting disabled"
        );
        ensure!(
            self.peer_id == Config::get_id_or(String::new()),
            "Web invitation target changed"
        );
        ensure!(
            !matches!(
                super::device_policy::current().as_deref(),
                Some("banned" | "frozen" | "banned-pending" | "frozen-pending")
            ),
            "Web hosting blocked by device policy"
        );
        Ok(())
    }

    fn relay(&self) -> ResultType<&str> {
        ensure!(!self.direct_only, "Web relay not authorized");
        self.relay_ticket
            .as_deref()
            .ok_or_else(|| anyhow!("Missing Web relay ticket"))
    }
}

fn desktop_meta() -> ConnectionMeta {
    // 01 disables a capability. Leave desktop privileges unset to inherit the
    // host's own policy, including any changes made in the approval window.
    let permissions = [
        Permission::terminal,
        Permission::tunnel,
        Permission::camera,
        Permission::recording,
        Permission::remote_modify,
        Permission::usb,
        Permission::remote_printer,
    ]
    .into_iter()
    .fold(0u64, |bits, p| bits | (1u64 << (2 * p as u32)));
    ConnectionMeta {
        control_permissions: Some(ControlPermissions {
            permissions,
            ..Default::default()
        }),
        ..Default::default()
    }
}

async fn read_signal(ws: &mut Gateway, session: &str) -> ResultType<Value> {
    loop {
        match ws.next().await {
            Some(Ok(WsMessage::Text(text))) if text.len() <= MAX_SIGNAL => {
                let mut value: Value =
                    serde_json::from_str(&text).map_err(|_| anyhow!("Invalid Web signal"))?;
                if let Some(id) = value.get("session_id") {
                    ensure!(id == session, "Web signal belongs to a different session");
                }
                if let Some(payload) = value["payload"].as_str() {
                    let payload: Value = serde_json::from_str(payload)
                        .map_err(|_| anyhow!("Invalid Web signal payload"))?;
                    value["payload"] = payload;
                }
                match value["type"].as_str() {
                    Some(
                        "close" | "closed" | "ended" | "rejected" | "revoked" | "disconnect"
                        | "error",
                    )
                    | None => {
                        bail!("Web gateway ended the session")
                    }
                    _ => return Ok(value),
                }
            }
            Some(Ok(WsMessage::Ping(_) | WsMessage::Pong(_))) => continue,
            _ => bail!("Web signaling disconnected"),
        }
    }
}

async fn send_signal(ws: &mut Gateway, seq: u64, kind: &str, payload: Value) -> ResultType<()> {
    let frame = json!({ "type": kind, "seq": seq, "payload": payload });
    ws.send(WsMessage::Text(frame.to_string().into()))
        .await
        .map_err(|_| anyhow!("Could not send Web signal"))
}

async fn open(invite: &Invitation, relay: bool) -> ResultType<(Gateway, SocketAddr)> {
    let (path, payload, limit) = if relay {
        ("relay", json!({"relay_ticket": invite.relay()?}), MAX_RELAY)
    } else {
        (
            "signal",
            json!({"signal_ticket": invite.signal_ticket}),
            MAX_SIGNAL,
        )
    };
    let host = super::API
        .strip_prefix("https://")
        .ok_or_else(|| anyhow!("Secure Web gateway required"))?;
    let url = format!("wss://{host}/api/web/sessions/{}/{path}", invite.session_id);
    let target = format!("{host}:443");
    let tcp = if let Some(proxy) = Config::get_socks() {
        FramedStream::connect(target.as_str(), None, &proxy, CONNECT_TIMEOUT).await
    } else {
        FramedStream::new(target, None, CONNECT_TIMEOUT).await
    }
    .map_err(|_| anyhow!("Web gateway unavailable"))?;
    let local_addr = tcp.local_addr();
    let config = WebSocketConfig::default()
        .max_frame_size(Some(limit))
        .max_message_size(Some(limit));
    let tls = Connector::Rustls(Arc::new(hbb_common::verifier::client_config_safe()?));
    let (mut ws, _) =
        client_async_tls_with_config(url, tcp.0.into_inner(), Some(config), Some(tls))
            .await
            .map_err(|_| anyhow!("Web gateway TLS or upgrade failed"))?;
    send_signal(&mut ws, 1, "open", payload).await?;
    let ready = read_signal(&mut ws, &invite.session_id).await?;
    ensure!(
        ready["type"] == "ready"
            && ready["session_id"] == invite.session_id
            && ready["transport"] == path,
        "Web gateway did not confirm this channel"
    );
    Ok((ws, local_addr))
}

// The peer connection is also cached in hbb_common, so dropping just the
// stream on timeout, cancellation or a failed handshake would leak it.
struct Direct(WebRTCStream);

impl Drop for Direct {
    fn drop(&mut self) {
        self.0.close_detached();
    }
}

fn candidate(payload: &Value) -> ResultType<&str> {
    payload["candidate"]
        .as_str()
        .filter(|s| !s.is_empty() && s.len() <= 4096)
        .ok_or_else(|| anyhow!("Invalid Web ICE candidate"))
}

async fn apply_candidate(stream: &WebRTCStream, ice: &str) {
    if stream.add_remote_ice_candidate(ice).await.is_err() {
        hbb_common::log::trace!("Rejected Web ICE candidate");
    }
}

async fn negotiate(ws: &mut Gateway, invite: &Invitation) -> ResultType<Option<Direct>> {
    let mut pending = Vec::new();
    let offer = loop {
        let msg = read_signal(ws, &invite.session_id).await?;
        match msg["type"].as_str() {
            Some("relay_required" | "relay") => return Ok(None),
            Some("offer") => break msg,
            Some("ice_candidate" | "candidate") => {
                ensure!(pending.len() < 64, "Too many Web ICE candidates");
                pending.push(candidate(&msg["payload"])?.to_owned());
            }
            _ => {}
        }
    };
    let payload = &offer["payload"];
    let sdp = payload["sdp"]
        .as_str()
        .filter(|s| s.starts_with("webrtc://") && s.len() > 9)
        .ok_or_else(|| anyhow!("Missing WebRTC offer"))?;
    let mut seq = 2;
    if Config::is_proxy() {
        invite.relay()?;
        send_signal(ws, seq, "relay_required", json!({})).await?;
        return Ok(None);
    }
    let stream = WebRTCStream::new(sdp, false, CONNECT_TIMEOUT)
        .await
        .map_err(|_| anyhow!("WebRTC answer unavailable"))?;
    // A duplicate offer can return a shared live stream. Never read or close
    // it unless this task claimed the one-shot candidate receiver.
    let mut local = stream
        .take_local_ice_rx()
        .ok_or_else(|| anyhow!("Duplicate WebRTC offer"))?;
    let direct = Direct(stream);
    ensure!(
        payload["session_key"] == direct.0.session_key(),
        "WebRTC offer identity mismatch"
    );
    send_signal(
        ws,
        seq,
        "answer",
        json!({ "sdp": direct.0.local_endpoint() }),
    )
    .await?;
    for ice in pending {
        apply_candidate(&direct.0, &ice).await;
    }
    let mut waiter = direct.0.clone();
    let connected = waiter.wait_connected(CONNECT_TIMEOUT);
    tokio::pin!(connected);
    loop {
        tokio::select! {
            result = &mut connected => {
                if result.is_ok() {
                    ensure!(direct.0.is_relayed().await == Some(false), "WebRTC direct path not confirmed");
                    return Ok(Some(direct));
                }
                invite.relay()?;
                send_signal(ws, seq + 1, "relay_required", json!({})).await?;
                return Ok(None);
            }
            Some(ice) = local.recv() => {
                seq += 1;
                send_signal(ws, seq, "ice_candidate", json!({ "candidate": ice })).await?;
            }
            msg = read_signal(ws, &invite.session_id) => {
                let msg = msg?;
                match msg["type"].as_str() {
                    Some("relay_required" | "relay") => return Ok(None),
                    Some("ice_candidate" | "candidate") => apply_candidate(&direct.0, candidate(&msg["payload"])?).await,
                    _ => {}
                }
            }
        }
    }
}

fn require_relay_handshake(bytes: &[u8]) -> ResultType<()> {
    ensure!(
        bytes.len() <= crate::server::MAX_UNAUTHORIZED_MESSAGE,
        "Web relay handshake too large"
    );
    let msg =
        Message::parse_from_bytes(bytes).map_err(|_| anyhow!("Invalid Web relay handshake"))?;
    ensure!(
        matches!(msg.union, Some(message::Union::PublicKey(pk))
            if pk.kx_version == KX_VERSION_LATEST
                && pk.asymmetric_value.len() == box_::PUBLICKEYBYTES
                && pk.symmetric_value.len() == box_::MACBYTES + secretbox::KEYBYTES),
        "Web relay requires the current encrypted handshake"
    );
    Ok(())
}

// One gateway binary frame is one wire message. Only the in-memory side uses
// RustDesk's length prefix. The native connection owns the keys and approval.
async fn forward<S: AsyncRead + AsyncWrite + Unpin>(
    relay: WebSocketStream<S>,
    pipe: DuplexStream,
) -> ResultType<()> {
    let (mut tx, mut rx) = relay.split();
    let (mut writer, mut reader) = Framed::new(pipe, BytesCodec::new()).split();
    let incoming = async {
        let mut handshake = true;
        while let Some(message) = rx.next().await {
            match message {
                Ok(WsMessage::Binary(bytes)) => {
                    if handshake {
                        require_relay_handshake(&bytes)?;
                        handshake = false;
                    } else {
                        ensure!(
                            bytes.len() >= secretbox::MACBYTES,
                            "Invalid Web relay frame"
                        );
                    }
                    writer.send(bytes).await?;
                }
                Ok(WsMessage::Ping(_) | WsMessage::Pong(_)) => {}
                Ok(WsMessage::Close(_)) => break,
                _ => bail!("Web relay failed or was revoked"),
            }
        }
        Ok(())
    };
    let outgoing = async {
        while let Some(bytes) = reader.next().await {
            tx.send(WsMessage::Binary(bytes?.freeze()))
                .await
                .map_err(|_| anyhow!("Web relay send failed"))?;
        }
        Ok(())
    };
    tokio::select! { r = incoming => r, r = outgoing => r }
}

async fn monitor(ws: &mut Gateway, invite: &Invitation) -> ResultType<()> {
    let mut check = interval(Duration::from_secs(1));
    loop {
        tokio::select! {
            _ = check.tick() => invite.check_host()?,
            msg = read_signal(ws, &invite.session_id) => { msg?; }
        }
    }
}

pub(crate) async fn accept(server: ServerPtr, mut invitation: Invitation) -> ResultType<()> {
    invitation.validate(&Config::get_id_or(String::new()))?;
    invitation.check_host()?;
    let deadline = Duration::from_millis(CONNECT_TIMEOUT);
    let (mut signal, _) = timeout(deadline, open(&invitation, false)).await??;
    invitation.signal_ticket = String::new();
    let direct = timeout(deadline * 2, negotiate(&mut signal, &invitation)).await??;
    invitation.check_host()?;
    let mut bridge = None;
    let stream = if let Some(ref rtc) = direct {
        Stream::WebRTC(rtc.0.clone())
    } else {
        let (relay, local) = timeout(deadline, open(&invitation, true)).await??;
        invitation.check_host()?;
        let (native, wire) = io::duplex(256 * 1024);
        bridge = Some(forward(relay, wire));
        Stream::Tcp(FramedStream::from(native, local))
    };
    invitation.relay_ticket = None;
    let conn = create_tcp_connection(server, stream, invitation.peer_addr, true, desktop_meta());
    tokio::pin!(conn);
    // Never cancel the native session on gateway revocation. Close its
    // transport first and let the CM and video subscribers run their cleanup.
    let result = tokio::select! {
        result = &mut conn => return result,
        result = monitor(&mut signal, &invitation) => result,
        result = async {
            if let Some(pipe) = bridge { pipe.await } else { std::future::pending().await }
        } => result,
    };
    drop(direct);
    conn.await?;
    result
}

#[cfg(test)]
mod tests {
    use super::*;
    use base::message_proto::PublicKey;
    use hbb_common::{
        bytes::BytesMut,
        tcp::{Encrypt, KxTranscript},
    };
    use tokio_tungstenite::tungstenite::protocol::Role;

    #[test]
    fn rejects_misdirected_invites_and_does_not_reuse_tickets() {
        let mut invite = Invitation {
            session_id: "s-123".into(),
            peer_id: "owned".into(),
            peer_addr: "192.0.2.1:443".parse().unwrap(),
            signal_ticket: "signal".into(),
            relay_ticket: Some("relay".into()),
            direct_only: true,
        };
        assert!(invite.validate("owned").is_ok());
        assert!(invite.validate("elsewhere").is_err());
        assert!(invite.relay().is_err());
        invite.direct_only = false;
        assert_eq!(invite.relay().unwrap(), "relay");
        invite.relay_ticket = Some("signal".into());
        assert!(invite.validate("owned").is_err());
        invite.relay_ticket = None;
        assert!(invite.relay().is_err());
        invite.peer_addr = "[::ffff:127.0.0.1]:443".parse().unwrap();
        assert!(invite.validate("owned").is_err());
        invite.peer_addr = "192.0.2.1:443".parse().unwrap();
        invite.session_id = "../other?ticket=invalid".into();
        assert!(invite.validate("owned").is_err());
    }

    #[test]
    fn web_desktop_permissions_never_override_a_local_refusal() {
        let bits = desktop_meta().control_permissions.unwrap().permissions;
        for permission in [
            Permission::keyboard,
            Permission::clipboard,
            Permission::file,
        ] {
            assert_eq!(crate::get_control_permission(bits, permission), None);
        }
        for permission in [
            Permission::terminal,
            Permission::tunnel,
            Permission::recording,
        ] {
            assert_eq!(crate::get_control_permission(bits, permission), Some(false));
        }
    }

    #[tokio::test]
    async fn binary_relay_preserves_native_ciphertext_in_both_directions() {
        let (local, remote) = io::duplex(4096);
        let gateway = WebSocketStream::from_raw_socket(local, Role::Client, None).await;
        let mut browser = WebSocketStream::from_raw_socket(remote, Role::Server, None).await;
        let (native, wire) = io::duplex(4096);
        let mut host = FramedStream::from(native, "192.0.2.1:443".parse().unwrap());
        let exercise = async {
            let (pk, sk) = box_::gen_keypair();
            let (client_pk, sealed, secret) = crate::common::create_symmetric_key_msg(pk.0);
            let mut msg = Message::new();
            msg.set_public_key(PublicKey {
                asymmetric_value: client_pk.clone(),
                symmetric_value: sealed.clone(),
                ..Default::default()
            });
            assert!(require_relay_handshake(&msg.write_to_bytes().unwrap()).is_err());
            msg.mut_public_key().kx_version = KX_VERSION_LATEST;
            let request = msg.write_to_bytes().unwrap();
            browser
                .send(WsMessage::Binary(request.clone().into()))
                .await
                .unwrap();
            assert_eq!(&host.next().await.unwrap().unwrap()[..], &request);
            let t = KxTranscript {
                initiator_pk: &client_pk,
                responder_pk: &pk.0,
                advertised: KX_VERSION_LATEST,
                picked: KX_VERSION_LATEST,
            };
            host.set_key_split(
                Encrypt::decode(&sealed, &client_pk, &sk).unwrap(),
                false,
                &t,
            )
            .unwrap();
            let mut client = Encrypt::new_split(secret, true, &t).unwrap();
            browser
                .send(WsMessage::Binary(client.enc(b"input").into()))
                .await
                .unwrap();
            assert_eq!(&host.next().await.unwrap().unwrap()[..], b"input");
            host.send_raw(b"frame".to_vec()).await.unwrap();
            let payload = browser.next().await.unwrap().unwrap().into_data();
            let mut decrypted = BytesMut::from(payload.as_ref());
            client.dec(&mut decrypted).unwrap();
            assert_eq!(&decrypted[..], b"frame");
            browser.close(None).await.unwrap();
        };
        let (result, ()) = timeout(Duration::from_secs(3), async {
            tokio::join!(forward(gateway, wire), exercise)
        })
        .await
        .unwrap();
        result.unwrap();
    }
}
