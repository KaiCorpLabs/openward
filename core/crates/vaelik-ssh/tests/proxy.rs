//! The proxy client against small proxies started here, in front of an
//! echo server.

use data_encoding::BASE64;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};
use vaelik_ssh::Error;
use vaelik_ssh::proxy::{self, Proxy, ProxyKind};

/// A server that sends back what it gets; its port.
async fn echo() -> u16 {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port = listener.local_addr().unwrap().port();
    tokio::spawn(async move {
        while let Ok((mut s, _)) = listener.accept().await {
            tokio::spawn(async move {
                let (mut r, mut w) = s.split();
                let _ = tokio::io::copy(&mut r, &mut w).await;
            });
        }
    });
    port
}

/// An HTTP proxy that understands CONNECT; with `login`, it wants it.
async fn http_proxy(login: Option<&'static str>) -> u16 {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port = listener.local_addr().unwrap().port();
    tokio::spawn(async move {
        while let Ok((mut s, _)) = listener.accept().await {
            tokio::spawn(async move {
                let mut head = Vec::new();
                while !head.ends_with(b"\r\n\r\n") {
                    head.push(s.read_u8().await.unwrap());
                }
                let head = String::from_utf8(head).unwrap();
                let target = head.split_whitespace().nth(1).unwrap().to_owned();
                if let Some(login) = login {
                    let want = format!(
                        "Proxy-Authorization: Basic {}",
                        BASE64.encode(login.as_bytes())
                    );
                    if !head.contains(&want) {
                        let _ = s
                            .write_all(b"HTTP/1.1 407 Proxy Authentication Required\r\n\r\n")
                            .await;
                        return;
                    }
                }
                let Ok(mut up) = TcpStream::connect(target).await else {
                    let _ = s.write_all(b"HTTP/1.1 502 Bad Gateway\r\n\r\n").await;
                    return;
                };
                s.write_all(b"HTTP/1.1 200 Connection established\r\n\r\n")
                    .await
                    .unwrap();
                let _ = tokio::io::copy_bidirectional(&mut s, &mut up).await;
            });
        }
    });
    port
}

/// A SOCKS5 proxy (CONNECT by name or IPv4); with `login`, user/password only.
async fn socks_proxy(login: Option<(&'static str, &'static str)>) -> u16 {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port = listener.local_addr().unwrap().port();
    tokio::spawn(async move {
        while let Ok((mut s, _)) = listener.accept().await {
            tokio::spawn(async move {
                let mut head = [0u8; 2];
                s.read_exact(&mut head).await.unwrap();
                let mut methods = vec![0u8; usize::from(head[1])];
                s.read_exact(&mut methods).await.unwrap();
                match login {
                    None => s.write_all(&[5, 0]).await.unwrap(),
                    Some(_) if !methods.contains(&2) => {
                        s.write_all(&[5, 0xFF]).await.unwrap();
                        return;
                    }
                    Some((user, pass)) => {
                        s.write_all(&[5, 2]).await.unwrap();
                        let mut v = [0u8; 2];
                        s.read_exact(&mut v).await.unwrap();
                        let mut u = vec![0u8; usize::from(v[1])];
                        s.read_exact(&mut u).await.unwrap();
                        let plen = s.read_u8().await.unwrap();
                        let mut p = vec![0u8; usize::from(plen)];
                        s.read_exact(&mut p).await.unwrap();
                        let ok = u == user.as_bytes() && p == pass.as_bytes();
                        s.write_all(&[1, if ok { 0 } else { 1 }]).await.unwrap();
                        if !ok {
                            return;
                        }
                    }
                }
                let mut req = [0u8; 4];
                s.read_exact(&mut req).await.unwrap();
                let host = match req[3] {
                    1 => {
                        let mut a = [0u8; 4];
                        s.read_exact(&mut a).await.unwrap();
                        std::net::Ipv4Addr::from(a).to_string()
                    }
                    3 => {
                        let n = s.read_u8().await.unwrap();
                        let mut name = vec![0u8; usize::from(n)];
                        s.read_exact(&mut name).await.unwrap();
                        String::from_utf8(name).unwrap()
                    }
                    _ => return,
                };
                let port = s.read_u16().await.unwrap();
                let host = if host == "echo.test" {
                    "127.0.0.1".to_owned()
                } else {
                    host
                };
                match TcpStream::connect((host.as_str(), port)).await {
                    Ok(mut up) => {
                        s.write_all(&[5, 0, 0, 1, 0, 0, 0, 0, 0, 0]).await.unwrap();
                        let _ = tokio::io::copy_bidirectional(&mut s, &mut up).await;
                    }
                    Err(_) => s.write_all(&[5, 5, 0, 1, 0, 0, 0, 0, 0, 0]).await.unwrap(),
                }
            });
        }
    });
    port
}

fn proxy(kind: ProxyKind, port: u16, user: Option<&str>, password: Option<&str>) -> Proxy {
    Proxy {
        kind,
        host: "127.0.0.1".into(),
        port,
        user: user.map(str::to_owned),
        password: password.map(|p| p.to_owned().into()),
    }
}

async fn round_trip(mut s: TcpStream) {
    s.write_all(b"hola").await.unwrap();
    let mut got = [0u8; 4];
    s.read_exact(&mut got).await.unwrap();
    assert_eq!(&got, b"hola");
}

fn auth_required(e: &Error) -> bool {
    matches!(e, Error::ProxyAuthRequired)
}

