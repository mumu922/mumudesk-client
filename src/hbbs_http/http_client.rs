use hbb_common::{
    async_recursion::async_recursion,
    bail,
    config::{Config, Socks5Server},
    log::{self, info},
    proxy::{Proxy, ProxyScheme},
    tls::{
        get_cached_tls_accept_invalid_cert, get_cached_tls_type, is_plain, upsert_tls_cache,
        TlsType,
    },
    ResultType,
};
use reqwest::{blocking::Client as SyncClient, Client as AsyncClient};

macro_rules! configure_http_client {
    ($builder:expr, $tls_type:expr, $danger_accept_invalid_cert:expr, $fallback:expr) => {
        configure_http_client!(
            $builder, $tls_type, $danger_accept_invalid_cert, $fallback, Config::get_socks()
        )
    };
    ($builder:expr, $tls_type:expr, $danger_accept_invalid_cert:expr, $fallback:expr, $conf:expr $(, $system_proxy:expr)?) => {{
        // https://github.com/rustdesk/rustdesk/issues/11569
        // https://docs.rs/reqwest/latest/reqwest/struct.ClientBuilder.html#method.no_proxy
        let mut builder = $builder.no_proxy();

        match $tls_type {
            TlsType::Plain => {}
            TlsType::NativeTls => {
                builder = builder.use_native_tls();
                if $danger_accept_invalid_cert {
                    builder = builder.danger_accept_invalid_certs(true);
                }
            }
            TlsType::Rustls => {
                #[cfg(any(target_os = "android", target_os = "ios"))]
                match hbb_common::verifier::client_config($danger_accept_invalid_cert) {
                    Ok(client_config) => {
                        builder = builder.use_preconfigured_tls(client_config);
                    }
                    Err(e) => {
                        hbb_common::log::error!("Failed to get client config: {}", e);
                    }
                }
                #[cfg(not(any(target_os = "android", target_os = "ios")))]
                {
                    builder = builder.use_rustls_tls();
                    if $danger_accept_invalid_cert {
                        builder = builder.danger_accept_invalid_certs(true);
                    }
                }
            }
        }

        let client = if let Some(conf) = $conf {
            let proxy_result = Proxy::from_conf(&conf, None);

            match proxy_result {
                Ok(proxy) => {
                    let proxy_setup = match &proxy.intercept {
                        ProxyScheme::Http { host, .. } => {
                            reqwest::Proxy::all(format!("http://{}", host))
                        }
                        ProxyScheme::Https { host, .. } => {
                            reqwest::Proxy::all(format!("https://{}", host))
                        }
                        ProxyScheme::Socks5 { addr, .. } => {
                            reqwest::Proxy::all(&format!("socks5://{}", addr))
                        }
                    };

                    match proxy_setup {
                        Ok(mut p) => {
                            if let Some(auth) = proxy.intercept.maybe_auth() {
                                if !auth.username().is_empty() && !auth.password().is_empty() {
                                    p = p.basic_auth(auth.username(), auth.password());
                                }
                            }
                            builder = builder.proxy(p);
                            match builder.build() {
                                Ok(client) => client,
                                Err(e) => {
                                    info!("Failed to create a proxied client: {}", e);
                                    $fallback
                                }
                            }
                        }
                        Err(e) => {
                            info!("Failed to set up proxy: {}", e);
                            $fallback
                        }
                    }
                }
                Err(e) => {
                    info!("Failed to configure proxy: {}", e);
                    $fallback
                }
            }
        } else {
            $(
                if let Some(proxy) = $system_proxy {
                    builder = builder.proxy(proxy);
                }
            )?
            match builder.build() {
                Ok(client) => client,
                Err(e) => {
                    info!("Failed to create a client: {}", e);
                    $fallback
                }
            }
        };

        client
    }};
}

pub fn create_http_client(tls_type: TlsType, danger_accept_invalid_cert: bool) -> SyncClient {
    let builder = SyncClient::builder();
    configure_http_client!(builder, tls_type, danger_accept_invalid_cert, SyncClient::new())
}

