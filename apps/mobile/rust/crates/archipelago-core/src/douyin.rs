//! Douyin web client for the browser-facing endpoints.
//!
//! Feed and comment reads use the web page's signed query format. An
//! anonymous visitor cookie (`ttwid` + `UIFID_TEMP`) is minted on demand so the
//! app can browse without forcing a login.

use std::time::{Duration, SystemTime, UNIX_EPOCH};

use reqwest::redirect::Policy;
use serde_json::Value;

use crate::douyin_sign;

const UA: &str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/155.0.0.0 Safari/537.36";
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

static GUEST_COOKIE: std::sync::OnceLock<tokio::sync::Mutex<Option<String>>> =
    std::sync::OnceLock::new();

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

fn cookie_value<'a>(cookie: &'a str, names: &[&str]) -> Option<&'a str> {
    names.iter().find_map(|expected| {
        cookie.split(';').find_map(|part| {
            let (name, value) = part.trim().split_once('=')?;
            (name == *expected && !value.is_empty()).then_some(value)
        })
    })
}

fn uifid_from_cookie(cookie: &str) -> Option<String> {
    cookie_value(
        cookie,
        &[
            "uifid",
            "uifid_temp",
            "uifidtemp",
            "UIFID",
            "UIFID_TEMP",
            "UIFIDTEMP",
        ],
    )
    .filter(|v| v.len() >= 32)
    .map(str::to_owned)
}

async fn fetch_guest_cookie() -> Result<String, String> {
    let client = reqwest::Client::builder()
        .redirect(Policy::none())
        .timeout(Duration::from_secs(30))
        .build()
        .map_err(|e| format!("douyin client: {e}"))?;
    let resp = client
        .get("https://live.douyin.com/")
        .header("User-Agent", UA)
        .header("Accept-Language", "zh-CN,zh;q=0.9")
        .send()
        .await
        .map_err(|e| format!("douyin guest request: {e}"))?;
    if !resp.status().is_success() {
        return Err(format!("douyin guest http {}", resp.status().as_u16()));
    }
    let ttwid = header_cookie(&resp, "ttwid");
    let uifid = header_cookie(&resp, "UIFID_TEMP");
    match (ttwid, uifid) {
        (Some(ttwid), Some(uifid)) if uifid.len() >= 32 => {
            Ok(format!("ttwid={ttwid}; UIFID_TEMP={uifid}"))
        }
        _ => Err("douyin guest cookie missing ttwid/UIFID_TEMP".to_string()),
    }
}

fn header_cookie(resp: &reqwest::Response, name: &str) -> Option<String> {
    resp.headers()
        .get_all(reqwest::header::SET_COOKIE)
        .iter()
        .filter_map(|v| v.to_str().ok())
        .filter_map(|v| v.split(';').next())
        .filter_map(|pair| pair.split_once('='))
        .find(|(key, _)| *key == name)
        .map(|(_, value)| value.to_string())
}

async fn ensure_guest_cookie() -> Result<String, String> {
    let cell = GUEST_COOKIE.get_or_init(|| tokio::sync::Mutex::new(None));
    let mut guard = cell.lock().await;
    if let Some(cookie) = guard.as_ref() {
        return Ok(cookie.clone());
    }
    let cookie = fetch_guest_cookie().await?;
    *guard = Some(cookie.clone());
    Ok(cookie)
}

fn encode_pairs(pairs: &[(String, String)]) -> String {
    pairs
        .iter()
        .map(|(k, v)| {
            format!(
                "{}={}",
                url::form_urlencoded::byte_serialize(k.as_bytes()).collect::<String>(),
                url::form_urlencoded::byte_serialize(v.as_bytes()).collect::<String>(),
            )
        })
        .collect::<Vec<_>>()
        .join("&")
}

struct SignedRequest {
    url: String,
    headers: Vec<(String, String)>,
}

fn browser_params(version_code: &str, version_name: &str) -> Vec<(String, String)> {
    BROWSER_PARAMS
        .iter()
        .map(|(key, value)| {
            let value = match *key {
                "version_code" => version_code,
                "version_name" => version_name,
                _ => value,
            };
            (key.to_string(), value.to_string())
        })
        .collect()
}

/// Some browser routes put verifyFp/fp after a_bogus. Their optional
/// x-secsdk-web-signature is computed last, covering the whole query.
async fn signed_request_after_verify(
    path: &str,
    params: &[(String, String)],
    cookie: &str,
    referer: &str,
    version_code: &str,
    version_name: &str,
    web_sign: bool,
) -> Result<SignedRequest, String> {
    let uifid = uifid_from_cookie(cookie).ok_or_else(|| "douyin cookie has no UIFID".to_string())?;
    let verify_fp = cookie_value(cookie, &["s_v_web_id"])
        .map(str::to_owned)
        .unwrap_or_else(|| douyin_sign::verify_fp(now_ms()));
    let mut query_pairs = browser_params(version_code, version_name);
    query_pairs.push(("uifid".to_string(), uifid.clone()));
    query_pairs.extend(params.iter().cloned());
    query_pairs.push(("msToken".to_string(), douyin_sign::ms_token(107)));
    let query = encode_pairs(&query_pairs);
    let ab = douyin_sign::a_bogus_main(&query, "", UA);
    let mut signed_query = format!(
        "{query}&a_bogus={}&verifyFp={}&fp={}",
        url::form_urlencoded::byte_serialize(ab.as_bytes()).collect::<String>(),
        url::form_urlencoded::byte_serialize(verify_fp.as_bytes()).collect::<String>(),
        url::form_urlencoded::byte_serialize(verify_fp.as_bytes()).collect::<String>(),
    );
    let mut signature = None;
    let mut expire = None;
    if web_sign {
        let timestamp = now_ms() / 1000;
        let signed = douyin_sign::web_signature(&signed_query, &uifid, timestamp)?;
        let (_, sig) = signed
            .rsplit_once("&x-secsdk-web-signature=")
            .ok_or_else(|| "web signature missing".to_string())?;
        signature = Some(sig.to_string());
        expire = Some(timestamp.to_string());
        signed_query = signed;
    }
    let mut headers = vec![
        ("Referer".to_string(), referer.to_string()),
        ("Accept".to_string(), "application/json, text/plain, */*".to_string()),
        ("Accept-Language".to_string(), "zh-CN,zh;q=0.9,en;q=0.8".to_string()),
        ("x-tt-argus".to_string(), "1".to_string()),
        ("uifid".to_string(), uifid),
    ];
    if let Some(sig) = signature {
        headers.push(("x-secsdk-web-signature".to_string(), sig));
    }
    if let Some(expire) = expire {
        headers.push(("x-secsdk-web-expire".to_string(), expire));
    }
    Ok(SignedRequest {
        url: format!("https://www.douyin.com{path}?{signed_query}"),
        headers,
    })
}

