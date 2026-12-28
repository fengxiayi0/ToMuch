//! Douyin web QR login and the persisted session material used by writes.
//!
//! The passport endpoints expect a browser-shaped page session: ttwid and
//! CSRF cookies, the P-256 ticket-guard public key, a dtrait header, passport
//! sign/qs and the login-host a_bogus. Everything here is built from those
//! protocol fields; no browser, Node process or Python runtime is required.

use std::collections::HashMap;
use std::sync::{Mutex as StdMutex, OnceLock};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use aes::cipher::{BlockEncryptMut, KeyIvInit};
use base64::{engine::general_purpose::STANDARD, engine::general_purpose::URL_SAFE, Engine as _};
use md5::compute as md5_digest;
use reqwest::header::{HeaderMap, SET_COOKIE};
use reqwest::redirect::Policy;
use reqwest::{Client, Method};
use ring::digest;
use ring::hmac;
use ring::rand::{SecureRandom, SystemRandom};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use tokio::sync::Mutex as AsyncMutex;
use url::Url;
use uuid::Uuid;

use crate::douyin_sign;
use crate::douyin_ticket::{
    parse_server_public_key, parse_ticket_guard_server_data, sign_ticket_request,
    ticket_guard_version, DouyinKey, DtraitMaterial, TicketGuardServerData,
};

const UA: &str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/155.0.0.0 Safari/537.36";
const HOME_URL: &str = "https://www.douyin.com";
const LOGIN_URL: &str = "https://login.douyin.com";
const PASSPORT_APP_KEY: &str = "163e7ce78d58971a41f5b969996d85c2";
const SEC_CH_UA: &str = "\"Google Chrome\";v=\"155\", \"Chromium\";v=\"155\", \"Not(A:Brand\";v=\"24\"";
const SEC_CH_UA_PLATFORM: &str = "\"Windows\"";
const GET_QR_PATH: &str = "/passport/web/get_qrcode/";
const CHECK_QR_PATH: &str = "/passport/web/check_qrconnect/";
const CHALLENGE_PATH: &str = "/passport/web/challenge/";
const GUIDING_PATH: &str = "/passport/general/login_guiding_strategy/";
const SEC_TS_PATH: &str = "/passport/user_info/get_sec_ts/";
const SERVER_CERT_PATH: &str = "/passport/ticket_guard/get_client_cert/";
const SEND_SMS_PATH: &str = "/passport/web/send_code/";
const SMS_LOGIN_PATH: &str = "/passport/web/sms_login/";
const MFA_SEND_PATH: &str = "/passport/web/send_code/";
const MFA_VERIFY_PATH: &str = "/passport/web/validate_code/";
const CHALLENGE_BODY: &str = include_str!("douyin_challenge_body.txt");

const BROWSER_PARAMS: [(&str, &str); 28] = [
    ("device_platform", "webapp"),
    ("aid", "6383"),
    ("channel", "channel_pc_web"),
    ("update_version_code", "170400"),
    ("pc_client_type", "1"),
    ("pc_libra_divert", "Windows"),
    ("support_h265", "1"),
    ("support_dash", "1"),
    ("cpu_core_num", "20"),
    ("version_code", "170400"),
    ("version_name", "17.4.0"),
    ("cookie_enabled", "true"),
    ("screen_width", "2560"),
    ("screen_height", "1440"),
    ("browser_language", "zh-CN"),
    ("browser_platform", "Win32"),
    ("browser_name", "Chrome"),
    ("browser_version", "155.0.0.0"),
    ("browser_online", "true"),
    ("engine_name", "Blink"),
    ("engine_version", "155.0.0.0"),
    ("os_name", "Windows"),
    ("os_version", "10"),
    ("device_memory", "32"),
    ("platform", "PC"),
    ("downlink", "10"),
    ("effective_type", "4g"),
    ("round_trip_time", "0"),
];


const BROWSER_COOKIE_ORDER: &[&str] = &[
    "bd_ticket_guard_client_web_domain",
    "n_mh",
    "has_biz_token",
    "__security_server_data_status",
    "_bd_ticket_crypt_doamin",
    "SEARCH_RESULT_LIST_TYPE",
    "live_use_vvc",
    "store-region",
    "store-region-src",
    "d_ticket",
    "is_staff_user",
    "enter_pc_once",
    "hevc_supported",
    "passport_csrf_token",
    "passport_csrf_token_default",
    "UIFID",
    "uid_tt",
    "uid_tt_ss",
    "sid_tt",
    "sessionid",
    "sessionid_ss",
    "bd_ticket_guard_ts_sign_id",
    "__security_mc_1_s_sdk_crypt_sdk",
    "__security_mc_1_s_sdk_cert_key",
    "__security_mc_1_s_sdk_sign_data_key_web_protect",
    "is_dbsc",
    "is_support_rtm_web_ts",
    "stream_recommend_feed_params",
    "home_can_add_dy_2_desktop",
    "strategyABtestKey",
    "publish_badge_show_info",
    "is_dash_user",
    "sid_guard",
    "session_tlb_tag",
    "sid_ucp_v1",
    "ssid_ucp_v1",
    "IsDouyinActive",
    "x-web-secsdk-uid",
    "ttwid",
    "csrf_session_id",
    "s_v_web_id",
    "odin_tt",
    "x_tt_token",
    "fpk1",
    "fpk2",
];

const CHALLENGE_COOKIE_ORDER: &[&str] = &[
    "enter_pc_once",
    "UIFID_TEMP",
    "odin_tt",
    "is_support_rtm_web_ts",
    "hevc_supported",
    "IsDouyinActive",
    "home_can_add_dy_2_desktop",
    "stream_recommend_feed_params",
    "strategyABtestKey",
    "is_dash_user",
    "passport_csrf_token",
    "passport_csrf_token_default",
    "ttwid",
    "biz_trace_id",
    "__security_mc_1_s_sdk_crypt_sdk",
    "bd_ticket_guard_regenerate_keys_time",
    "bd_ticket_guard_client_data",
    "bd_ticket_guard_client_web_domain",
];

const QR_COOKIE_ORDER: &[&str] = &[
    "enter_pc_once",
    "UIFID_TEMP",
    "odin_tt",
    "is_support_rtm_web_ts",
    "hevc_supported",
    "IsDouyinActive",
    "home_can_add_dy_2_desktop",
    "stream_recommend_feed_params",
    "strategyABtestKey",
    "is_dash_user",
    "passport_csrf_token",
    "passport_csrf_token_default",
    "ttwid",
    "biz_trace_id",
    "__security_mc_1_s_sdk_crypt_sdk",
    "bd_ticket_guard_regenerate_keys_time",
    "bd_ticket_guard_client_data",
    "bd_ticket_guard_client_web_domain",
    "bd_ticket_guard_client_data_v2",
    "sdk_source_info",
    "bit_env",
    "gulu_source_res",
    "passport_auth_mix_state",
];

const TTWID_COOKIE_ORDER: &[&str] = &[
    "enter_pc_once",
    "UIFID_TEMP",
    "odin_tt",
    "is_support_rtm_web_ts",
    "hevc_supported",
    "IsDouyinActive",
    "home_can_add_dy_2_desktop",
    "stream_recommend_feed_params",
    "strategyABtestKey",
    "ttwid",
    "is_dash_user",
    "biz_trace_id",
    "passport_csrf_token",
    "passport_csrf_token_default",
];

const WWW_TTWID_COOKIE_ORDER: &[&str] = &[
    "__ac_nonce",
    "__ac_signature",
    "ttwid",
    "enter_pc_once",
    "UIFID_TEMP",
    "x-web-secsdk-uid",
    "s_v_web_id",
    "odin_tt",
    "douyin.com",
    "device_web_cpu_core",
    "device_web_memory_size",
    "architecture",
    "is_support_rtm_web_ts",
    "hevc_supported",
    "IsDouyinActive",
    "home_can_add_dy_2_desktop",
    "dy_swidth",
    "dy_sheight",
    "stream_recommend_feed_params",
    "strategyABtestKey",
];

const WWW_GUIDING_COOKIE_ORDER: &[&str] = &[
    "__ac_nonce",
    "__ac_signature",
    "enter_pc_once",
    "UIFID_TEMP",
    "x-web-secsdk-uid",
    "s_v_web_id",
    "odin_tt",
    "douyin.com",
    "device_web_cpu_core",
    "device_web_memory_size",
    "architecture",
    "is_support_rtm_web_ts",
    "hevc_supported",
    "IsDouyinActive",
    "home_can_add_dy_2_desktop",
    "dy_swidth",
    "dy_sheight",
    "stream_recommend_feed_params",
    "strategyABtestKey",
    "ttwid",
    "is_dash_user",
    "biz_trace_id",
];

const WWW_BOOTSTRAP_COOKIE_ORDER: &[&str] = &[
    "__ac_nonce",
    "__ac_signature",
    "enter_pc_once",
    "UIFID_TEMP",
    "x-web-secsdk-uid",
    "s_v_web_id",
    "odin_tt",
    "douyin.com",
    "device_web_cpu_core",
    "device_web_memory_size",
    "architecture",
    "is_support_rtm_web_ts",
    "hevc_supported",
    "IsDouyinActive",
    "home_can_add_dy_2_desktop",
    "dy_swidth",
    "dy_sheight",
    "stream_recommend_feed_params",
    "strategyABtestKey",
    "ttwid",
    "is_dash_user",
    "biz_trace_id",
    "passport_csrf_token",
    "passport_csrf_token_default",
];

const TICKET_GUARD_COOKIE_ORDER: &[&str] = &[
    "__ac_nonce",
    "__ac_signature",
    "enter_pc_once",
    "UIFID_TEMP",
    "x-web-secsdk-uid",
    "s_v_web_id",
    "odin_tt",
    "douyin.com",
    "device_web_cpu_core",
    "device_web_memory_size",
    "architecture",
    "is_support_rtm_web_ts",
    "hevc_supported",
    "IsDouyinActive",
    "home_can_add_dy_2_desktop",
    "dy_swidth",
    "dy_sheight",
    "stream_recommend_feed_params",
    "strategyABtestKey",
    "is_dash_user",
    "passport_csrf_token",
    "passport_csrf_token_default",
    "fpk1",
    "fpk2",
    "ttwid",
    "biz_trace_id",
    "__security_mc_1_s_sdk_crypt_sdk",
    "bd_ticket_guard_regenerate_keys_time",
];

const SMS_COOKIE_ORDER: &[&str] = &[
    "enter_pc_once",
    "UIFID_TEMP",
    "odin_tt",
    "is_support_rtm_web_ts",
    "hevc_supported",
    "IsDouyinActive",
    "home_can_add_dy_2_desktop",
    "stream_recommend_feed_params",
    "strategyABtestKey",
    "is_dash_user",
    "passport_csrf_token",
    "passport_csrf_token_default",
    "ttwid",
    "biz_trace_id",
    "__security_mc_1_s_sdk_crypt_sdk",
    "bd_ticket_guard_regenerate_keys_time",
    "bd_ticket_guard_client_data",
    "bd_ticket_guard_client_web_domain",
    "bd_ticket_guard_client_data_v2",
    "sdk_source_info",
    "bit_env",
    "gulu_source_res",
    "passport_auth_mix_state",
];

const SMS_LOGIN_COOKIE_ORDER: &[&str] = &[
    "enter_pc_once",
    "UIFID_TEMP",
    "odin_tt",
    "is_support_rtm_web_ts",
    "hevc_supported",
    "IsDouyinActive",
    "home_can_add_dy_2_desktop",
    "stream_recommend_feed_params",
    "strategyABtestKey",
    "is_dash_user",
    "passport_csrf_token",
    "passport_csrf_token_default",
    "ttwid",
    "biz_trace_id",
    "__security_mc_1_s_sdk_crypt_sdk",
    "bd_ticket_guard_regenerate_keys_time",
    "bd_ticket_guard_client_data",
    "bd_ticket_guard_client_web_domain",
    "bd_ticket_guard_client_data_v2",
    "sdk_source_info",
    "bit_env",
    "gulu_source_res",
    "passport_auth_mix_state",
];

#[derive(Clone, Copy)]
enum CookieScope {
    Challenge,
    Qr,
    Sms,
    SmsLogin,
    Ttwid,
    WwwTtwid,
    WwwGuiding,
    WwwBootstrap,
    TicketGuard,
    All,
}

#[derive(Clone, Default)]
struct Cookies {
    order: Vec<String>,
    values: HashMap<String, String>,
}

impl Cookies {
    fn from_header(value: &str) -> Self {
        let mut cookies = Self::default();
        for part in value.split(';') {
            let Some((name, value)) = part.trim().split_once('=') else {
                continue;
            };
            let name = name.trim();
            if !name.is_empty() {
                cookies.set(name, value.trim());
            }
        }
        cookies
    }

    fn get(&self, name: &str) -> Option<&str> {
        self.values.get(name).map(String::as_str)
    }

    fn set(&mut self, name: &str, value: &str) {
        if value.is_empty() {
            self.remove(name);
            return;
        }
        if !self.values.contains_key(name) {
            self.order.push(name.to_string());
        }
        self.values.insert(name.to_string(), value.to_string());
    }

    fn remove(&mut self, name: &str) {
        self.values.remove(name);
        self.order.retain(|item| item != name);
    }

    fn header_all(&self) -> String {
        self.order
            .iter()
            .filter_map(|name| {
                self.values
                    .get(name)
                    .map(|value| format!("{name}={value}"))
            })
            .collect::<Vec<_>>()
            .join("; ")
    }

    fn header_browser(&self) -> String {
        let mut out = Vec::new();
        for name in BROWSER_COOKIE_ORDER {
            if let Some(value) = self.values.get(*name) {
                out.push(format!("{name}={value}"));
            }
        }
        for name in &self.order {
            if !BROWSER_COOKIE_ORDER.contains(&name.as_str()) {
                if let Some(value) = self.values.get(name) {
                    out.push(format!("{name}={value}"));
                }
            }
        }
        out.join("; ")
    }

    fn header_for(&self, scope: CookieScope) -> String {
        let names: &[&str] = match scope {
            CookieScope::Challenge => CHALLENGE_COOKIE_ORDER,
            CookieScope::Qr => QR_COOKIE_ORDER,
            CookieScope::Sms => SMS_COOKIE_ORDER,
            CookieScope::SmsLogin => SMS_LOGIN_COOKIE_ORDER,
            CookieScope::Ttwid => TTWID_COOKIE_ORDER,
            CookieScope::WwwTtwid => WWW_TTWID_COOKIE_ORDER,
            CookieScope::WwwGuiding => WWW_GUIDING_COOKIE_ORDER,
            CookieScope::WwwBootstrap => WWW_BOOTSTRAP_COOKIE_ORDER,
            CookieScope::TicketGuard => TICKET_GUARD_COOKIE_ORDER,
            CookieScope::All => {
                return self.header_all();
            }
        };
        names
            .iter()
            .filter_map(|name| {
                self.values
                    .get(*name)
                    .map(|value| format!("{name}={value}"))
            })
            .collect::<Vec<_>>()
            .join("; ")
    }

    fn apply_headers(&mut self, headers: &HeaderMap) {
        for value in headers.get_all(SET_COOKIE) {
            let Ok(raw) = value.to_str() else {
                continue;
            };
            let pair = raw.split(';').next().unwrap_or_default().trim();
            let Some((name, value)) = pair.split_once('=') else {
                continue;
            };
            let name = name.trim();
            if name.is_empty() {
                continue;
            }
            let value = value.trim();
            if value.is_empty() {
                self.remove(name);
            } else {
                self.set(name, value);
            }
        }
    }
}

#[derive(Clone)]
struct Reply {
    status: u16,
    headers: HeaderMap,
    body: String,
}

static FLOW: OnceLock<AsyncMutex<Option<LoginFlow>>> = OnceLock::new();
static SMS_FLOW: OnceLock<AsyncMutex<Option<LoginFlow>>> = OnceLock::new();
static SESSION: OnceLock<StdMutex<Option<DouyinSession>>> = OnceLock::new();

fn flow_cell() -> &'static AsyncMutex<Option<LoginFlow>> {
    FLOW.get_or_init(|| AsyncMutex::new(None))
}

fn sms_flow_cell() -> &'static AsyncMutex<Option<LoginFlow>> {
    SMS_FLOW.get_or_init(|| AsyncMutex::new(None))
}

fn session_cell() -> &'static StdMutex<Option<DouyinSession>> {
    SESSION.get_or_init(|| StdMutex::new(None))
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|duration| duration.as_millis() as u64)
        .unwrap_or(0)
}

fn now_secs() -> u64 {
    now_ms() / 1000
}

fn http_client() -> Result<Client, String> {
    static CLIENT: OnceLock<Client> = OnceLock::new();
    if let Some(client) = CLIENT.get() {
        return Ok(client.clone());
    }
    let client = Client::builder()
        .redirect(Policy::none())
        .timeout(Duration::from_secs(25))
        .build()
        .map_err(|error| format!("douyin http client: {error}"))?;
    let _ = CLIENT.set(client.clone());
    Ok(client)
}

fn encode_component(value: &str) -> String {
    let mut out = String::new();
    for byte in value.bytes() {
        if byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'.' | b'_' | b'~') {
            out.push(byte as char);
        } else {
            out.push_str(&format!("%{byte:02X}"));
        }
    }
    out
}

fn encode_form_pairs(pairs: &[(String, String)]) -> String {
    pairs
        .iter()
        .map(|(key, value)| {
            format!(
                "{}={}",
                url::form_urlencoded::byte_serialize(key.as_bytes()).collect::<String>(),
                url::form_urlencoded::byte_serialize(value.as_bytes()).collect::<String>()
            )
        })
        .collect::<Vec<_>>()
        .join("&")
}

fn form_url(base: &str, pairs: &[(String, String)]) -> String {
    let query = encode_form_pairs(pairs);
    if query.is_empty() {
        base.to_string()
    } else {
        format!("{base}?{query}")
    }
}

fn parse_form_pairs(body: &str) -> Vec<(String, String)> {
    url::form_urlencoded::parse(body.as_bytes())
        .map(|(key, value)| (key.into_owned(), value.into_owned()))
        .collect()
}

fn random_hex(bytes: usize) -> String {
    let rng = SystemRandom::new();
    let mut out = vec![0u8; bytes];
    let _ = rng.fill(&mut out);
    hex::encode(out)
}

fn random_digits(count: usize) -> String {
    let rng = SystemRandom::new();
    let mut out = String::with_capacity(count);
    let mut bytes = [0u8; 1];
    while out.len() < count {
        let _ = rng.fill(&mut bytes);
        out.push(char::from(b'0' + (bytes[0] % 10)));
    }
    out
}

