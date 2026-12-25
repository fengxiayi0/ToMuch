//! Douyu public web API client.
//!
//! Search, live listing and room details are anonymous: no cookie or login is
//! required, only a browser User-Agent and the site Referer.

use std::sync::{Mutex, OnceLock};
use std::time::Duration;
use std::time::{SystemTime, UNIX_EPOCH};

use serde_json::{json, Value};

const UA: &str = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";
const REFERER: &str = "https://www.douyu.com/";
const SEARCH_PAGE_SIZE: u32 = 20;
const SEARCH_BASE: &str = "https://www.douyu.com/japi/search/api";

fn client() -> Result<reqwest::Client, String> {
    reqwest::Client::builder()
        .timeout(Duration::from_secs(15))
        .user_agent(UA)
        .build()
        .map_err(|e| format!("douyu client: {e}"))
}

fn preview(text: &str) -> String {
    text.chars().take(200).collect()
}

async fn get_json(url: String) -> Result<String, String> {
    let resp = client()?
        .get(&url)
        .header("Referer", REFERER)
        .header("Accept", "application/json, text/plain, */*")
        .header("Accept-Language", "zh-CN,zh;q=0.9,en;q=0.8")
        .send()
        .await
        .map_err(|e| format!("douyu request: {e}"))?;
    let status = resp.status();
    let text = resp
        .text()
        .await
        .map_err(|e| format!("douyu body: {e}"))?;
    if !status.is_success() {
        return Err(format!(
            "douyu http {}: {}",
            status.as_u16(),
            preview(&text)
        ));
    }
    let body = text.trim_start_matches('\u{feff}').trim();
    if body.is_empty() {
        return Err("douyu empty response".to_string());
    }
    if body.starts_with('<') {
        return Err(format!(
            "douyu returned HTML instead of JSON (likely risk control): {}",
            preview(body)
        ));
    }
    let value: Value = serde_json::from_str(body)
        .map_err(|e| format!("douyu non-JSON response: {e}: {}", preview(body)))?;
    check_error(&value)?;
    Ok(body.to_string())
}

/// Douyu reports application errors as `{"error": <code>, "msg": "..."}`.
/// `error == 0` (or an absent/other-shaped field) is treated as success.
fn check_error(value: &Value) -> Result<(), String> {
    let error = &value["error"];
    let code = error
        .as_i64()
        .or_else(|| error.as_str().and_then(|s| s.trim().parse().ok()));
    if let Some(code) = code {
        if code != 0 {
            let message = value["msg"]
                .as_str()
                .or_else(|| value["message"].as_str())
                .unwrap_or("");
            return Err(format!("douyu error={code}: {message}"));
        }
    }
    Ok(())
}

fn search_url(path: &str, keyword: &str, page: u32) -> Result<String, String> {
    let keyword = keyword.trim();
    if keyword.is_empty() {
        return Err("douyu search keyword is empty".to_string());
    }
    let query = url::form_urlencoded::Serializer::new(String::new())
        .append_pair("kw", keyword)
        .append_pair("page", &page.max(1).to_string())
        .append_pair("pageSize", &SEARCH_PAGE_SIZE.to_string())
        .finish();
    Ok(format!("{SEARCH_BASE}/{path}?{query}"))
}

async fn search_json(path: &str, keyword: String, page: u32) -> Result<String, String> {
    get_json(search_url(path, &keyword, page)?).await
}

/// Room/host search. Returns the raw Douyu JSON.
pub async fn search_show_json(keyword: String, page: u32) -> Result<String, String> {
    search_json("searchShow", keyword, page).await
}

/// User search. Returns the raw Douyu JSON.
pub async fn search_user_json(keyword: String, page: u32) -> Result<String, String> {
    search_json("searchUser", keyword, page).await
}

/// Video search. Returns the raw Douyu JSON.
pub async fn search_video_json(keyword: String, page: u32) -> Result<String, String> {
    search_json("searchVideo", keyword, page).await
}