async fn signed_request(
    path: &str,
    params: &[(String, String)],
    form: Option<&[(String, String)]>,
    cookie: &str,
    web_sign: bool,
    referer: &str,
) -> Result<SignedRequest, String> {
    let uifid = uifid_from_cookie(cookie).ok_or_else(|| "douyin cookie has no UIFID".to_string())?;
    let body = form
        .map(|fields| encode_pairs(fields))
        .unwrap_or_default();
    let verify_fp = cookie_value(cookie, &["s_v_web_id"])
        .map(str::to_owned)
        .unwrap_or_else(|| douyin_sign::verify_fp(now_ms()));

    let mut query_pairs: Vec<(String, String)> = BROWSER_PARAMS
        .iter()
        .map(|(k, v)| (k.to_string(), v.to_string()))
        .collect();
    if web_sign {
        query_pairs.push(("uifid".to_string(), uifid.clone()));
    }
    query_pairs.extend(params.iter().cloned());
    query_pairs.push(("msToken".to_string(), douyin_sign::ms_token(107)));
    query_pairs.push(("verifyFp".to_string(), verify_fp.clone()));
    if web_sign {
        query_pairs.push(("fp".to_string(), verify_fp));
    }
    let query = encode_pairs(&query_pairs);
    let ab = douyin_sign::a_bogus_main(&query, &body, UA);
    let mut signed_query = format!(
        "{query}&a_bogus={}",
        url::form_urlencoded::byte_serialize(ab.as_bytes()).collect::<String>()
    );
    let mut signature = None;
    let mut expire = None;
    if web_sign {
        let timestamp = now_ms() / 1000;
        let signed = douyin_sign::web_signature(&signed_query, &uifid, timestamp)?;
        let (_, sig) = signed
            .rsplit_once("&x-secsdk-web-signature=")
            .ok_or_else(|| "web signature missing".to_string())?;
        signature = Some(sig.to_string());
        expire = Some(timestamp.to_string());
        signed_query = signed;
    }

    let mut headers = vec![
        ("Referer".to_string(), referer.to_string()),
        ("Accept".to_string(), "application/json, text/plain, */*".to_string()),
        ("Accept-Language".to_string(), "zh-CN,zh;q=0.9,en;q=0.8".to_string()),
        ("x-tt-argus".to_string(), "1".to_string()),
        ("uifid".to_string(), uifid),
    ];
    if let Some(sig) = signature {
        headers.push(("x-secsdk-web-signature".to_string(), sig));
    }
    if let Some(expire) = expire {
        headers.push(("x-secsdk-web-expire".to_string(), expire));
    }
    if let Some(fields) = form {
        headers.push((
            "Content-Type".to_string(),
            "application/x-www-form-urlencoded".to_string(),
        ));
        headers.push((
            "x-ss-stub".to_string(),
            format!("{:X}", md5::compute(&body)),
        ));
        headers.push(("Origin".to_string(), "https://www.douyin.com".to_string()));
        let _ = fields;
    }
    Ok(SignedRequest {
        url: format!("https://www.douyin.com{path}?{signed_query}"),
        headers,
    })
}

/// Replies have a stricter a_bogus layout: no uifid in the signed query and
/// verifyFp/fp are appended after a_bogus instead of being part of the hash.
async fn reply_request(
    path: &str,
    params: &[(String, String)],
    cookie: &str,
    referer: &str,
) -> Result<SignedRequest, String> {
    let uifid = uifid_from_cookie(cookie);
    let verify_fp = cookie_value(cookie, &["s_v_web_id"])
        .map(str::to_owned)
        .unwrap_or_else(|| douyin_sign::verify_fp(now_ms()));
    let mut query_pairs: Vec<(String, String)> = BROWSER_PARAMS
        .iter()
        .map(|(k, v)| {
            if *k == "round_trip_time" {
                (k.to_string(), "0".to_string())
            } else {
                (k.to_string(), v.to_string())
            }
        })
        .collect();
    query_pairs.extend(params.iter().cloned());
    query_pairs.push(("msToken".to_string(), douyin_sign::ms_token(107)));
    let query = encode_pairs(&query_pairs);
    let ab = douyin_sign::a_bogus_main_v20(&query, "", UA);
    let signed_query = format!(
        "{query}&a_bogus={}&verifyFp={}&fp={}",
        url::form_urlencoded::byte_serialize(ab.as_bytes()).collect::<String>(),
        url::form_urlencoded::byte_serialize(verify_fp.as_bytes()).collect::<String>(),
        url::form_urlencoded::byte_serialize(verify_fp.as_bytes()).collect::<String>(),
    );
    let mut headers = vec![
        ("Referer".to_string(), referer.to_string()),
        ("Accept".to_string(), "application/json, text/plain, */*".to_string()),
        ("Accept-Language".to_string(), "zh-CN,zh;q=0.9,en;q=0.8".to_string()),
        ("x-tt-argus".to_string(), "1".to_string()),
    ];
    if let Some(uifid) = uifid {
        headers.push(("uifid".to_string(), uifid));
    }
    Ok(SignedRequest {
        url: format!("https://www.douyin.com{path}?{signed_query}"),
        headers,
    })
}

async fn send(
    method: reqwest::Method,
    signed: SignedRequest,
    cookie: &str,
    body: Option<String>,
) -> Result<Value, String> {
    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(30))
        .redirect(Policy::none())
        .build()
        .map_err(|e| format!("douyin client: {e}"))?;
    let mut req = client
        .request(method, &signed.url)
        .header("User-Agent", UA);
    for (name, value) in signed.headers {
        req = req.header(name, value);
    }
    if !cookie.is_empty() {
        req = req.header("Cookie", cookie);
    }
    if let Some(body) = body {
        req = req.body(body);
    }
    let resp = req.send().await.map_err(|e| format!("douyin request: {e}"))?;
    let status = resp.status();
    let text = resp.text().await.map_err(|e| format!("douyin body: {e}"))?;
    if !status.is_success() {
        return Err(format!(
            "douyin http {}: {}",
            status.as_u16(),
            text.chars().take(200).collect::<String>()
        ));
    }
    let mut stream = serde_json::Deserializer::from_str(&text).into_iter::<Value>();
    let value = stream
        .next()
        .ok_or_else(|| format!("douyin empty response: {}", text.chars().take(200).collect::<String>()))?
        .map_err(|e| format!("douyin json: {e}: {}", text.chars().take(200).collect::<String>()))?;
    Ok(value)
}

