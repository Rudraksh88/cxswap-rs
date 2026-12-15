//! One HTTP client for the process: every account's request shares one
//! HTTP/2 connection to chatgpt.com, and names resolve through dns.rs
//! instead of glibc's one-nameserver-at-a-time walk. (codex-auth starts a
//! curl per account, each with its own lookup and TLS handshake.)

use std::sync::OnceLock;
use std::time::Duration;

use reqwest::blocking::Client;

struct FastResolver;

impl reqwest::dns::Resolve for FastResolver {
    fn resolve(&self, name: reqwest::dns::Name) -> reqwest::dns::Resolving {
        let host = name.as_str().to_string();
        Box::pin(async move {
            let addrs = tokio::task::spawn_blocking(move || crate::dns::resolve(&host)).await??;
            Ok(Box::new(addrs.into_iter()) as reqwest::dns::Addrs)
        })
    }
}

pub const USER_AGENT: &str = concat!("cxswap/", env!("CARGO_PKG_VERSION"));

static CLIENT: OnceLock<Client> = OnceLock::new();

fn client() -> &'static Client {
    CLIENT.get_or_init(|| {
        Client::builder()
            .user_agent(USER_AGENT)
            .dns_resolver(std::sync::Arc::new(FastResolver))
            .connect_timeout(Duration::from_secs(5))
            .pool_idle_timeout(Duration::from_secs(30))
            .build()
            .expect("HTTP client")
    })
}

pub struct Reply {
    pub status: u16,
    pub body: Vec<u8>,
}

/// GET with a bearer token. Err is a short transport class:
/// "timeout" or "network".
pub fn get(url: &str, bearer: &str, headers: &[(&str, &str)], timeout_s: f64) -> Result<Reply, String> {
    let mut req = client().get(url).bearer_auth(bearer).timeout(Duration::from_secs_f64(timeout_s));
    for (k, v) in headers {
        req = req.header(*k, *v);
    }
    let classify = |e: reqwest::Error| {
        let text = format!("{e:?}").to_lowercase();
        crate::util::log(format!("GET {url} failed: {e}"));
        if e.is_timeout() || text.contains("timed out") { "timeout".to_string() } else { "network".to_string() }
    };
    let resp = req.send().map_err(classify)?;
    let status = resp.status().as_u16();
    let body = resp.bytes().map_err(classify)?.to_vec();
    Ok(Reply { status, body })
}