/// Live room list for the home tab. Returns the raw Douyu JSON.
pub async fn live_list_json(page: u32) -> Result<String, String> {
    let url = format!(
        "https://www.douyu.com/japi/weblist/apinc/allpage/6/{}",
        page.max(1)
    );
    get_json(url).await
}

/// Room details (`betard`). The id is kept as provided, so numeric ids and
/// vanity aliases both work. Returns the raw Douyu JSON.
pub async fn room_json(room_id: String) -> Result<String, String> {
    let room_id = room_id.trim();
    if room_id.is_empty() {
        return Err("douyu room id is empty".to_string());
    }
    let rid = url::form_urlencoded::byte_serialize(room_id.as_bytes()).collect::<String>();
    get_json(format!("https://www.douyu.com/betard/{rid}")).await
}


fn md5_hex(text: &str) -> String {
    format!("{:x}", md5::compute(text))
}

fn now_ms() -> u128 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis())
        .unwrap_or(0)
}

fn now_secs() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

fn douyu_did() -> &'static str {
    static DID: OnceLock<String> = OnceLock::new();
    DID.get_or_init(|| uuid::Uuid::new_v4().simple().to_string())
}

fn parse_douyu_number(value: &Value) -> u64 {
    if let Some(number) = value.as_u64() {
        return number;
    }
    if let Some(number) = value.as_i64() {
        return number.max(0) as u64;
    }
    let text = value.as_str().unwrap_or("").trim();
    let number_text = text.trim_end_matches('人').trim();
    if let Some(raw) = number_text.strip_suffix('万') {
        return raw
            .parse::<f64>()
            .map(|v| (v * 10000.0) as u64)
            .unwrap_or(0);
    }
    if let Some(raw) = number_text.strip_suffix('亿') {
        return raw
            .parse::<f64>()
            .map(|v| (v * 100000000.0) as u64)
            .unwrap_or(0);
    }
    number_text.parse::<u64>().unwrap_or(0)
}