/// The "精选" web module feed (POST), whose recommendation set is mostly
/// portrait videos, unlike the PC tab feed that skews to landscape mid/long
/// videos.
pub async fn module_feed_json(cookie: String, refresh_index: u32) -> Result<String, String> {
    let cookie = if cookie.trim().is_empty() {
        ensure_guest_cookie().await?
    } else {
        cookie
    };
    let params = vec![
        ("device_platform".to_string(), "webapp".to_string()),
        ("aid".to_string(), "6383".to_string()),
        ("channel".to_string(), "channel_pc_web".to_string()),
        ("module_id".to_string(), "3003101".to_string()),
        ("count".to_string(), "20".to_string()),
        ("refresh_index".to_string(), refresh_index.max(1).to_string()),
        ("refer_type".to_string(), "10".to_string()),
        ("pull_type".to_string(), "0".to_string()),
        ("use_lite_type".to_string(), "2".to_string()),
        ("pre_item_ids".to_string(), String::new()),
    ];
    let signed = signed_request(
        "/aweme/v2/web/module/feed/",
        &params,
        Some(&[]),
        &cookie,
        true,
        "https://www.douyin.com/",
    )
    .await?;
    let value = send(reqwest::Method::POST, signed, &cookie, Some(String::new())).await?;
    serde_json::to_string(&value).map_err(|e| e.to_string())
}

pub async fn feed_json(cookie: String, refresh_index: u32) -> Result<String, String> {
    let cookie = if cookie.trim().is_empty() {
        ensure_guest_cookie().await?
    } else {
        cookie
    };
    let params = vec![
        ("refresh_index".to_string(), refresh_index.max(1).to_string()),
        ("count".to_string(), "20".to_string()),
        ("tag_id".to_string(), String::new()),
        ("share_aweme_id".to_string(), String::new()),
        ("live_insert_type".to_string(), String::new()),
        ("video_type_select".to_string(), "1".to_string()),
        (
            "aweme_pc_rec_raw_data".to_string(),
            r#"{"is_client":"false"}"#.to_string(),
        ),
        ("globalwid".to_string(), String::new()),
        ("pull_type".to_string(), String::new()),
        ("min_window".to_string(), String::new()),
        ("free_right".to_string(), String::new()),
        ("ug_source".to_string(), String::new()),
        ("creative_id".to_string(), String::new()),
    ];
    let signed = signed_request(
        "/aweme/v1/web/tab/feed/",
        &params,
        None,
        &cookie,
        true,
        "https://www.douyin.com/",
    )
    .await?;
    let value = send(reqwest::Method::GET, signed, &cookie, None).await?;
    check_status(&value)?;
    Ok(serde_json::to_string(&value).map_err(|e| e.to_string())?)
}

/// Fetch a single Douyin work and select its video URL for the requested quality.
/// Used when the quality preference changes while a video is active.
pub async fn video_detail_json(
    cookie: String,
    aweme_id: String,
    quality: u32,
) -> Result<String, String> {
    let aweme_id = aweme_id.trim().to_string();
    if aweme_id.is_empty() || !aweme_id.bytes().all(|b| b.is_ascii_digit()) {
        return Err("无效的抖音作品 ID".to_string());
    }
    let cookie = if cookie.trim().is_empty() {
        ensure_guest_cookie().await?
    } else {
        cookie
    };
    let params = vec![("aweme_id".to_string(), aweme_id.clone())];
    let signed = signed_request(
        "/aweme/v1/web/aweme/detail/",
        &params,
        None,
        &cookie,
        true,
        &format!("https://www.douyin.com/video/{aweme_id}"),
    )
    .await?;
    let value = send(reqwest::Method::GET, signed, &cookie, None).await?;
    check_status(&value)?;
    let item = value
        .get("aweme_detail")
        .or_else(|| value.get("aweme_detail").and_then(|v| v.get("aweme_detail")))
        .ok_or_else(|| "抖音作品详情缺少 aweme_detail".to_string())?;
    let normalized = normalize_feed_item(item, quality)
        .ok_or_else(|| "抖音作品没有可用清晰度".to_string())?;
    serde_json::to_string(&serde_json::json!({"item": normalized, "status_code": 0}))
        .map_err(|e| e.to_string())
}

pub async fn comments_json(
    cookie: String,
    aweme_id: String,
    cursor: u64,
    count: u32,
) -> Result<String, String> {
    let cookie = if cookie.trim().is_empty() {
        ensure_guest_cookie().await?
    } else {
        cookie
    };
    let params = vec![
        ("aweme_id".to_string(), aweme_id),
        ("cursor".to_string(), cursor.to_string()),
        ("count".to_string(), count.clamp(1, 50).to_string()),
    ];
    let signed = signed_request(
        "/aweme/v1/web/comment/list/",
        &params,
        None,
        &cookie,
        true,
        "https://www.douyin.com/",
    )
    .await?;
    let value = send(reqwest::Method::GET, signed, &cookie, None).await?;
    check_status(&value)?;
    Ok(serde_json::to_string(&value).map_err(|e| e.to_string())?)
}

pub async fn comment_replies_json(
    cookie: String,
    aweme_id: String,
    comment_id: String,
    cursor: u64,
    count: u32,
) -> Result<String, String> {
    let cookie = if cookie.trim().is_empty() {
        ensure_guest_cookie().await?
    } else {
        cookie
    };
    let params = vec![
        ("item_id".to_string(), aweme_id),
        ("comment_id".to_string(), comment_id),
        ("cursor".to_string(), cursor.to_string()),
        ("count".to_string(), count.clamp(1, 50).to_string()),
        ("item_type".to_string(), "0".to_string()),
        ("cut_version".to_string(), "1".to_string()),
    ];
    let signed = reply_request(
        "/aweme/v1/web/comment/list/reply/",
        &params,
        &cookie,
        "https://www.douyin.com/",
    )
    .await?;
    let value = send(reqwest::Method::GET, signed, &cookie, None).await?;
    check_status(&value)?;
    Ok(serde_json::to_string(&value).map_err(|e| e.to_string())?)
}

fn value_text(value: &Value) -> String {
    match value {
        Value::String(s) => s.clone(),
        Value::Number(n) => n.to_string(),
        _ => String::new(),
    }
}

fn first_url(value: &Value) -> String {
    value["url_list"]
        .as_array()
        .and_then(|list| list.first())
        .and_then(Value::as_str)
        .unwrap_or_default()
        .to_string()
}

fn normalize_url(raw: &str) -> String {
    if raw.starts_with("//") {
        format!("https:{raw}")
    } else if raw.starts_with("http://") {
        raw.replace("http://", "https://")
    } else {
        raw.to_string()
    }
}

fn pick_play_url(node: &Value) -> Option<String> {
    let urls = node["url_list"].as_array()?;
    let mut fallback: Option<String> = None;
    for value in urls {
        let Some(url) = value.as_str() else { continue };
        if url.contains("/aweme/v1/play/") {
            return Some(url.to_string());
        }
        if fallback.is_none() {
            fallback = Some(url.to_string());
        }
    }
    fallback
}