fn random_alphabet(count: usize, alphabet: &[u8]) -> String {
    let rng = SystemRandom::new();
    let mut out = String::with_capacity(count);
    let mut bytes = [0u8; 1];
    while out.len() < count {
        let _ = rng.fill(&mut bytes);
        if !alphabet.is_empty() {
            out.push(alphabet[bytes[0] as usize % alphabet.len()] as char);
        }
    }
    out
}

fn ms_token() -> String {
    random_alphabet(
        107,
        b"ABCDEFGHIGKLMNOPQRSTUVWXYZabcdefghigklmnopqrstuvwxyz0123456789=",
    )
}

fn base36(mut value: u64) -> String {
    const DIGITS: &[u8] = b"0123456789abcdefghijklmnopqrstuvwxyz";
    let mut out = String::new();
    while value > 0 {
        out.insert(0, DIGITS[(value % 36) as usize] as char);
        value /= 36;
    }
    if out.is_empty() {
        "0".to_string()
    } else {
        out
    }
}

fn verify_fp() -> String {
    const CHARS: &[u8] = b"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";
    let ts = base36(now_ms());
    let g1 = random_alphabet(8, CHARS);
    let g2 = random_alphabet(4, CHARS);
    let g3 = format!("4{}", random_alphabet(3, CHARS));
    let g4 = format!(
        "{}{}",
        b"89ab"[(now_ms() as usize) % 4] as char,
        random_alphabet(3, CHARS)
    );
    let g5 = random_alphabet(12, CHARS);
    format!("verify_{ts}_{g1}_{g2}_{g3}_{g4}_{g5}")
}

fn browser_t_pair() -> (String, String) {
    let suffix = random_digits(9);
    (
        format!("{}{}", random_digits(4), suffix),
        format!("{}{}", random_digits(4), suffix),
    )
}

fn sha256_hex(value: &str) -> String {
    hex::encode(digest::digest(&digest::SHA256, value.as_bytes()).as_ref())
}

fn passport_encrypt(value: &str) -> String {
    value
        .as_bytes()
        .iter()
        .map(|byte| format!("{:x}", byte ^ 5))
        .collect()
}

fn utc_noon_seconds() -> u64 {
    now_secs() / 86_400 * 86_400 + 43_200
}

fn aid_signature(path: &str) -> String {
    let timestamp = utc_noon_seconds().to_string();
    let salt = hmac::Key::new(hmac::HMAC_SHA256, timestamp.as_bytes());
    let extracted = hmac::sign(&salt, PASSPORT_APP_KEY.as_bytes());
    let key = hmac::Key::new(hmac::HMAC_SHA256, extracted.as_ref());
    let expanded = hmac::sign(&key, &[1u8]);
    let key = hmac::Key::new(hmac::HMAC_SHA256, expanded.as_ref());
    let message = format!("aid=6383&path={path}&ts={timestamp}");
    hex::encode(hmac::sign(&key, message.as_bytes()).as_ref())
}

fn push(pairs: &mut Vec<(String, String)>, key: &str, value: impl Into<String>) {
    pairs.push((key.to_string(), value.into()));
}

fn passport_sign(pairs: &[(String, String)], body: &[(String, String)]) -> (String, String) {
    let mut signable: Vec<&(String, String)> = pairs
        .iter()
        .filter(|(key, _)| !matches!(key.as_str(), "sign" | "qs" | "msToken" | "a_bogus"))
        .collect();
    signable.sort_by(|a, b| a.0.cmp(&b.0));
    signable.truncate(10);
    let keys = signable
        .iter()
        .map(|(key, _)| key.clone())
        .collect::<Vec<_>>();
    let query_text = signable
        .iter()
        .map(|(key, value)| format!("{key}={value}"))
        .collect::<Vec<_>>()
        .join("&");
    let mut sorted_body = body.to_vec();
    sorted_body.sort_by(|a, b| a.0.cmp(&b.0));
    let body_text = sorted_body
        .iter()
        .map(|(key, value)| format!("{key}={value}"))
        .collect::<Vec<_>>()
        .join("&");
    let preimage = format!("{query_text}&{body_text}&app_key={PASSPORT_APP_KEY}");
    (sha256_hex(&preimage), passport_encrypt(&keys.join(",")))
}

#[derive(Clone)]
struct LoginFlow {
    key: DouyinKey,
    cookies: Cookies,
    dtrait: DtraitMaterial,
    ms_token: String,
    verify_portrait: String,
    biz_trace_id: String,
    s_v_web_id: String,
    browser_t_query: String,
    browser_t_cookie: String,
    account_sdk_source_info: String,
    token: Option<String>,
    qr_url: Option<String>,
    sec_ts: Option<String>,
    server_cert: Option<String>,
    ticket: String,
    ts_sign: String,
    client_cert: String,
    challenge_sent: bool,
}

#[derive(Clone, Serialize, Deserialize)]
struct DouyinSession {
    schema: u32,
    cookie: String,
    key: DouyinKey,
    ticket: String,
    ts_sign: String,
    client_cert: String,
    #[serde(default)]
    server_cert: Option<String>,
    #[serde(default)]
    sec_ts: Option<String>,
    #[serde(default)]
    ms_token: Option<String>,
    #[serde(default)]
    webid: Option<String>,
    #[serde(default)]
    user_uid: Option<String>,
    #[serde(default)]
    created_at: u64,
}

impl DouyinSession {
    fn has_session_cookie(&self) -> bool {
        cookie_value(&self.cookie, "sessionid").is_some()
            || cookie_value(&self.cookie, "sessionid_ss").is_some()
    }
}

fn cookie_value(cookie: &str, name: &str) -> Option<String> {
    cookie.split(';').find_map(|part| {
        let (key, value) = part.trim().split_once('=')?;
        (key == name && !value.is_empty()).then(|| value.to_string())
    })
}

fn ticket_guard_ready(ticket: &str, ts_sign: &str, server_cert: Option<&str>) -> bool {
    !ticket.is_empty()
        && !ts_sign.is_empty()
        && server_cert.is_some_and(|value| !value.is_empty())
}

fn status_json(session: Option<&DouyinSession>) -> Value {
    match session {
        None => json!({
            "loggedIn": false,
            "hasSession": false,
            "hasTicketGuard": false,
            "hasServerCert": false,
        }),
        Some(session) => json!({
            "loggedIn": session.has_session_cookie(),
            "hasSession": session.has_session_cookie(),
            "hasTicketGuard": ticket_guard_ready(
                &session.ticket,
                &session.ts_sign,
                session.server_cert.as_deref(),
            ),
            "hasServerCert": session.server_cert.as_deref().is_some_and(|v| !v.is_empty()),
            "cookieCount": session.cookie.split(';').filter(|v| !v.trim().is_empty()).count(),
        }),
    }
}

fn status_value() -> Value {
    let guard = session_cell().lock().ok();
    match guard.as_ref().and_then(|guard| guard.as_ref()) {
        Some(session) => status_json(Some(session)),
        None => status_json(None),
    }
}

fn mode_platform_browser_json(flow: &LoginFlow) -> String {
    let info = json!({
        "hardwareConcurrency": 20,
        "webdriver": false,
        "chromedriver": false,
        "shelldriver": false,
        "plugins": 5,
        "innerHeight": 1215,
        "innerWidth": 2560,
        "outerHeight": 1392,
        "outerWidth": 2560,
        "webgl": {
            "vendor": "Google Inc. (NVIDIA)",
            "renderer": "ANGLE (NVIDIA, NVIDIA GeForce RTX 5060 Ti (0x00002D04) Direct3D11 vs_5_0 ps_5_0, D3D11)"
        },
        "automation": {
            "s": "00000000", "c": "0000", "p": "0000000",
            "s1": "00000000", "c1": "0000", "p1": "0"
        },
        "performance": {
            "timeOrigin": ((now_ms().saturating_sub(30_000)) as f64 * 10.0).round() / 10.0,
            "usedJSHeapSize": 472537551,
            "navigationTiming": {
                "decodedBodySize": 968454,
                "entryType": "navigation",
                "initiatorType": "navigation",
                "name": "https://www.douyin.com/?recommend=1",
                "renderBlockingStatus": "non-blocking",
                "serverTiming": "cdn-cache,edge,origin,inner,tt_agw",
                "guleStart": 610.8999999761581,
                "guleDuration": "none"
            }
        },
        "browser": {
            "t": flow.browser_t_query.clone(),
            "bit_protocol": "false",
            "bit_helper": false
        }
    });
    passport_encrypt(&info.to_string())
}

fn browser_probe_cookie(flow: &LoginFlow) -> String {
    let value = format!(
        "{{\"automa_ele\":\"false\",\"bit_helper\":\"false\",\"chrome_extension_script\":\"[]\",\"console_lied\":\"false\",\"global_variables\":\"[]\",\"swt_alt\":\"false\",\"zn_cap\":\"false\",\"hok_noti\":\"false\",\"inj_zfb\":\"false\",\"t\":\"{}\",\"bit_protocol\":\"false\"}}",
        flow.browser_t_cookie
    );
    passport_encrypt(&value)
}

fn seed_cookies(flow: &mut LoginFlow) -> Result<(), String> {
    flow.cookies
        .set("bd_ticket_guard_client_data", &flow.key.client_data_cookie()?);
    flow.cookies.set("bd_ticket_guard_client_web_domain", "2");
    flow.cookies.set("s_v_web_id", &flow.s_v_web_id);
    flow.cookies.set("__security_server_data_status", "1");
    flow.cookies.set(
        "__security_mc_1_s_sdk_cert_key",
        &random_hex(9),
    );
    flow.cookies.set(
        "__security_mc_1_s_sdk_sign_data_key_web_protect",
        &random_hex(9),
    );
    flow.cookies.set("_bd_ticket_crypt_doamin", "2");
    flow.cookies.set("csrf_session_id", &random_hex(16));
    flow.cookies.set("SEARCH_RESULT_LIST_TYPE", "\"single\"");
    flow.cookies.set("live_use_vvc", "\"false\"");
    flow.cookies.set("publish_badge_show_info", "0,0,0,0");
    flow.cookies.set("enter_pc_once", "1");
    flow.cookies.set("is_support_rtm_web_ts", "1");
    flow.cookies.set("hevc_supported", "true");
    flow.cookies.set("IsDouyinActive", "true");
    flow.cookies.set("is_dash_user", "1");
    flow.cookies.set("my_rd", "2");
    flow.cookies.set("home_can_add_dy_2_desktop", "%220%22");
    flow.cookies.set("strategyABtestKey", &encode_component(&format!("\"{:.3}\"", now_ms() as f64 / 1000.0)));
    flow.cookies.set("dy_swidth", "2560");
    flow.cookies.set("dy_sheight", "1440");
    flow.cookies.set("device_web_cpu_core", "20");
    flow.cookies.set("device_web_memory_size", "32");
    flow.cookies.set("architecture", "amd64");
    flow.cookies.set("x-web-secsdk-uid", &Uuid::new_v4().to_string());
    flow.cookies.set("fpk2", &hex::encode(md5_digest(UA.as_bytes()).0));
    flow.cookies.set("biz_trace_id", &flow.biz_trace_id);
    let feed_params = json!({
        "cookie_enabled": true,
        "screen_width": 2560,
        "screen_height": 1440,
        "browser_online": true,
        "cpu_core_num": 20,
        "device_memory": 32,
        "downlink": 10,
        "effective_type": "4g",
        "round_trip_time": 0
    });
    let outer = serde_json::to_string(&feed_params.to_string()).unwrap_or_default();
    flow.cookies.set("stream_recommend_feed_params", &encode_component(&outer));
    flow.cookies.set(
        "__security_mc_1_s_sdk_crypt_sdk",
        &format!(
            "{}-{}-{}",
            random_hex(4),
            random_hex(2),
            random_hex(2)
        ),
    );
    flow.cookies.set("passport_auth_mix_state", &random_alphabet(48, b"1234567890qwertyuiopasdfghjklzxcvbnm"));
    flow.cookies.set("gulu_source_res", &STANDARD.encode(format!("{{\"p_in\":\"{}\"}}", random_hex(32))));
    flow.cookies.set("sdk_source_info", &browser_probe_cookie(flow));
    Ok(())
}

impl LoginFlow {
    fn new() -> Result<Self, String> {
        let key = DouyinKey::generate()?;
        let (browser_t_query, browser_t_cookie) = browser_t_pair();
        let mut flow = Self {
            key,
            cookies: Cookies::default(),
            dtrait: DtraitMaterial::new()?,
            ms_token: ms_token(),
            verify_portrait: format!("{}.login", Uuid::new_v4()),
            biz_trace_id: random_hex(4),
            s_v_web_id: verify_fp(),
            browser_t_query,
            browser_t_cookie,
            account_sdk_source_info: String::new(),
            token: None,
            qr_url: None,
            sec_ts: None,
            server_cert: None,
            ticket: String::new(),
            ts_sign: String::new(),
            client_cert: String::new(),
            challenge_sent: false,
        };
        seed_cookies(&mut flow)?;
        flow.account_sdk_source_info = mode_platform_browser_json(&flow);
        Ok(flow)
    }

    fn cookie_header(&self, scope: CookieScope) -> String {
        self.cookies.header_for(scope)
    }

    fn update_from_headers(&mut self, headers: &HeaderMap) {
        if let Some(sec_ts) = headers
            .get("bd-ticket-guard-sec-ts")
            .and_then(|value| value.to_str().ok())
            .filter(|value| !value.is_empty())
        {
            self.sec_ts = Some(sec_ts.to_string());
        }
        let header_data = headers
            .get("bd-ticket-guard-server-data")
            .and_then(|value| value.to_str().ok())
            .map(str::to_string)
            .or_else(|| self.cookies.get("bd_ticket_guard_server_data").map(str::to_string));
        if let Some(raw) = header_data {
            if let Some(data) = parse_ticket_guard_server_data(&raw) {
                self.apply_ticket_server_data(data);
            }
        }
        self.refresh_client_data_v2();
    }

    fn apply_ticket_server_data(&mut self, data: TicketGuardServerData) {
        if !data.ticket.is_empty() {
            self.ticket = data.ticket;
        }
        if !data.ts_sign.is_empty() {
            self.ts_sign = data.ts_sign;
        }
        if !data.client_cert.is_empty() {
            self.client_cert = data.client_cert;
        }
    }

    fn refresh_client_data_v2(&mut self) {
        if let (Some(sec_ts), Some(server_cert)) =
            (self.sec_ts.as_deref(), self.server_cert.as_deref())
        {
            if let Ok(cookie) = self
                .key
                .client_data_v2_cookie(sec_ts, server_cert, &self.ts_sign)
            {
                self.cookies.set("bd_ticket_guard_client_data_v2", &cookie);
            }
        }
    }
}

async fn send(
    flow: &mut LoginFlow,
    method: Method,
    url: &str,
    headers: Vec<(String, String)>,
    body: Option<String>,
) -> Result<Reply, String> {
    let client = http_client()?;
    let mut request = client.request(method, url);
    for (key, value) in headers {
        request = request.header(key, value);
    }
    if let Some(body) = &body {
        request = request.body(body.clone());
    }
    let response = request
        .send()
        .await
        .map_err(|error| format!("douyin request failed: {error}"))?;
    let status = response.status().as_u16();
    let response_headers = response.headers().clone();
    let body = response
        .text()
        .await
        .map_err(|error| format!("douyin response read failed: {error}"))?;
    flow.cookies.apply_headers(&response_headers);
    flow.update_from_headers(&response_headers);
    Ok(Reply {
        status,
        headers: response_headers,
        body,
    })
}

fn json_body(reply: &Reply) -> Value {
    serde_json::from_str(&reply.body).unwrap_or_else(|_| json!({ "raw": reply.body }))
}

fn message_of(value: &Value) -> String {
    value
        .get("message")
        .and_then(|message| message.as_str())
        .unwrap_or_default()
        .to_string()
}

fn passport_headers(
    flow: &LoginFlow,
    path: &str,
    form: bool,
    scope: CookieScope,
) -> Vec<(String, String)> {
    let csrf = flow
        .cookies
        .get("passport_csrf_token")
        .or_else(|| flow.cookies.get("passport_csrf_token_default"))
        .unwrap_or("")
        .to_string();
    let mut headers = vec![
        ("web-sdk-version".to_string(), "1".to_string()),
        ("sec-ch-ua-platform".to_string(), SEC_CH_UA_PLATFORM.to_string()),
        ("referer".to_string(), format!("{HOME_URL}/")),
        ("sec-ch-ua".to_string(), SEC_CH_UA.to_string()),
        ("x-tt-passport-aid-sign".to_string(), aid_signature(path)),
        ("sec-ch-ua-mobile".to_string(), "?0".to_string()),
        ("x-tt-passport-csrf-token".to_string(), csrf),
        ("x-tt-passport-trace-id".to_string(), flow.biz_trace_id.clone()),
        ("user-agent".to_string(), UA.to_string()),
        ("accept".to_string(), "application/json, text/javascript".to_string()),
        ("x-tt-passport-verify-portrait".to_string(), flow.verify_portrait.clone()),
        ("accept-language".to_string(), "zh-CN,zh;q=0.9".to_string()),
        ("origin".to_string(), HOME_URL.to_string()),
        ("priority".to_string(), "u=1, i".to_string()),
        ("sec-fetch-dest".to_string(), "empty".to_string()),
        ("sec-fetch-mode".to_string(), "cors".to_string()),
        ("sec-fetch-site".to_string(), "same-site".to_string()),
        ("cookie".to_string(), flow.cookie_header(scope)),
    ];
    if form {
        headers.push((
            "content-type".to_string(),
            "application/x-www-form-urlencoded".to_string(),
        ));
    }
    if let Ok(dtrait) = flow.dtrait.header(path, now_secs()) {
        headers.push(("x-tt-session-dtrait".to_string(), dtrait));
    }
    headers
}

fn web_headers(
    flow: &LoginFlow,
    path: &str,
    referer: &str,
    scope: CookieScope,
    form: bool,
) -> Vec<(String, String)> {
    let mut headers = vec![
        ("referer".to_string(), referer.to_string()),
        ("user-agent".to_string(), UA.to_string()),
        ("accept".to_string(), "application/json, text/plain, */*".to_string()),
        ("accept-language".to_string(), "zh-CN,zh;q=0.9".to_string()),
        ("origin".to_string(), HOME_URL.to_string()),
        ("priority".to_string(), "u=1, i".to_string()),
        ("sec-fetch-dest".to_string(), "empty".to_string()),
        ("sec-fetch-mode".to_string(), "cors".to_string()),
        ("sec-fetch-site".to_string(), "same-origin".to_string()),
        ("cookie".to_string(), flow.cookie_header(scope)),
    ];
    if form {
        headers.push((
            "content-type".to_string(),
            "application/x-www-form-urlencoded".to_string(),
        ));
    }
    if path != SEC_TS_PATH {
        if let Ok(dtrait) = flow.dtrait.header(path, now_secs()) {
            headers.push(("x-tt-session-dtrait".to_string(), dtrait));
        }
    }
    headers
}