/// Resolve a Douyu live room to a signed FLV/HTTP play URL.
pub async fn live_room_json(room_id: String, cookie: String) -> Result<String, String> {
    let (room_id, rate) = match room_id.trim().split_once('|') {
        Some((id, rate)) => (id.trim().to_string(), rate.trim().to_string()),
        None => (room_id.trim().to_string(), "3".to_string()),
    };
    if room_id.is_empty() {
        return Err("缺少直播间 ID".to_string());
    }
    let rate = if matches!(rate.as_str(), "0" | "1" | "2" | "3" | "4") {
        rate
    } else {
        "3".to_string()
    };
    let room_detail = room_json(room_id.clone()).await?;
    let detail: Value = serde_json::from_str(&room_detail)
        .map_err(|e| format!("douyu room detail: {e}"))?;
    let room = detail.get("room").cloned().unwrap_or(Value::Null);
    let show_status = room["show_status"].as_i64().unwrap_or(0);
    let video_loop = room["videoLoop"].as_i64().unwrap_or(0);
    if show_status != 1 || video_loop == 1 {
        return Err("主播当前未开播".to_string());
    }
    let encryption_url = format!(
        "https://www.douyu.com/wgapi/livenc/liveweb/websec/getEncryption?did={}",
        douyu_did()
    );
    let encryption = get_json(encryption_url).await?;
    let enc_value: Value = serde_json::from_str(&encryption)
        .map_err(|e| format!("douyu encryption: {e}"))?;
    let enc = enc_value.get("data").cloned().unwrap_or(Value::Null);
    let key = enc["key"].as_str().unwrap_or("");
    let rand_str = enc["rand_str"].as_str().unwrap_or("");
    let enc_time = enc["enc_time"].as_i64().unwrap_or(0).max(0) as usize;
    let is_special = enc["is_special"].as_i64().unwrap_or(0);
    let enc_data = enc["enc_data"].as_str().unwrap_or("");
    if key.is_empty() || rand_str.is_empty() || enc_data.is_empty() {
        return Err("斗鱼播放签名数据缺失".to_string());
    }
    let mut f = rand_str.to_string();
    for _ in 0..enc_time {
        f = md5_hex(&format!("{f}{key}"));
    }
    let ts = now_secs();
    let sign_str = if is_special == 1 {
        String::new()
    } else {
        format!("{room_id}{ts}")
    };
    let auth = md5_hex(&format!("{f}{key}{sign_str}"));
    let form = [
        ("enc_data", enc_data.to_string()),
        ("tt", ts.to_string()),
        ("did", douyu_did().to_string()),
        ("auth", auth),
        ("cdn", String::new()),
        ("rate", rate.clone()),
        ("ver", "Douyu_224011102".to_string()),
        ("iar", "0".to_string()),
        ("ive", "0".to_string()),
        ("prev", "1".to_string()),
        ("bs", "2".to_string()),
    ];
    let client = client()?;
    let mut request = client
        .post(format!(
            "https://www.douyu.com/lapi/live/getH5PlayV1/{}",
            url::form_urlencoded::byte_serialize(room_id.as_bytes()).collect::<String>()
        ))
        .header("Referer", REFERER)
        .header("Origin", "https://www.douyu.com")
        .header("Accept", "application/json, text/plain, */*");
    if !cookie.trim().is_empty() {
        request = request.header("Cookie", cookie.trim());
    }
    let response = request
        .form(&form)
        .send()
        .await
        .map_err(|e| format!("douyu play request: {e}"))?;
    let status = response.status();
    let text = response
        .text()
        .await
        .map_err(|e| format!("douyu play body: {e}"))?;
    if !status.is_success() {
        return Err(format!("douyu play HTTP {}: {}", status.as_u16(), preview(&text)));
    }
    let value: Value = serde_json::from_str(&text)
        .map_err(|e| format!("douyu play non-JSON: {e}: {}", preview(&text)))?;
    check_error(&value)?;
    let data = value.get("data").cloned().unwrap_or(Value::Null);
    let base = data["rtmp_url"].as_str().unwrap_or("");
    let live = data["rtmp_live"].as_str().unwrap_or("");
    if base.is_empty() || live.is_empty() {
        return Err("斗鱼没有返回可用播放地址".to_string());
    }
    let video_url = format!(
        "{}/{}",
        base.trim_end_matches('/'),
        live.trim_start_matches('/')
    );
    let anchor = room["nickname"]
        .as_str()
        .or_else(|| room["owner_name"].as_str())
        .unwrap_or("");
    let avatar = room
        .pointer("/owner_avatar")
        .and_then(Value::as_str)
        .or_else(|| room.pointer("/avatar/middle").and_then(Value::as_str))
        .unwrap_or("");
    let cover = room["room_pic"].as_str().unwrap_or("");
    let online = parse_douyu_number(
        &room
            .pointer("/room_biz_all/hot")
            .cloned()
            .unwrap_or(Value::Null),
    );
    Ok(json!({
        "platform": "douyu",
        "room_id": room["room_id"].as_i64().unwrap_or(0).to_string(),
        "uid": room["owner_uid"].as_i64().unwrap_or(0).to_string(),
        "title": room["room_name"].as_str().unwrap_or(""),
        "anchor": anchor,
        "avatar": avatar,
        "cover": cover,
        "online": online,
        "live_status": 1,
        "video_url": video_url,
        "orientation": 1,
    })
    .to_string())
}

static LOGIN_COOKIE_JAR: OnceLock<Mutex<String>> = OnceLock::new();

fn login_cookie_jar() -> &'static Mutex<String> {
    LOGIN_COOKIE_JAR.get_or_init(|| Mutex::new(String::new()))
}

fn update_login_cookie_jar(headers: &reqwest::header::HeaderMap) {
    let Ok(mut guard) = login_cookie_jar().lock() else {
        return;
    };
    let mut jar = guard.clone();
    for value in headers.get_all("set-cookie").iter() {
        let Ok(text) = value.to_str() else { continue };
        let Some(first) = text.split(';').next() else { continue };
        let Some((name, _)) = first.split_once('=') else { continue };
        let name = name.trim();
        if name.is_empty() {
            continue;
        }
        let pairs: Vec<&str> = jar
            .split(';')
            .map(str::trim)
            .filter(|item| !item.is_empty() && !item.starts_with(&format!("{name}=")))
            .collect();
        jar = pairs.join("; ");
        if !jar.is_empty() {
            jar.push_str("; ");
        }
        jar.push_str(first.trim());
    }
    *guard = jar;
}