fn select_video_url(video: &Value, quality: u32) -> Option<(String, String)> {
    let gears: &[&str] = if quality >= 80 {
        &["normal_1080_0", "1080_1_1"]
    } else if quality >= 64 {
        &["normal_720_0", "720_1_1", "low_720_0"]
    } else {
        &["normal_540_0", "normal_480_0"]
    };
    if let Some(bits) = video["bit_rate"].as_array() {
        for gear in gears {
            if let Some(bit) = bits
                .iter()
                .find(|bit| bit["gear_name"].as_str() == Some(*gear))
            {
                if let Some(url) = pick_play_url(&bit["play_addr"]) {
                    return Some((url, (*gear).to_string()));
                }
            }
        }
    }
    let mut fallback = String::new();
    for key in ["play_addr_h264", "play_addr", "play_addr_265"] {
        if let Some(url) = pick_play_url(&video[key]) {
            if url.contains("/aweme/v1/play/") {
                return Some((url, String::new()));
            }
            if fallback.is_empty() {
                fallback = url;
            }
        }
    }
    if fallback.is_empty() {
        None
    } else {
        Some((fallback, String::new()))
    }
}

fn douyin_tags(item: &Value) -> Vec<String> {
    let mut tags = Vec::new();
    let mut seen = std::collections::HashSet::new();
    if let Some(extras) = item["text_extra"].as_array() {
        for extra in extras {
            let name = extra["hashtag_name"].as_str().unwrap_or_default().trim();
            if !name.is_empty() && seen.insert(name.to_string()) {
                tags.push(name.trim_start_matches('#').to_string());
            }
        }
    }
    if tags.is_empty() {
        let text = item["desc"]
            .as_str()
            .or_else(|| item["item_title"].as_str())
            .unwrap_or_default();
        for part in text.split('#').skip(1) {
            let name = part.split_whitespace().next().unwrap_or_default().trim();
            if !name.is_empty() && seen.insert(name.to_string()) {
                tags.push(name.to_string());
            }
        }
    }
    tags
}

fn normalize_live_feed_item(item: &Value) -> Option<Value> {
    let raw = item
        .pointer("/cell_room/rawdata")
        .and_then(Value::as_str)?;
    let room: Value = serde_json::from_str(raw).ok()?;
    let room_id = room["id_str"]
        .as_str()
        .map(str::to_string)
        .or_else(|| room["id"].as_i64().map(|value| value.to_string()))
        .unwrap_or_default();
    if room_id.is_empty() {
        return None;
    }
    let owner = &room["owner"];
    let title = room["title"].as_str().unwrap_or_default();
    let anchor = owner["nickname"].as_str().unwrap_or_default();
    let avatar = owner
        .pointer("/avatar_thumb/url_list/0")
        .and_then(Value::as_str)
        .unwrap_or_default();
    let cover = room
        .pointer("/cover/url_list/0")
        .and_then(Value::as_str)
        .unwrap_or_default();
    let online = room
        .pointer("/stats/user_count_str")
        .and_then(Value::as_str)
        .and_then(|value| value.parse::<i64>().ok())
        .or_else(|| room["user_count"].as_i64())
        .unwrap_or(0);
    let hls = crate::douyin_login::douyin_live_hls(&room);
    let urls = crate::douyin_login::douyin_live_urls(&room);
    let orientation = room
        .pointer("/stream_url/stream_orientation")
        .and_then(Value::as_i64)
        .unwrap_or(1);
    let host_uid = owner["id_str"]
        .as_str()
        .map(str::to_string)
        .or_else(|| owner["id"].as_i64().map(|value| value.to_string()))
        .unwrap_or_default();
    let web_rid = owner["web_rid"].as_str().unwrap_or_default();
    let started_at = room["create_time"].as_i64().unwrap_or(0);
    let live = serde_json::json!({
        "platform": "douyin",
        "room_id": room_id,
        "web_rid": web_rid,
        "title": title,
        "anchor": anchor,
        "avatar": normalize_url(avatar),
        "cover": normalize_url(cover),
        "online": online,
        "video_url": normalize_url(&hls),
        "video_urls": urls,
        "orientation": orientation,
        "started_at": started_at,
        "host_uid": host_uid,
    });
    Some(serde_json::json!({
        "platform": "douyin",
        "id": room_id,
        "aweme_id": room_id,
        "aweme_type": 101,
        "content_type": "live",
        "title": title,
        "author_name": anchor,
        "author_avatar": normalize_url(avatar),
        "author_id": owner["sec_uid"].as_str().unwrap_or_default(),
        "author_uid": host_uid,
        "follow_status": owner["follow_status"].as_i64().unwrap_or(0),
        "cover": normalize_url(cover),
        "video_url": normalize_url(&hls),
        "selected_quality": "HD1",
        "duration_ms": 0,
        "width": 0,
        "height": 0,
        "tags": [],
        "like_count": 0,
        "comment_count": 0,
        "share_count": 0,
        "liked": false,
        "create_time": started_at,
        "live": live,
    }))
}

/// True when the payload has an empty/null-like marker value.
fn has_marker(value: &Value) -> bool {
    match value {
        Value::Null => false,
        Value::Bool(flag) => *flag,
        Value::Number(number) => number.as_i64().unwrap_or(0) != 0,
        Value::String(text) => {
            let text = text.trim();
            !text.is_empty()
                && text != "0"
                && text != "null"
                && text != "{}"
                && text != "[]"
        }
        Value::Array(items) => !items.is_empty(),
        Value::Object(map) => !map.is_empty(),
    }
}

/// Detect Douyin ad/promoted cards. The web tab feed normally sets
/// `is_ads=1`, but the module/follow feeds also expose promoted videos with
/// `ad_aweme_source` and commerce authorization; `is_ads` is false there.
fn is_douyin_ad(item: &Value) -> bool {
    if item["is_ads"].as_i64() == Some(1) || item["is_ads"].as_bool() == Some(true) {
        return true;
    }
    if item["is_ad"].as_bool() == Some(true) {
        return true;
    }
    for key in ["ad_aweme_source", "raw_ad_data", "promotions", "ad_info"] {
        if let Some(value) = item.get(key) {
            if has_marker(value) {
                return true;
            }
        }
    }
    if let Some(commerce) = item.get("commerce_info") {
        if commerce.get("ad_auth_status").and_then(Value::as_i64).unwrap_or(0) > 0 {
            return true;
        }
    }
    false
}