#[derive(Clone, Copy)]
enum AbogusHost {
    Login,
    Www,
}

fn passport_query(
    flow: &LoginFlow,
    extra: &[(String, String)],
    body: &[(String, String)],
    device_fp: bool,
    use_p_ui: bool,
    use_request_host: bool,
    host: AbogusHost,
) -> Result<Vec<(String, String)>, String> {
    let mut pairs = Vec::new();
    push(&mut pairs, "passport_jssdk_version", "3.4.9");
    push(&mut pairs, "passport_jssdk_type", "normal");
    push(&mut pairs, "is_from_ttaccountsdk", "1");
    push(&mut pairs, "aid", "6383");
    push(&mut pairs, "language", "zh");
    push(&mut pairs, "account_app_language", "zh-CN");
    push(&mut pairs, "ts", utc_noon_seconds().to_string());
    for (key, value) in extra {
        pairs.push((key.clone(), value.clone()));
    }
    if use_p_ui {
        push(&mut pairs, "p_ui", "2.4.10");
    }
    if device_fp {
        push(&mut pairs, "p_ca", "4.0.26");
        push(&mut pairs, "p_ca_real", "1.0.0.938");
        push(&mut pairs, "fp", flow.s_v_web_id.clone());
        push(&mut pairs, "verifyFp", flow.s_v_web_id.clone());
    }
    push(&mut pairs, "account_sdk_source", "web");
    push(&mut pairs, "account_sdk_source_info", flow.account_sdk_source_info.clone());
    push(&mut pairs, "p_js_v", "3.4.9");
    push(&mut pairs, "p_js_t", "pro");
    push(&mut pairs, "p_zt", "3.3.30");
    push(&mut pairs, "p_ver", "1.1.4-beta.5");
    push(&mut pairs, "p_ver_real", "0");
    if use_request_host {
        push(&mut pairs, "request_host", encode_component(HOME_URL));
    }
    push(&mut pairs, "p_bd", "1.0.1.19-fix.01");
    push(&mut pairs, "p_ts", now_ms().to_string());
    push(&mut pairs, "p_no", random_hex(32));
    push(&mut pairs, "biz_trace_id", flow.biz_trace_id.clone());
    push(&mut pairs, "device_platform", "web_app");
    let (sign, qs) = passport_sign(&pairs, body);
    push(&mut pairs, "sign", sign);
    push(&mut pairs, "qs", qs);
    push(&mut pairs, "msToken", flow.ms_token.clone());
    let query = encode_form_pairs(&pairs);
    let body_text = encode_form_pairs(body);
    let signature = match host {
        AbogusHost::Login => douyin_sign::a_bogus_login(&query, &body_text, UA),
        AbogusHost::Www => douyin_sign::a_bogus_main(&query, &body_text, UA),
    };
    push(&mut pairs, "a_bogus", signature);
    Ok(pairs)
}

async fn fetch_homepage(flow: &mut LoginFlow) -> Result<(), String> {
    let headers = vec![
        ("upgrade-insecure-requests".to_string(), "1".to_string()),
        ("user-agent".to_string(), UA.to_string()),
        ("sec-ch-ua".to_string(), SEC_CH_UA.to_string()),
        ("sec-ch-ua-mobile".to_string(), "?0".to_string()),
        ("sec-ch-ua-platform".to_string(), SEC_CH_UA_PLATFORM.to_string()),
        ("accept".to_string(), "text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8,application/signed-exchange;v=b3;q=0.7".to_string()),
        ("accept-language".to_string(), "zh-CN,zh;q=0.9".to_string()),
        ("referer".to_string(), format!("{HOME_URL}/?recommend=1")),
        ("priority".to_string(), "u=0, i".to_string()),
        ("sec-fetch-dest".to_string(), "document".to_string()),
        ("sec-fetch-mode".to_string(), "navigate".to_string()),
        ("sec-fetch-site".to_string(), "none".to_string()),
        ("sec-fetch-user".to_string(), "?1".to_string()),
        ("cookie".to_string(), flow.cookie_header(CookieScope::All)),
    ];
    let reply = send(
        flow,
        Method::GET,
        &format!("{HOME_URL}/?recommend=1"),
        headers,
        None,
    )
    .await?;
    if reply.status >= 400 {
        return Err(format!("douyin homepage http {}", reply.status));
    }
    Ok(())
}

async fn register_ttwid(flow: &mut LoginFlow) -> Result<(), String> {
    let body = json!({
        "region": "cn",
        "aid": 1768,
        "needFid": false,
        "service": "www.douyin.com",
        "migrate_info": { "ticket": "", "source": "node" },
        "cbUrlProtocol": "https",
        "union": true
    })
    .to_string();
    let headers = vec![
        ("content-type".to_string(), "application/json".to_string()),
        ("user-agent".to_string(), UA.to_string()),
    ];
    let reply = send(
        flow,
        Method::POST,
        "https://ttwid.bytedance.com/ttwid/union/register/",
        headers,
        Some(body),
    )
    .await?;
    if reply.status >= 400 {
        return Err(format!("ttwid register http {}", reply.status));
    }
    Ok(())
}

async fn check_ttwid_www(flow: &mut LoginFlow) -> Result<(), String> {
    let body = json!({"aid": 6383, "service": "www.douyin.com"}).to_string();
    let headers = vec![
        ("referer".to_string(), format!("{HOME_URL}/jingxuan")),
        ("user-agent".to_string(), UA.to_string()),
        ("accept".to_string(), "application/json, text/plain, */*".to_string()),
        ("x-secsdk-csrf-token".to_string(), "DOWNGRADE".to_string()),
        ("content-type".to_string(), "application/json".to_string()),
        ("accept-language".to_string(), "zh-CN,zh;q=0.9".to_string()),
        ("origin".to_string(), HOME_URL.to_string()),
        ("priority".to_string(), "u=1, i".to_string()),
        ("sec-fetch-dest".to_string(), "empty".to_string()),
        ("sec-fetch-mode".to_string(), "cors".to_string()),
        ("sec-fetch-site".to_string(), "same-origin".to_string()),
        ("cookie".to_string(), flow.cookie_header(CookieScope::WwwTtwid)),
    ];
    let reply = send(
        flow,
        Method::POST,
        &format!("{HOME_URL}/ttwid/check/"),
        headers,
        Some(body),
    )
    .await?;
    if reply.status >= 400 {
        return Err(format!("www ttwid check http {}", reply.status));
    }
    Ok(())
}

async fn check_ttwid_login(flow: &mut LoginFlow) -> Result<(), String> {
    let body = json!({"aid": 6383, "service": "www.douyin.com"}).to_string();
    let headers = vec![
        ("referer".to_string(), format!("{HOME_URL}/")),
        ("user-agent".to_string(), UA.to_string()),
        ("accept".to_string(), "application/json, text/plain, */*".to_string()),
        ("content-type".to_string(), "application/json".to_string()),
        ("accept-language".to_string(), "zh-CN,zh;q=0.9".to_string()),
        ("origin".to_string(), HOME_URL.to_string()),
        ("priority".to_string(), "u=1, i".to_string()),
        ("sec-fetch-dest".to_string(), "empty".to_string()),
        ("sec-fetch-mode".to_string(), "cors".to_string()),
        ("sec-fetch-site".to_string(), "same-site".to_string()),
        ("cookie".to_string(), flow.cookie_header(CookieScope::Ttwid)),
    ];
    let reply = send(
        flow,
        Method::POST,
        &format!("{LOGIN_URL}/ttwid/check/"),
        headers,
        Some(body),
    )
    .await?;
    if reply.status >= 400 {
        return Err(format!("login ttwid check http {}", reply.status));
    }
    Ok(())
}

async fn login_guiding_strategy(flow: &mut LoginFlow) -> Result<(), String> {
    let pairs = passport_query(
        flow,
        &[],
        &[],
        false,
        false,
        true,
        AbogusHost::Www,
    )?;
    let url = form_url(&format!("{HOME_URL}{GUIDING_PATH}"), &pairs);
    let csrf = flow
        .cookies
        .get("passport_csrf_token")
        .or_else(|| flow.cookies.get("passport_csrf_token_default"))
        .unwrap_or("")
        .to_string();
    let headers = vec![
        ("x-tt-passport-csrf-token".to_string(), csrf),
        ("referer".to_string(), format!("{HOME_URL}/jingxuan")),
        ("user-agent".to_string(), UA.to_string()),
        ("accept".to_string(), "application/json, text/javascript".to_string()),
        ("x-tt-passport-aid-sign".to_string(), aid_signature(GUIDING_PATH)),
        ("x-tt-passport-trace-id".to_string(), flow.biz_trace_id.clone()),
        ("accept-language".to_string(), "zh-CN,zh;q=0.9".to_string()),
        ("origin".to_string(), HOME_URL.to_string()),
        ("priority".to_string(), "u=1, i".to_string()),
        ("sec-fetch-dest".to_string(), "empty".to_string()),
        ("sec-fetch-mode".to_string(), "cors".to_string()),
        ("sec-fetch-site".to_string(), "same-origin".to_string()),
        ("cookie".to_string(), flow.cookie_header(CookieScope::WwwGuiding)),
    ];
    let reply = send(flow, Method::GET, &url, headers, None).await?;
    let value = json_body(&reply);
    if reply.status >= 400 {
        return Err(format!("login guiding http {}", reply.status));
    }
    if value.get("message").and_then(Value::as_str) != Some("success") {
        return Err(format!("login guiding: {}", message_of(&value)));
    }
    Ok(())
}

async fn get_sec_ts(flow: &mut LoginFlow) -> Result<(), String> {
    let mut pairs = vec![
        ("aid".to_string(), "6383".to_string()),
        ("is_from_ttaccountsdk".to_string(), "1".to_string()),
        ("msToken".to_string(), flow.ms_token.clone()),
    ];
    let query = encode_form_pairs(&pairs);
    let ab = douyin_sign::a_bogus_main(&query, "", UA);
    pairs.push(("a_bogus".to_string(), ab));
    let url = form_url(&format!("{HOME_URL}{SEC_TS_PATH}"), &pairs);
    let headers = vec![
        ("referer".to_string(), format!("{HOME_URL}/user/self")),
        ("user-agent".to_string(), UA.to_string()),
        ("accept".to_string(), "application/json".to_string()),
        ("x-secsdk-csrf-token".to_string(), "DOWNGRADE".to_string()),
        ("content-type".to_string(), "application/x-www-form-urlencoded".to_string()),
        ("accept-language".to_string(), "zh-CN,zh;q=0.9".to_string()),
        ("origin".to_string(), HOME_URL.to_string()),
        ("priority".to_string(), "u=1, i".to_string()),
        ("sec-fetch-dest".to_string(), "empty".to_string()),
        ("sec-fetch-mode".to_string(), "cors".to_string()),
        ("sec-fetch-site".to_string(), "same-origin".to_string()),
        ("cookie".to_string(), flow.cookie_header(CookieScope::WwwBootstrap)),
    ];
    let reply = send(
        flow,
        Method::POST,
        &url,
        headers,
        Some("aid=6383&is_from_ttaccountsdk=1".to_string()),
    )
    .await?;
    if reply.status >= 400 {
        return Err(format!("get_sec_ts http {}", reply.status));
    }
    Ok(())
}

fn build_bit_env(passportiv: &str) -> Result<String, String> {
    let key = digest::digest(&digest::SHA256, UA.as_bytes());
    let key = key.as_ref();
    let mut key_bytes = [0u8; 32];
    key_bytes.copy_from_slice(key);
    let mut iv = [0u8; 16];
    iv.copy_from_slice(&key_bytes[16..32]);
    let ciphertext = cbc::Encryptor::<aes::Aes256>::new((&key_bytes).into(), (&iv).into())
        .encrypt_padded_vec_mut::<aes::cipher::block_padding::Pkcs7>(passportiv.as_bytes());
    Ok(URL_SAFE.encode(ciphertext))
}

async fn challenge(flow: &mut LoginFlow) -> Result<(), String> {
    let body = CHALLENGE_BODY;
    let body_pairs = parse_form_pairs(body);
    let extra = vec![
        ("request_host".to_string(), encode_component(HOME_URL)),
        ("skip_c".to_string(), "1".to_string()),
    ];
    let pairs = passport_query(
        flow,
        &extra,
        &body_pairs,
        true,
        false,
        false,
        AbogusHost::Login,
    )?;
    let url = form_url(&format!("{LOGIN_URL}{CHALLENGE_PATH}"), &pairs);
    let headers = passport_headers(flow, CHALLENGE_PATH, true, CookieScope::Challenge);
    let reply = send(flow, Method::POST, &url, headers, Some(body.to_string())).await?;
    flow.challenge_sent = true;
    let value = json_body(&reply);
    if reply.status >= 400 {
        return Err(format!("challenge http {}", reply.status));
    }
    if let Some(passportiv) = value
        .get("data")
        .and_then(|data| data.get("passportiv"))
        .and_then(Value::as_str)
    {
        if let Ok(bit_env) = build_bit_env(passportiv) {
            flow.cookies.set("bit_env", &bit_env);
        }
    }
    if value.get("message").and_then(Value::as_str) != Some("success") {
        return Err(format!("challenge: {}", message_of(&value)));
    }
    Ok(())
}

async fn fetch_server_cert(flow: &mut LoginFlow) -> Result<(), String> {
    let mut pairs = vec![
        ("aid".to_string(), "6383".to_string()),
        ("is_from_ttaccountsdk".to_string(), "1".to_string()),
        ("msToken".to_string(), flow.ms_token.clone()),
    ];
    let query = encode_form_pairs(&pairs);
    let ab = douyin_sign::a_bogus_main(&query, "", UA);
    pairs.push(("a_bogus".to_string(), ab));
    let url = form_url(&format!("{HOME_URL}{SERVER_CERT_PATH}"), &pairs);
    let mut headers = vec![
        ("referer".to_string(), format!("{HOME_URL}/")),
        ("user-agent".to_string(), UA.to_string()),
        ("accept".to_string(), "application/json".to_string()),
        ("x-secsdk-csrf-token".to_string(), "DOWNGRADE".to_string()),
        ("content-type".to_string(), "application/x-www-form-urlencoded".to_string()),
        ("accept-language".to_string(), "zh-CN,zh;q=0.9".to_string()),
        ("origin".to_string(), HOME_URL.to_string()),
        ("priority".to_string(), "u=1, i".to_string()),
        ("sec-fetch-dest".to_string(), "empty".to_string()),
        ("sec-fetch-mode".to_string(), "cors".to_string()),
        ("sec-fetch-site".to_string(), "same-origin".to_string()),
        ("cookie".to_string(), flow.cookie_header(CookieScope::TicketGuard)),
    ];
    if let Ok(dtrait) = flow.dtrait.header(SERVER_CERT_PATH, now_secs()) {
        headers.push(("x-tt-session-dtrait".to_string(), dtrait));
    }
    let reply = send(
        flow,
        Method::POST,
        &url,
        headers,
        Some("server_data=1,aid=6383".to_string()),
    )
    .await?;
    let value = json_body(&reply);
    if reply.status >= 400 {
        return Err(format!("server cert http {}", reply.status));
    }
    if value.get("message").and_then(Value::as_str) != Some("success") {
        return Err(format!("server cert: {}", message_of(&value)));
    }
    let cert = value
        .get("data")
        .and_then(|data| data.get("server_cert"))
        .and_then(Value::as_str)
        .unwrap_or_default()
        .to_string();
    if cert.is_empty() {
        return Err("server cert is empty".to_string());
    }
    parse_server_public_key(&cert)?;
    flow.server_cert = Some(cert);
    flow.refresh_client_data_v2();
    Ok(())
}

fn qr_token_from_url(value: &str) -> Option<String> {
    let url = Url::parse(value).ok()?;
    url.query_pairs()
        .find(|(key, value)| key == "token" && !value.is_empty())
        .map(|(_, value)| value.into_owned())
}

async fn get_qrcode(flow: &mut LoginFlow) -> Result<(String, String), String> {
    let extra = vec![
        ("next".to_string(), HOME_URL.to_string()),
        ("need_short_url".to_string(), "true".to_string()),
        ("need_logo".to_string(), "false".to_string()),
        ("is_new_login".to_string(), "1".to_string()),
        ("is_from_iesaccountsaas".to_string(), "1".to_string()),
    ];
    let pairs = passport_query(
        flow,
        &extra,
        &[],
        false,
        true,
        true,
        AbogusHost::Login,
    )?;
    let url = form_url(&format!("{LOGIN_URL}{GET_QR_PATH}"), &pairs);
    let headers = passport_headers(flow, GET_QR_PATH, false, CookieScope::Qr);
    let reply = send(flow, Method::GET, &url, headers, None).await?;
    let value = json_body(&reply);
    if reply.status >= 400 {
        return Err(format!("get_qrcode http {}", reply.status));
    }
    let data = value.get("data").cloned().unwrap_or(Value::Null);
    let qr_url = data
        .get("qrcode_index_url")
        .and_then(Value::as_str)
        .unwrap_or_default()
        .to_string();
    if qr_url.is_empty() {
        return Err(format!("get_qrcode failed: {}", message_of(&value)));
    }
    let token = data
        .get("token")
        .or_else(|| data.get("qrcode_token"))
        .and_then(Value::as_str)
        .map(str::to_string)
        .or_else(|| qr_token_from_url(&qr_url))
        .ok_or_else(|| "get_qrcode returned no token".to_string())?;
    flow.token = Some(token.clone());
    flow.qr_url = Some(qr_url.clone());
    Ok((qr_url, token))
}

async fn check_qrcode(flow: &mut LoginFlow, token: &str) -> Result<Value, String> {
    let body = vec![
        ("need_logo".to_string(), "false".to_string()),
        ("is_frontier".to_string(), "true".to_string()),
        ("token".to_string(), token.to_string()),
        ("is_new_login".to_string(), "1".to_string()),
        ("next".to_string(), HOME_URL.to_string()),
        ("need_short_url".to_string(), "true".to_string()),
    ];
    let extra = vec![("is_from_iesaccountsaas".to_string(), "1".to_string())];
    let pairs = passport_query(
        flow,
        &extra,
        &body,
        true,
        true,
        true,
        AbogusHost::Login,
    )?;
    let url = form_url(&format!("{LOGIN_URL}{CHECK_QR_PATH}"), &pairs);
    let headers = passport_headers(flow, CHECK_QR_PATH, true, CookieScope::Qr);
    let reply = send(
        flow,
        Method::POST,
        &url,
        headers,
        Some(encode_form_pairs(&body)),
    )
    .await?;
    if reply.status >= 400 {
        return Err(format!("check_qrconnect http {}", reply.status));
    }
    Ok(json_body(&reply))
}