fn login_client(no_redirect: bool) -> Result<reqwest::Client, String> {
    let mut builder = reqwest::Client::builder()
        .timeout(Duration::from_secs(20))
        .user_agent(UA);
    if no_redirect {
        builder = builder.redirect(reqwest::redirect::Policy::none());
    }
    builder
        .build()
        .map_err(|e| format!("douyu login client: {e}"))
}

/// Generate a Douyu scan-login QR code.
pub async fn qrcode_generate_json() -> Result<String, String> {
    if let Ok(mut guard) = login_cookie_jar().lock() {
        guard.clear();
    }
    let client = login_client(false)?;
    let response = client
        .post("https://passport.douyu.com/scan/generateCode")
        .header("Referer", "https://passport.douyu.com/index/login")
        .header("Origin", "https://passport.douyu.com")
        .header("X-Requested-With", "XMLHttpRequest")
        .form(&[("client_id", "1"), ("isMultiAccount", "0")])
        .send()
        .await
        .map_err(|e| format!("douyu qr generate: {e}"))?;
    let status = response.status();
    let text = response
        .text()
        .await
        .map_err(|e| format!("douyu qr generate body: {e}"))?;
    if !status.is_success() {
        return Err(format!("douyu qr generate HTTP {}: {}", status.as_u16(), preview(&text)));
    }
    let value: Value = serde_json::from_str(&text)
        .map_err(|e| format!("douyu qr generate non-JSON: {e}: {}", preview(&text)))?;
    if value["error"].as_i64().unwrap_or(1) != 0 {
        return Err(format!(
            "douyu qr generate: error={} msg={}",
            value["error"], value["msg"]
        ));
    }
    Ok(value.to_string())
}

async fn douyu_exchange_login(url: &str) -> Result<String, String> {
    let mut target = url.to_string();
    let client = login_client(true)?;
    for _ in 0..12 {
        let jar = login_cookie_jar()
            .lock()
            .map(|guard| guard.clone())
            .unwrap_or_default();
        let mut request = client
            .get(&target)
            .header("Referer", "https://passport.douyu.com/")
            .header("Accept", "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8");
        if !jar.is_empty() {
            request = request.header("Cookie", &jar);
        }
        let response = request
            .send()
            .await
            .map_err(|e| format!("douyu login exchange: {e}"))?;
        update_login_cookie_jar(response.headers());
        if response.status().is_redirection() {
            if let Some(location) = response.headers().get("location") {
                let location = location
                    .to_str()
                    .map_err(|e| format!("douyu login redirect: {e}"))?;
                let base = url::Url::parse(&target).map_err(|e| e.to_string())?;
                target = base
                    .join(location)
                    .map_err(|e| e.to_string())?
                    .to_string();
                continue;
            }
        }
        break;
    }
    login_cookie_jar()
        .lock()
        .map(|guard| guard.clone())
        .map_err(|_| "douyu login cookie jar poisoned".to_string())
}

fn douyu_profile_from_cookie(cookie: &str) -> Value {
    let mut uid = String::new();
    let mut nickname = String::new();
    let mut avatar = String::new();
    for part in cookie.split(';') {
        let Some((name, value)) = part.split_once('=') else {
            continue;
        };
        let name = name.trim();
        let value = value.trim();
        match name {
            "acf_uid" => uid = value.to_string(),
            "acf_nickname" => {
                nickname = percent_decode(value);
            }
            "acf_avatar" => avatar = percent_decode(value),
            _ => {}
        }
    }
    json!({
        "uid": uid,
        "nickname": nickname,
        "avatar": if avatar.starts_with("//") { format!("https:{avatar}") } else { avatar },
    })
}

fn percent_decode(value: &str) -> String {
    percent_encoding::percent_decode_str(value)
        .decode_utf8_lossy()
        .into_owned()
}