fn normalize_feed_item(item: &Value, quality: u32) -> Option<Value> {
    if is_douyin_ad(item) {
        return None;
    }
    if item["aweme_type"].as_i64() == Some(101)
        || item
            .pointer("/cell_room/rawdata")
            .and_then(Value::as_str)
            .is_some()
    {
        return normalize_live_feed_item(item);
    }
    let id = value_text(&item["aweme_id"]);
    if id.is_empty() {
        return None;
    }
    let video = item.get("video")?;
    let (video_url, selected_quality) = select_video_url(video, quality)?;
    let author = &item["author"];
    let details = &item["statistics"];
    let cover = {
        let cover = first_url(&video["cover"]);
        if cover.is_empty() {
            first_url(&video["origin_cover"])
        } else {
            cover
        }
    };
    let title = {
        let desc = item["desc"].as_str().unwrap_or_default();
        if desc.len() > 400 {
            desc.chars().take(400).collect::<String>()
        } else {
            desc.to_string()
        }
    };
    Some(serde_json::json!({
        "platform": "douyin",
        "id": id,
        "title": if title.is_empty() { value_text(&item["item_title"]) } else { title },
        "author_name": author["nickname"].as_str().unwrap_or_default(),
        "author_avatar": normalize_url(&first_url(&author["avatar_thumb"])),
        "author_id": author["sec_uid"].as_str().unwrap_or_default(),
        "author_uid": value_text(&author["uid"]),
        "follow_status": author["follow_status"].as_i64().unwrap_or(0),
        "follower_status": author["follower_status"].as_i64().unwrap_or(0),
        "mutual": author["follow_status"].as_i64().unwrap_or(0) == 1
            && author["follower_status"].as_i64().unwrap_or(0) == 1,
        "cover": normalize_url(&cover),
        "video_url": normalize_url(&video_url),
        "selected_quality": selected_quality,
        "duration_ms": video["duration"].as_i64().unwrap_or(0),
        "width": video["width"].as_i64().unwrap_or(0),
        "height": video["height"].as_i64().unwrap_or(0),
        "aweme_type": item["aweme_type"].as_i64().unwrap_or(0),
        "tags": douyin_tags(item),
        "content_type": "video",
        "like_count": details["digg_count"].as_i64().unwrap_or(0),
        "comment_count": details["comment_count"].as_i64().unwrap_or(0),
        "share_count": details["share_count"].as_i64().unwrap_or(0),
        "liked": item["user_digged"].as_i64().unwrap_or(0) == 1,
        "create_time": item["create_time"].as_i64().unwrap_or(0),
    }))
}

pub(crate) fn normalize_comment_item(item: &Value) -> Value {
    let user = &item["user"];
    let region = item["ip_label"]
        .as_str()
        .or_else(|| item["ip_location"].as_str())
        .unwrap_or_default()
        .trim();
    // Douyin stores the thread root in reply_id and the actual nested target in
    // reply_to_reply_id. Expose the immediate parent, matching Bilibili's
    // `parent` semantics, so the UI can render "author ▸ target" accurately.
    let reply_to = value_text(&item["reply_to_reply_id"]);
    let parent = if reply_to.is_empty() || reply_to == "0" {
        value_text(&item["reply_id"])
    } else {
        reply_to
    };
    serde_json::json!({
        "id": value_text(&item["cid"]),
        "text": item["text"].as_str().unwrap_or_default(),
        "like_count": item["digg_count"].as_i64().unwrap_or(0),
        "reply_count": item["reply_comment_total"].as_i64().unwrap_or(0),
        "ctime": item["create_time"].as_i64().unwrap_or(0),
        "user_name": user["nickname"].as_str().unwrap_or_default(),
        "user_avatar": normalize_url(&first_url(&user["avatar_thumb"])),
        "user_id": value_text(&user["uid"]),
        "user_sec_uid": user["sec_uid"].as_str().unwrap_or_default(),
        "region": region,
        "liked": item["user_digged"].as_i64().unwrap_or(0) == 1,
        "root": value_text(&item["root_comment_id"]),
        "parent": parent,
        "reply_to_name": item["reply_to_username"].as_str().unwrap_or_default(),
    })
}

/// Normalized recommendation items (skips non-video cards and duplicates are
/// left for the caller to de-duplicate by `id`).
/// Normalized items from the mostly-portrait web "精选" module feed.
pub async fn module_feed_items_json(
    cookie: String,
    refresh_index: u32,
    quality: u32,
) -> Result<String, String> {
    let raw = module_feed_json(cookie, refresh_index).await?;
    let value: Value = serde_json::from_str(&raw).map_err(|e| e.to_string())?;
    let items: Vec<Value> = value["aweme_list"]
        .as_array()
        .map(|list| {
            list.iter()
                .filter(|item| item["is_ads"].as_i64() != Some(1))
                .filter_map(|item| normalize_feed_item(item, quality))
                .collect()
        })
        .unwrap_or_default();
    let out = serde_json::json!({
        "items": items,
        "has_more": value["has_more"].as_i64().unwrap_or(0) != 0,
    });
    serde_json::to_string(&out).map_err(|e| e.to_string())
}

pub async fn feed_items_json(
    cookie: String,
    refresh_index: u32,
    quality: u32,
) -> Result<String, String> {
    let raw = feed_json(cookie, refresh_index).await?;
    let value: Value = serde_json::from_str(&raw).map_err(|e| e.to_string())?;
    let items: Vec<Value> = value["aweme_list"]
        .as_array()
        .map(|list| {
            list.iter()
                .filter(|item| item["is_ads"].as_i64() != Some(1))
                .filter_map(|item| normalize_feed_item(item, quality))
                .collect()
        })
        .unwrap_or_default();
    let out = serde_json::json!({
        "items": items,
        "has_more": value["has_more"].as_i64().unwrap_or(0) != 0,
    });
    serde_json::to_string(&out).map_err(|e| e.to_string())
}