/// After the login redirect the page still needs its post-login cookie
/// bootstrap. A normal browser visits /jingxuan with the complete login jar,
/// which yields web_sign_token and the full UIFID. The live page is a useful
/// fallback for UIFID_TEMP when the main page gives the acrawler challenge.
async fn collect_post_login_cookies(flow: &mut LoginFlow) {
    let headers = vec![
        ("user-agent".to_string(), UA.to_string()),
        (
            "accept".to_string(),
            "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8".to_string(),
        ),
        ("accept-language".to_string(), "zh-CN,zh;q=0.9".to_string()),
        ("referer".to_string(), format!("{HOME_URL}/?recommend=1")),
        ("cookie".to_string(), flow.cookie_header(CookieScope::All)),
    ];
    if let Err(error) = send(
        flow,
        Method::GET,
        &format!("{HOME_URL}/jingxuan"),
        headers,
        None,
    )
    .await
    {
        eprintln!("douyin login jingxuan cookies: {error}");
    }

    let headers = vec![
        ("user-agent".to_string(), UA.to_string()),
        (
            "accept".to_string(),
            "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8".to_string(),
        ),
        ("accept-language".to_string(), "zh-CN,zh;q=0.9".to_string()),
        ("referer".to_string(), format!("{HOME_URL}/")),
        ("cookie".to_string(), flow.cookie_header(CookieScope::All)),
    ];
    if let Err(error) = send(
        flow,
        Method::GET,
        "https://live.douyin.com/",
        headers,
        None,
    )
    .await
    {
        eprintln!("douyin login live cookies: {error}");
    }
}

async fn follow_login_redirect(flow: &mut LoginFlow, redirect_url: &str) -> Result<(), String> {
    if redirect_url.is_empty() {
        return Ok(());
    }
    let mut current = Url::parse(redirect_url)
        .map_err(|_| "invalid login redirect url".to_string())?;
    for _ in 0..6 {
        let headers = vec![
            ("referer".to_string(), format!("{HOME_URL}/")),
            ("user-agent".to_string(), UA.to_string()),
            (
                "accept".to_string(),
                "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8".to_string(),
            ),
            ("accept-language".to_string(), "zh-CN,zh;q=0.9".to_string()),
            ("cookie".to_string(), flow.cookie_header(CookieScope::All)),
        ];
        let reply = send(flow, Method::GET, current.as_str(), headers, None).await?;
        if !(300..400).contains(&reply.status) {
            return Ok(());
        }
        let Some(location) = reply
            .headers
            .get("location")
            .and_then(|value| value.to_str().ok())
        else {
            return Ok(());
        };
        current = current
            .join(location)
            .map_err(|_| "invalid login redirect location".to_string())?;
    }
    Err("too many login redirects".to_string())
}

fn verify_client_cert(flow: &mut LoginFlow) {
    let Some(cert) = flow.client_cert.strip_prefix("pub.") else {
        return;
    };
    let Ok(bound) = STANDARD.decode(cert) else {
        flow.ticket.clear();
        flow.ts_sign.clear();
        return;
    };
    let Ok(public) = flow.key.public_b64() else {
        return;
    };
    let Ok(public) = STANDARD.decode(public) else {
        return;
    };
    if bound != public {
        flow.ticket.clear();
        flow.ts_sign.clear();
        flow.cookies.remove("bd_ticket_guard_ts_sign_id");
    }
}

fn build_session(flow: &LoginFlow) -> DouyinSession {
    let mut cookies = flow.cookies.clone();
    if !flow.ts_sign.is_empty() {
        cookies.set("bd_ticket_guard_ts_sign_id", &flow.ts_sign);
    }
    DouyinSession {
        schema: 1,
        cookie: cookies.header_browser(),
        key: flow.key.clone(),
        ticket: flow.ticket.clone(),
        ts_sign: flow.ts_sign.clone(),
        client_cert: flow.client_cert.clone(),
        server_cert: flow.server_cert.clone(),
        sec_ts: flow.sec_ts.clone(),
        ms_token: Some(flow.ms_token.clone()),
        webid: None,
        user_uid: None,
        created_at: now_secs(),
    }
}

async fn bootstrap_login_flow(flow: &mut LoginFlow) -> Vec<String> {
    let mut warnings: Vec<String> = Vec::new();
    if let Err(error) = fetch_homepage(flow).await {
        eprintln!("douyin login homepage: {error}");
        warnings.push("homepage".to_string());
    }
    if flow.cookies.get("ttwid").is_none() {
        if let Err(error) = register_ttwid(flow).await {
            eprintln!("douyin login ttwid register: {error}");
            warnings.push("ttwid_register".to_string());
        }
    }
    if let Err(error) = check_ttwid_www(flow).await {
        eprintln!("douyin login ttwid www: {error}");
        warnings.push("ttwid_www".to_string());
    }
    if let Err(error) = check_ttwid_login(flow).await {
        eprintln!("douyin login ttwid login: {error}");
        warnings.push("ttwid_login".to_string());
    }
    if let Err(error) = login_guiding_strategy(flow).await {
        eprintln!("douyin login guiding: {error}");
        warnings.push("guiding".to_string());
    }
    if let Err(error) = get_sec_ts(flow).await {
        eprintln!("douyin login get_sec_ts: {error}");
        warnings.push("sec_ts".to_string());
    }
    if let Err(error) = challenge(flow).await {
        eprintln!("douyin login challenge: {error}");
        warnings.push("challenge".to_string());
    }
    if let Err(error) = fetch_server_cert(flow).await {
        eprintln!("douyin login server cert: {error}");
        warnings.push("server_cert".to_string());
    }
    warnings
}

pub async fn login_start_json() -> Result<String, String> {
    {
        let mut guard = flow_cell().lock().await;
        *guard = None;
    }
    let mut flow = LoginFlow::new()?;
    let warnings = bootstrap_login_flow(&mut flow).await;
    let (url, token) = get_qrcode(&mut flow).await?;
    let expires_in = 55;
    {
        let mut guard = flow_cell().lock().await;
        *guard = Some(flow);
    }
    Ok(json!({
        "url": url,
        "token": token,
        "expiresIn": expires_in,
        "warnings": warnings,
    })
    .to_string())
}

/// Prepare the passport-web SMS login environment without requesting a QR
/// code. The same flow must be reused for send_code and sms_login so the
/// risk-control state, ticket-guard key and CSRF cookies stay bound together.
pub async fn sms_start_json() -> Result<String, String> {
    {
        let mut guard = sms_flow_cell().lock().await;
        *guard = None;
    }
    let mut flow = LoginFlow::new()?;
    let warnings = bootstrap_login_flow(&mut flow).await;
    {
        let mut guard = sms_flow_cell().lock().await;
        *guard = Some(flow);
    }
    Ok(json!({
        "message": "success",
        "warnings": warnings,
    })
    .to_string())
}

fn sms_phone(phone: &str) -> Result<String, String> {
    let raw = phone.trim();
    let without_country = raw
        .strip_prefix("+86")
        .or_else(|| raw.strip_prefix("86"))
        .unwrap_or(raw);
    let digits = without_country
        .chars()
        .filter(char::is_ascii_digit)
        .collect::<String>();
    if digits.len() != 11
        || !digits.starts_with('1')
        || !matches!(digits.as_bytes().get(1), Some(b'3'..=b'9'))
    {
        return Err("请输入 11 位中国大陆手机号".to_string());
    }
    Ok(format!("+86 {digits}"))
}

fn sms_code(code: &str) -> Result<String, String> {
    let digits = code.trim();
    if digits.len() != 6 || !digits.chars().all(|char| char.is_ascii_digit()) {
        return Err("请输入 6 位短信验证码".to_string());
    }
    Ok(digits.to_string())
}

fn passport_error_code(value: &Value) -> i64 {
    value
        .pointer("/data/error_code")
        .and_then(Value::as_i64)
        .or_else(|| value.get("error_code").and_then(Value::as_i64))
        .unwrap_or(0)
}

fn passport_error_message(value: &Value) -> String {
    value
        .pointer("/data/description")
        .and_then(Value::as_str)
        .or_else(|| value.get("description").and_then(Value::as_str))
        .or_else(|| value.get("message").and_then(Value::as_str))
        .unwrap_or("")
        .to_string()
}

pub async fn sms_send_code_json(phone: String) -> Result<String, String> {
    let phone = sms_phone(&phone)?;
    let mut guard = sms_flow_cell().lock().await;
    let flow = guard
        .as_mut()
        .ok_or_else(|| "抖音手机号登录尚未准备好，请返回重试".to_string())?;
    let body = vec![
        ("is6Digits".to_string(), "1".to_string()),
        ("mix_mode".to_string(), "1".to_string()),
        ("mobile".to_string(), passport_encrypt(&phone)),
        ("type".to_string(), passport_encrypt("24")),
        ("fixed_mix_mode".to_string(), "1".to_string()),
    ];
    let extra = vec![(
        "is_from_iesaccountsaas".to_string(),
        "1".to_string(),
    )];
    let pairs = passport_query(
        flow,
        &extra,
        &body,
        true,
        true,
        true,
        AbogusHost::Login,
    )?;
    let url = form_url(&format!("{LOGIN_URL}{SEND_SMS_PATH}"), &pairs);
    let headers = passport_headers(flow, SEND_SMS_PATH, true, CookieScope::Sms);
    let reply = send(
        flow,
        Method::POST,
        &url,
        headers,
        Some(encode_form_pairs(&body)),
    )
    .await?;
    let value = json_body(&reply);
    let error_code = passport_error_code(&value);
    let ok = reply.status < 400 && error_code == 0;
    if !ok {
        eprintln!(
            "douyin sms send_code: http={} error_code={} message={}",
            reply.status,
            error_code,
            passport_error_message(&value)
        );
    }
    Ok(json!({
        "ok": ok,
        "httpStatus": reply.status,
        "errorCode": error_code,
        "message": passport_error_message(&value),
        "mobile": value.pointer("/data/mobile").and_then(Value::as_str),
    })
    .to_string())
}

pub async fn sms_login_json(phone: String, code: String) -> Result<String, String> {
    let phone = sms_phone(&phone)?;
    let code = sms_code(&code)?;
    let mut guard = sms_flow_cell().lock().await;
    let flow = guard
        .as_mut()
        .ok_or_else(|| "抖音手机号登录尚未准备好，请返回重试".to_string())?;
    let body = vec![
        ("service".to_string(), HOME_URL.to_string()),
        ("mix_mode".to_string(), "1".to_string()),
        ("mobile".to_string(), passport_encrypt(&phone)),
        ("code".to_string(), passport_encrypt(&code)),
        ("fixed_mix_mode".to_string(), "1".to_string()),
    ];
    let extra = vec![(
        "is_from_iesaccountsaas".to_string(),
        "1".to_string(),
    )];
    let pairs = passport_query(
        flow,
        &extra,
        &body,
        true,
        true,
        true,
        AbogusHost::Login,
    )?;
    let url = form_url(&format!("{LOGIN_URL}{SMS_LOGIN_PATH}"), &pairs);
    let headers = passport_headers(flow, SMS_LOGIN_PATH, true, CookieScope::SmsLogin);
    let reply = send(
        flow,
        Method::POST,
        &url,
        headers,
        Some(encode_form_pairs(&body)),
    )
    .await?;
    let value = json_body(&reply);
    let error_code = passport_error_code(&value);
    if reply.status >= 400 || error_code != 0 {
        let data = value.get("data").cloned().unwrap_or(Value::Null);
        let mfa = if error_code == 2046 { data } else { Value::Null };
        return Ok(json!({
            "status": "error",
            "loggedIn": false,
            "hasTicketGuard": false,
            "hasServerCert": false,
            "httpStatus": reply.status,
            "errorCode": error_code,
            "message": passport_error_message(&value),
            "mfa": mfa,
        })
        .to_string());
    }
    let redirect = value
        .pointer("/data/redirect_url")
        .and_then(Value::as_str)
        .or_else(|| value.get("redirect_url").and_then(Value::as_str))
        .unwrap_or("");
    if !redirect.is_empty() {
        if let Err(error) = follow_login_redirect(flow, redirect).await {
            eprintln!("douyin sms login redirect: {error}");
        }
    }
    collect_post_login_cookies(flow).await;
    verify_client_cert(flow);
    if let Err(error) = fetch_server_cert(flow).await {
        eprintln!("douyin sms login server cert retry: {error}");
    }
    let session = build_session(flow);
    let has_session = session.has_session_cookie();
    let has_ticket = ticket_guard_ready(
        &session.ticket,
        &session.ts_sign,
        session.server_cert.as_deref(),
    );
    if has_session {
        if let Ok(mut guard) = session_cell().lock() {
            *guard = Some(session);
        }
    }
    let has_server_cert = flow
        .server_cert
        .as_deref()
        .is_some_and(|value| !value.is_empty());
    *guard = None;
    Ok(json!({
        "status": if has_session { "confirmed" } else { "error" },
        "loggedIn": has_session,
        "hasTicketGuard": has_ticket,
        "hasServerCert": has_server_cert,
        "httpStatus": reply.status,
        "errorCode": 0,
        "message": if has_session { "" } else { "登录响应没有建立会话" },
    })
    .to_string())
}

pub async fn login_poll_json() -> Result<String, String> {
    let mut guard = flow_cell().lock().await;
    let flow = guard
        .as_mut()
        .ok_or_else(|| "no douyin login in progress".to_string())?;
    let token = flow
        .token
        .clone()
        .ok_or_else(|| "login has no qrcode token".to_string())?;
    let value = check_qrcode(flow, &token).await?;
    let data = value.get("data").cloned().unwrap_or(Value::Null);
    let error_code = data.get("error_code").and_then(Value::as_i64).unwrap_or(0);
    if error_code != 0 {
        return Ok(json!({
            "status": "error",
            "errorCode": error_code,
            "message": message_of(&value),
        })
        .to_string());
    }
    let status = data
        .get("status")
        .and_then(Value::as_str)
        .unwrap_or("new")
        .to_string();
    if status != "confirmed" {
        return Ok(json!({"status": status}).to_string());
    }
    if let Some(redirect_url) = data.get("redirect_url").and_then(Value::as_str) {
        let _ = follow_login_redirect(flow, redirect_url).await;
    }
    collect_post_login_cookies(flow).await;
    verify_client_cert(flow);
    // A failed pre-login server_cert fetch used to leave the session with ticket
    // and ts_sign but no server certificate, so writes failed until re-login.
    // Retry now that the login cookie and ticket guard data exist.
    if let Err(error) = fetch_server_cert(flow).await {
        eprintln!("douyin login server cert post-login retry: {error}");
    }
    let session = build_session(flow);
    let has_session = session.has_session_cookie();
    let has_ticket = ticket_guard_ready(
        &session.ticket,
        &session.ts_sign,
        session.server_cert.as_deref(),
    );
    if has_session {
        if let Ok(mut guard) = session_cell().lock() {
            *guard = Some(session);
        }
    }
    let out = json!({
        "status": "confirmed",
        "loggedIn": has_session,
        "hasSession": has_session,
        "hasTicketGuard": has_ticket,
        "hasServerCert": flow.server_cert.as_deref().is_some_and(|v| !v.is_empty()),
    });
    *guard = None;
    Ok(out.to_string())
}

/// Query envelope used by the Douyin passport second-verification component
/// (passport_jssdk_version 5.1.2 / lite). The component posts to
/// `/passport/web/send_code/` and `/passport/web/validate_code/` with `type=22`.
fn lite_mfa_pairs(flow: &LoginFlow, body: &[(String, String)]) -> Vec<(String, String)> {
    let mut pairs = Vec::new();
    push(&mut pairs, "passport_jssdk_version", "5.1.2");
    push(&mut pairs, "passport_jssdk_type", "lite");
    push(&mut pairs, "is_from_ttaccountsdk", "1");
    push(&mut pairs, "aid", "6383");
    push(&mut pairs, "language", "zh");
    push(&mut pairs, "account_app_language", "zh-CN");
    push(&mut pairs, "ts", now_secs().to_string());
    let (sign, qs) = passport_sign(&pairs, body);
    push(&mut pairs, "sign", sign);
    push(&mut pairs, "qs", qs);
    push(&mut pairs, "msToken", flow.ms_token.clone());
    let query = encode_form_pairs(&pairs);
    let body_text = encode_form_pairs(body);
    push(
        &mut pairs,
        "a_bogus",
        douyin_sign::a_bogus_login(&query, &body_text, UA),
    );
    pairs
}

fn mfa_common_body(
    encrypt_uid: &str,
    verify_ticket: &str,
    verify_way: &str,
    verify_scene: &str,
    verify_flow_id: &str,
) -> Vec<(String, String)> {
    let mut body = vec![
        ("encrypt_uid".to_string(), encrypt_uid.to_string()),
        ("verify_ticket".to_string(), verify_ticket.to_string()),
        ("std_verify_way".to_string(), verify_way.to_string()),
    ];
    if !verify_scene.is_empty() {
        body.push(("std_verify_scene".to_string(), verify_scene.to_string()));
    }
    if !verify_flow_id.is_empty() {
        body.push(("std_verify_flow_id".to_string(), verify_flow_id.to_string()));
    }
    body
}

fn mfa_headers(flow: &LoginFlow, path: &str) -> Vec<(String, String)> {
    passport_headers(flow, path, true, CookieScope::All)
}

/// Send the secondary risk-verification SMS (2046 decision, mobile_sms_verify).
pub async fn sms_mfa_send_json(
    encrypt_uid: String,
    verify_ticket: String,
    verify_way: String,
    verify_type: i64,
    verify_scene: String,
    verify_flow_id: String,
) -> Result<String, String> {
    let mut guard = sms_flow_cell().lock().await;
    let flow = guard
        .as_mut()
        .ok_or_else(|| "抖音手机号登录尚未准备好，请返回重试".to_string())?;
    let mut body = mfa_common_body(
        &encrypt_uid,
        &verify_ticket,
        &verify_way,
        &verify_scene,
        &verify_flow_id,
    );
    body.push(("type".to_string(), "22".to_string()));
    body.push(("aid".to_string(), "6383".to_string()));
    body.push(("verify_type".to_string(), verify_type.to_string()));
    let pairs = lite_mfa_pairs(flow, &body);
    let url = form_url(&format!("{LOGIN_URL}{MFA_SEND_PATH}"), &pairs);
    let headers = mfa_headers(flow, MFA_SEND_PATH);
    let reply = send(
        flow,
        Method::POST,
        &url,
        headers,
        Some(encode_form_pairs(&body)),
    )
    .await?;
    let value = json_body(&reply);
    let error_code = passport_error_code(&value);
    let ok = reply.status < 400 && error_code == 0;
    if !ok {
        eprintln!(
            "douyin sms mfa send: http={} error_code={} message={}",
            reply.status,
            error_code,
            passport_error_message(&value)
        );
    }
    Ok(json!({
        "ok": ok,
        "httpStatus": reply.status,
        "errorCode": error_code,
        "message": passport_error_message(&value),
    })
    .to_string())
}

