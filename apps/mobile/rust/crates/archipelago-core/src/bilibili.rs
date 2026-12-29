//! Minimal Bilibili Web API client for Phase 0.
//!
//! Validated endpoints:
//! - home recommendation feed: anonymous works, cookie makes it personalized
//! - popular: no login
//! - WBI search: no login
//! - view/playurl: needs buvid3/buvid4 cookies

use std::collections::{HashMap, HashSet};
use std::sync::{Mutex, OnceLock};
use std::time::Duration;

use serde_json::{json, Value};

const UA: &str = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";
const REFERER: &str = "https://www.bilibili.com/";
const MIXIN_KEY_ENC_TAB: [usize; 64] = [
    46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35, 27, 43, 5, 49, 33, 9, 42, 19, 29,
    28, 14, 39, 12, 38, 41, 13, 37, 48, 7, 16, 24, 55, 40, 61, 26, 17, 0, 1, 60, 51, 30, 4, 22,
    25, 54, 21, 56, 59, 6, 63, 57, 62, 11, 36, 20, 34, 44, 52,
];

fn client() -> Result<reqwest::Client, String> {
    reqwest::Client::builder()
        .timeout(Duration::from_secs(15))
        .user_agent(UA)
        .build()
        .map_err(|e| format!("http client: {e}"))
}

fn key_from_url(url: &str) -> String {
    url.rsplit('/')
        .next()
        .unwrap_or(url)
        .split('.')
        .next()
        .unwrap_or("")
        .to_string()
}

fn mixin_key(img_url: &str, sub_url: &str) -> String {
    let raw = format!("{}{}", key_from_url(img_url), key_from_url(sub_url));
    let mut key = String::new();
    for idx in MIXIN_KEY_ENC_TAB {
        if let Some(ch) = raw.chars().nth(idx) {
            key.push(ch);
        }
    }
    key.chars().take(32).collect()
}

fn wbi_sign(params: &[(&str, String)], img_url: &str, sub_url: &str) -> String {
    let mixin = mixin_key(img_url, sub_url);
    let mut pairs: Vec<(String, String)> = params
        .iter()
        .map(|(k, v)| {
            (
                (*k).to_string(),
                v.chars().filter(|c| !"!'()*".contains(*c)).collect(),
            )
        })
        .collect();
    pairs.push(("wts".to_string(), chrono_wts()));
    pairs.sort_by(|a, b| a.0.cmp(&b.0));
    let query = url::form_urlencoded::Serializer::new(String::new())
        .extend_pairs(pairs.iter().map(|(k, v)| (k.as_str(), v.as_str())))
        .finish();
    let w_rid = format!("{:x}", md5::compute(format!("{query}{mixin}")));
    format!("{query}&w_rid={w_rid}")
}

fn chrono_wts() -> String {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs().to_string())
        .unwrap_or_else(|_| "0".to_string())
}

async fn get_json_with_headers(url: &str, cookie: Option<&str>) -> Result<(Value, Vec<String>), String> {
    let c = client()?;
    let mut req = c.get(url).header("Referer", REFERER);
    if let Some(cookie) = cookie {
        req = req.header("Cookie", cookie);
    }
    let resp = req.send().await.map_err(|e| format!("request: {e}"))?;
    let status = resp.status();
    let set_cookies: Vec<String> = resp
        .headers()
        .get_all(reqwest::header::SET_COOKIE)
        .iter()
        .filter_map(|v| v.to_str().ok().map(|s| s.to_string()))
        .collect();
    let text = resp.text().await.map_err(|e| format!("body: {e}"))?;
    if !status.is_success() {
        return Err(format!("http {status}: {text}"));
    }
    let v = serde_json::from_str(&text).map_err(|e| format!("json: {e}: {text}"))?;
    Ok((v, set_cookies))
}

async fn get_json(url: &str, cookie: Option<&str>) -> Result<Value, String> {
    get_json_with_headers(url, cookie).await.map(|(v, _)| v)
}

fn cookie_from_set_cookie(headers: &[String]) -> String {
    let keep = ["SESSDATA", "bili_jct", "DedeUserID", "DedeUserID__ckMd5", "sid"];
    let mut out = Vec::new();
    for header in headers {
        let first = header.split(';').next().unwrap_or(header).trim();
        let Some((name, value)) = first.split_once('=') else { continue; };
        if keep.contains(&name.trim()) {
            out.push(format!("{}={}", name.trim(), value.trim()));
        }
    }
    out.join("; ")
}

async fn buvid_cookie() -> Result<String, String> {
    let v = get_json("https://api.bilibili.com/x/frontend/finger/spi", None).await?;
    let b3 = v["data"]["b_3"].as_str().unwrap_or_default();
    let b4 = v["data"]["b_4"].as_str().unwrap_or_default();
    if b3.is_empty() {
        return Err(format!("no buvid in response: {v}"));
    }
    Ok(format!("buvid3={b3}; buvid4={b4}"))
}

static BUVID_CACHE: std::sync::OnceLock<tokio::sync::Mutex<Option<String>>> =
    std::sync::OnceLock::new();

async fn cached_buvid_cookie() -> Result<String, String> {
    let cell = BUVID_CACHE.get_or_init(|| tokio::sync::Mutex::new(None));
    let mut guard = cell.lock().await;
    if let Some(cookie) = guard.as_ref() {
        return Ok(cookie.clone());
    }
    let cookie = buvid_cookie().await?;
    *guard = Some(cookie.clone());
    Ok(cookie)
}

async fn effective_cookie(session_cookie: &str) -> Result<String, String> {
    if cookie_value(session_cookie, "buvid3").is_some() {
        return Ok(session_cookie.to_string());
    }
    let buvid = cached_buvid_cookie().await?;
    if session_cookie.trim().is_empty() {
        Ok(buvid)
    } else {
        Ok(format!("{}; {}", session_cookie.trim(), buvid))
    }
}

async fn wbi_keys() -> Result<(String, String), String> {
    let v = get_json("https://api.bilibili.com/x/web-interface/nav", None).await?;
    let img = v["data"]["wbi_img"]["img_url"]
        .as_str()
        .ok_or_else(|| format!("no wbi img: {v}"))?;
    let sub = v["data"]["wbi_img"]["sub_url"]
        .as_str()
        .ok_or_else(|| format!("no wbi sub: {v}"))?;
    Ok((img.to_string(), sub.to_string()))
}

/// Home recommendation feed. Each `fresh_idx` asks for a new 30-video batch;
/// passing the user's cookie makes the feed personalized.
/// Bilibili home cards carry ads as regular items with `goto=ad` plus
/// business/ad metadata. Drop them before the Dart parser sees the list.
fn is_bilibili_ad(item: &Value) -> bool {
    if item["is_ad"].as_bool() == Some(true) {
        return true;
    }
    if let Some(goto) = item["goto"].as_str() {
        if matches!(goto, "ad" | "ad_av" | "ad_web") {
            return true;
        }
    }
    for key in ["business_info", "ad_info", "business_card"] {
        if let Some(value) = item.get(key) {
            if !value.is_null()
                && value.as_object().map(|map| !map.is_empty()).unwrap_or(true)
                && value.as_array().map(|items| !items.is_empty()).unwrap_or(true)
            {
                return true;
            }
        }
    }
    if item["card_type"]
        .as_str()
        .map(|card| card.to_ascii_lowercase().contains("ad"))
        .unwrap_or(false)
    {
        return true;
    }
    false
}