/// Poll Douyu QR login. On success this performs the final redirect/cookie
/// exchange and returns a loggedIn + cookie + profile payload.
pub async fn qrcode_poll_json(code: String) -> Result<String, String> {
    let code = code.trim();
    if code.is_empty() {
        return Err("缺少斗鱼二维码 code".to_string());
    }
    let client = login_client(false)?;
    let url = format!(
        "https://passport.douyu.com/japi/scan/auth?time={}&code={}",
        now_ms(),
        url::form_urlencoded::byte_serialize(code.as_bytes()).collect::<String>()
    );
    let response = client
        .get(&url)
        .header("Referer", "https://passport.douyu.com/index/login")
        .header("Origin", "https://passport.douyu.com")
        .header("X-Requested-With", "XMLHttpRequest")
        .send()
        .await
        .map_err(|e| format!("douyu qr poll: {e}"))?;
    update_login_cookie_jar(response.headers());
    let status = response.status();
    let text = response
        .text()
        .await
        .map_err(|e| format!("douyu qr poll body: {e}"))?;
    if !status.is_success() {
        return Err(format!("douyu qr poll HTTP {}: {}", status.as_u16(), preview(&text)));
    }
    let mut value: Value = serde_json::from_str(&text)
        .map_err(|e| format!("douyu qr poll non-JSON: {e}: {}", preview(&text)))?;
    let error = value["error"].as_i64().unwrap_or(0);
    if error == 0 {
        if let Some(login_url) = value
            .pointer("/data/url")
            .and_then(Value::as_str)
            .map(str::to_string)
        {
            let cookie = douyu_exchange_login(&login_url).await?;
            let profile = douyu_profile_from_cookie(&cookie);
            if let Some(object) = value.as_object_mut() {
                object.insert("loggedIn".to_string(), Value::Bool(true));
                object.insert("cookie".to_string(), Value::String(cookie));
                object.insert("profile".to_string(), profile);
            }
        }
    }
    Ok(value.to_string())
}

/// Logged-in Douyu followed rooms that are currently live.
pub async fn live_followed_json(cookie: String) -> Result<String, String> {
    if cookie.trim().is_empty() {
        return Err("需要登录斗鱼".to_string());
    }
    let client = client()?;
    let url = "https://www.douyu.com/wgapi/livenc/liveweb/follow/list?page=1&sort=0&cid1=0&fliterLive=1";
    let response = client
        .get(url)
        .header("Referer", REFERER)
        .header("Cookie", cookie.trim())
        .send()
        .await
        .map_err(|e| format!("douyu follow list: {e}"))?;
    let status = response.status();
    let text = response
        .text()
        .await
        .map_err(|e| format!("douyu follow list body: {e}"))?;
    if !status.is_success() {
        return Err(format!("douyu follow list HTTP {}: {}", status.as_u16(), preview(&text)));
    }
    let value: Value = serde_json::from_str(&text)
        .map_err(|e| format!("douyu follow list non-JSON: {e}: {}", preview(&text)))?;
    if value["error"].as_i64().unwrap_or(-1) != 0 {
        return Err(format!(
            "douyu follow list: error={} msg={}",
            value["error"], value["msg"]
        ));
    }
    let items = value
        .pointer("/data/list")
        .and_then(Value::as_array)
        .cloned()
        .unwrap_or_default()
        .into_iter()
        .filter(|room| {
            room["show_status"].as_i64().unwrap_or(0) == 1
                && room["videoLoop"].as_i64().unwrap_or(0) != 1
        })
        .map(|room| {
            json!({
                "platform": "douyu",
                "room_id": room["room_id"].as_i64().unwrap_or(0).to_string(),
                "title": room["room_name"].as_str().or_else(|| room["title"].as_str()).unwrap_or(""),
                "anchor": room["nickname"].as_str().unwrap_or(""),
                "avatar": room["avatar_small"].as_str().unwrap_or(""),
                "cover": room["room_src"].as_str().unwrap_or(""),
                "online": parse_douyu_number(&room["online"]),
                "live_status": 1,
                "started_at": 0,
            })
        })
        .collect::<Vec<_>>();
    Ok(json!({"items": items}).to_string())
}