/// One page of the logged-in Douyin web following feed.
///
/// The web client calls `aweme/v1/web/follow/feed/` with `level=1`,
/// `pull_type=0` on the first page and `pull_type=2` when paging. Items are
/// normalized exactly like the recommendation feed so they can be merged with
/// the Bilibili following feed.
pub async fn following_feed_items_json(
    cookie: String,
    cursor: String,
    quality: u32,
) -> Result<String, String> {
    let cookie = cookie.trim().to_string();
    if cookie.is_empty() {
        return Err("需要先登录抖音".to_string());
    }
    let cursor = cursor.trim().to_string();
    if !cursor.is_empty() && !cursor.bytes().all(|b| b.is_ascii_digit()) {
        return Err("无效的抖音关注流游标".to_string());
    }
    let cursor_value = if cursor.is_empty() { "0" } else { cursor.as_str() };
    let params = vec![
        ("cursor".to_string(), cursor_value.to_string()),
        ("level".to_string(), "1".to_string()),
        ("count".to_string(), "20".to_string()),
        (
            "pull_type".to_string(),
            if cursor_value == "0" { "0" } else { "2" }.to_string(),
        ),
    ];
    let signed = signed_request(
        "/aweme/v1/web/follow/feed/",
        &params,
        None,
        &cookie,
        true,
        "https://www.douyin.com/",
    )
    .await?;
    let value = send(reqwest::Method::GET, signed, &cookie, None).await?;
    check_status(&value)?;
    let nodes = value["data"].as_array().cloned().unwrap_or_default();
    let mut items = Vec::new();
    for node in &nodes {
        let aweme = node
            .get("aweme")
            .or_else(|| node.get("aweme_info"))
            .unwrap_or(node);
        if let Some(item) = normalize_feed_item(aweme, quality) {
            items.push(item);
        }
    }
    let has_more = value["has_more"]
        .as_i64()
        .map(|v| v != 0)
        .or_else(|| value["has_more"].as_bool())
        .unwrap_or(false);
    let out = serde_json::json!({
        "items": items,
        "has_more": has_more,
        "next": value_text(&value["cursor"]),
    });
    serde_json::to_string(&out).map_err(|e| e.to_string())
}

/// Normalized top-level comment page.
pub async fn comments_page_json(
    cookie: String,
    aweme_id: String,
    cursor: String,
    count: u32,
) -> Result<String, String> {
    let cursor = cursor.parse::<u64>().unwrap_or(0);
    let raw = comments_json(cookie, aweme_id, cursor, count).await?;
    let value: Value = serde_json::from_str(&raw).map_err(|e| e.to_string())?;
    let items: Vec<Value> = value["comments"]
        .as_array()
        .map(|list| list.iter().map(normalize_comment_item).collect())
        .unwrap_or_default();
    let out = serde_json::json!({
        "items": items,
        "total": value["total"].as_i64().unwrap_or(0),
        "has_more": value["has_more"].as_i64().unwrap_or(0) != 0,
        "next": value_text(&value["cursor"]),
    });
    serde_json::to_string(&out).map_err(|e| e.to_string())
}

/// Normalized second-level reply page for one comment.
pub async fn replies_page_json(
    cookie: String,
    aweme_id: String,
    comment_id: String,
    cursor: String,
    count: u32,
) -> Result<String, String> {
    let cursor = cursor.parse::<u64>().unwrap_or(0);
    let raw = comment_replies_json(cookie, aweme_id, comment_id, cursor, count).await?;
    let value: Value = serde_json::from_str(&raw).map_err(|e| e.to_string())?;
    let items: Vec<Value> = value["comments"]
        .as_array()
        .map(|list| list.iter().map(normalize_comment_item).collect())
        .unwrap_or_default();
    let out = serde_json::json!({
        "items": items,
        "total": value["total"].as_i64().unwrap_or(0),
        "has_more": value["has_more"].as_i64().unwrap_or(0) != 0,
        "next": value_text(&value["cursor"]),
    });
    serde_json::to_string(&out).map_err(|e| e.to_string())
}

/// Author profile + a page of their videos for the profile screen.
pub async fn author_json(
    sec_uid: String,
    cookie: String,
    cursor: String,
    count: u32,
    quality: u32,
) -> Result<String, String> {
    let sec_uid = sec_uid.trim().to_string();
    if sec_uid.is_empty() {
        return Err("invalid sec_uid".to_string());
    }
    let cookie = if cookie.trim().is_empty() {
        ensure_guest_cookie().await?
    } else {
        cookie
    };
    let profile_params = vec![
        ("publish_video_strategy_type".to_string(), "2".to_string()),
        ("source".to_string(), "channel_pc_web".to_string()),
        ("sec_user_id".to_string(), sec_uid.clone()),
        ("personal_center_strategy".to_string(), "1".to_string()),
        ("profile_other_record_enable".to_string(), "1".to_string()),
        ("land_to".to_string(), "1".to_string()),
    ];
    let profile_request = signed_request_after_verify(
        "/aweme/v1/web/user/profile/other/",
        &profile_params,
        &cookie,
        &format!("https://www.douyin.com/user/{sec_uid}"),
        "170400",
        "17.4.0",
        true,
    )
    .await?;
    let profile_value = send(
        reqwest::Method::GET,
        profile_request,
        &cookie,
        None,
    )
    .await?;
    check_status(&profile_value)?;

    let cursor = cursor.trim().to_string();
    let first_page = cursor.is_empty() || cursor == "0";
    let post_params = vec![
        ("sec_user_id".to_string(), sec_uid.clone()),
        ("max_cursor".to_string(), if first_page { "0".to_string() } else { cursor }),
        ("locate_query".to_string(), "false".to_string()),
        ("show_live_replay_strategy".to_string(), "1".to_string()),
        ("need_time_list".to_string(), if first_page { "1" } else { "0" }.to_string()),
        ("time_list_query".to_string(), "0".to_string()),
        ("whale_cut_token".to_string(), String::new()),
        ("cut_version".to_string(), "1".to_string()),
        ("count".to_string(), count.clamp(1, 30).to_string()),
        ("publish_video_strategy_type".to_string(), "2".to_string()),
        ("from_user_page".to_string(), "1".to_string()),
    ];
    let post_request = signed_request_after_verify(
        "/aweme/v1/web/aweme/post/",
        &post_params,
        &cookie,
        &format!("https://www.douyin.com/user/{sec_uid}"),
        "290100",
        "29.1.0",
        true,
    )
    .await?;
    let post_value = send(reqwest::Method::GET, post_request, &cookie, None).await?;
    check_status(&post_value)?;

    let user = &profile_value["user"];
    let name = user["nickname"].as_str().unwrap_or_default().to_string();
    let avatar = normalize_url(&first_url(&user["avatar_thumb"]));
    let followed = user["follow_status"].as_i64().unwrap_or(0) != 0;
    let videos: Vec<Value> = post_value["aweme_list"]
        .as_array()
        .map(|list| {
            list.iter()
                .filter_map(|item| normalize_feed_item(item, quality))
                .collect::<Vec<_>>()
        })
        .unwrap_or_default();
    let next = value_text(&post_value["max_cursor"]);
    let has_more = post_value["has_more"].as_i64().unwrap_or(0) != 0;
    let out = serde_json::json!({
        "profile": {
            "platform": "douyin",
            "id": sec_uid,
            "name": name,
            "avatar": avatar,
            "signature": user["signature"].as_str().unwrap_or_default(),
            "follower_count": user["follower_count"].as_i64().unwrap_or(0),
            "following_count": user["following_count"].as_i64().unwrap_or(0),
            "video_count": user["aweme_count"].as_i64().unwrap_or(0),
            "liked_count": user["total_favorited"].as_i64().unwrap_or(0),
            "followed": followed,
            "follow_available": false,
            "is_self": false,
        },
        "videos": videos,
        "has_more": has_more && !next.is_empty(),
        "next": if has_more { next } else { String::new() },
        "total": post_value["aweme_list"].as_array().map_or(0, |v| v.len()),
    });
    serde_json::to_string(&out).map_err(|e| e.to_string())
}