/// Validate the secondary verification SMS code. On success the caller retries
/// the original sms_login with the same LoginFlow; the server has recorded the
/// verification and clears the 2046 decision.
pub async fn sms_mfa_verify_json(
    encrypt_uid: String,
    verify_ticket: String,
    verify_way: String,
    verify_scene: String,
    verify_flow_id: String,
    code: String,
) -> Result<String, String> {
    let digits = code.trim();
    if digits.len() != 6 || !digits.chars().all(|ch| ch.is_ascii_digit()) {
        return Err("请输入 6 位二次验证码".to_string());
    }
    let mut guard = sms_flow_cell().lock().await;
    let flow = guard
        .as_mut()
        .ok_or_else(|| "抖音手机号登录尚未准备好，请返回重试".to_string())?;
    let mut body = mfa_common_body(
        &encrypt_uid,
        &verify_ticket,
        &verify_way,
        &verify_scene,
        &verify_flow_id,
    );
    body.push(("type".to_string(), "22".to_string()));
    body.push(("aid".to_string(), "6383".to_string()));
    body.push(("code".to_string(), digits.to_string()));
    let pairs = lite_mfa_pairs(flow, &body);
    let url = form_url(&format!("{LOGIN_URL}{MFA_VERIFY_PATH}"), &pairs);
    let headers = mfa_headers(flow, MFA_VERIFY_PATH);
    let reply = send(
        flow,
        Method::POST,
        &url,
        headers,
        Some(encode_form_pairs(&body)),
    )
    .await?;
    let value = json_body(&reply);
    let error_code = passport_error_code(&value);
    let ok = reply.status < 400 && error_code == 0;
    Ok(json!({
        "ok": ok,
        "httpStatus": reply.status,
        "errorCode": error_code,
        "message": passport_error_message(&value),
    })
    .to_string())
}


pub fn session_status_json() -> String {
    status_value().to_string()
}

pub fn session_export_json() -> Result<String, String> {
    let guard = session_cell()
        .lock()
        .map_err(|_| "douyin session lock failed".to_string())?;
    let session = guard
        .as_ref()
        .ok_or_else(|| "douyin is not logged in".to_string())?;
    serde_json::to_string(session).map_err(|error| error.to_string())
}

pub fn session_import_json(input: String) -> Result<String, String> {
    // WebView login only exposes cookies. The app-side reads work with the
    // Douyin cookie jar; a generated key keeps the session structurally valid.
    if let Ok(value) = serde_json::from_str::<Value>(&input) {
        if value.get("schema").and_then(Value::as_u64) == Some(99) {
            let cookie = value
                .get("cookie")
                .and_then(Value::as_str)
                .unwrap_or("")
                .trim();
            if cookie.is_empty() {
                return Err("web douyin cookie is empty".to_string());
            }
            let session = DouyinSession {
                schema: 1,
                cookie: Cookies::from_header(cookie).header_browser(),
                key: DouyinKey::generate()?,
                ticket: String::new(),
                ts_sign: String::new(),
                client_cert: String::new(),
                server_cert: None,
                sec_ts: None,
                ms_token: None,
                webid: None,
                user_uid: None,
                created_at: now_secs(),
            };
            let result = status_json(Some(&session)).to_string();
            let mut guard = session_cell()
                .lock()
                .map_err(|_| "douyin session lock failed".to_string())?;
            *guard = Some(session);
            return Ok(result);
        }
    }
    let session: DouyinSession =
        serde_json::from_str(&input).map_err(|_| "invalid douyin session file".to_string())?;
    if session.schema != 1 || session.cookie.is_empty() {
        return Err("unsupported douyin session file".to_string());
    }
    DouyinKey::from_hex(&session.key.scalar_hex)?;
    let mut session = session;
    if !session.ts_sign.is_empty() {
        let mut cookies = Cookies::from_header(&session.cookie);
        cookies.set("bd_ticket_guard_ts_sign_id", &session.ts_sign);
        session.cookie = cookies.header_browser();
    } else {
        session.cookie = Cookies::from_header(&session.cookie).header_browser();
    }
    let result = status_json(Some(&session)).to_string();
    let mut guard = session_cell()
        .lock()
        .map_err(|_| "douyin session lock failed".to_string())?;
    *guard = Some(session);
    Ok(result)
}

pub async fn logout_json() -> Result<String, String> {
    {
        let mut guard = flow_cell().lock().await;
        *guard = None;
    }
    {
        let mut guard = sms_flow_cell().lock().await;
        *guard = None;
    }
    {
        let mut guard = session_cell()
            .lock()
            .map_err(|_| "douyin session lock failed".to_string())?;
        *guard = None;
    }
    Ok(status_json(None).to_string())
}

fn value_text(value: &Value) -> String {
    match value {
        Value::String(text) => text.trim().to_string(),
        Value::Null => String::new(),
        other => other.to_string(),
    }
}

fn session_snapshot() -> Option<DouyinSession> {
    session_cell()
        .lock()
        .ok()
        .and_then(|guard| guard.as_ref().cloned())
}

fn store_session(session: DouyinSession) {
    if let Ok(mut guard) = session_cell().lock() {
        *guard = Some(session);
    }
}

/// Cookie of the stored Douyin session, if one is present. Search can run
/// anonymously, so callers fall back to a guest cookie when this is absent.
pub(crate) fn session_cookie() -> Option<String> {
    session_snapshot()
        .map(|session| session.cookie)
        .filter(|cookie| !cookie.trim().is_empty())
}

fn apply_reply_to_session(session: &mut DouyinSession, reply: &Reply) {
    let mut cookies = Cookies::from_header(&session.cookie);
    cookies.apply_headers(&reply.headers);
    if let Some(sec_ts) = reply
        .headers
        .get("bd-ticket-guard-sec-ts")
        .and_then(|value| value.to_str().ok())
        .filter(|value| !value.is_empty())
    {
        session.sec_ts = Some(sec_ts.to_string());
    }
    let encoded = reply
        .headers
        .get("bd-ticket-guard-server-data")
        .and_then(|value| value.to_str().ok())
        .map(str::to_string)
        .or_else(|| cookies.get("bd_ticket_guard_server_data").map(str::to_string));
    if let Some(raw) = encoded {
        if let Some(data) = parse_ticket_guard_server_data(&raw) {
            if !data.ticket.is_empty() {
                session.ticket = data.ticket;
            }
            if !data.ts_sign.is_empty() {
                session.ts_sign = data.ts_sign;
            }
            if !data.client_cert.is_empty() {
                session.client_cert = data.client_cert;
            }
        }
    }
    if !session.ts_sign.is_empty() {
        cookies.set("bd_ticket_guard_ts_sign_id", &session.ts_sign);
    }
    session.cookie = cookies.header_browser();
}

async fn session_send(
    method: Method,
    url: &str,
    headers: Vec<(String, String)>,
    body: Option<String>,
) -> Result<Reply, String> {
    let client = http_client()?;
    let mut request = client.request(method, url);
    for (key, value) in headers {
        request = request.header(key, value);
    }
    if let Some(body) = body {
        request = request.body(body);
    }
    let response = request
        .send()
        .await
        .map_err(|error| format!("douyin request failed: {error}"))?;
    let status = response.status().as_u16();
    let headers = response.headers().clone();
    let body = response
        .text()
        .await
        .map_err(|error| format!("douyin response read failed: {error}"))?;
    Ok(Reply {
        status,
        headers,
        body,
    })
}

fn session_uifid(session: &DouyinSession) -> Option<String> {
    ["UIFID", "uifid", "UIFID_TEMP", "uifid_temp"]
        .iter()
        .find_map(|name| cookie_value(&session.cookie, name))
        .filter(|value| !value.is_empty())
}

fn web_write_headers(
    session: &DouyinSession,
    path: &str,
    referer: &str,
    csrf: &str,
    include_client_data: bool,
) -> Result<Vec<(String, String)>, String> {
    let public = session.key.public_b64()?;
    let mut headers = vec![
        ("user-agent".to_string(), UA.to_string()),
        ("accept".to_string(), "application/json, text/plain, */*".to_string()),
        (
            "content-type".to_string(),
            "application/x-www-form-urlencoded; charset=UTF-8".to_string(),
        ),
        ("sec-ch-ua".to_string(), SEC_CH_UA.to_string()),
        ("sec-ch-ua-mobile".to_string(), "?0".to_string()),
        ("sec-ch-ua-platform".to_string(), SEC_CH_UA_PLATFORM.to_string()),
        (
            "accept-language".to_string(),
            "zh-CN,zh;q=0.9,en;q=0.8,zh-TW;q=0.7,ja;q=0.6".to_string(),
        ),
        ("priority".to_string(), "u=1, i".to_string()),
        ("sec-fetch-dest".to_string(), "empty".to_string()),
        ("sec-fetch-mode".to_string(), "cors".to_string()),
        ("sec-fetch-site".to_string(), "same-origin".to_string()),
    ];
    if include_client_data {
        let server_cert = session
            .server_cert
            .as_deref()
            .ok_or_else(|| "抖音写操作缺少 TicketGuard 服务端证书".to_string())?;
        let (client_data, _) = sign_ticket_request(
            &session.key,
            &session.ticket,
            &session.ts_sign,
            server_cert,
            path,
            now_secs(),
            cookie_value(&session.cookie, "_bd_ticket_crypt_cookie").is_some(),
        )?;
        headers.push(("bd-ticket-guard-client-data".to_string(), client_data));
    }
    headers.push(("bd-ticket-guard-ree-public-key".to_string(), public));
    headers.push(("bd-ticket-guard-version".to_string(), "2".to_string()));
    headers.push((
        "bd-ticket-guard-web-version".to_string(),
        ticket_guard_version(&session.ts_sign).to_string(),
    ));
    headers.push((
        "bd-ticket-guard-web-sign-type".to_string(),
        if session.client_cert.starts_with("pub.") {
            "1".to_string()
        } else {
            "0".to_string()
        },
    ));
    let dtrait = DtraitMaterial::new()?;
    headers.push((
        "x-tt-session-dtrait".to_string(),
        dtrait.header(path, now_secs())?,
    ));
    headers.push(("x-secsdk-csrf-token".to_string(), csrf.to_string()));
    if let Some(uifid) = session_uifid(session) {
        headers.push(("uifid".to_string(), uifid));
    }
    headers.push(("origin".to_string(), HOME_URL.to_string()));
    headers.push(("referer".to_string(), referer.to_string()));
    headers.push(("cookie".to_string(), session.cookie.clone()));
    Ok(headers)
}

async fn fetch_user_bootstrap(session: &mut DouyinSession) -> Result<(), String> {
    if session.webid.as_deref().is_some_and(|v| !v.is_empty())
        && session.user_uid.as_deref().is_some_and(|v| !v.is_empty())
    {
        return Ok(());
    }
    let fp = cookie_value(&session.cookie, "s_v_web_id")
        .ok_or_else(|| "抖音会话缺少 s_v_web_id".to_string())?;
    let fake_webid = random_digits(19);
    let ms_token = session
        .ms_token
        .clone()
        .filter(|v| !v.is_empty())
        .unwrap_or_else(ms_token);
    let mut pairs = BROWSER_PARAMS
        .iter()
        .map(|(key, value)| (key.to_string(), value.to_string()))
        .collect::<Vec<_>>();
    push(&mut pairs, "publish_video_strategy_type", "2");
    push(&mut pairs, "webid", fake_webid);
    push(&mut pairs, "msToken", ms_token);
    push(&mut pairs, "verifyFp", fp.clone());
    push(&mut pairs, "fp", fp);
    let query = encode_form_pairs(&pairs);
    let ab = douyin_sign::a_bogus_main(&query, "", UA);
    push(&mut pairs, "a_bogus", ab);
    let url = form_url("https://www.douyin.com/aweme/v1/web/query/user", &pairs);
    let mut headers = vec![
        ("user-agent".to_string(), UA.to_string()),
        ("accept".to_string(), "application/json, text/plain, */*".to_string()),
        ("sec-ch-ua".to_string(), SEC_CH_UA.to_string()),
        ("sec-ch-ua-mobile".to_string(), "?0".to_string()),
        ("sec-ch-ua-platform".to_string(), SEC_CH_UA_PLATFORM.to_string()),
        (
            "accept-language".to_string(),
            "zh-CN,zh;q=0.9,en;q=0.8,zh-TW;q=0.7,ja;q=0.6".to_string(),
        ),
        ("priority".to_string(), "u=1, i".to_string()),
        ("sec-fetch-dest".to_string(), "empty".to_string()),
        ("sec-fetch-mode".to_string(), "cors".to_string()),
        ("sec-fetch-site".to_string(), "same-origin".to_string()),
        ("referer".to_string(), "https://www.douyin.com/discover".to_string()),
    ];
    if let Some(uifid) = session_uifid(session) {
        headers.push(("uifid".to_string(), uifid));
    }
    headers.push(("cookie".to_string(), session.cookie.clone()));
    let reply = session_send(Method::GET, &url, headers, None).await?;
    apply_reply_to_session(session, &reply);
    if reply.status >= 400 {
        return Err(format!("抖音账号信息接口 HTTP {}", reply.status));
    }
    if reply.body.trim().is_empty() {
        return Err("抖音账号信息接口返回空响应".to_string());
    }
    let value = json_body(&reply);
    if let Some(code) = value.get("status_code").and_then(Value::as_i64) {
        if code != 0 {
            return Err(format!(
                "抖音账号信息接口失败 {}",
                message_of(&value)
            ));
        }
    }
    let webid = value_text(&value["id"]);
    let user_uid = value_text(&value["user_uid"]);
    if webid.is_empty() || user_uid.is_empty() {
        return Err("抖音账号信息接口未返回 webid/user_uid".to_string());
    }
    session.webid = Some(webid);
    session.user_uid = Some(user_uid);
    Ok(())
}

async fn fetch_web_csrf(session: &mut DouyinSession) -> Result<String, String> {
    let headers = vec![
        ("x-secsdk-csrf-request".to_string(), "1".to_string()),
        ("referer".to_string(), format!("{HOME_URL}/")),
        ("user-agent".to_string(), UA.to_string()),
        ("x-secsdk-csrf-version".to_string(), "1.2.22".to_string()),
        ("accept".to_string(), "*/*".to_string()),
        (
            "accept-language".to_string(),
            "zh-CN,zh;q=0.9,en;q=0.8,zh-TW;q=0.7,ja;q=0.6".to_string(),
        ),
        ("cookie".to_string(), session.cookie.clone()),
    ];
    let reply = session_send(
        Method::HEAD,
        &format!("{HOME_URL}/service/2/abtest_config/"),
        headers,
        None,
    )
    .await?;
    apply_reply_to_session(session, &reply);
    if reply.status >= 400 {
        return Err(format!("获取抖音 CSRF 失败：HTTP {}", reply.status));
    }
    let raw = reply
        .headers
        .get("x-ware-csrf-token")
        .and_then(|value| value.to_str().ok())
        .ok_or_else(|| "获取抖音 CSRF 失败：缺少响应头".to_string())?;
    let parts = raw.split(',').map(str::trim).collect::<Vec<_>>();
    let token = parts
        .get(1)
        .or_else(|| parts.first())
        .copied()
        .unwrap_or_default();
    if token.is_empty() {
        return Err("获取抖音 CSRF 失败：token 为空".to_string());
    }
    Ok(token.to_string())
}

fn risk_header_error(headers: &HeaderMap) -> Option<String> {
    if headers.get("x-vc-bdturing-parameters").is_some() {
        return Some("触发人机验证（bdturing），请在官方 App 或浏览器完成验证后再试".to_string());
    }
    if headers.get("x-tt-verify-passport-decision").is_some() {
        return Some(
            "抖音要求二次身份验证，可能需要在官方 App 完成短信/刷脸验证后再登录".to_string(),
        );
    }
    None
}

fn md5_hex(value: &str) -> String {
    hex::encode(md5_digest(value.as_bytes()).0)
}

/// Cookie and numeric uid for the web IM endpoints. The IM read calls only
/// need the cookie; the uid is used to tell own messages from the peer. If the
/// profile bootstrap fails we still return the cookie so DM reads can proceed,
/// but we never invent a uid.
pub(crate) async fn im_identity() -> Result<(String, String), String> {
    let mut session = session_snapshot().ok_or_else(|| "需要先登录抖音".to_string())?;
    if !session.has_session_cookie() {
        return Err("需要先登录抖音".to_string());
    }
    let needs_uid = session
        .user_uid
        .as_deref()
        .is_none_or(|value| value.is_empty());
    if needs_uid {
        if let Err(error) = fetch_user_bootstrap(&mut session).await {
            eprintln!("douyin im bootstrap: {error}");
        }
    }
    let uid = session.user_uid.clone().unwrap_or_default();
    let cookie = session.cookie.clone();
    store_session(session);
    Ok((cookie, uid))
}

/// Unified Douyin live recommendation feed for the app.
/// Live list/follow responses include several HLS renditions. The old code
/// picked `hls_pull_url` (usually FULL_HD1/原画) for every room. On a phone
/// that is a large decode/battery cost for a background-style live view, so
/// prefer HD1 (720p) and fall back to the generic URL when unavailable.
pub(crate) fn douyin_live_hls(room: &Value) -> String {
    room.pointer("/stream_url/hls_pull_url_map/HD1")
        .and_then(Value::as_str)
        .or_else(|| room.pointer("/stream_url/hls_pull_url").and_then(Value::as_str))
        .unwrap_or("")
        .replace("http://", "https://")
}

/// Expose the available HLS renditions so the live room can switch quality
/// without re-entering the room. Keys follow Douyin's own names
/// (FULL_HD1/HD1/SD1/SD2/LD1); the Dart layer maps them to user-facing labels.
pub(crate) fn douyin_live_urls(room: &Value) -> Value {
    let mut urls = serde_json::Map::new();
    if let Some(entries) = room
        .pointer("/stream_url/hls_pull_url_map")
        .and_then(Value::as_object)
    {
        for (key, value) in entries {
            if let Some(url) = value.as_str() {
                let url = url.replace("http://", "https://");
                if !url.is_empty() {
                    urls.insert(key.clone(), Value::String(url));
                }
            }
        }
    }
    if urls.is_empty() {
        let fallback = douyin_live_hls(room);
        if !fallback.is_empty() {
            urls.insert("HD1".to_string(), Value::String(fallback));
        }
    }
    Value::Object(urls)
}