pub fn create_http_client_async(
    tls_type: TlsType,
    danger_accept_invalid_cert: bool,
) -> AsyncClient {
    let builder = AsyncClient::builder();
    configure_http_client!(builder, tls_type, danger_accept_invalid_cert, AsyncClient::new())
}

pub fn create_mumudesk_directory_client() -> ResultType<SyncClient> {
    let builder = SyncClient::builder()
        .https_only(true)
        .redirect(reqwest::redirect::Policy::none());
    Ok(configure_http_client!(
        builder, TlsType::Rustls, false, bail!("Could not create secure directory client")
    ))
}

#[cfg(all(windows, feature = "flutter"))]
pub(crate) fn create_mumudesk_update_client() -> ResultType<AsyncClient> {
    update_client(Config::get_socks(), read_windows_update_proxy)
}

#[cfg(all(windows, feature = "flutter"))]
fn update_client(
    conf: Option<Socks5Server>,
    system_proxy: impl FnOnce() -> ResultType<Option<reqwest::Proxy>>,
) -> ResultType<AsyncClient> {
    // GitHub release assets redirect to HTTPS storage. Avoid the uncapped
    // synchronous TLS probe so DNS, connect and body reads are cancellable.
    let builder = AsyncClient::builder().https_only(true);
    Ok(configure_http_client!(
        builder,
        TlsType::Rustls,
        false,
        bail!("无法初始化安全更新连接"),
        conf,
        system_proxy()?
    ))
}

#[cfg(all(windows, feature = "flutter"))]
fn read_windows_update_proxy() -> ResultType<Option<reqwest::Proxy>> {
    use std::io::ErrorKind;
    use winreg::{enums::HKEY_CURRENT_USER, RegKey};

    let settings = match RegKey::predef(HKEY_CURRENT_USER)
        .open_subkey(r"Software\Microsoft\Windows\CurrentVersion\Internet Settings")
    {
        Ok(key) => key,
        Err(err) if err.kind() == ErrorKind::NotFound => return Ok(None),
        Err(err) => return Err(err.into()),
    };
    match settings.get_value::<u32, _>("ProxyEnable") {
        Ok(0) => return Ok(None),
        Ok(_) => {}
        Err(err) if err.kind() == ErrorKind::NotFound => return Ok(None),
        Err(err) => return Err(err.into()),
    }
    let server: String = settings.get_value("ProxyServer")?;
    let bypass: String = match settings.get_value("ProxyOverride") {
        Ok(value) => value,
        Err(err) if err.kind() == ErrorKind::NotFound => String::new(),
        Err(err) => return Err(err.into()),
    };
    windows_update_proxy(&server, &bypass)
}

#[cfg(all(windows, feature = "flutter"))]
fn windows_update_proxy(server: &str, bypass: &str) -> ResultType<Option<reqwest::Proxy>> {
    use hbb_common::regex::{escape, RegexSetBuilder};

    // In a per-protocol list, https= selects the destination scheme. The
    // proxy itself is usually a plain HTTP CONNECT endpoint.
    let endpoint = if server.contains('=') {
        let Some(https) = server.split(';').find_map(|item| {
            let (protocol, address) = item.split_once('=')?;
            protocol
                .trim()
                .eq_ignore_ascii_case("https")
                .then(|| address.trim())
        }) else {
            return Ok(None);
        };
        https
    } else {
        server.trim().trim_end_matches(';').trim_end()
    };
    let proxy = if endpoint.contains("://") {
        url::Url::parse(endpoint)?
    } else {
        url::Url::parse(&format!("http://{endpoint}"))?
    };
    if !matches!(proxy.scheme(), "http" | "https") || !proxy.has_host() {
        bail!("Windows 系统代理地址无效");
    }
    let patterns = bypass
        .split(';')
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(|s| {
            if s.eq_ignore_ascii_case("<local>") {
                return r"\A[^.:]+\z".to_owned();
            }
            let pattern = escape(s).replace(r"\*", ".*").replace(r"\?", ".");
            format!(r"\A{pattern}\z")
        });
    let exclusions = RegexSetBuilder::new(patterns)
        .case_insensitive(true)
        .build()?;
    Ok(Some(reqwest::Proxy::custom(move |url| {
        let host = url.host_str()?;
        let port = url.port_or_known_default()?;
        if url.scheme() != "https"
            || exclusions.is_match(host)
            || exclusions.is_match(&format!("{host}:{port}"))
        {
            return None;
        }
        Some(proxy.clone())
    })))
}