#[tokio::test]
async fn http_connect_with_and_without_a_password() {
    let target = echo().await;
    let open = http_proxy(None).await;
    let p = proxy(ProxyKind::Http, open, None, None);
    round_trip(proxy::connect(&p, "127.0.0.1", target).await.unwrap()).await;

    let guarded = http_proxy(Some("ana:secreto")).await;
    let none = proxy(ProxyKind::Http, guarded, Some("ana"), None);
    assert!(auth_required(
        &proxy::connect(&none, "127.0.0.1", target)
            .await
            .unwrap_err()
    ));
    let wrong = proxy(ProxyKind::Http, guarded, Some("ana"), Some("no"));
    assert!(auth_required(
        &proxy::connect(&wrong, "127.0.0.1", target)
            .await
            .unwrap_err()
    ));
    let right = proxy(ProxyKind::Http, guarded, Some("ana"), Some("secreto"));
    round_trip(proxy::connect(&right, "127.0.0.1", target).await.unwrap()).await;

    // A target the proxy cannot reach says so.
    let err = proxy::connect(&p, "127.0.0.1", 1).await.unwrap_err();
    assert!(err.to_string().contains("502"), "{}", err.full());
}

/// CX-124: an address that would add to the request does not get as far as the
/// proxy.
#[tokio::test]
async fn an_address_with_spaces_or_line_breaks_is_not_sent() {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port = listener.local_addr().unwrap().port();
    for kind in [ProxyKind::Http, ProxyKind::Socks5] {
        let p = proxy(kind, port, Some("ana"), Some("secreto"));
        for host in [
            "",
            "db internal",
            "db\r\nX-Other: yes",
            "db\nx",
            "db\0",
            "db\u{a0}x",
        ] {
            let err = proxy::connect(&p, host, 22).await.unwrap_err();
            let said = err.full();
            assert!(err.to_string().contains("address"), "{host:?}: {said}");
        }
    }
    let came = tokio::time::timeout(std::time::Duration::ZERO, listener.accept()).await;
    assert!(came.is_err(), "nothing reached the proxy");
}

#[tokio::test]
async fn socks5_by_name_and_with_a_password() {
    let target = echo().await;
    let open = socks_proxy(None).await;
    let p = proxy(ProxyKind::Socks5, open, None, None);
    // The name goes to the proxy, which resolves it.
    round_trip(proxy::connect(&p, "echo.test", target).await.unwrap()).await;
    round_trip(proxy::connect(&p, "127.0.0.1", target).await.unwrap()).await;

    let guarded = socks_proxy(Some(("ana", "secreto"))).await;
    let none = proxy(ProxyKind::Socks5, guarded, None, None);
    assert!(auth_required(
        &proxy::connect(&none, "echo.test", target)
            .await
            .unwrap_err()
    ));
    let wrong = proxy(ProxyKind::Socks5, guarded, Some("ana"), Some("no"));
    assert!(auth_required(
        &proxy::connect(&wrong, "echo.test", target)
            .await
            .unwrap_err()
    ));
    let right = proxy(ProxyKind::Socks5, guarded, Some("ana"), Some("secreto"));
    round_trip(proxy::connect(&right, "echo.test", target).await.unwrap()).await;

    let err = proxy::connect(&p, "127.0.0.1", 1).await.unwrap_err();
    let said = err.full();
    assert!(err.to_string().contains("connection refused"), "{said}");
}

/// A proxy that answers `script` to whatever it hears, then hangs up.
async fn scripted_proxy(script: &'static [u8]) -> u16 {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port = listener.local_addr().unwrap().port();
    tokio::spawn(async move {
        while let Ok((mut s, _)) = listener.accept().await {
            tokio::spawn(async move {
                let _ = s.write_all(script).await;
                let _ = s.shutdown().await;
                let _ = tokio::io::copy(&mut s, &mut tokio::io::sink()).await;
            });
        }
    });
    port
}

/// A SOCKS5 proxy that says something else, or stops halfway, is an
/// error with its address, not a hang or a panic.
#[tokio::test]
async fn malformed_socks5_replies_fail() {
    let cases: &[(&[u8], &str)] = &[
        (b"", "early eof"),
        (&[4, 0], "not SOCKS5"),
        (&[5, 0, 5, 9, 0, 1, 0, 0, 0, 0, 0, 0], "general failure"),
        (&[5, 0, 5, 0, 0, 9, 0, 0], "bad reply"),
        (&[5, 0, 5, 0, 0, 1, 127, 0], "early eof"),
        (&[5, 0, 5, 0, 0, 3, 200, b'a'], "early eof"),
    ];
    for (script, said) in cases {
        let p = proxy(ProxyKind::Socks5, scripted_proxy(script).await, None, None);
        let err = proxy::connect(&p, "echo.test", 22).await.unwrap_err();
        let full = err.full();
        assert!(full.contains(said), "{script:?}: {full}");
    }
    // A way to authenticate we did not offer, or user/password without one.
    for script in [&[5u8, 0x80][..], &[5, 2]] {
        let p = proxy(ProxyKind::Socks5, scripted_proxy(script).await, None, None);
        assert!(auth_required(
            &proxy::connect(&p, "echo.test", 22).await.unwrap_err()
        ));
    }
}

/// Logged or shown in an error, a proxy says who and where, never its
/// password.
#[test]
fn a_proxy_never_prints_its_password() {
    let p = proxy(ProxyKind::Http, 3128, Some("ana"), Some("s3cret"));
    let shown = format!("{p:?}");
    assert!(
        shown.contains("ana") && !shown.contains("s3cret"),
        "{shown}"
    );
}