pub async fn live_list_json(maxtime: u64) -> Result<String, String> {
    let session = session_snapshot().ok_or_else(|| "需要先登录抖音".to_string())?;
    if !session.has_session_cookie() {
        return Err("需要先登录抖音".to_string());
    }
    let ms_token = session
        .ms_token
        .clone()
        .filter(|value| !value.is_empty())
        .unwrap_or_else(ms_token);
    let pairs = vec![
        ("aid".to_string(), "6383".to_string()),
        ("app_name".to_string(), "douyin_web".to_string()),
        ("live_id".to_string(), "1".to_string()),
        ("device_platform".to_string(), "web".to_string()),
        ("language".to_string(), "zh-CN".to_string()),
        ("browser_language".to_string(), "zh-CN".to_string()),
        ("browser_platform".to_string(), "Win32".to_string()),
        ("browser_name".to_string(), "Chrome".to_string()),
        ("browser_version".to_string(), "155.0.0.0".to_string()),
        ("maxtime".to_string(), maxtime.to_string()),
        ("msToken".to_string(), ms_token),
    ];
    let url = form_url("https://live.douyin.com/webcast/feed/", &pairs);
    let headers = vec![
        ("user-agent".to_string(), UA.to_string()),
        ("referer".to_string(), "https://live.douyin.com/".to_string()),
        ("origin".to_string(), "https://live.douyin.com".to_string()),
        ("accept".to_string(), "application/json, text/plain, */*".to_string()),
        ("cookie".to_string(), session.cookie.clone()),
    ];
    let reply = session_send(Method::GET, &url, headers, None).await?;
    if let Some(error) = risk_header_error(&reply.headers) {
        return Err(format!("抖音直播列表：{error}"));
    }
    if reply.status >= 400 {
        return Err(format!("抖音直播列表：HTTP {}", reply.status));
    }
    if reply.body.trim().is_empty() {
        return Err("抖音直播列表返回空响应".to_string());
    }
    let value: Value = serde_json::from_str(&reply.body)
        .map_err(|error| format!("抖音直播列表返回非 JSON: {error}"))?;
    let code = value.get("status_code").and_then(Value::as_i64).unwrap_or(0);
    if code != 0 {
        return Err(format!(
            "抖音直播列表：{} ({code})",
            value
                .pointer("/data/message")
                .and_then(Value::as_str)
                .or_else(|| value.get("status_message").and_then(Value::as_str))
                .unwrap_or("请求被拒绝")
        ));
    }
    let mut items = Vec::new();
    for entry in value.get("data").and_then(Value::as_array).into_iter().flatten() {
        let room = &entry["data"];
        if !room.is_object() {
            continue;
        }
        let id = room["id_str"].as_str().unwrap_or_default();
        if id.is_empty() {
            continue;
        }
        let hls = douyin_live_hls(room);
        let cover = room
            .pointer("/cover/url_list/0")
            .and_then(Value::as_str)
            .unwrap_or_default()
            .replace("http://", "https://");
        let owner = &room["owner"];
        let avatar = owner
            .pointer("/avatar_thumb/url_list/0")
            .and_then(Value::as_str)
            .unwrap_or_default()
            .replace("http://", "https://");
        items.push(json!({
            "platform": "douyin",
            "room_id": id,
            "uid": room["owner_user_id"].to_string(),
            "title": room["title"].as_str().unwrap_or_default(),
            "anchor": owner["nickname"].as_str().unwrap_or_default(),
            "avatar": avatar,
            "cover": cover,
            "online": room["user_count"].as_i64().unwrap_or(0),
            "live_status": 1,
            "video_url": hls,
            "video_urls": douyin_live_urls(room),
            "orientation": room
                .pointer("/stream_url/stream_orientation")
                .and_then(Value::as_i64)
                .unwrap_or(1),
        }));
    }
    let extra = value.get("extra").cloned().unwrap_or(Value::Null);
    Ok(json!({
        "items": items,
        "has_more": extra["has_more"].as_bool().unwrap_or(false),
        "next": extra["max_time"].as_i64().unwrap_or(0).to_string(),
    })
    .to_string())
}

/// Followed Douyin anchors who are currently live. The web endpoint
/// `follow_top` needs a logged-in cookie but no a_bogus signature.
pub async fn live_follow_top_json() -> Result<String, String> {
    let session = session_snapshot().ok_or_else(|| "需要先登录抖音".to_string())?;
    if !session.has_session_cookie() {
        return Err("需要先登录抖音".to_string());
    }
    let mut all = Vec::new();
    let mut cursor = "0".to_string();
    for _ in 0..3 {
        let query_url = "https://www.douyin.com/webcast/feed/follow_top/?device_platform=webapp&aid=6383&channel=channel_pc_web";
        let body = format!(
            "source_key=web_homepage_follow_top&follow_session_id={}&enter_source=homepage_pc_followtop&need_map=1&need_pinned_info=0",
            cursor
        );
        let headers = vec![
            ("user-agent".to_string(), UA.to_string()),
            (
                "referer".to_string(),
                "https://www.douyin.com/follow".to_string(),
            ),
            ("accept".to_string(), "application/json, text/plain, */*".to_string()),
            (
                "content-type".to_string(),
                "application/x-www-form-urlencoded; charset=UTF-8".to_string(),
            ),
            ("cookie".to_string(), session.cookie.clone()),
        ];
        let reply = session_send(Method::POST, query_url, headers, Some(body)).await?;
        if let Some(error) = risk_header_error(&reply.headers) {
            return Err(format!("抖音关注直播：{error}"));
        }
        if reply.status >= 400 {
            return Err(format!("抖音关注直播：HTTP {}", reply.status));
        }
        if reply.body.trim().is_empty() {
            return Err("抖音关注直播返回空响应".to_string());
        }
        let value: Value = serde_json::from_str(&reply.body)
            .map_err(|error| format!("抖音关注直播返回非 JSON: {error}"))?;
        let status = value
            .get("status_code")
            .and_then(Value::as_i64)
            .unwrap_or(0);
        if status != 0 {
            let message = value
                .get("status_msg")
                .and_then(Value::as_str)
                .unwrap_or("请求被拒绝");
            return Err(format!("抖音关注直播：{message} ({status})"));
        }
        let list = value
            .get("data")
            .and_then(|data| {
                data.as_array()
                    .or_else(|| data.get("data").and_then(Value::as_array))
            })
            .cloned()
            .unwrap_or_default();
        for entry in list {
            let room = entry.get("data").unwrap_or(&entry);
            if !room.is_object() {
                continue;
            }
            let room_id = room
                .get("id_str")
                .and_then(Value::as_str)
                .or_else(|| entry.get("web_rid").and_then(Value::as_str))
                .unwrap_or("");
            if room_id.is_empty() {
                continue;
            }
            let owner = room.get("owner").cloned().unwrap_or(Value::Null);
            let cover = room
                .pointer("/cover/url_list/0")
                .and_then(Value::as_str)
                .unwrap_or("");
            let avatar = owner
                .pointer("/avatar_thumb/url_list/0")
                .and_then(Value::as_str)
                .unwrap_or("");
            let hls = douyin_live_hls(room);
            all.push(json!({
                "platform": "douyin",
                "room_id": room_id,
                "uid": room.get("owner_user_id").map(value_as_text).unwrap_or_default(),
                "web_rid": entry.get("web_rid").and_then(Value::as_str).unwrap_or(""),
                "title": room.get("title").and_then(Value::as_str).unwrap_or(""),
                "anchor": owner.get("nickname").and_then(Value::as_str).unwrap_or(""),
                "avatar": avatar.replace("http://", "https://"),
                "cover": cover.replace("http://", "https://"),
                "online": room.pointer("/room_view_stats/display_value")
                    .and_then(Value::as_str)
                    .and_then(|value| parse_num(value))
                    .unwrap_or_else(|| room.get("user_count").and_then(Value::as_u64).unwrap_or(0)),
                "live_status": 1,
                "started_at": room.get("start_time").and_then(Value::as_u64).unwrap_or(0),
                "video_url": hls,
                "video_urls": douyin_live_urls(room),
            }));
        }
        let extra = value.get("extra").cloned().unwrap_or(Value::Null);
        let next = extra
            .get("follow_session_id")
            .map(value_as_text)
            .unwrap_or_default();
        let has_more = extra.get("has_more").and_then(Value::as_bool).unwrap_or(false);
        if !has_more || next.is_empty() || next == "0" || next == cursor {
            break;
        }
        cursor = next;
    }
    Ok(json!({"items": all}).to_string())
}

fn value_as_text(value: &Value) -> String {
    if let Some(text) = value.as_str() {
        return text.to_string();
    }
    if let Some(number) = value.as_i64() {
        return number.to_string();
    }
    String::new()
}

fn parse_num(value: &str) -> Option<u64> {
    let trimmed = value.trim();
    let number = trimmed.trim_end_matches('人').trim();
    if let Some(raw) = number.strip_suffix('万') {
        return raw.parse::<f64>().ok().map(|v| (v * 10000.0) as u64);
    }
    if let Some(raw) = number.strip_suffix('亿') {
        return raw.parse::<f64>().ok().map(|v| (v * 100000000.0) as u64);
    }
    number.parse::<u64>().ok()
}

/// Send a plain-text Douyin live danmaku.
pub async fn live_send_chat_json(room_id: String, text: String) -> Result<String, String> {
    let session = session_snapshot().ok_or_else(|| "需要先登录抖音".to_string())?;
    if !session.has_session_cookie() {
        return Err("需要先登录抖音".to_string());
    }
    let text = text.trim().to_string();
    if text.is_empty() || text.chars().count() > 50 {
        return Err("弹幕内容需为 1-50 个字符".to_string());
    }
    let room_id = room_id.trim().to_string();
    if room_id.is_empty() {
        return Err("缺少直播间 ID".to_string());
    }
    let ms_token = session
        .ms_token
        .clone()
        .filter(|value| !value.is_empty())
        .unwrap_or_else(ms_token);
    let pairs = vec![
        ("aid".to_string(), "6383".to_string()),
        ("app_name".to_string(), "douyin_web".to_string()),
        ("live_id".to_string(), "1".to_string()),
        ("device_platform".to_string(), "web".to_string()),
        ("language".to_string(), "zh-CN".to_string()),
        ("enter_from".to_string(), "web_live".to_string()),
        ("cookie_enabled".to_string(), "true".to_string()),
        ("screen_width".to_string(), "2560".to_string()),
        ("screen_height".to_string(), "1440".to_string()),
        ("browser_language".to_string(), "zh-CN".to_string()),
        ("browser_platform".to_string(), "Win32".to_string()),
        ("browser_name".to_string(), "Chrome".to_string()),
        ("browser_version".to_string(), "155.0.0.0".to_string()),
        ("room_id".to_string(), room_id.clone()),
        ("content".to_string(), text.clone()),
        ("type".to_string(), "0".to_string()),
        ("msToken".to_string(), ms_token),
    ];
    let url = form_url("https://live.douyin.com/webcast/room/chat/", &pairs);
    let headers = vec![
        ("user-agent".to_string(), UA.to_string()),
        ("referer".to_string(), format!("https://live.douyin.com/{room_id}")),
        ("origin".to_string(), "https://live.douyin.com".to_string()),
        ("accept".to_string(), "application/json, text/plain, */*".to_string()),
        ("cookie".to_string(), session.cookie.clone()),
    ];
    let reply = session_send(Method::GET, &url, headers, None).await?;
    if let Some(error) = risk_header_error(&reply.headers) {
        return Err(format!("抖音弹幕发送失败：{error}"));
    }
    if reply.status >= 400 {
        return Err(format!("抖音弹幕发送失败：HTTP {}", reply.status));
    }
    if reply.body.trim().is_empty() {
        return Err("抖音弹幕发送失败：抖音返回空响应".to_string());
    }
    let value: Value = serde_json::from_str(&reply.body)
        .map_err(|error| format!("抖音弹幕发送失败：{error}"))?;
    let code = value.get("status_code").and_then(Value::as_i64).unwrap_or(0);
    if code != 0 {
        return Err(format!(
            "抖音弹幕发送失败：{} ({code})",
            value
                .pointer("/data/message")
                .and_then(Value::as_str)
                .or_else(|| value.get("status_message").and_then(Value::as_str))
                .unwrap_or("请求被拒绝")
        ));
    }
    Ok(json!({
        "ok": true,
        "text": text,
        "messageId": value["data"]["msg_id"].to_string(),
    })
    .to_string())
}

async fn session_send_bytes(
    method: Method,
    url: &str,
    headers: Vec<(String, String)>,
) -> Result<(u16, HeaderMap, Vec<u8>), String> {
    let client = http_client()?;
    let mut request = client.request(method, url);
    for (key, value) in headers {
        request = request.header(key, value);
    }
    let response = request
        .send()
        .await
        .map_err(|error| format!("douyin request failed: {error}"))?;
    let status = response.status().as_u16();
    let headers = response.headers().clone();
    let bytes = response
        .bytes()
        .await
        .map_err(|error| format!("douyin response read failed: {error}"))?;
    Ok((status, headers, bytes.to_vec()))
}

fn query_form_url(base: &str, pairs: &[(String, String)]) -> String {
    let mut serializer = url::form_urlencoded::Serializer::new(String::new());
    serializer.extend_pairs(pairs.iter().map(|(key, value)| (key.as_str(), value.as_str())));
    let query = serializer.finish();
    if query.is_empty() {
        base.to_string()
    } else {
        format!("{base}?{query}")
    }
}

#[derive(Debug)]
enum LivePbValue {
    Varint(u64),
    Bytes(Vec<u8>),
}

fn live_pb_varint(data: &[u8], pos: &mut usize) -> Result<u64, String> {
    let mut value = 0u64;
    let mut shift = 0u32;
    while *pos < data.len() {
        let byte = data[*pos];
        *pos += 1;
        value |= ((byte & 0x7f) as u64) << shift;
        if byte < 0x80 {
            return Ok(value);
        }
        shift += 7;
        if shift >= 70 {
            break;
        }
    }
    Err("直播消息 protobuf varint 不完整".to_string())
}

fn live_pb_fields(data: &[u8]) -> Result<Vec<(u32, LivePbValue)>, String> {
    let mut out = Vec::new();
    let mut pos = 0usize;
    while pos < data.len() {
        let tag = live_pb_varint(data, &mut pos)?;
        let field = (tag >> 3) as u32;
        if field == 0 {
            return Err("直播消息包含非法 protobuf 字段".to_string());
        }
        match tag & 7 {
            0 => out.push((field, LivePbValue::Varint(live_pb_varint(data, &mut pos)?))),
            1 => {
                if pos + 8 > data.len() {
                    return Err("直播消息 fixed64 不完整".to_string());
                }
                pos += 8;
            }
            2 => {
                let len = live_pb_varint(data, &mut pos)? as usize;
                if pos.checked_add(len).is_none_or(|end| end > data.len()) {
                    return Err("直播消息 bytes 长度越界".to_string());
                }
                out.push((field, LivePbValue::Bytes(data[pos..pos + len].to_vec())));
                pos += len;
            }
            5 => {
                if pos + 4 > data.len() {
                    return Err("直播消息 fixed32 不完整".to_string());
                }
                pos += 4;
            }
            _ => return Err("直播消息包含不支持的 protobuf wire 类型".to_string()),
        }
    }
    Ok(out)
}

fn live_pb_bytes(fields: &[(u32, LivePbValue)], target: u32) -> Option<Vec<u8>> {
    fields.iter().find_map(|(field, value)| {
        if *field == target {
            if let LivePbValue::Bytes(bytes) = value {
                return Some(bytes.clone());
            }
        }
        None
    })
}

fn live_pb_varint_value(fields: &[(u32, LivePbValue)], target: u32) -> Option<u64> {
    fields.iter().find_map(|(field, value)| {
        if *field == target {
            if let LivePbValue::Varint(value) = value {
                return Some(*value);
            }
        }
        None
    })
}