#[cfg(all(test, windows, feature = "flutter"))]
mod update_proxy_tests {
    use super::*;
    use hbb_common::tokio::{self, io::AsyncReadExt, net::TcpListener, time::timeout};
    use std::time::Duration;

    // Use the same loopback endpoint for target and proxy. A direct request
    // starts with TLS, while a proxied request starts with CONNECT.
    async fn assert_request(client: &AsyncClient, listener: &TcpListener, expected: &[u8]) {
        let target = listener.local_addr().unwrap();
        let capture = async {
            let (mut stream, _) = listener.accept().await.unwrap();
            let mut data = vec![0; expected.len()];
            stream.read_exact(&mut data).await.unwrap();
            assert_eq!(data, expected);
        };
        tokio::select! {
            result = client.get(format!("https://{target}/")).send() => panic!("{result:?}"),
            result = timeout(Duration::from_secs(5), capture) => result.unwrap(),
        }
    }

    #[tokio::test]
    async fn windows_proxy_tunnels_https_and_rejects_plaintext() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let connect = format!("CONNECT {addr} HTTP/1.1\r\n");
        for server in [addr.to_string(), format!("http=127.0.0.1:1; HTTPS={addr}")] {
            let client = update_client(None, || windows_update_proxy(&server, "<local>")).unwrap();
            assert_request(&client, &listener, connect.as_bytes()).await;
            let err = client
                .get(format!("http://{addr}/"))
                .timeout(Duration::from_secs(3))
                .send()
                .await
                .unwrap_err();
            assert!(err.is_builder());
        }
    }

    #[tokio::test]
    async fn windows_proxy_override_keeps_matching_hosts_direct() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap().to_string();
        let client =
            update_client(None, || windows_update_proxy(&addr, "example.org; 127.*")).unwrap();
        assert_request(&client, &listener, b"\x16\x03").await;
        assert!(windows_update_proxy("http=127.0.0.1:1", "")
            .unwrap()
            .is_none());
    }

    #[tokio::test]
    async fn configured_proxy_takes_precedence_over_windows() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let conf = Socks5Server {
            proxy: format!("http://{addr}"),
            ..Default::default()
        };
        let client = update_client(Some(conf), || panic!("unexpected system lookup")).unwrap();
        let connect = format!("CONNECT {addr} HTTP/1.1\r\n");
        assert_request(&client, &listener, connect.as_bytes()).await;
    }
}

pub fn create_mumudesk_account_client() -> ResultType<AsyncClient> {
    // A 307/308 must not forward the registration password or authentication data.
    let builder = AsyncClient::builder()
        .https_only(true)
        .redirect(reqwest::redirect::Policy::none());
    Ok(configure_http_client!(
        builder, TlsType::Rustls, false, bail!("Could not create secure account client")
    ))
}

pub fn get_url_for_tls<'a>(url: &'a str, proxy_conf: &'a Option<Socks5Server>) -> &'a str {
    if is_plain(url) {
        if let Some(conf) = proxy_conf {
            if conf.proxy.starts_with("https://") {
                return &conf.proxy;
            }
        }
    }
    url
}

pub fn create_http_client_with_url(url: &str) -> SyncClient {
    let proxy_conf = Config::get_socks();
    let tls_url = get_url_for_tls(url, &proxy_conf);
    let tls_type = get_cached_tls_type(tls_url);
    let is_tls_type_cached = tls_type.is_some();
    let tls_type = tls_type.unwrap_or(TlsType::Rustls);
    let tls_danger_accept_invalid_cert = get_cached_tls_accept_invalid_cert(tls_url);
    create_http_client_with_url_(
        url,
        tls_url,
        tls_type,
        is_tls_type_cached,
        tls_danger_accept_invalid_cert,
        tls_danger_accept_invalid_cert,
    )
}