/// Resolve the browser play endpoint to the final CDN URL. The OHOS player
/// does not follow the 302 reliably, so hand it the direct media URL.
pub async fn notices_raw_json(group: u32, count: u32) -> Result<String, String> {
    let (cookie, _uid) = crate::douyin_login::im_identity().await?;
    let params = vec![
        ("is_new_notice".to_string(), "1".to_string()),
        ("is_mark_read".to_string(), "0".to_string()),
        ("notice_group".to_string(), group.to_string()),
        ("count".to_string(), count.to_string()),
        ("min_time".to_string(), "0".to_string()),
        ("max_time".to_string(), "0".to_string()),
    ];
    let signed = signed_request(
        "/aweme/v1/web/notice/",
        &params,
        None,
        &cookie,
        true,
        "https://www.douyin.com/?recommend=1",
    )
    .await?;
    let value = send(reqwest::Method::GET, signed, &cookie, None).await?;
    serde_json::to_string(&value).map_err(|e| e.to_string())
}

pub async fn resolve_play_url(url: String) -> Result<String, String> {
    let mut current = url::Url::parse(&url).map_err(|e| format!("play url: {e}"))?;
    let client = reqwest::Client::builder()
        .redirect(Policy::none())
        .timeout(Duration::from_secs(20))
        .build()
        .map_err(|e| format!("douyin client: {e}"))?;
    for _ in 0..4 {
        let resp = client
            .get(current.clone())
            .header("User-Agent", UA)
            .header("Referer", "https://www.douyin.com/")
            .header("Range", "bytes=0-1")
            .send()
            .await
            .map_err(|e| format!("douyin play: {e}"))?;
        let status = resp.status();
        if let Some(location) = resp
            .headers()
            .get(reqwest::header::LOCATION)
            .and_then(|value| value.to_str().ok())
        {
            current = current
                .join(location)
                .map_err(|e| format!("play redirect: {e}"))?;
            continue;
        }
        if status.is_success() {
            return Ok(current.to_string());
        }
        return Err(format!("douyin play http {}", status.as_u16()));
    }
    Err("douyin play: too many redirects".to_string())
}

fn check_status(value: &Value) -> Result<(), String> {
    let status = value["status_code"].as_i64().unwrap_or(0);
    if status != 0 {
        return Err(format!(
            "douyin status_code={status}: {}",
            value["status_msg"].as_str().unwrap_or("")
        ));
    }
    Ok(())
}

fn notice_actor(value: &Value) -> (String, String) {
    let name = value["nickname"].as_str().unwrap_or_default().to_string();
    let avatar = normalize_url(&first_url(&value["avatar_thumb"]));
    (name, avatar)
}

/// Normalized like/reply/follow reminders, grouped from the web notice API.
pub async fn notifications_json() -> Result<String, String> {
    let mut out: Vec<Value> = Vec::new();
    let mut errors: Vec<String> = Vec::new();
    let mut seen: std::collections::HashSet<String> = std::collections::HashSet::new();

    for (group, kind) in [(3u32, "like"), (2u32, "reply"), (401u32, "follow")] {
        let raw = match notices_raw_json(group, 20).await {
            Ok(raw) => raw,
            Err(error) => {
                errors.push(format!("{kind}: {error}"));
                continue;
            }
        };
        let value: Value = match serde_json::from_str(&raw) {
            Ok(value) => value,
            Err(error) => {
                errors.push(format!("{kind}: {error}"));
                continue;
            }
        };
        if value["status_code"].as_i64().unwrap_or(0) != 0 {
            errors.push(format!(
                "{kind}: status {}",
                value["status_code"].as_i64().unwrap_or(-1)
            ));
            continue;
        }
        for item in value["notice_list_v2"]
            .as_array()
            .into_iter()
            .flatten()
        {
            let id = item["nid_str"]
                .as_str()
                .filter(|value| !value.is_empty())
                .map(str::to_string)
                .unwrap_or_else(|| item["nid"].as_i64().unwrap_or(0).to_string());
            if !seen.insert(format!("{kind}:{id}")) {
                continue;
            }
            let timestamp = item["create_time"].as_u64().unwrap_or(0) * 1000;
            if kind == "like" {
                let digg = &item["digg"];
                let Some(user) = digg["from_user"]
                    .as_array()
                    .and_then(|users| users.first())
                else {
                    continue;
                };
                let (name, avatar) = notice_actor(user);
                let comment = digg["comment"]["text"].as_str().unwrap_or_default();
                let is_comment = !comment.is_empty();
                let target = if is_comment {
                    comment
                } else {
                    digg["aweme"]["desc"].as_str().unwrap_or_default()
                };
                let aweme_id = item["aweme_id"].as_str().unwrap_or_default();
                out.push(serde_json::json!({
                    "id": format!("like:{id}"),
                    "platform": "douyin",
                    "type": "like",
                    "userName": name,
                    "userAvatar": avatar,
                    "text": if is_comment { "赞了你的评论" } else { "赞了你的视频" },
                    "content": target,
                    "targetTitle": target,
                    "targetUrl": if aweme_id.is_empty() || aweme_id == "0" { String::new() } else { format!("https://www.douyin.com/video/{aweme_id}") },
                    "timestampMs": timestamp,
                    "userCount": digg["merge_count"].as_u64().unwrap_or(1),
                }));
            } else if kind == "reply" {
                let block = &item["comment"];
                let reply = &block["comment"];
                let Some(user) = reply.get("user") else {
                    continue;
                };
                let (name, avatar) = notice_actor(user);
                let aweme_id = item["aweme_id"].as_str().unwrap_or_default();
                out.push(serde_json::json!({
                    "id": format!("reply:{id}"),
                    "platform": "douyin",
                    "type": "reply",
                    "userName": name,
                    "userAvatar": avatar,
                    "text": "回复了你",
                    "content": reply["text"].as_str().unwrap_or_default(),
                    "targetTitle": block["aweme"]["desc"].as_str().unwrap_or_default(),
                    "targetUrl": if aweme_id.is_empty() || aweme_id == "0" { String::new() } else { format!("https://www.douyin.com/video/{aweme_id}") },
                    "timestampMs": timestamp,
                    "userCount": 1,
                }));
            } else {
                let follow = &item["follow"];
                let Some(user) = follow["from_user"].as_object().map(|_| &follow["from_user"]) else {
                    continue;
                };
                let (name, avatar) = notice_actor(user);
                let sec_uid = user["sec_uid"].as_str().unwrap_or_default();
                out.push(serde_json::json!({
                    "id": format!("follow:{id}"),
                    "platform": "douyin",
                    "type": "follow",
                    "userName": name,
                    "userAvatar": avatar,
                    "text": follow["content"].as_str().filter(|value| !value.is_empty()).unwrap_or("关注了你"),
                    "content": "",
                    "targetTitle": "",
                    "targetUrl": if sec_uid.is_empty() { String::new() } else { format!("https://www.douyin.com/user/{sec_uid}") },
                    "timestampMs": timestamp,
                    "userCount": 1,
                }));
            }
        }
    }

    out.sort_by(|a, b| {
        b["timestampMs"]
            .as_u64()
            .unwrap_or(0)
            .cmp(&a["timestampMs"].as_u64().unwrap_or(0))
    });
    out.truncate(60);
    serde_json::to_string(&serde_json::json!({"notifications": out, "errors": errors}))
        .map_err(|e| e.to_string())
}