/// Read recent Douyin live chat messages through the webcast IM fetch endpoint.
/// Returns `items`, the next cursor and the internal extension required by the
/// next poll.
pub async fn live_chat_json(
    room_id: String,
    cursor: String,
    internal_ext: String,
) -> Result<String, String> {
    let mut session = session_snapshot().ok_or_else(|| "需要先登录抖音".to_string())?;
    if !session.has_session_cookie() {
        return Err("需要先登录抖音".to_string());
    }
    let uid = if session
        .user_uid
        .as_deref()
        .is_none_or(|value| value.is_empty())
    {
        if let Err(error) = fetch_user_bootstrap(&mut session).await {
            eprintln!("douyin live bootstrap: {error}");
        }
        session.user_uid.clone().unwrap_or_default()
    } else {
        session.user_uid.clone().unwrap_or_default()
    };
    if uid.is_empty() {
        return Err("未取得抖音用户 ID，请刷新抖音登录后重试".to_string());
    }
    let ms_token = session
        .ms_token
        .clone()
        .filter(|value| !value.is_empty())
        .unwrap_or_else(ms_token);
    let browser_version = UA.strip_prefix("Mozilla/").unwrap_or(UA);
    let pairs = vec![
        ("resp_content_type".to_string(), "protobuf".to_string()),
        ("did_rule".to_string(), "3".to_string()),
        ("device_id".to_string(), String::new()),
        ("app_name".to_string(), "douyin_web".to_string()),
        ("endpoint".to_string(), "live_pc".to_string()),
        ("support_wrds".to_string(), "1".to_string()),
        ("user_unique_id".to_string(), uid),
        ("identity".to_string(), "audience".to_string()),
        ("need_persist_msg_count".to_string(), "15".to_string()),
        ("insert_task_id".to_string(), String::new()),
        ("live_reason".to_string(), String::new()),
        ("room_id".to_string(), room_id.clone()),
        ("version_code".to_string(), "180800".to_string()),
        ("last_rtt".to_string(), "0".to_string()),
        ("live_id".to_string(), "1".to_string()),
        ("aid".to_string(), "6383".to_string()),
        ("fetch_rule".to_string(), "1".to_string()),
        ("cursor".to_string(), cursor.clone()),
        ("internal_ext".to_string(), internal_ext.clone()),
        ("device_platform".to_string(), "web".to_string()),
        ("cookie_enabled".to_string(), "true".to_string()),
        ("screen_width".to_string(), "2560".to_string()),
        ("screen_height".to_string(), "1440".to_string()),
        ("browser_language".to_string(), "zh-CN".to_string()),
        ("browser_platform".to_string(), "Win32".to_string()),
        ("browser_name".to_string(), "Mozilla".to_string()),
        ("browser_version".to_string(), browser_version.to_string()),
        ("browser_online".to_string(), "true".to_string()),
        ("tz_name".to_string(), "Asia/Shanghai".to_string()),
        ("msToken".to_string(), ms_token),
    ];
    let query = query_form_url("", &pairs).trim_start_matches('?').to_string();
    let ab = douyin_sign::a_bogus_live(&query, "", UA);
    let url = format!(
        "https://live.douyin.com/webcast/im/fetch/?{query}&a_bogus={}",
        encode_component(&ab)
    );
    let headers = vec![
        ("user-agent".to_string(), UA.to_string()),
        ("referer".to_string(), "https://live.douyin.com/".to_string()),
        ("origin".to_string(), "https://live.douyin.com".to_string()),
        ("accept".to_string(), "*/*".to_string()),
        ("cookie".to_string(), session.cookie.clone()),
    ];
    let (status, response_headers, bytes) =
        session_send_bytes(Method::GET, &url, headers).await?;
    if let Some(error) = risk_header_error(&response_headers) {
        return Err(format!("抖音直播弹幕：{error}"));
    }
    if status >= 400 {
        let preview = String::from_utf8_lossy(&bytes[..bytes.len().min(200)]);
        return Err(format!("抖音直播弹幕：HTTP {status}: {}", preview.replace('\n', " ")));
    }
    if bytes.is_empty() {
        return Ok(json!({
            "items": [],
            "cursor": cursor,
            "internalExt": internal_ext,
        })
        .to_string());
    }
    let top = live_pb_fields(&bytes)?;
    let mut new_cursor = cursor;
    let mut new_internal = internal_ext;
    let mut items = Vec::new();
    for (field, value) in top {
        if field == 2 {
            if let LivePbValue::Bytes(value) = value {
                new_cursor = String::from_utf8_lossy(&value).to_string();
            }
        } else if field == 5 {
            if let LivePbValue::Bytes(value) = value {
                new_internal = String::from_utf8_lossy(&value).to_string();
            }
        } else if field == 1 {
            let LivePbValue::Bytes(message) = value else {
                continue;
            };
            let Ok(message_fields) = live_pb_fields(&message) else {
                continue;
            };
            let method = live_pb_bytes(&message_fields, 1)
                .map(|value| String::from_utf8_lossy(&value).to_string())
                .unwrap_or_default();
            if method != "WebcastChatMessage" && method != "WebcastChatMessageV2" {
                continue;
            }
            let Some(payload) = live_pb_bytes(&message_fields, 2) else {
                continue;
            };
            let Ok(payload_fields) = live_pb_fields(&payload) else {
                continue;
            };
            let text = live_pb_bytes(&payload_fields, 3)
                .map(|value| String::from_utf8_lossy(&value).to_string())
                .unwrap_or_default();
            if text.trim().is_empty() {
                continue;
            }
            let user_fields = live_pb_bytes(&payload_fields, 2)
                .and_then(|value| live_pb_fields(&value).ok())
                .unwrap_or_default();
            let nickname = live_pb_bytes(&user_fields, 3)
                .map(|value| String::from_utf8_lossy(&value).to_string())
                .unwrap_or_default();
            let user_id = live_pb_varint_value(&user_fields, 1)
                .map(|value| value.to_string())
                .unwrap_or_default();
            let sec_uid = live_pb_bytes(&user_fields, 46)
                .map(|value| String::from_utf8_lossy(&value).to_string())
                .unwrap_or_default();
            let avatar = live_pb_bytes(&user_fields, 9)
                .and_then(|value| live_pb_fields(&value).ok())
                .and_then(|fields| live_pb_bytes(&fields, 1))
                .map(|value| String::from_utf8_lossy(&value).to_string())
                .unwrap_or_default();
            let message_id = live_pb_varint_value(&message_fields, 3)
                .map(|value| value.to_string())
                .unwrap_or_default();
            items.push(json!({
                "id": message_id,
                "text": text,
                "uid": user_id,
                "secUid": sec_uid,
                "nickname": nickname,
                "avatar": avatar,
            }));
        }
    }
    Ok(json!({
        "items": items,
        "cursor": new_cursor,
        "internalExt": new_internal,
    })
    .to_string())
}

pub(crate) struct ImSendAuth {
    pub(crate) cookie: String,
    pub(crate) headers: Vec<(String, String)>,
    pub(crate) query: String,
    pub(crate) identity_security_token: Option<String>,
    pub(crate) identity_security_device_id: Option<String>,
    pub(crate) identity_security_error: Option<String>,
    pub(crate) own_uid: String,
}

async fn fetch_identity_security_token(
    session: &mut DouyinSession,
) -> Result<(String, String), String> {
    let csrf = fetch_web_csrf(session).await?;
    let path = "/passport/safe/get_identity_security_token/";
    let referer = "https://www.douyin.com/chat?isPopup=1";
    let trace_id = random_hex(4);
    let ms_token = session
        .ms_token
        .clone()
        .filter(|value| !value.is_empty())
        .unwrap_or_else(ms_token);
    let mut pairs: Vec<(String, String)> = [
        ("passport_jssdk_version", "4.2.3"),
        ("passport_jssdk_type", "lite"),
        ("is_from_ttaccountsdk", "1"),
        ("aid", "6383"),
        ("language", "zh"),
        ("scene", "web_im"),
        ("auto_retry_req", "0"),
        ("skip_verify", "false"),
        ("identity_token_force_get_tag", "0"),
        ("biz_trace_id", &trace_id),
        ("id_token_version", "1.2.10"),
        ("msToken", &ms_token),
    ]
    .into_iter()
    .map(|(key, value)| (key.to_string(), value.to_string()))
    .collect();
    let unsigned_query = encode_form_pairs(&pairs);
    let ab = douyin_sign::a_bogus_main(&unsigned_query, "", UA);
    push(&mut pairs, "a_bogus", ab);
    let query = encode_form_pairs(&pairs);
    let mut headers = web_write_headers(session, path, referer, &csrf, true)?;
    headers.retain(|(key, _)| key != "content-type" && key != "accept");
    headers.push((
        "accept".to_string(),
        "application/json, text/javascript".to_string(),
    ));
    let passport_csrf = cookie_value(&session.cookie, "passport_csrf_token")
        .or_else(|| cookie_value(&session.cookie, "passport_csrf_token_default"))
        .unwrap_or_default();
    headers.push(("x-tt-passport-csrf-token".to_string(), passport_csrf));
    headers.push(("x-tt-passport-trace-id".to_string(), trace_id));
    let url = format!("{HOME_URL}{path}?{query}");
    let reply = session_send(Method::GET, &url, headers, None).await?;
    if let Some(error) = risk_header_error(&reply.headers) {
        return Err(format!("身份安全 token 获取失败：{error}"));
    }
    if reply.status >= 400 {
        return Err(format!(
            "身份安全 token 获取失败：HTTP {}",
            reply.status
        ));
    }
    if reply.body.trim().is_empty() {
        return Err("身份安全 token 获取失败：抖音返回空响应".to_string());
    }
    let value: Value = serde_json::from_str(&reply.body)
        .map_err(|error| format!("身份安全 token 获取失败：返回非 JSON（{error}）"))?;
    let data = value.get("data").cloned().unwrap_or(Value::Null);
    let token = data
        .get("identity_security_token")
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_string();
    let device_id = data
        .get("device_id")
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_string();
    if token.is_empty() {
        let error_code = data.get("error_code").and_then(Value::as_i64).unwrap_or(0);
        let missing = ["UIFID", "passport_mfa_token", "x_tt_token", "passport_csrf_token"]
            .into_iter()
            .filter(|name| cookie_value(&session.cookie, name).is_none())
            .collect::<Vec<_>>()
            .join(", ");
        let hint = if error_code == 3 && !missing.is_empty() {
            format!("；当前会话缺少/未同步 Cookie：{missing}")
        } else {
            String::new()
        };
        return Err(format!(
            "身份安全 token 获取失败：{} (error_code={error_code}){hint}",
            value.get("message").and_then(Value::as_str).unwrap_or("")
        ));
    }
    Ok((token, device_id))
}

pub(crate) async fn prepare_im_send_auth() -> Result<ImSendAuth, String> {
    let mut session = session_snapshot().ok_or_else(|| "需要先登录抖音".to_string())?;
    if !session.has_session_cookie() {
        return Err("需要先登录抖音".to_string());
    }
    fetch_user_bootstrap(&mut session).await?;
    let fp = cookie_value(&session.cookie, "s_v_web_id")
        .ok_or_else(|| "抖音会话缺少 s_v_web_id".to_string())?;
    let csrf = fetch_web_csrf(&mut session).await?;
    let headers = web_write_headers(
        &session,
        "/v1/message/send",
        "https://www.douyin.com/",
        &csrf,
        true,
    )?;
    let ms_token = session
        .ms_token
        .clone()
        .filter(|value| !value.is_empty())
        .unwrap_or_else(ms_token);
    let base_query = encode_form_pairs(&[("msToken".to_string(), ms_token.clone())]);
    let ab = douyin_sign::a_bogus_main(&base_query, "", UA);
    let query = encode_form_pairs(&[
        ("msToken".to_string(), ms_token),
        ("a_bogus".to_string(), ab),
        ("verifyFp".to_string(), fp.clone()),
        ("fp".to_string(), fp),
    ]);
    let (identity_token, identity_device_id, identity_error) =
        match fetch_identity_security_token(&mut session).await {
            Ok((token, device)) => (Some(token), Some(device), None),
            Err(error) => (None, None, Some(error)),
        };
    let own_uid = session.user_uid.clone().unwrap_or_default();
    let cookie = session.cookie.clone();
    store_session(session);
    Ok(ImSendAuth {
        cookie,
        headers,
        query,
        identity_security_token: identity_token,
        identity_security_device_id: identity_device_id,
        identity_security_error: identity_error,
        own_uid,
    })
}

pub async fn comment_publish_json(
    aweme_id: String,
    text: String,
    reply_id: String,
    reply_to_reply_id: String,
) -> Result<String, String> {
    let aweme_id = aweme_id.trim().to_string();
    if aweme_id.is_empty() || !aweme_id.bytes().all(|b| b.is_ascii_digit()) {
        return Err("无效的抖音作品 ID".to_string());
    }
    let text = text.trim().to_string();
    if text.is_empty() || text.len() > 2048 {
        return Err("评论内容不能为空且不超过 2048 字节".to_string());
    }
    let reply_id = reply_id.trim().to_string();
    let reply_to_reply_id = reply_to_reply_id.trim().to_string();
    if !reply_id.is_empty() && !reply_id.bytes().all(|b| b.is_ascii_digit()) {
        return Err("无效的评论回复 ID".to_string());
    }
    if !reply_to_reply_id.is_empty()
        && !reply_to_reply_id.bytes().all(|b| b.is_ascii_digit())
    {
        return Err("无效的目标评论 ID".to_string());
    }
    let mut session = session_snapshot().ok_or_else(|| "需要先登录抖音".to_string())?;
    if !session.has_session_cookie() {
        return Err("需要先登录抖音".to_string());
    }
    fetch_user_bootstrap(&mut session).await?;
    let webid = session
        .webid
        .clone()
        .ok_or_else(|| "未取得抖音 webid".to_string())?;
    let user_uid = session
        .user_uid
        .clone()
        .ok_or_else(|| "未取得抖音 uid".to_string())?;
    let csrf = fetch_web_csrf(&mut session).await?;
    let fp = cookie_value(&session.cookie, "s_v_web_id")
        .ok_or_else(|| "抖音会话缺少 s_v_web_id".to_string())?;
    let ms_token = session
        .ms_token
        .clone()
        .filter(|v| !v.is_empty())
        .unwrap_or_else(ms_token);
    let mut pairs: Vec<(String, String)> = [
        ("app_name", "aweme"),
        ("enter_from", "video_detail"),
        ("previous_page", "video_detail"),
        ("device_platform", "webapp"),
        ("aid", "6383"),
        ("channel", "channel_pc_web"),
        ("pc_client_type", "1"),
        ("pc_libra_divert", "Windows"),
        ("update_version_code", "170400"),
        ("support_h265", "1"),
        ("support_dash", "1"),
        ("version_code", "170400"),
        ("version_name", "17.4.0"),
        ("cookie_enabled", "true"),
        ("screen_width", "2560"),
        ("screen_height", "1440"),
        ("browser_language", "zh-CN"),
        ("browser_platform", "Win32"),
        ("browser_name", "Chrome"),
        ("browser_version", "155.0.0.0"),
        ("browser_online", "true"),
        ("engine_name", "Blink"),
        ("engine_version", "155.0.0.0"),
        ("os_name", "Windows"),
        ("os_version", "10"),
        ("cpu_core_num", "20"),
        ("device_memory", "32"),
        ("platform", "PC"),
        ("downlink", "10"),
        ("effective_type", "4g"),
        ("round_trip_time", "50"),
        ("webid", &webid),
    ]
    .into_iter()
    .map(|(key, value)| (key.to_string(), value.to_string()))
    .collect();
    if let Some(uifid) = session_uifid(&session) {
        push(&mut pairs, "uifid", uifid);
    }
    push(&mut pairs, "verifyFp", fp.clone());
    push(&mut pairs, "fp", fp);
    push(&mut pairs, "msToken", ms_token);
    let mut body: Vec<(String, String)> = vec![("aweme_id".to_string(), aweme_id.clone())];
    if !reply_id.is_empty() {
        push(&mut body, "reply_id", reply_id);
    }
    if !reply_to_reply_id.is_empty() {
        push(&mut body, "reply_to_reply_id", reply_to_reply_id);
    }
    push(&mut body, "comment_send_celltime", "0");
    push(&mut body, "comment_video_celltime", "0");
    push(&mut body, "one_level_comment_rank", "-1");
    push(&mut body, "paste_edit_method", "non_paste");
    push(&mut body, "text", text);
    push(&mut body, "text_extra", "[]");
    let body_text = encode_form_pairs(&body);
    let query = encode_form_pairs(&pairs);
    let ab = douyin_sign::a_bogus_main(&query, &body_text, UA);
    push(&mut pairs, "a_bogus", ab);
    push(&mut pairs, "uid", md5_hex(&user_uid));
    let path = "/aweme/v1/web/comment/publish";
    let url = form_url(&format!("{HOME_URL}{path}"), &pairs);
    let headers = web_write_headers(
        &session,
        path,
        &format!("{HOME_URL}/video/{aweme_id}"),
        &csrf,
        true,
    )?;
    let reply = session_send(Method::POST, &url, headers, Some(body_text)).await?;
    apply_reply_to_session(&mut session, &reply);
    let logged_in = session.has_session_cookie();
    store_session(session);
    if let Some(error) = risk_header_error(&reply.headers) {
        return Err(format!("发评论失败：{error}"));
    }
    if reply.status >= 400 {
        return Err(format!("发评论失败：HTTP {}", reply.status));
    }
    if reply.body.trim().is_empty() {
        return Err("发评论失败：抖音返回空响应（可能触发风控）".to_string());
    }
    let value = json_body(&reply);
    let code = value
        .get("status_code")
        .and_then(Value::as_i64)
        .unwrap_or(-1);
    if code != 0 {
        let (detail, suffix) = match code {
            8 => ("抖音登录态已失效，请点“重新登录”后再试".to_string(), String::new()),
            20003 => ("抖音风控拦截，请稍后重试".to_string(), String::new()),
            _ => (
                value
                    .get("status_msg")
                    .and_then(Value::as_str)
                    .unwrap_or("抖音拒绝评论")
                    .to_string(),
                if logged_in { String::new() } else { "，登录态已失效".to_string() },
            ),
        };
        return Ok(json!({
            "code": code,
            "message": format!("{detail}{suffix}"),
        })
        .to_string());
    }
    let raw_comment = value
        .get("comment")
        .or_else(|| value.get("reply_comment"))
        .cloned()
        .unwrap_or(Value::Null);
    let comment = if raw_comment.is_object() {
        crate::douyin::normalize_comment_item(&raw_comment)
    } else {
        Value::Null
    };
    Ok(json!({
        "code": 0,
        "message": "",
        "comment": comment,
    })
    .to_string())
}

/// Delete one's own Douyin comment (used for cleanup and future UI).
pub async fn comment_delete_json(
    aweme_id: String,
    comment_id: String,
) -> Result<String, String> {
    let aweme_id = aweme_id.trim().to_string();
    let comment_id = comment_id.trim().to_string();
    if aweme_id.is_empty() || !aweme_id.bytes().all(|b| b.is_ascii_digit()) {
        return Err("无效的抖音作品 ID".to_string());
    }
    if comment_id.is_empty() || !comment_id.bytes().all(|b| b.is_ascii_digit()) {
        return Err("无效的抖音评论 ID".to_string());
    }
    let mut session = session_snapshot().ok_or_else(|| "需要先登录抖音".to_string())?;
    if !session.has_session_cookie() {
        return Err("需要先登录抖音".to_string());
    }
    fetch_user_bootstrap(&mut session).await?;
    let webid = session
        .webid
        .clone()
        .ok_or_else(|| "未取得抖音 webid".to_string())?;
    let user_uid = session
        .user_uid
        .clone()
        .ok_or_else(|| "未取得抖音 uid".to_string())?;
    let csrf = fetch_web_csrf(&mut session).await?;
    let fp = cookie_value(&session.cookie, "s_v_web_id")
        .ok_or_else(|| "抖音会话缺少 s_v_web_id".to_string())?;
    let ms_token = session
        .ms_token
        .clone()
        .filter(|v| !v.is_empty())
        .unwrap_or_else(ms_token);
    let mut pairs = BROWSER_PARAMS
        .iter()
        .map(|(key, value)| (key.to_string(), value.to_string()))
        .collect::<Vec<_>>();
    push(&mut pairs, "webid", webid);
    if let Some(uifid) = session_uifid(&session) {
        push(&mut pairs, "uifid", uifid);
    }
    push(&mut pairs, "verifyFp", fp.clone());
    push(&mut pairs, "fp", fp);
    push(&mut pairs, "msToken", ms_token);
    push(&mut pairs, "cid", comment_id.clone());
    push(&mut pairs, "channel_id", "0".to_string());
    push(&mut pairs, "app_name", "aweme".to_string());
    let query = encode_form_pairs(&pairs);
    let ab = douyin_sign::a_bogus_main(&query, "", UA);
    push(&mut pairs, "a_bogus", ab);
    push(&mut pairs, "uid", md5_hex(&user_uid));
    let path = "/aweme/v1/web/comment/delete";
    let url = form_url(&format!("{HOME_URL}{path}"), &pairs);
    let headers = web_write_headers(
        &session,
        path,
        &format!("{HOME_URL}/video/{aweme_id}"),
        &csrf,
        true,
    )?;
    let reply = session_send(Method::POST, &url, headers, Some(String::new())).await?;
    apply_reply_to_session(&mut session, &reply);
    let logged_in = session.has_session_cookie();
    store_session(session);
    if let Some(error) = risk_header_error(&reply.headers) {
        return Err(format!("删除评论失败：{error}"));
    }
    if reply.status >= 400 {
        return Err(format!("删除评论失败：HTTP {}", reply.status));
    }
    if reply.body.trim().is_empty() {
        return Err("删除评论失败：抖音返回空响应（可能触发风控）".to_string());
    }
    let value = json_body(&reply);
    let code = value
        .get("status_code")
        .and_then(Value::as_i64)
        .unwrap_or(-1);
    if code != 0 {
        let detail = value
            .get("status_msg")
            .and_then(Value::as_str)
            .unwrap_or("抖音拒绝删除请求");
        let suffix = if logged_in { "" } else { "，登录态已失效" };
        return Err(format!("删除评论失败：{detail} ({code}){suffix}"));
    }
    Ok(json!({"ok": true, "statusCode": code}).to_string())
}