pub async fn recommend_json(cookie: String, fresh_idx: u32) -> Result<String, String> {
    let fresh_idx = fresh_idx.max(1);
    let url = format!(
        "https://api.bilibili.com/x/web-interface/wbi/index/top/feed/rcmd?fresh_type=4&version=1&ps=30&fresh_idx={fresh_idx}&fresh_idx_1h={fresh_idx}&homepage_ver=1&last_visibility=1"
    );
    let cookie = effective_cookie(cookie.trim()).await?;
    let mut v = get_json(&url, Some(&cookie)).await?;
    if v["code"].as_i64() != Some(0) {
        return Err(format!(
            "bilibili recommend: code={} message={}",
            v["code"], v["message"]
        ));
    }
    if let Some(items) = v["data"]["item"].as_array_mut() {
        items.retain(|item| !is_bilibili_ad(item));
    }
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

/// Bilibili live home recommendation list (unified cards in the app).
pub async fn live_list_json(cookie: String, page: u32) -> Result<String, String> {
    let cookie = effective_cookie(&cookie).await?;
    let page = page.max(1);
    let url = format!(
        "https://api.live.bilibili.com/xlive/web-interface/v1/index/getListV2?platform=web&page={page}&web_location=444.7"
    );
    let value = get_json(&url, Some(&cookie)).await?;
    if value["code"].as_i64() != Some(0) {
        return Err(format!(
            "bilibili live list: code={} message={}",
            value["code"], value["message"]
        ));
    }
    let items = value["data"]["list"]
        .as_array()
        .map(|list| {
            list.iter()
                .filter_map(|room| {
                    let room_id = room["roomid"].as_i64()?;
                    Some(json!({
                        "platform": "bilibili",
                        "room_id": room_id.to_string(),
                        "uid": room["uid"].as_i64().unwrap_or(0).to_string(),
                        "title": room["title"].as_str().unwrap_or_default(),
                        "anchor": room["uname"].as_str().unwrap_or_default(),
                        "avatar": normalize_url(room["face"].as_str().unwrap_or_default()),
                        "cover": normalize_url(room["cover"].as_str().unwrap_or_default()),
                        "online": room["online"].as_i64().unwrap_or(0),
                        "live_status": 1,
                    }))
                })
                .collect::<Vec<_>>()
        })
        .unwrap_or_default();
    let has_more = value["data"]["has_more"].as_i64().unwrap_or(0) != 0;
    Ok(json!({
        "items": items,
        "has_more": has_more,
        "next": if has_more { (page + 1).to_string() } else { String::new() },
    })
    .to_string())
}

/// Followed anchors who are currently live. Uses the live website's
/// GetWebList endpoint, then fills cover/hotness/start time with the public
/// batch status API.
pub async fn live_followed_json(cookie: String) -> Result<String, String> {
    if cookie_value(&cookie, "SESSDATA").is_none() {
        return Err("需要登录B站".to_string());
    }
    let cookie = effective_cookie(&cookie).await?;
    let url = "https://api.live.bilibili.com/xlive/web-ucenter/v1/xfetter/GetWebList?hit_ab=true";
    let value = get_json(url, Some(&cookie)).await?;
    if value["code"].as_i64() != Some(0) {
        return Err(format!(
            "bilibili followed live: code={} message={}",
            value["code"], value["message"]
        ));
    }
    let source = if value["data"]["rooms"].is_array() {
        &value["data"]["rooms"]
    } else {
        &value["data"]["list"]
    };
    let mut rooms: Vec<Value> = source.as_array().cloned().unwrap_or_default();
    // GetWebList returns live_status; only keep currently live anchors.
    rooms.retain(|room| room["live_status"].as_i64().unwrap_or(1) == 1);
    let mut uids: Vec<i64> = Vec::new();
    for room in &rooms {
        let uid = room["uid"].as_i64().unwrap_or(0);
        if uid > 0 && !uids.contains(&uid) {
            uids.push(uid);
        }
    }
    let client = client()?;
    let mut status_by_uid: HashMap<i64, Value> = HashMap::new();
    for chunk in uids.chunks(50) {
        let response = client
            .post("https://api.live.bilibili.com/room/v1/Room/get_status_info_by_uids")
            .header("Referer", "https://live.bilibili.com/")
            .header("User-Agent", UA)
            .header("Cookie", &cookie)
            .json(&json!({"uids": chunk}))
            .send()
            .await;
        if let Ok(response) = response {
            if let Ok(body) = response.text().await {
                if let Ok(data) = serde_json::from_str::<Value>(&body) {
                    if data["code"].as_i64() == Some(0) {
                        if let Some(map) = data["data"].as_object() {
                            for (key, item) in map {
                                if let Ok(uid) = key.parse::<i64>() {
                                    status_by_uid.insert(uid, item.clone());
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    let items = rooms
        .iter()
        .filter_map(|room| {
            let uid = room["uid"].as_i64().unwrap_or(0);
            let live = &status_by_uid.get(&uid);
            let live_status = live
                .and_then(|item| item["live_status"].as_i64())
                .unwrap_or_else(|| room["live_status"].as_i64().unwrap_or(1));
            if live_status != 1 {
                return None;
            }
            let room_id = live
                .and_then(|item| item["room_id"].as_i64())
                .or_else(|| room["room_id"].as_i64())
                .or_else(|| room["roomid"].as_i64())
                .unwrap_or(0);
            if room_id <= 0 {
                return None;
            }
            let cover = live
                .and_then(|item| {
                    item["cover_from_user"]
                        .as_str()
                        .or_else(|| item["keyframe"].as_str())
                })
                .unwrap_or(""); 
            let title = live
                .and_then(|item| item["title"].as_str())
                .or_else(|| room["title"].as_str())
                .unwrap_or("");
            Some(json!({
                "platform": "bilibili",
                "room_id": room_id.to_string(),
                "uid": uid.to_string(),
                "title": title,
                "anchor": room["uname"].as_str().unwrap_or(""),
                "avatar": normalize_url(room["face"].as_str().unwrap_or("")),
                "cover": normalize_url(cover),
                "online": live.and_then(|item| item["online"].as_i64()).unwrap_or(0),
                "live_status": 1,
                "started_at": live.and_then(|item| item["live_time"].as_i64()).unwrap_or(0),
                "area": room["area_name_v2"].as_str().unwrap_or(""),
            }))
        })
        .collect::<Vec<_>>();
    Ok(json!({"items": items}).to_string())
}

fn select_live_url(play: &Value) -> Option<(String, String)> {
    let streams = play["data"]["playurl_info"]["playurl"]["stream"].as_array()?;
    for wanted in ["http_hls", "http_stream"] {
        for stream in streams {
            if stream["protocol_name"].as_str() != Some(wanted) {
                continue;
            }
            for format in stream["format"].as_array().into_iter().flatten() {
                for codec in format["codec"].as_array().into_iter().flatten() {
                    let base = codec["base_url"].as_str().unwrap_or_default();
                    if base.is_empty() {
                        continue;
                    }
                    for info in codec["url_info"].as_array().into_iter().flatten() {
                        let host = info["host"].as_str().unwrap_or_default();
                        let extra = info["extra"].as_str().unwrap_or_default();
                        if host.is_empty() {
                            continue;
                        }
                        let url = format!("{host}{base}{extra}");
                        return Some((url, wanted.to_string()));
                    }
                }
            }
        }
    }
    None
}

/// Playback URL for one Bilibili live room, preferring HLS.
pub async fn live_room_json(cookie: String, room_id: String) -> Result<String, String> {
    let cookie = effective_cookie(&cookie).await?;
    let (room_id, qn) = match room_id.trim().split_once('|') {
        Some((id, qn)) => (id.trim(), qn.trim().parse::<u32>().unwrap_or(250)),
        None => (room_id.trim(), 250),
    };
    if room_id.is_empty() {
        return Err("缺少直播间 ID".to_string());
    }
    let init_url = format!(
        "https://api.live.bilibili.com/room/v1/Room/room_init?id={}",
        urlencoding_encode(room_id)
    );
    let init = get_json(&init_url, Some(&cookie)).await?;
    if init["code"].as_i64() != Some(0) {
        return Err(format!(
            "bilibili live room: code={} message={}",
            init["code"], init["message"]
        ));
    }
    let real_id = init["data"]["room_id"].as_i64().unwrap_or(0);
    let live_status = init["data"]["live_status"].as_i64().unwrap_or(0);
    if live_status != 1 {
        return Err("主播当前未开播".to_string());
    }
    let url = format!(
        "https://api.live.bilibili.com/xlive/web-room/v2/index/getRoomPlayInfo?room_id={real_id}&protocol=0,1&format=0,1,2&codec=0,1&qn={qn}&platform=web&ptype=8&dolby=5&panorama=1&hdr_type=0,1"
    );
    let play = get_json(&url, Some(&cookie)).await?;
    if play["code"].as_i64() != Some(0) {
        return Err(format!(
            "bilibili live play: code={} message={}",
            play["code"], play["message"]
        ));
    }
    let (video_url, protocol) = select_live_url(&play)
        .ok_or_else(|| "直播间没有可用的播放地址".to_string())?;
    Ok(json!({
        "room_id": real_id.to_string(),
        "live_status": live_status,
        "video_url": video_url,
        "protocol": protocol,
    })
    .to_string())
}

/// Recent Bilibili live danmaku (admin + audience) for polling.
pub async fn live_danmaku_json(cookie: String, room_id: String) -> Result<String, String> {
    let cookie = effective_cookie(&cookie).await?;
    let room_id = room_id.trim();
    if room_id.is_empty() {
        return Err("缺少直播间 ID".to_string());
    }
    let url = format!(
        "https://api.live.bilibili.com/xlive/web-room/v1/dM/gethistory?roomid={}&room_type=0",
        urlencoding_encode(room_id)
    );
    let value = get_json(&url, Some(&cookie)).await?;
    if value["code"].as_i64() != Some(0) {
        return Err(format!(
            "bilibili live danmaku: code={} message={}",
            value["code"], value["message"]
        ));
    }
    let mut items = Vec::new();
    for key in ["admin", "room"] {
        for item in value["data"][key].as_array().into_iter().flatten() {
            let text = item["text"].as_str().unwrap_or_default();
            if text.is_empty() {
                continue;
            }
            let uid = item["uid"].as_i64().unwrap_or(0);
            let timeline = item["timeline"].as_str().unwrap_or_default();
            let rnd = item["rnd"].as_str().unwrap_or_default();
            items.push(json!({
                "id": format!("{timeline}:{uid}:{rnd}:{text}"),
                "text": text,
                "uid": uid.to_string(),
                "nickname": item["nickname"].as_str().unwrap_or_default(),
                "isadmin": item["isadmin"].as_i64().unwrap_or(0) == 1,
                "timeline": timeline,
                "emoticon": if item["emoticon"].is_object() {
                    item["emoticon"].clone()
                } else {
                    serde_json::Value::Null
                },
                "emots": if item["emots"].is_object() {
                    item["emots"].clone()
                } else {
                    serde_json::Value::Null
                },
            }));
        }
    }
    Ok(json!({"items": items}).to_string())
}

/// Send one plain-text Bilibili live danmaku.
pub async fn live_send_danmaku_json(
    cookie: String,
    csrf: String,
    room_id: String,
    text: String,
) -> Result<String, String> {
    if cookie.trim().is_empty() || csrf.trim().is_empty() {
        return Err("请先登录 B站".to_string());
    }
    let cookie = effective_cookie(&cookie).await?;
    let text = text.trim();
    if text.is_empty() || text.chars().count() > 30 {
        return Err("弹幕内容需为 1-30 个字符".to_string());
    }
    let room_id = room_id.trim();
    let form = vec![
        ("color".to_string(), "16777215".to_string()),
        ("fontsize".to_string(), "25".to_string()),
        ("mode".to_string(), "1".to_string()),
        ("msg".to_string(), text.to_string()),
        ("rnd".to_string(), unix_ts()),
        ("roomid".to_string(), room_id.to_string()),
        ("bubble".to_string(), "0".to_string()),
        ("dm_type".to_string(), "0".to_string()),
        ("csrf".to_string(), csrf.clone()),
        ("csrf_token".to_string(), csrf),
    ];
    let value = post_form_json(
        "https://api.live.bilibili.com/msg/send",
        &cookie,
        &form,
        &format!("https://live.bilibili.com/{room_id}"),
    )
    .await?;
    Ok(json!({
        "code": value["code"],
        "message": value["message"],
    })
    .to_string())
}

/// Popular videos. Returns the raw Bilibili JSON object.
pub async fn popular_json(ps: u32) -> Result<String, String> {
    popular_page_json(ps, 1).await
}

/// Popular videos, paged, for the vertical feed.
pub async fn popular_page_json(ps: u32, pn: u32) -> Result<String, String> {
    let ps = ps.clamp(1, 20);
    let pn = pn.max(1);
    let url = format!("https://api.bilibili.com/x/web-interface/popular?ps={ps}&pn={pn}");
    let v = get_json(&url, None).await?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

/// WBI-signed video search. Returns the raw Bilibili JSON object.
pub async fn search_json(keyword: String, page: u32, page_size: u32) -> Result<String, String> {
    let (img, sub) = wbi_keys().await?;
    let params = vec![
        ("search_type", "video".to_string()),
        ("keyword", keyword),
        ("page", page.clamp(1, 50).to_string()),
        ("page_size", page_size.clamp(1, 20).to_string()),
    ];
    let query = wbi_sign(&params, &img, &sub);
    let url = format!("https://api.bilibili.com/x/web-interface/wbi/search/type?{query}");
    let v = get_json(&url, None).await?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

async fn search_type_json(
    search_type: &str,
    keyword: String,
    page: u32,
    page_size: u32,
) -> Result<String, String> {
    let (img, sub) = wbi_keys().await?;
    let params = vec![
        ("search_type", search_type.to_string()),
        ("keyword", keyword),
        ("page", page.clamp(1, 50).to_string()),
        ("page_size", page_size.clamp(1, 20).to_string()),
    ];
    let query = wbi_sign(&params, &img, &sub);
    let url = format!("https://api.bilibili.com/x/web-interface/wbi/search/type?{query}");
    let v = get_json(&url, None).await?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

/// WBI-signed bangumi (anime) search. Returns the raw Bilibili JSON object.
pub async fn search_bangumi_json(
    keyword: String,
    page: u32,
    page_size: u32,
) -> Result<String, String> {
    search_type_json("media_bangumi", keyword, page, page_size).await
}

/// WBI-signed film/TV search. Returns the raw Bilibili JSON object.
pub async fn search_media_json(
    keyword: String,
    page: u32,
    page_size: u32,
) -> Result<String, String> {
    search_type_json("media_ft", keyword, page, page_size).await
}

/// PGC season detail, including the full episode list.
pub async fn pgc_season_json(season_id: String, cookie: String) -> Result<String, String> {
    let season_id = season_id.trim().to_string();
    if season_id.is_empty() || !season_id.bytes().all(|b| b.is_ascii_digit()) {
        return Err("无效的番剧/影视 season_id".to_string());
    }
    let cookie = effective_cookie(&cookie).await?;
    let url = format!("https://api.bilibili.com/pgc/view/web/season?season_id={season_id}");
    let v = get_json(&url, Some(&cookie)).await?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

/// WBI-signed user search. Returns the raw Bilibili JSON object.
pub async fn search_users_json(
    keyword: String,
    page: u32,
    page_size: u32,
) -> Result<String, String> {
    search_type_json("bili_user", keyword, page, page_size).await
}

/// WBI-signed live room search. Returns the raw Bilibili JSON object.
pub async fn search_live_json(
    keyword: String,
    page: u32,
    page_size: u32,
) -> Result<String, String> {
    search_type_json("live_room", keyword, page, page_size).await
}

/// Video detail + playurl for a bvid. Returns a compact JSON object with the
/// first DASH video/audio URLs.
pub async fn video_play_json(bvid: String, qn: u32, cookie: String) -> Result<String, String> {
    let cookie = effective_cookie(&cookie).await?;
    let qn = qn.clamp(16, 80);
    // The recommendation feed already carries `cid`. The Dart caller passes
    // it as "BV...|cid"; in that case skip the extra view request, which was
    // one of the two serial Bilibili API round trips on the first-frame path.
    let (bvid, known_cid) = match bvid.split_once('|') {
        Some((id, cid_text)) => {
            let parsed = cid_text.trim().parse::<i64>().unwrap_or(0);
            (id.trim().to_string(), if parsed > 0 { Some(parsed) } else { None })
        }
        None => (bvid, None),
    };
    let mut view = serde_json::Value::Null;
    let cid = if let Some(cid) = known_cid {
        cid
    } else {
        let view_url = format!("https://api.bilibili.com/x/web-interface/view?bvid={bvid}");
        view = get_json(&view_url, Some(&cookie)).await?;
        view["data"]["cid"]
            .as_i64()
            .ok_or_else(|| format!("no cid: {view}"))?
    };
    let title = view["data"]["title"].as_str().unwrap_or_default().to_string();
    // fnval=1 asks for a single MP4 (video + audio) instead of DASH, which
    // keeps the Phase 0 player simple. Later we can switch to DASH.
    let play_url = format!(
        "https://api.bilibili.com/x/player/playurl?bvid={bvid}&cid={cid}&qn={qn}&fnval=1&fnver=0&fourk=1"
    );
    let play = get_json(&play_url, Some(&cookie)).await?;
    let item = play["data"]["durl"]
        .as_array()
        .and_then(|a| a.first())
        .ok_or_else(|| format!("no durl: {play}"))?;
    let backups: Vec<&str> = item["backup_url"]
        .as_array()
        .map(|a| a.iter().filter_map(|v| v.as_str()).collect())
        .unwrap_or_default();
    let stat = view["data"]["stat"].clone();
    // Tags are optional metadata. Keep them out of the playback critical path;
    // the client requests them separately after the first frame is ready.
    let dimension = &view["data"]["dimension"];
    let out = json!({
        "bvid": bvid,
        "aid": view["data"]["aid"].as_i64().unwrap_or(0),
        "cid": cid,
        "title": title,
        "video_url": item["url"].as_str().unwrap_or_default(),
        "backup_urls": backups,
        "quality": play["data"]["quality"].as_i64().unwrap_or(0),
        "format": play["data"]["format"].as_str().unwrap_or_default(),
        "tname": view["data"]["tname"].as_str().unwrap_or_default(),
        "desc": view["data"]["desc"].as_str().unwrap_or_default(),
        "duration_ms": view["data"]["duration"].as_i64().unwrap_or(0) * 1000,
        "width": dimension["width"].as_i64().unwrap_or(0),
        "height": dimension["height"].as_i64().unwrap_or(0),
        "tags": [],
        "content_type": "video",
        "stat": {
            "view": stat["view"].as_i64().unwrap_or(0),
            "like": stat["like"].as_i64().unwrap_or(0),
            "reply": stat["reply"].as_i64().unwrap_or(0),
            "share": stat["share"].as_i64().unwrap_or(0),
        },
    });
    serde_json::to_string(&out).map_err(|e| e.to_string())
}


/// Optional tags metadata, fetched off the playback critical path.
pub async fn tags_json(bvid: String, cookie: String) -> Result<String, String> {
    let cookie = effective_cookie(&cookie).await?;
    let tags_url = format!("https://api.bilibili.com/x/tag/archive/tags?bvid={bvid}");
    let value = get_json(&tags_url, Some(&cookie)).await?;
    let tags: Vec<String> = value["data"]
        .as_array()
        .map(|items| {
            items
                .iter()
                .filter_map(|item| item["tag_name"].as_str())
                .filter(|name| !name.trim().is_empty())
                .map(str::to_string)
                .collect()
        })
        .unwrap_or_default();
    serde_json::to_string(&json!({"tags": tags})).map_err(|e| e.to_string())
}

fn value_as_string(value: &Value) -> String {
    match value {
        Value::String(text) => text.clone(),
        Value::Number(number) => number.to_string(),
        _ => String::new(),
    }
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

fn normalize_comment(c: &Value) -> Value {
    let member = &c["member"];
    let region = c["reply_control"]["location"]
        .as_str()
        .unwrap_or_default()
        .trim_start_matches("IP属地：")
        .trim_start_matches("IP属地:")
        .trim();
    // Bilibili attaches image emote metadata separately from the plain text:
    // content.emote maps "[doge]" (or another token) to its image URL/size.
    let emotes: Vec<Value> = c["content"]["emote"]
        .as_object()
        .map(|entries| {
            entries
                .iter()
                .filter_map(|(token, emote)| {
                    let url = normalize_url(emote["url"].as_str().unwrap_or_default());
                    if token.is_empty() || url.is_empty() {
                        return None;
                    }
                    Some(json!({
                        "text": token,
                        "url": url,
                        "size": emote["meta"]["size"].as_i64().unwrap_or(1),
                    }))
                })
                .collect()
        })
        .unwrap_or_default();
    let pictures: Vec<Value> = c["content"]["pictures"]
        .as_array()
        .map(|entries| {
            entries
                .iter()
                .filter_map(|picture| {
                    let url = normalize_url(picture["img_src"].as_str().unwrap_or_default());
                    if url.is_empty() {
                        return None;
                    }
                    Some(json!({
                        "url": url,
                        "width": picture["img_width"].as_i64().unwrap_or(0),
                        "height": picture["img_height"].as_i64().unwrap_or(0),
                    }))
                })
                .collect()
        })
        .unwrap_or_default();
    json!({
        "id": value_as_string(&c["rpid"]),
        "text": c["content"]["message"].as_str().unwrap_or_default(),
        "emotes": emotes,
        "pictures": pictures,
        "like_count": c["like"].as_i64().unwrap_or(0),
        "reply_count": c["rcount"].as_i64().unwrap_or(0),
        "ctime": c["ctime"].as_i64().unwrap_or(0),
        "user_name": member["uname"].as_str().unwrap_or_default(),
        "user_avatar": normalize_url(member["avatar"].as_str().unwrap_or_default()),
        "user_id": value_as_string(&member["mid"]),
        "region": region,
        "root": value_as_string(&c["root"]),
        "parent": value_as_string(&c["parent"]),
        "liked": c["action"].as_i64().unwrap_or(0) == 1,
        "action": c["action"].as_i64().unwrap_or(0),
    })
}

fn comment_page(
    value: &Value,
    next_page: u32,
    total: i64,
    has_more: bool,
) -> Value {
    let items = value["data"]["replies"]
        .as_array()
        .map(|replies| replies.iter().map(normalize_comment).collect::<Vec<_>>())
        .unwrap_or_default();
    json!({
        "items": items,
        "total": total,
        "has_more": has_more,
        "next": next_page.to_string(),
    })
}

fn comment_error(value: &Value) -> Option<String> {
    let code = value["code"].as_i64().unwrap_or(0);
    if code == 0 {
        None
    } else {
        Some(format!(
            "bilibili code={code}: {}",
            value["message"].as_str().unwrap_or("")
        ))
    }
}

/// Paged top-level comments for a video.
pub async fn comments_json(
    cookie: String,
    aid: i64,
    page: u32,
    page_size: u32,
) -> Result<String, String> {
    if aid <= 0 {
        return Err("invalid aid".to_string());
    }
    let page = page.max(1);
    let page_size = page_size.clamp(1, 50);
    let url = format!(
        "https://api.bilibili.com/x/v2/reply?type=1&oid={aid}&sort=2&pn={page}&ps={page_size}&nohot=1"
    );
    let optional = (!cookie.trim().is_empty()).then_some(cookie.as_str());
    let value = get_json(&url, optional).await?;
    if let Some(error) = comment_error(&value) {
        return Err(error);
    }
    let page_data = &value["data"]["page"];
    let total = page_data["count"].as_i64().unwrap_or(0);
    let current = page_data["num"].as_i64().unwrap_or(page as i64);
    let size = page_data["size"].as_i64().unwrap_or(page_size as i64);
    let has_more = current * size < total;
    let out = comment_page(&value, page.saturating_add(1), total, has_more);
    serde_json::to_string(&out).map_err(|e| e.to_string())
}

/// Paged second-level comments under one top-level comment.
pub async fn comment_replies_json(
    cookie: String,
    aid: i64,
    root: String,
    page: u32,
    page_size: u32,
) -> Result<String, String> {
    if aid <= 0 || root.trim().is_empty() {
        return Err("invalid aid/root".to_string());
    }
    let page = page.max(1);
    let page_size = page_size.clamp(1, 50);
    let url = format!(
        "https://api.bilibili.com/x/v2/reply/reply?type=1&oid={aid}&root={}&pn={page}&ps={page_size}&nohot=1",
        urlencoding_encode(&root)
    );
    let optional = (!cookie.trim().is_empty()).then_some(cookie.as_str());
    let value = get_json(&url, optional).await?;
    if let Some(error) = comment_error(&value) {
        return Err(error);
    }
    let page_data = &value["data"]["page"];
    let total = page_data["count"].as_i64().unwrap_or(0);
    let current = page_data["num"].as_i64().unwrap_or(page as i64);
    let size = page_data["size"].as_i64().unwrap_or(page_size as i64);
    let has_more = current * size < total;
    let out = comment_page(&value, page.saturating_add(1), total, has_more);
    serde_json::to_string(&out).map_err(|e| e.to_string())
}

async fn post_form_json(
    url: &str,
    cookie: &str,
    form: &[(String, String)],
    referer: &str,
) -> Result<Value, String> {
    let client = client()?;
    let resp = client
        .post(url)
        .header("Cookie", cookie)
        .header("Referer", referer)
        .form(form)
        .send()
        .await
        .map_err(|e| format!("request: {e}"))?;
    let status = resp.status();
    let body = resp.text().await.map_err(|e| format!("body: {e}"))?;
    if !status.is_success() {
        return Err(format!("http {status}: {body}"));
    }
    serde_json::from_str(&body).map_err(|e| format!("json: {e}: {body}"))
}

/// Whether the logged-in account liked a video (data is 0 or 1).
pub async fn has_like_json(cookie: String, bvid: String) -> Result<String, String> {
    if cookie.trim().is_empty() || bvid.trim().is_empty() {
        return Err("login required".to_string());
    }
    let cookie = effective_cookie(&cookie).await?;
    let url = format!(
        "https://api.bilibili.com/x/web-interface/archive/has/like?bvid={}",
        urlencoding_encode(&bvid)
    );
    let value = get_json(&url, Some(&cookie)).await?;
    if let Some(error) = comment_error(&value) {
        return Err(error);
    }
    Ok(serde_json::to_string(&value).map_err(|e| e.to_string())?)
}

/// Like (1) or unlike (2) a video with the web Cookie+CSRF pair.
pub async fn like_json(
    cookie: String,
    csrf: String,
    bvid: String,
    like: bool,
) -> Result<String, String> {
    if cookie.trim().is_empty() || csrf.trim().is_empty() {
        return Err("login required".to_string());
    }
    let cookie = effective_cookie(&cookie).await?;
    let form = vec![
        ("bvid".to_string(), bvid.clone()),
        ("like".to_string(), if like { "1" } else { "2" }.to_string()),
        ("csrf".to_string(), csrf),
    ];
    let value = post_form_json(
        "https://api.bilibili.com/x/web-interface/archive/like",
        &cookie,
        &form,
        &format!("https://www.bilibili.com/video/{bvid}"),
    )
    .await?;
    Ok(serde_json::to_string(&value).map_err(|e| e.to_string())?)
}

/// Add a comment. Pass an empty `root` for a top-level comment, or the root
/// comment id for a second-level reply.
pub async fn comment_add_json(
    cookie: String,
    csrf: String,
    aid: i64,
    message: String,
    root: String,
    parent: String,
    pictures: String,
) -> Result<String, String> {
    if cookie.trim().is_empty() || csrf.trim().is_empty() {
        return Err("login required".to_string());
    }
    let message = message.trim();
    let pictures = pictures.trim().to_string();
    if (message.is_empty() && pictures.is_empty()) || message.chars().count() > 1000 {
        return Err("comment length invalid".to_string());
    }
    let cookie = effective_cookie(&cookie).await?;
    let mut form = vec![
        ("type".to_string(), "1".to_string()),
        ("oid".to_string(), aid.to_string()),
        ("message".to_string(), message.to_string()),
        ("plat".to_string(), "1".to_string()),
        ("csrf".to_string(), csrf),
    ];
    if !root.trim().is_empty() {
        form.push(("root".to_string(), root));
    }
    if !parent.trim().is_empty() {
        form.push(("parent".to_string(), parent));
    }
    if !pictures.trim().is_empty() {
        form.push(("pictures".to_string(), pictures));
    }
    // Since 2026-11 Bilibili marks unsigned reply/add requests as self-only
    // (state=17). Sign the query with WBI before submitting the form.
    let (img, sub) = wbi_keys().await?;
    let signed_pairs: Vec<(&str, String)> = form
        .iter()
        .map(|(key, value)| (key.as_str(), value.clone()))
        .collect();
    let query = wbi_sign(&signed_pairs, &img, &sub);
    let url = format!("https://api.bilibili.com/x/v2/reply/add?{query}");
    let value = post_form_json(
        &url,
        &cookie,
        &form,
        "https://www.bilibili.com/",
    )
    .await?;
    let comment = value["data"]["reply"]
        .as_object()
        .map(|_| normalize_comment(&value["data"]["reply"]));
    let out = json!({
        "code": value["code"],
        "message": value["message"],
        "rpid": value["data"]["rpid_str"].as_str().unwrap_or_default(),
        "comment": comment,
    });
    Ok(serde_json::to_string(&out).map_err(|e| e.to_string())?)
}

/// Delete one of the current account's own comments.
pub async fn comment_delete_json(
    cookie: String,
    csrf: String,
    aid: i64,
    rpid: String,
) -> Result<String, String> {
    if cookie.trim().is_empty() || csrf.trim().is_empty() {
        return Err("login required".to_string());
    }
    let cookie = effective_cookie(&cookie).await?;
    let form = vec![
        ("type".to_string(), "1".to_string()),
        ("oid".to_string(), aid.to_string()),
        ("rpid".to_string(), rpid),
        ("csrf".to_string(), csrf),
    ];
    let value = post_form_json(
        "https://api.bilibili.com/x/v2/reply/del",
        &cookie,
        &form,
        "https://www.bilibili.com/",
    )
    .await?;
    Ok(serde_json::to_string(&value).map_err(|e| e.to_string())?)
}

/// Follow or unfollow a user. `act=1` follows and `act=2` unfollows.
pub async fn follow_json(
    cookie: String,
    csrf: String,
    mid: String,
    follow: bool,
) -> Result<String, String> {
    if cookie.trim().is_empty() || csrf.trim().is_empty() {
        return Err("login required".to_string());
    }
    let cookie = effective_cookie(&cookie).await?;
    let form = vec![
        ("fid".to_string(), mid.clone()),
        ("act".to_string(), if follow { "1" } else { "2" }.to_string()),
        ("re_src".to_string(), "11".to_string()),
        ("csrf".to_string(), csrf),
    ];
    let value = post_form_json(
        "https://api.bilibili.com/x/relation/modify",
        &cookie,
        &form,
        &format!("https://space.bilibili.com/{mid}"),
    )
    .await?;
    Ok(serde_json::to_string(&value).map_err(|e| e.to_string())?)
}

/// Author profile + a page of their videos. Anonymous profile data works;
/// passing a Cookie also resolves the current follow state.
pub async fn author_json(
    mid: String,
    cookie: String,
    page: u32,
    page_size: u32,
) -> Result<String, String> {
    let mid = mid.trim();
    if mid.is_empty() {
        return Err("invalid mid".to_string());
    }
    let page = page.max(1);
    let page_size = page_size.clamp(1, 30);
    let optional = (!cookie.trim().is_empty()).then_some(cookie.as_str());
    let card_url = format!(
        "https://api.bilibili.com/x/web-interface/card?mid={}",
        urlencoding_encode(mid)
    );
    let card_value = get_json(&card_url, optional).await?;
    if card_value["code"].as_i64() != Some(0) {
        return Err(format!(
            "bilibili card: code={} message={}",
            card_value["code"], card_value["message"]
        ));
    }
    let (img, sub) = wbi_keys().await?;
    let params = vec![
        ("mid", mid.to_string()),
        ("ps", page_size.to_string()),
        ("pn", page.to_string()),
        ("order", "pubdate".to_string()),
        ("tid", "0".to_string()),
        ("keyword", String::new()),
        ("platform", "web".to_string()),
        ("web_location", "1550101".to_string()),
        ("order_avoided", "true".to_string()),
    ];
    let query = wbi_sign(&params, &img, &sub);
    let arc_url = format!("https://api.bilibili.com/x/space/wbi/arc/search?{query}");
    let arc_value = get_json(&arc_url, optional).await?;
    if arc_value["code"].as_i64() != Some(0) {
        return Err(format!(
            "bilibili arc/search: code={} message={}",
            arc_value["code"], arc_value["message"]
        ));
    }

    let card = &card_value["data"]["card"];
    let name = card["name"].as_str().unwrap_or_default().to_string();
    let face = normalize_url(card["face"].as_str().unwrap_or_default());
    let followed = card_value["data"]["following"].as_bool().unwrap_or(false);
    let is_self = cookie_value(&cookie, "DedeUserID")
        .and_then(|value| value.parse::<i64>().ok())
        .is_some_and(|uid| uid.to_string() == mid);
    let follow_available = optional.is_some() && !is_self;

    let videos = arc_value["data"]["list"]["vlist"]
        .as_array()
        .map(|list| {
            list.iter()
                .filter_map(|item| {
                    let bvid = item["bvid"].as_str()?;
                    if bvid.is_empty() {
                        return None;
                    }
                    Some(json!({
                        "platform": "bilibili",
                        "id": bvid,
                        "aid": item["aid"].as_i64().unwrap_or(0),
                        "title": item["title"].as_str().unwrap_or_default(),
                        "cover": normalize_url(item["pic"].as_str().unwrap_or_default()),
                        "author_id": mid,
                        "author_name": name,
                        "author_avatar": face,
                        "like_count": 0,
                        "comment_count": item["comment"].as_i64().unwrap_or(0),
                        "share_count": 0,
                        "liked": false,
                        "follow_status": if followed { 1 } else { 0 },
                        "video_url": Value::Null,
                        "play_count": item["play"].as_i64().unwrap_or(0),
                    }))
                })
                .collect::<Vec<_>>()
        })
        .unwrap_or_default();
    let total = arc_value["data"]["page"]["count"].as_i64().unwrap_or(0);
    let has_more = total > (page as i64) * (page_size as i64);
    let out = json!({
        "profile": {
            "platform": "bilibili",
            "id": mid,
            "name": name,
            "avatar": face,
            "signature": card["sign"].as_str().unwrap_or_default(),
            "follower_count": card_value["data"]["follower"].as_i64().unwrap_or(0),
            "following_count": card["friend"].as_i64().unwrap_or(0),
            "video_count": card_value["data"]["archive_count"].as_i64().unwrap_or(0),
            "liked_count": card_value["data"]["like_num"].as_i64().unwrap_or(0),
            "followed": followed,
            "follow_available": follow_available,
            "is_self": is_self,
        },
        "videos": videos,
        "has_more": has_more,
        "next": if has_more { (page + 1).to_string() } else { String::new() },
        "total": total,
    });
    serde_json::to_string(&out).map_err(|e| e.to_string())
}

/// Bilibili web QR login: generate a QR code.
pub async fn qrcode_generate_json() -> Result<String, String> {
    let url = "https://passport.bilibili.com/x/passport-login/web/qrcode/generate?source=main-feature";
    let v = get_json(url, None).await?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

/// Bilibili web QR login: poll the QR code state.
pub async fn qrcode_poll_json(qrcode_key: String) -> Result<String, String> {
    let url = format!(
        "https://passport.bilibili.com/x/passport-login/web/qrcode/poll?qrcode_key={}",
        urlencoding_encode(&qrcode_key)
    );
    let (mut v, set_cookies) = get_json_with_headers(&url, None).await?;
    // The success response may carry credentials in Set-Cookie headers and/or
    // in data.url. Return both so the UI can persist the cookie.
    if v["data"]["code"].as_i64() == Some(0) {
        let cookie = cookie_from_set_cookie(&set_cookies);
        if let Some(data) = v["data"].as_object_mut() {
            data.insert("cookie".to_string(), Value::String(cookie));
        }
    }
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

fn urlencoding_encode(s: &str) -> String {
    url::form_urlencoded::byte_serialize(s.as_bytes()).collect()
}


fn cookie_value(cookie: &str, key: &str) -> Option<String> {
    for part in cookie.split(';') {
        if let Some((k, v)) = part.split_once('=') {
            if k.trim() == key {
                return Some(v.trim().to_string());
            }
        }
    }
    None
}

fn unix_ts() -> String {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs().to_string())
        .unwrap_or_else(|_| "0".to_string())
}

static BILI_PROFILE_CACHE: OnceLock<Mutex<HashMap<i64, (String, String)>>> = OnceLock::new();

async fn bili_sender_profile(mid: i64, cookie: &str) -> Option<(String, String)> {
    let cell = BILI_PROFILE_CACHE.get_or_init(|| Mutex::new(HashMap::new()));
    if let Some(profile) = cell.lock().ok().and_then(|guard| guard.get(&mid).cloned()) {
        return Some(profile);
    }
    let url = format!("https://api.bilibili.com/x/web-interface/card?mid={mid}");
    let value = get_json(&url, Some(cookie)).await.ok()?;
    if value["code"].as_i64() != Some(0) {
        return None;
    }
    let name = value["data"]["card"]["name"]
        .as_str()
        .unwrap_or_default()
        .trim()
        .to_string();
    let face = normalize_url(
        value["data"]["card"]["face"]
            .as_str()
            .unwrap_or_default(),
    );
    if name.is_empty() {
        return None;
    }
    let profile = (name, face);
    if let Ok(mut guard) = cell.lock() {
        guard.insert(mid, profile.clone());
    }
    Some(profile)
}

async fn enrich_dm_senders(value: &mut Value, cookie: &str) {
    let own_mid = cookie_value(cookie, "DedeUserID").and_then(|v| v.parse::<i64>().ok());
    let senders: Vec<i64> = {
        let Some(messages) = value
            .pointer("/data/messages")
            .and_then(Value::as_array)
        else {
            return;
        };
        let mut seen = Vec::new();
        for message in messages {
            let Some(mid) = message.get("sender_uid").and_then(Value::as_i64) else {
                continue;
            };
            if Some(mid) == own_mid || seen.contains(&mid) {
                continue;
            }
            seen.push(mid);
        }
        seen.into_iter().take(30).collect()
    };
    let mut profiles = HashMap::new();
    for mid in senders {
        if let Some(profile) = bili_sender_profile(mid, cookie).await {
            profiles.insert(mid, profile);
        }
    }
    let Some(messages) = value
        .pointer_mut("/data/messages")
        .and_then(Value::as_array_mut)
    else {
        return;
    };
    for message in messages {
        let Some(mid) = message.get("sender_uid").and_then(Value::as_i64) else {
            continue;
        };
        let Some((name, face)) = profiles.get(&mid) else {
            continue;
        };
        if let Some(object) = message.as_object_mut() {
            object.insert("sender_name".to_string(), json!(name));
            object.insert("sender_avatar".to_string(), json!(face));
        }
    }
}

static BILI_EMOJI_CACHE: OnceLock<Mutex<Option<HashMap<String, String>>>> = OnceLock::new();

async fn bili_emoji_map(cookie: &str) -> Option<HashMap<String, String>> {
    let cell = BILI_EMOJI_CACHE.get_or_init(|| Mutex::new(None));
    if let Some(map) = cell.lock().ok().and_then(|guard| guard.clone()) {
        return Some(map);
    }
    let url = "https://api.bilibili.com/x/emote/user/panel/web?business=reply&web_location=0.0";
    let value = get_json(url, Some(cookie)).await.ok()?;
    let mut map = HashMap::new();
    if let Some(packages) = value
        .get("data")
        .and_then(|data| data.get("packages"))
        .and_then(Value::as_array)
    {
        for package in packages {
            let Some(emotes) = package.get("emote").and_then(Value::as_array) else {
                continue;
            };
            for emote in emotes {
                let text = emote.get("text").and_then(Value::as_str).unwrap_or_default();
                let url = emote.get("url").and_then(Value::as_str).unwrap_or_default();
                if !text.is_empty() && !url.is_empty() {
                    map.insert(text.to_string(), url.to_string());
                }
            }
        }
    }
    if map.is_empty() {
        return None;
    }
    if let Ok(mut guard) = cell.lock() {
        *guard = Some(map.clone());
    }
    Some(map)
}

/// Batch-resolve Bilibili user cards for IM session rows. The get_sessions
/// endpoint usually omits account_info, so the inbox needs this separate call.
pub async fn user_cards_json(cookie: String, uids: String) -> Result<String, String> {
    let uids = uids.trim();
    if uids.is_empty() {
        return Err("missing uids".to_string());
    }
    let url = format!(
        "https://api.vc.bilibili.com/account/v1/user/cards?uids={}",
        urlencoding_encode(uids)
    );
    let value = get_json(&url, Some(&cookie)).await?;
    serde_json::to_string(&value).map_err(|e| e.to_string())
}

pub async fn dm_sessions_json(cookie: String, session_type: u32) -> Result<String, String> {
    let url = format!(
        "https://api.vc.bilibili.com/session_svr/v1/session_svr/get_sessions?session_type={}&sort_rule=2&size=50&build=0&mobi_app=web",
        session_type
    );
    let v = get_json(&url, Some(&cookie)).await?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

pub async fn dm_messages_json(
    cookie: String,
    talker_id: u64,
    session_type: u32,
    size: u32,
) -> Result<String, String> {
    dm_messages_page_json(cookie, talker_id, session_type, size, 0).await
}

/// Fetch a page of Bilibili DM messages. Passing end_seqno > 0 asks for the
/// page before that sequence number, which powers "load earlier messages".
pub async fn dm_messages_page_json(
    cookie: String,
    talker_id: u64,
    session_type: u32,
    size: u32,
    end_seqno: u64,
) -> Result<String, String> {
    let end_param = if end_seqno > 0 {
        format!("&end_seqno={end_seqno}")
    } else {
        String::new()
    };
    let url = format!(
        "https://api.vc.bilibili.com/svr_sync/v1/svr_sync/fetch_session_msgs?talker_id={}&session_type={}&size={}&sender_device_id=1&build=0&mobi_app=web{}",
        talker_id,
        session_type,
        size.clamp(1, 200),
        end_param
    );
    let mut v = get_json(&url, Some(&cookie)).await?;
    if let Some(emojis) = bili_emoji_map(&cookie).await {
        if let Some(object) = v.as_object_mut() {
            object.insert("emojis".to_string(), json!(emojis));
        }
    }
    enrich_dm_senders(&mut v, &cookie).await;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

/// Mark a Bilibili private-message conversation as read. The web endpoint
/// uses the newest message seqno as ack_seqno; callers pass the max seqno
/// from the loaded message page.
pub async fn dm_ack_json(
    cookie: String,
    talker_id: u64,
    session_type: u32,
    ack_seqno: u64,
    csrf: String,
) -> Result<String, String> {
    if cookie.trim().is_empty() || csrf.trim().is_empty() {
        return Err("login required".to_string());
    }
    let form = vec![
        ("talker_id".to_string(), talker_id.to_string()),
        ("session_type".to_string(), session_type.to_string()),
        ("ack_seqno".to_string(), ack_seqno.to_string()),
        ("csrf_token".to_string(), csrf.clone()),
        ("csrf".to_string(), csrf),
        ("build".to_string(), "0".to_string()),
        ("mobi_app".to_string(), "web".to_string()),
    ];
    let value = post_form_json(
        "https://api.vc.bilibili.com/session_svr/v1/session_svr/update_ack",
        &cookie,
        &form,
        "https://message.bilibili.com/",
    )
    .await?;
    if value["code"].as_i64() != Some(0) {
        return Err(format!(
            "bilibili update_ack: code={} message={}",
            value["code"], value["message"]
        ));
    }
    serde_json::to_string(&value).map_err(|e| e.to_string())
}

const DM_SHARE_CARD_PREFIX: &str = "__tomuch_share_card__";

/// Build the web_im message type and content for a DM. A normal text message
/// is wrapped in `{"content": ...}`; an internal share-card envelope becomes a
/// real Bilibili msg_type=7 card so the recipient sees cover/title/author.
fn dm_message_payload(text: &str) -> Result<(&'static str, String), String> {
    if let Some(rest) = text.strip_prefix(DM_SHARE_CARD_PREFIX) {
        let card: Value = serde_json::from_str(rest)
            .map_err(|e| format!("share card json: {e}"))?;
        if card.get("title").and_then(Value::as_str).unwrap_or("").is_empty() {
            return Err("share card missing title".to_string());
        }
        return Ok(("7", card.to_string()));
    }
    let content = serde_json::json!({ "content": text }).to_string();
    Ok(("1", content))
}

pub async fn dm_send_json(cookie: String, receiver_id: u64, text: String) -> Result<String, String> {
    let sender = cookie_value(&cookie, "DedeUserID")
        .ok_or_else(|| "cookie missing DedeUserID".to_string())?;
    let csrf = cookie_value(&cookie, "bili_jct")
        .ok_or_else(|| "cookie missing bili_jct".to_string())?;
    let dev_id = uuid::Uuid::new_v4().to_string();
    let ts = unix_ts();

    let (img, sub) = wbi_keys().await?;
    let wbi_params = vec![
        ("w_sender_uid", sender.clone()),
        ("w_receiver_id", receiver_id.to_string()),
        ("w_dev_id", dev_id.clone()),
    ];
    let query = wbi_sign(&wbi_params, &img, &sub);
    let url = format!("https://api.vc.bilibili.com/web_im/v1/web_im/send_msg?{query}");

    let (msg_type, content) = dm_message_payload(&text)?;
    let form = [
        ("msg[sender_uid]", sender),
        ("msg[receiver_id]", receiver_id.to_string()),
        ("msg[receiver_type]", "1".to_string()),
        ("msg[msg_type]", msg_type.to_string()),
        ("msg[msg_status]", "0".to_string()),
        ("msg[dev_id]", dev_id),
        ("msg[timestamp]", ts),
        ("msg[new_face_version]", "1".to_string()),
        ("msg[content]", content),
        ("csrf", csrf.clone()),
        ("csrf_token", csrf),
        ("build", "0".to_string()),
        ("mobi_app", "web".to_string()),
    ];

    let client = client()?;
    let resp = client
        .post(&url)
        .header("Cookie", cookie)
        .header("Referer", "https://message.bilibili.com/")
        .form(&form)
        .send()
        .await
        .map_err(|e| format!("request: {e}"))?;
    let status = resp.status();
    let body = resp.text().await.map_err(|e| format!("body: {e}"))?;
    if !status.is_success() {
        return Err(format!("http {status}: {body}"));
    }
    let v: Value = serde_json::from_str(&body).map_err(|e| format!("json: {e}: {body}"))?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}


pub async fn dm_mutual_sessions_json(cookie: String) -> Result<String, String> {
    let friends = get_json("https://api.bilibili.com/x/relation/friends", Some(&cookie)).await?;
    if friends["code"].as_i64() != Some(0) {
        return Err(format!(
            "relation/friends: code={} message={}",
            friends["code"], friends["message"]
        ));
    }
    let mut by_mid: HashMap<i64, Value> = HashMap::new();
    if let Some(list) = friends["data"]["list"].as_array() {
        for f in list {
            if let Some(mid) = f["mid"].as_i64() {
                by_mid.insert(mid, f.clone());
            }
        }
    }

    let sessions = get_json(
        "https://api.vc.bilibili.com/session_svr/v1/session_svr/get_sessions?session_type=4&group_fold=0&unfollow_fold=0&sort_rule=2&size=50&build=0&mobi_app=web",
        Some(&cookie),
    )
    .await?;
    let mut out = sessions;
    if let Some(list) = out["data"]["session_list"].as_array_mut() {
        list.retain(|s| {
            let session_type = s["session_type"].as_i64().unwrap_or(0);
            let talker_id = s["talker_id"].as_i64().unwrap_or(0);
            session_type == 1 && by_mid.contains_key(&talker_id)
        });
        for s in list.iter_mut() {
            let Some(talker_id) = s["talker_id"].as_i64() else { continue; };
            let Some(friend) = by_mid.get(&talker_id) else { continue; };
            let name = friend["uname"].as_str().unwrap_or("");
            let face = friend["face"].as_str().unwrap_or("");
            if let Some(account) = s["account_info"].as_object_mut() {
                if account.get("name").and_then(|v| v.as_str()).unwrap_or("").is_empty() {
                    account.insert("name".to_string(), Value::String(name.to_string()));
                }
                if account.get("pic_url").and_then(|v| v.as_str()).unwrap_or("").is_empty() {
                    account.insert("pic_url".to_string(), Value::String(face.to_string()));
                }
            } else {
                s["account_info"] = serde_json::json!({ "name": name, "pic_url": face });
            }
        }
    }
    serde_json::to_string(&out).map_err(|e| e.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn mixin_key_is_32_chars() {
        let key = mixin_key(
            "https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png",
            "https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png",
        );
        assert_eq!(key.len(), 32);
    }

    #[test]
    fn bilibili_ad_cards_are_detected() {
        assert!(is_bilibili_ad(&json!({"goto": "ad"})));
        assert!(is_bilibili_ad(&json!({"ad_info": {"ad_id": "x"}})));
        assert!(is_bilibili_ad(&json!({"business_info": {"title": "广告"}})));
        assert!(!is_bilibili_ad(&json!({
            "goto": "av",
            "business_info": null,
            "ad_info": null,
            "card_type": "av"
        })));
    }
}

/// Normalized recent interaction reminders: likes, replies and new followers.
/// The like/reply endpoints normally advance the read cursor; the app calls
/// this only when the Messages tab becomes active, so that is acceptable.
pub async fn notifications_json(cookie: String, uid: u64) -> Result<String, String> {
    let cookie = effective_cookie(&cookie).await?;
    let mut out: Vec<Value> = Vec::new();
    let mut seen: HashSet<String> = HashSet::new();
    let mut errors: Vec<String> = Vec::new();

    match get_json(
        "https://api.bilibili.com/x/msgfeed/like?build=0&mobi_app=web&platform=web&pn=1&ps=20",
        Some(&cookie),
    )
    .await
    {
        Ok(value) => {
            for section in ["latest", "total"] {
                for item in value["data"][section]["items"]
                    .as_array()
                    .into_iter()
                    .flatten()
                {
                    let id = item["id"].as_i64().unwrap_or(0).to_string();
                    if !seen.insert(format!("like:{id}")) {
                        continue;
                    }
                    let Some(user) = item["users"]
                        .as_array()
                        .and_then(|users| users.first())
                    else {
                        continue;
                    };
                    let is_comment = item["item"]["type"].as_str() == Some("reply");
                    out.push(json!({
                        "id": format!("like:{id}"),
                        "platform": "bilibili",
                        "type": "like",
                        "userName": user["nickname"].as_str().unwrap_or_default(),
                        "userAvatar": user["avatar"].as_str().unwrap_or_default(),
                        "text": if is_comment { "赞了你的评论" } else { "赞了你的视频" },
                        "content": item["item"]["title"].as_str().unwrap_or_default(),
                        "targetTitle": item["item"]["title"].as_str().unwrap_or_default(),
                        "targetUrl": item["item"]["uri"].as_str().unwrap_or_default(),
                        "timestampMs": item["like_time"].as_u64().unwrap_or(0) * 1000,
                        "userCount": item["counts"].as_u64().unwrap_or(1),
                    }));
                }
            }
        }
        Err(error) => errors.push(format!("点赞：{error}")),
    }

    match get_json(
        "https://api.bilibili.com/x/msgfeed/reply?build=0&mobi_app=web&platform=web",
        Some(&cookie),
    )
    .await
    {
        Ok(value) => {
            for item in value["data"]["items"].as_array().into_iter().flatten() {
                let id = item["id"].as_i64().unwrap_or(0).to_string();
                if !seen.insert(format!("reply:{id}")) {
                    continue;
                }
                let Some(user) = item.get("user") else {
                    continue;
                };
                let content = item["item"]["source_content"]
                    .as_str()
                    .filter(|value| !value.is_empty())
                    .or_else(|| item["item"]["root_reply_content"].as_str())
                    .unwrap_or_default();
                out.push(json!({
                    "id": format!("reply:{id}"),
                    "platform": "bilibili",
                    "type": "reply",
                    "userName": user["nickname"].as_str().unwrap_or_default(),
                    "userAvatar": user["avatar"].as_str().unwrap_or_default(),
                    "text": "回复了你",
                    "content": content,
                    "targetTitle": item["item"]["title"].as_str().unwrap_or_default(),
                    "targetUrl": item["item"]["uri"].as_str().unwrap_or_default(),
                    "timestampMs": item["reply_time"].as_u64().unwrap_or(0) * 1000,
                    "userCount": 1,
                }));
            }
        }
        Err(error) => errors.push(format!("回复：{error}")),
    }

    if uid > 0 {
        let unread = get_json(
            "https://api.bilibili.com/x/relation/followers/unread/count",
            Some(&cookie),
        )
        .await;
        let new_count = unread
            .ok()
            .and_then(|value| value["data"]["count"].as_u64())
            .unwrap_or(0)
            .min(20) as usize;
        if new_count > 0 {
            let url = format!(
                "https://api.bilibili.com/x/relation/followers?vmid={uid}&pn=1&ps={new_count}"
            );
            match get_json(&url, Some(&cookie)).await {
                Ok(value) => {
                    for user in value["data"]["list"]
                        .as_array()
                        .into_iter()
                        .flatten()
                        .take(new_count)
                    {
                        let mid = user["mid"].as_i64().unwrap_or(0).to_string();
                        if !seen.insert(format!("follow:{mid}")) {
                            continue;
                        }
                        out.push(json!({
                            "id": format!("follow:{mid}"),
                            "platform": "bilibili",
                            "type": "follow",
                            "userName": user["uname"].as_str().unwrap_or_default(),
                            "userAvatar": user["face"].as_str().unwrap_or_default(),
                            "text": "关注了你",
                            "content": "",
                            "targetTitle": "",
                            "targetUrl": format!("https://space.bilibili.com/{mid}"),
                            "timestampMs": user["mtime"].as_u64().unwrap_or(0) * 1000,
                            "userCount": 1,
                        }));
                    }
                }
                Err(error) => errors.push(format!("关注：{error}")),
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
    serde_json::to_string(&json!({"notifications": out, "errors": errors}))
        .map_err(|e| e.to_string())
}


#[cfg(test)]
mod share_card_tests {
    use super::*;

    #[test]
    fn text_dm_payload_wraps_content() {
        let (kind, content) = dm_message_payload("hello").unwrap();
        assert_eq!(kind, "1");
        assert!(content.contains("\"content\":\"hello\""));
    }

    #[test]
    fn share_card_payload_uses_msg_type_7() {
        let payload = format!(
            "{DM_SHARE_CARD_PREFIX}{{\"title\":\"t\",\"author\":\"a\",\"bvid\":\"BV1\",\"source\":5}}"
        );
        let (kind, content) = dm_message_payload(&payload).unwrap();
        assert_eq!(kind, "7");
        assert!(content.contains("\"bvid\":\"BV1\""));
    }

    #[test]
    fn share_card_without_title_is_rejected() {
        let payload = format!("{DM_SHARE_CARD_PREFIX}{{\"bvid\":\"BV1\"}}");
        assert!(dm_message_payload(&payload).is_err());
    }
}