pub fn create_http_client_with_url_strict(url: &str) -> ResultType<SyncClient> {
    let parsed_url = url::Url::parse(url)?;
    if parsed_url.scheme() != "https" {
        bail!("Strict HTTP client requires HTTPS: {}", url);
    }
    let proxy_conf = Config::get_socks();
    let tls_url = get_url_for_tls(url, &proxy_conf);
    let cached_tls_type = get_cached_tls_type(tls_url);
    let cached_danger_accept_invalid_cert = get_cached_tls_accept_invalid_cert(tls_url);
    let can_reuse_cached_probe =
        cached_tls_type.is_some() && cached_danger_accept_invalid_cert == Some(false);
    let tls_type = if can_reuse_cached_probe {
        cached_tls_type.unwrap_or(TlsType::Rustls)
    } else {
        TlsType::Rustls
    };
    Ok(create_http_client_with_url_(
        url,
        tls_url,
        tls_type,
        can_reuse_cached_probe,
        Some(false),
        Some(false),
    ))
}

fn create_http_client_with_url_(
    url: &str,
    tls_url: &str,
    tls_type: TlsType,
    is_tls_type_cached: bool,
    danger_accept_invalid_cert: Option<bool>,
    original_danger_accept_invalid_cert: Option<bool>,
) -> SyncClient {
    let mut client = create_http_client(tls_type, danger_accept_invalid_cert.unwrap_or(false));
    if is_tls_type_cached && original_danger_accept_invalid_cert.is_some() {
        return client;
    }
    if let Err(e) = client.head(url).send() {
        if e.is_request() {
            match (tls_type, is_tls_type_cached, danger_accept_invalid_cert) {
                (TlsType::Rustls, _, None) => {
                    log::warn!(
                        "Failed to connect to server {} with rustls-tls: {:?}, trying accept invalid cert",
                        tls_url,
                        e
                    );
                    client = create_http_client_with_url_(
                        url,
                        tls_url,
                        tls_type,
                        is_tls_type_cached,
                        Some(true),
                        original_danger_accept_invalid_cert,
                    );
                }
                (TlsType::Rustls, false, Some(_)) => {
                    log::warn!(
                        "Failed to connect to server {} with rustls-tls: {:?}, trying native-tls",
                        tls_url,
                        e
                    );
                    client = create_http_client_with_url_(
                        url,
                        tls_url,
                        TlsType::NativeTls,
                        is_tls_type_cached,
                        original_danger_accept_invalid_cert,
                        original_danger_accept_invalid_cert,
                    );
                }
                (TlsType::NativeTls, _, None) => {
                    log::warn!(
                        "Failed to connect to server {} with native-tls: {:?}, trying accept invalid cert",
                        tls_url,
                        e
                    );
                    client = create_http_client_with_url_(
                        url,
                        tls_url,
                        tls_type,
                        is_tls_type_cached,
                        Some(true),
                        original_danger_accept_invalid_cert,
                    );
                }
                _ => {
                    log::error!(
                        "Failed to connect to server {} with {:?}, err: {:?}.",
                        tls_url,
                        tls_type,
                        e
                    );
                }
            }
        } else {
            log::warn!(
                "Failed to connect to server {} with {:?}, err: {}.",
                tls_url,
                tls_type,
                e
            );
        }
    } else {
        log::info!(
            "Successfully connected to server {} with {:?}",
            tls_url,
            tls_type
        );
        upsert_tls_cache(
            tls_url,
            tls_type,
            danger_accept_invalid_cert.unwrap_or(false),
        );
    }
    client
}