pub async fn like_json(aweme_id: String, like: bool) -> Result<String, String> {
    let aweme_id = aweme_id.trim().to_string();
    if aweme_id.is_empty() || !aweme_id.bytes().all(|b| b.is_ascii_digit()) {
        return Err("无效的抖音作品 ID".to_string());
    }
    let mut session = session_snapshot().ok_or_else(|| "需要先登录抖音".to_string())?;
    if !session.has_session_cookie() {
        return Err("需要先登录抖音".to_string());
    }
    fetch_user_bootstrap(&mut session).await?;
    let webid = session
        .webid
        .clone()
        .ok_or_else(|| "未取得抖音 webid".to_string())?;
    let user_uid = session
        .user_uid
        .clone()
        .ok_or_else(|| "未取得抖音 uid".to_string())?;
    let csrf = fetch_web_csrf(&mut session).await?;
    let fp = cookie_value(&session.cookie, "s_v_web_id")
        .ok_or_else(|| "抖音会话缺少 s_v_web_id".to_string())?;
    let ms_token = session
        .ms_token
        .clone()
        .filter(|v| !v.is_empty())
        .unwrap_or_else(ms_token);
    let mut pairs = BROWSER_PARAMS
        .iter()
        .map(|(key, value)| (key.to_string(), value.to_string()))
        .collect::<Vec<_>>();
    push(&mut pairs, "webid", webid);
    if let Some(uifid) = session_uifid(&session) {
        push(&mut pairs, "uifid", uifid);
    }
    push(&mut pairs, "verifyFp", fp.clone());
    push(&mut pairs, "fp", fp);
    push(&mut pairs, "msToken", ms_token);
    let body = vec![
        ("aweme_id".to_string(), aweme_id.clone()),
        ("item_type".to_string(), "0".to_string()),
        ("type".to_string(), if like { "1" } else { "0" }.to_string()),
    ];
    let body_text = encode_form_pairs(&body);
    let query = encode_form_pairs(&pairs);
    let ab = douyin_sign::a_bogus_main(&query, &body_text, UA);
    push(&mut pairs, "a_bogus", ab);
    push(&mut pairs, "uid", md5_hex(&user_uid));
    let url = form_url(
        &format!("{HOME_URL}/aweme/v1/web/commit/item/digg/"),
        &pairs,
    );
    let headers = web_write_headers(
        &session,
        "/aweme/v1/web/commit/item/digg/",
        &format!("{HOME_URL}/discover?modal_id={aweme_id}"),
        &csrf,
        false,
    )?;
    let reply = session_send(Method::POST, &url, headers, Some(body_text)).await?;
    apply_reply_to_session(&mut session, &reply);
    let logged_in = session.has_session_cookie();
    store_session(session);
    if let Some(error) = risk_header_error(&reply.headers) {
        return Err(format!("点赞失败：{error}"));
    }
    if reply.status >= 400 {
        return Err(format!("点赞失败：HTTP {}", reply.status));
    }
    if reply.body.trim().is_empty() {
        return Err("点赞失败：抖音返回空响应（可能触发风控）".to_string());
    }
    let value = json_body(&reply);
    let code = value
        .get("status_code")
        .and_then(Value::as_i64)
        .unwrap_or(-1);
    if code != 0 {
        let (detail, suffix) = match code {
            8 => ("抖音登录态已失效，请点“重新登录”后再试".to_string(), String::new()),
            20003 => ("抖音风控拦截，请稍后重试".to_string(), String::new()),
            _ => (
                value
                    .get("status_msg")
                    .and_then(Value::as_str)
                    .unwrap_or("抖音拒绝请求")
                    .to_string(),
                if logged_in { String::new() } else { "，登录态已失效".to_string() },
            ),
        };
        return Err(format!("点赞失败：{detail} ({code}){suffix}"));
    }
    Ok(json!({
        "ok": true,
        "liked": like,
        "statusCode": code,
    })
    .to_string())
}

/// Like or unlike a Douyin comment with the current web-cookie session.
/// The comment digg endpoint (unlike comment publishing) does not need the
/// TicketGuard client-data proof for a normal web session.
pub async fn comment_digg_json(
    aweme_id: String,
    comment_id: String,
    like: bool,
) -> Result<String, String> {
    let aweme_id = aweme_id.trim().to_string();
    let comment_id = comment_id.trim().to_string();
    if aweme_id.is_empty() || !aweme_id.bytes().all(|b| b.is_ascii_digit()) {
        return Err("无效的抖音作品 ID".to_string());
    }
    if comment_id.is_empty() || !comment_id.bytes().all(|b| b.is_ascii_digit()) {
        return Err("无效的抖音评论 ID".to_string());
    }
    let mut session = session_snapshot().ok_or_else(|| "需要先登录抖音".to_string())?;
    if !session.has_session_cookie() {
        return Err("需要先登录抖音".to_string());
    }
    fetch_user_bootstrap(&mut session).await?;
    let webid = session
        .webid
        .clone()
        .ok_or_else(|| "未取得抖音 webid".to_string())?;
    let user_uid = session
        .user_uid
        .clone()
        .ok_or_else(|| "未取得抖音 uid".to_string())?;
    let csrf = fetch_web_csrf(&mut session).await?;
    let fp = cookie_value(&session.cookie, "s_v_web_id")
        .ok_or_else(|| "抖音会话缺少 s_v_web_id".to_string())?;
    let ms_token = session
        .ms_token
        .clone()
        .filter(|v| !v.is_empty())
        .unwrap_or_else(ms_token);
    let mut pairs = BROWSER_PARAMS
        .iter()
        .map(|(key, value)| (key.to_string(), value.to_string()))
        .collect::<Vec<_>>();
    push(&mut pairs, "webid", webid);
    if let Some(uifid) = session_uifid(&session) {
        push(&mut pairs, "uifid", uifid);
    }
    push(&mut pairs, "verifyFp", fp.clone());
    push(&mut pairs, "fp", fp);
    push(&mut pairs, "msToken", ms_token);
    // The web client puts the comment-dig like parameters in both the query
    // string and the form body.  A cancel uses digg_type=2 (not 0), which the
    // endpoint rejects with status_code=5 as "invalid parameters".
    let body = vec![
        ("cid".to_string(), comment_id.clone()),
        ("aweme_id".to_string(), aweme_id.clone()),
        ("digg_type".to_string(), if like { "1" } else { "2" }.to_string()),
        ("channel_id".to_string(), "0".to_string()),
        ("app_name".to_string(), "aweme".to_string()),
        ("item_type".to_string(), "0".to_string()),
    ];
    pairs.extend(body.iter().cloned());
    let body_text = encode_form_pairs(&body);
    let query = encode_form_pairs(&pairs);
    let ab = douyin_sign::a_bogus_main(&query, &body_text, UA);
    push(&mut pairs, "a_bogus", ab);
    push(&mut pairs, "uid", md5_hex(&user_uid));
    let path = "/aweme/v1/web/comment/digg";
    let url = form_url(&format!("{HOME_URL}{path}"), &pairs);
    let headers = web_write_headers(
        &session,
        path,
        &format!("{HOME_URL}/video/{aweme_id}"),
        &csrf,
        false,
    )?;
    let reply = session_send(Method::POST, &url, headers, Some(body_text)).await?;
    apply_reply_to_session(&mut session, &reply);
    let logged_in = session.has_session_cookie();
    store_session(session);
    if let Some(error) = risk_header_error(&reply.headers) {
        return Err(format!("评论点赞失败：{error}"));
    }
    if reply.status >= 400 {
        return Err(format!("评论点赞失败：HTTP {}", reply.status));
    }
    if reply.body.trim().is_empty() {
        return Err("评论点赞失败：抖音返回空响应（可能触发风控）".to_string());
    }
    let value = json_body(&reply);
    let code = value
        .get("status_code")
        .and_then(Value::as_i64)
        .unwrap_or(-1);
    if code != 0 {
        let (detail, suffix) = match code {
            8 => ("抖音登录态已失效，请点“重新登录”后再试".to_string(), String::new()),
            20003 => ("抖音风控拦截，请稍后重试".to_string(), String::new()),
            _ => (
                value
                    .get("status_msg")
                    .and_then(Value::as_str)
                    .unwrap_or("抖音拒绝请求")
                    .to_string(),
                if logged_in { String::new() } else { "，登录态已失效".to_string() },
            ),
        };
        return Err(format!("评论点赞失败：{detail} ({code}){suffix}"));
    }
    Ok(json!({"ok": true, "liked": like, "statusCode": code}).to_string())
}

pub async fn follow_json(
    sec_user_id: String,
    user_id: String,
    follow: bool,
) -> Result<String, String> {
    let sec_user_id = sec_user_id.trim().to_string();
    let user_id = user_id.trim().to_string();
    if sec_user_id.is_empty() && user_id.is_empty() {
        return Err("关注需要作者 user_id 或 sec_user_id".to_string());
    }
    if !user_id.is_empty() && !user_id.bytes().all(|b| b.is_ascii_digit()) {
        return Err("无效的抖音用户 ID".to_string());
    }
    let mut session = session_snapshot().ok_or_else(|| "需要先登录抖音".to_string())?;
    if !session.has_session_cookie() {
        return Err("需要先登录抖音".to_string());
    }
    fetch_user_bootstrap(&mut session).await?;
    let webid = session
        .webid
        .clone()
        .ok_or_else(|| "未取得抖音 webid".to_string())?;
    let user_uid = session
        .user_uid
        .clone()
        .ok_or_else(|| "未取得抖音 uid".to_string())?;
    let csrf = fetch_web_csrf(&mut session).await?;
    let fp = cookie_value(&session.cookie, "s_v_web_id")
        .ok_or_else(|| "抖音会话缺少 s_v_web_id".to_string())?;
    let ms_token = session
        .ms_token
        .clone()
        .filter(|v| !v.is_empty())
        .unwrap_or_else(ms_token);
    let mut pairs = BROWSER_PARAMS
        .iter()
        .map(|(key, value)| (key.to_string(), value.to_string()))
        .collect::<Vec<_>>();
    push(&mut pairs, "webid", webid);
    if let Some(uifid) = session_uifid(&session) {
        push(&mut pairs, "uifid", uifid);
    }
    push(&mut pairs, "verifyFp", fp.clone());
    push(&mut pairs, "fp", fp);
    push(&mut pairs, "msToken", ms_token);
    let mut body = vec![
        ("type".to_string(), if follow { "1" } else { "0" }.to_string()),
    ];
    if !user_id.is_empty() {
        body.push(("user_id".to_string(), user_id.clone()));
    }
    if !sec_user_id.is_empty() {
        body.push(("sec_user_id".to_string(), sec_user_id.clone()));
    }
    let body_text = encode_form_pairs(&body);
    let query = encode_form_pairs(&pairs);
    let ab = douyin_sign::a_bogus_main(&query, &body_text, UA);
    push(&mut pairs, "a_bogus", ab);
    push(&mut pairs, "uid", md5_hex(&user_uid));
    let path = "/aweme/v1/web/commit/follow/user/";
    let url = form_url(&format!("{HOME_URL}{path}"), &pairs);
    let referer = if sec_user_id.is_empty() {
        format!("{HOME_URL}/")
    } else {
        format!("{HOME_URL}/user/{sec_user_id}")
    };
    let headers = web_write_headers(&session, path, &referer, &csrf, true)?;
    let reply = session_send(Method::POST, &url, headers, Some(body_text)).await?;
    apply_reply_to_session(&mut session, &reply);
    let logged_in = session.has_session_cookie();
    store_session(session);
    if let Some(error) = risk_header_error(&reply.headers) {
        return Err(format!("关注失败：{error}"));
    }
    if reply.status >= 400 {
        return Err(format!("关注失败：HTTP {}", reply.status));
    }
    if reply.body.trim().is_empty() {
        return Err("关注失败：抖音返回空响应（可能触发风控）".to_string());
    }
    let value = json_body(&reply);
    let code = value
        .get("status_code")
        .and_then(Value::as_i64)
        .unwrap_or(-1);
    if code != 0 {
        let (detail, suffix) = match code {
            8 => ("抖音登录态已失效，请点“重新登录”后再试".to_string(), String::new()),
            20003 => ("抖音风控拦截，请稍后重试".to_string(), String::new()),
            _ => (
                value
                    .get("status_msg")
                    .and_then(Value::as_str)
                    .unwrap_or("抖音拒绝请求")
                    .to_string(),
                if logged_in { String::new() } else { "，登录态已失效".to_string() },
            ),
        };
        return Err(format!("关注失败：{detail} ({code}){suffix}"));
    }
    Ok(json!({
        "ok": true,
        "following": follow,
        "statusCode": code,
    })
    .to_string())
}


#[cfg(test)]
mod live_hls_tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn douyin_live_prefers_hd1_map() {
        let room = json!({
            "stream_url": {
                "hls_pull_url": "https://pull.example/full.m3u8",
                "hls_pull_url_map": {
                    "FULL_HD1": "https://pull.example/full.m3u8",
                    "HD1": "https://pull.example/hd.m3u8",
                    "SD1": "https://pull.example/sd.m3u8"
                }
            }
        });
        assert_eq!(douyin_live_hls(&room), "https://pull.example/hd.m3u8");
    }

    #[test]
    fn douyin_live_hls_falls_back_to_generic_url() {
        let room = json!({
            "stream_url": {
                "hls_pull_url": "http://pull.example/live.m3u8"
            }
        });
        assert_eq!(douyin_live_hls(&room), "https://pull.example/live.m3u8");
    }

    #[test]
    fn douyin_live_urls_preserve_available_renditions() {
        let room = json!({
            "stream_url": {
                "hls_pull_url": "http://pull.example/generic.m3u8",
                "hls_pull_url_map": {
                    "FULL_HD1": "http://pull.example/full.m3u8",
                    "HD1": "http://pull.example/hd.m3u8",
                    "SD1": "http://pull.example/sd.m3u8",
                    "SD2": "http://pull.example/ld.m3u8"
                }
            }
        });
        let urls = douyin_live_urls(&room);
        assert_eq!(urls["FULL_HD1"], "https://pull.example/full.m3u8");
        assert_eq!(urls["HD1"], "https://pull.example/hd.m3u8");
        assert_eq!(urls["SD1"], "https://pull.example/sd.m3u8");
        assert_eq!(urls["SD2"], "https://pull.example/ld.m3u8");
    }

    #[test]
    fn douyin_live_urls_fall_back_to_generic_hd() {
        let room = json!({
            "stream_url": {
                "hls_pull_url": "http://pull.example/generic.m3u8"
            }
        });
        let urls = douyin_live_urls(&room);
        assert_eq!(urls["HD1"], "https://pull.example/generic.m3u8");
    }
}

#[cfg(test)]
mod ticket_guard_tests {
    use super::{status_json, ticket_guard_ready, DouyinKey, DouyinSession};

    fn session_with_cert(cert: Option<&str>) -> DouyinSession {
        DouyinSession {
            schema: 1,
            cookie: "sessionid=test".to_string(),
            key: DouyinKey::generate().unwrap(),
            ticket: "ticket".to_string(),
            ts_sign: "ts-sign".to_string(),
            client_cert: "pub.client".to_string(),
            server_cert: cert.map(str::to_string),
            sec_ts: None,
            ms_token: None,
            webid: None,
            user_uid: None,
            created_at: 0,
        }
    }

    #[test]
    fn session_has_ticket_guard_requires_server_cert() {
        assert_eq!(status_json(Some(&session_with_cert(None)))["hasTicketGuard"], false);
        assert_eq!(
            status_json(Some(&session_with_cert(Some("cert"))))["hasTicketGuard"],
            true
        );
    }

    #[test]
    fn ticket_guard_requires_ticket_sign_and_server_cert() {
        assert!(ticket_guard_ready("t", "s", Some("cert")));
        assert!(!ticket_guard_ready("", "s", Some("cert")));
        assert!(!ticket_guard_ready("t", "", Some("cert")));
        assert!(!ticket_guard_ready("t", "s", None));
        assert!(!ticket_guard_ready("t", "s", Some("")));
    }
}

#[cfg(test)]
mod sms_login_tests {
    use super::{passport_encrypt, passport_error_code, sms_code, sms_phone};
    use serde_json::json;

    #[test]
    fn sms_phone_formats_mainland_number() {
        assert_eq!(sms_phone("13800000000").unwrap(), "+86 13800000000");
        assert_eq!(sms_phone("+86 13800000000").unwrap(), "+86 13800000000");
        assert!(sms_phone("12800000000").is_err());
        assert!(sms_phone("1380000").is_err());
        assert!(sms_phone("23800000000").is_err());
    }

    #[test]
    fn sms_code_requires_six_digits() {
        assert_eq!(sms_code("123456").unwrap(), "123456");
        assert!(sms_code("12345").is_err());
        assert!(sms_code("12345a").is_err());
    }

    #[test]
    fn passport_encrypts_sms_type_to_browser_value() {
        assert_eq!(passport_encrypt("24"), "3731");
    }

    #[test]
    fn passport_error_code_reads_nested_and_top_level() {
        assert_eq!(passport_error_code(&json!({"data": {"error_code": 1003}})), 1003);
        assert_eq!(passport_error_code(&json!({"error_code": 2046})), 2046);
        assert_eq!(passport_error_code(&json!({"message": "success"})), 0);
    }
}