/// Search is anonymous-capable, but the stored session (when it has the
/// `uifid` that a_bogus needs) gives a more stable request fingerprint.
async fn search_cookie() -> Result<String, String> {
    if let Some(cookie) = crate::douyin_login::session_cookie() {
        if uifid_from_cookie(&cookie).is_some() {
            return Ok(cookie);
        }
    }
    ensure_guest_cookie().await
}

fn search_referer(keyword: &str) -> String {
    let encoded = url::form_urlencoded::byte_serialize(keyword.as_bytes()).collect::<String>();
    format!("https://www.douyin.com/root/search/{encoded}")
}

fn search_params(
    channel: &str,
    keyword: &str,
    offset: u32,
    count: u32,
) -> Vec<(String, String)> {
    vec![
        ("search_channel".to_string(), channel.to_string()),
        ("enable_history".to_string(), "1".to_string()),
        ("keyword".to_string(), keyword.to_string()),
        ("search_source".to_string(), "normal_search".to_string()),
        ("query_correct_type".to_string(), "1".to_string()),
        ("is_filter_search".to_string(), "0".to_string()),
        ("from_group_id".to_string(), String::new()),
        ("offset".to_string(), offset.to_string()),
        ("count".to_string(), count.clamp(1, 10).to_string()),
        ("need_filter_settings".to_string(), "1".to_string()),
        ("list_type".to_string(), "single".to_string()),
        ("from_source".to_string(), String::new()),
    ]
}

async fn search_json_for(
    channel: &str,
    path: &str,
    keyword: String,
    offset: u32,
    count: u32,
) -> Result<String, String> {
    let keyword = keyword.trim().to_string();
    if keyword.is_empty() {
        return Err("douyin search keyword is empty".to_string());
    }
    let cookie = search_cookie().await?;
    let params = search_params(channel, &keyword, offset, count);
    let referer = search_referer(&keyword);
    let signed = signed_request(path, &params, None, &cookie, true, &referer).await?;
    let value = match send(reqwest::Method::GET, signed, &cookie, None).await {
        Ok(value) => value,
        // Douyin answers some search requests with an empty body when the
        // request is not backed by a logged-in session.
        Err(error) if error.starts_with("douyin empty response") => {
            return Err(format!(
                "douyin search requires a logged-in session (empty response): {error}"
            ));
        }
        Err(error) => return Err(error),
    };
    check_status(&value)?;
    serde_json::to_string(&value).map_err(|e| e.to_string())
}

/// General video search. Returns the raw Douyin JSON.
pub async fn search_general_json(
    keyword: String,
    offset: u32,
    count: u32,
) -> Result<String, String> {
    search_json_for(
        "aweme_general",
        "/aweme/v1/web/general/search/single/",
        keyword,
        offset,
        count,
    )
    .await
}

/// User search. Returns the raw Douyin JSON.
pub async fn search_user_json(
    keyword: String,
    offset: u32,
    count: u32,
) -> Result<String, String> {
    search_json_for(
        "aweme_user_web",
        "/aweme/v1/web/discover/search/",
        keyword,
        offset,
        count,
    )
    .await
}

/// Live room search. Returns the raw Douyin JSON.
pub async fn search_live_json(
    keyword: String,
    offset: u32,
    count: u32,
) -> Result<String, String> {
    search_json_for(
        "aweme_live",
        "/aweme/v1/web/live/search/",
        keyword,
        offset,
        count,
    )
    .await
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn normalize_live_feed_item_keeps_room_and_stream_data() {
        let raw = r#"{
            "id_str":"7723831390829234984",
            "title":"测试直播间",
            "owner":{
                "nickname":"测试主播",
                "web_rid":"365651615797",
                "id_str":"1556505439001556",
                "sec_uid":"sec-test",
                "avatar_thumb":{"url_list":["https://example.com/avatar.jpg"]}
            },
            "cover":{"url_list":["https://example.com/cover.jpg"]},
            "stats":{"user_count_str":"1234"},
            "stream_url":{
                "stream_orientation":2,
                "hls_pull_url":"http://pull.example/live.m3u8",
                "hls_pull_url_map":{"HD1":"http://pull.example/live_hd.m3u8"}
            }
        }"#;
        let item = json!({
            "aweme_id": "7723831390829234984",
            "aweme_type": 101,
            "cell_room": {"rawdata": raw}
        });
        let normalized = normalize_feed_item(&item, 64).expect("live card");
        assert_eq!(normalized["content_type"], "live");
        assert_eq!(normalized["id"], "7723831390829234984");
        assert_eq!(normalized["title"], "测试直播间");
        assert_eq!(normalized["author_name"], "测试主播");
        assert_eq!(normalized["live"]["room_id"], "7723831390829234984");
        assert_eq!(normalized["live"]["online"], 1234);
        assert_eq!(normalized["live"]["web_rid"], "365651615797");
        assert_eq!(
            normalized["live"]["video_url"],
            "https://pull.example/live_hd.m3u8"
        );
        assert!(normalized["live"]["video_urls"]["HD1"].is_string());
    }

    #[test]
    fn ad_feed_items_are_detected() {
        assert!(is_douyin_ad(&json!({"is_ads": 1})));
        assert!(is_douyin_ad(&json!({"ad_aweme_source": "1"})));
        assert!(is_douyin_ad(&json!({"commerce_info": {"ad_auth_status": 2}})));
        assert!(is_douyin_ad(&json!({"raw_ad_data": {"ad_id": "x"}})));
        assert!(!is_douyin_ad(&json!({
            "is_ads": 0,
            "ad_aweme_source": "",
            "commerce_info": {"ad_auth_status": 0},
            "promotions": null
        })));
    }
}