pub async fn create_http_client_async_with_url(url: &str) -> AsyncClient {
    let proxy_conf = Config::get_socks();
    let tls_url = get_url_for_tls(url, &proxy_conf);
    let tls_type = get_cached_tls_type(tls_url);
    let is_tls_type_cached = tls_type.is_some();
    let tls_type = tls_type.unwrap_or(TlsType::Rustls);
    let danger_accept_invalid_cert = get_cached_tls_accept_invalid_cert(tls_url);
    create_http_client_async_with_url_(
        url,
        tls_url,
        tls_type,
        is_tls_type_cached,
        danger_accept_invalid_cert,
        danger_accept_invalid_cert,
    )
    .await
}

pub async fn create_http_client_async_with_url_strict(url: &str) -> ResultType<AsyncClient> {
    let parsed_url = url::Url::parse(url)?;
    if parsed_url.scheme() != "https" {
        bail!("Strict HTTP client requires HTTPS: {}", url);
    }
    let proxy_conf = Config::get_socks();
    let tls_url = get_url_for_tls(url, &proxy_conf);
    let cached_tls_type = get_cached_tls_type(tls_url);
    let cached_danger_accept_invalid_cert = get_cached_tls_accept_invalid_cert(tls_url);
    let can_reuse_cached_probe =
        cached_tls_type.is_some() && cached_danger_accept_invalid_cert == Some(false);
    let tls_type = if can_reuse_cached_probe {
        cached_tls_type.unwrap_or(TlsType::Rustls)
    } else {
        TlsType::Rustls
    };
    Ok(create_http_client_async_with_url_(
        url,
        tls_url,
        tls_type,
        can_reuse_cached_probe,
        Some(false),
        Some(false),
    )
    .await)
}

#[async_recursion]
async fn create_http_client_async_with_url_(
    url: &str,
    tls_url: &str,
    tls_type: TlsType,
    is_tls_type_cached: bool,
    danger_accept_invalid_cert: Option<bool>,
    original_danger_accept_invalid_cert: Option<bool>,
) -> AsyncClient {
    let mut client =
        create_http_client_async(tls_type, danger_accept_invalid_cert.unwrap_or(false));
    if is_tls_type_cached && original_danger_accept_invalid_cert.is_some() {
        return client;
    }
    if let Err(e) = client.head(url).send().await {
        match (tls_type, is_tls_type_cached, danger_accept_invalid_cert) {
            (TlsType::Rustls, _, None) => {
                log::warn!(
                    "Failed to connect to server {} with rustls-tls: {:?}, trying accept invalid cert",
                    tls_url,
                    e
                );
                client = create_http_client_async_with_url_(
                    url,
                    tls_url,
                    tls_type,
                    is_tls_type_cached,
                    Some(true),
                    original_danger_accept_invalid_cert,
                )
                .await;
            }
            (TlsType::Rustls, false, Some(_)) => {
                log::warn!(
                    "Failed to connect to server {} with rustls-tls: {:?}, trying native-tls",
                    tls_url,
                    e
                );
                client = create_http_client_async_with_url_(
                    url,
                    tls_url,
                    TlsType::NativeTls,
                    is_tls_type_cached,
                    original_danger_accept_invalid_cert,
                    original_danger_accept_invalid_cert,
                )
                .await;
            }
            (TlsType::NativeTls, _, None) => {
                log::warn!(
                    "Failed to connect to server {} with native-tls: {:?}, trying accept invalid cert",
                    tls_url,
                    e
                );
                client = create_http_client_async_with_url_(
                    url,
                    tls_url,
                    tls_type,
                    is_tls_type_cached,
                    Some(true),
                    original_danger_accept_invalid_cert,
                )
                .await;
            }
            _ => {
                log::error!(
                    "Failed to connect to server {} with {:?}, err: {:?}.",
                    tls_url,
                    tls_type,
                    e
                );
            }
        }
    } else {
        log::info!(
            "Successfully connected to server {} with {:?}",
            tls_url,
            tls_type
        );
        upsert_tls_cache(
            tls_url,
            tls_type,
            danger_accept_invalid_cert.unwrap_or(false),
        );
    }
    client
}
