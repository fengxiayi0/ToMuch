//! Huya public web API client.
//!
//! The live list and room play URL are anonymous. Chat is a WebSocket using
//! Huya's current `wsapi.huya.com` group subscription protocol; see
//! `apps/mobile/lib/huya_danmaku.dart` for the protocol codec.

use std::time::Duration;

use serde_json::{json, Value};

const UA: &str = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";
const REFERER: &str = "https://www.huya.com/";

fn client() -> Result<reqwest::Client, String> {
    reqwest::Client::builder()
        .timeout(Duration::from_secs(15))
        .user_agent(UA)
        .build()
        .map_err(|e| format!("huya client: {e}"))
}

fn text(value: &Value) -> String {
    match value {
        Value::String(value) => value.trim().to_string(),
        Value::Number(value) => value.to_string(),
        _ => String::new(),
    }
}

fn normalize_image_url(raw: &str) -> String {
    if raw.starts_with("//") {
        format!("https:{raw}")
    } else if let Some(rest) = raw.strip_prefix("http://") {
        format!("https://{rest}")
    } else {
        raw.to_string()
    }
}

fn parse_count(value: &Value) -> u64 {
    if let Some(number) = value.as_u64() {
        return number;
    }
    if let Some(number) = value.as_i64() {
        return number.max(0) as u64;
    }
    let raw = text(value);
    let raw = raw.trim().trim_end_matches('人').trim();
    if let Some(number) = raw.strip_suffix('万') {
        return number
            .parse::<f64>()
            .map(|v| (v * 10000.0) as u64)
            .unwrap_or(0);
    }
    if let Some(number) = raw.strip_suffix('亿') {
        return number
            .parse::<f64>()
            .map(|v| (v * 100000000.0) as u64)
            .unwrap_or(0);
    }
    raw.parse::<u64>().unwrap_or(0)
}

async fn get_json(url: &str) -> Result<Value, String> {
    let response = client()?
        .get(url)
        .header("Referer", REFERER)
        .header("Accept", "application/json, text/plain, */*")
        .header("Accept-Language", "zh-CN,zh;q=0.9,en;q=0.8")
        .send()
        .await
        .map_err(|e| format!("huya request: {e}"))?;
    let status = response.status();
    let body = response
        .text()
        .await
        .map_err(|e| format!("huya body: {e}"))?;
    let trimmed = body.trim_start_matches('\u{feff}').trim();
    if !status.is_success() {
        return Err(format!(
            "huya http {}: {}",
            status.as_u16(),
            trimmed.chars().take(180).collect::<String>()
        ));
    }
    if trimmed.is_empty() {
        return Err("huya empty response".to_string());
    }
    if trimmed.starts_with('<') {
        return Err(format!(
            "huya returned HTML (risk control?): {}",
            trimmed.chars().take(180).collect::<String>()
        ));
    }
    serde_json::from_str(trimmed).map_err(|e| format!("huya non-JSON response: {e}"))
}

/// Live list page. Returns normalized items (room id, anchor uid, title,
/// anchor, avatar, cover, online count) plus page metadata.
pub async fn live_list_json(page: u32) -> Result<String, String> {
    let page = page.max(1);
    let url = format!(
        "https://www.huya.com/cache.php?m=LiveList&do=getLiveListByPage&gameId=0&tagAll=0&page={page}"
    );
    let value = get_json(&url).await?;
    if value["status"].as_i64() != Some(200) {
        return Err(format!(
            "huya live list: status={} message={}",
            value["status"],
            value["message"].as_str().unwrap_or("")
        ));
    }
    let data = &value["data"];
    let rows = data["datas"].as_array().cloned().unwrap_or_default();
    let items = rows
        .iter()
        .filter_map(|row| {
            let room_id = text(&row["profileRoom"]);
            if room_id.is_empty() {
                return None;
            }
            let room_name = text(&row["roomName"]);
            let introduction = text(&row["introduction"]);
            let game = text(&row["gameFullName"]);
            let title = if !room_name.is_empty() {
                room_name
            } else if !introduction.is_empty() {
                introduction
            } else {
                game
            };
            Some(json!({
                "platform": "huya",
                "room_id": room_id,
                "host_uid": text(&row["uid"]),
                "title": title,
                "anchor": text(&row["nick"]),
                "avatar": normalize_image_url(&text(&row["avatar180"])),
                "cover": normalize_image_url(&text(&row["screenshot"])),
                "online": parse_count(&row["totalCount"]),
                "video_url": "",
                "orientation": 1,
            }))
        })
        .collect::<Vec<_>>();
    let total_page = data["totalPage"].as_u64().unwrap_or(1).max(1);
    let has_more = (page as u64) < total_page;
    Ok(json!({
        "items": items,
        "has_more": has_more,
        "next": if has_more { (page + 1).to_string() } else { String::new() },
    })
    .to_string())
}

/// Resolve one Huya room to an anonymous HLS play URL.
pub async fn live_room_json(room_id: String) -> Result<String, String> {
    let room_id = room_id
        .trim()
        .split_once('|')
        .map(|(id, _)| id.trim())
        .unwrap_or_else(|| room_id.trim())
        .to_string();
    if room_id.is_empty() || !room_id.bytes().all(|b| b.is_ascii_digit()) {
        return Err("无效的虎牙直播间 ID".to_string());
    }
    let url = format!("https://mp.huya.com/cache.php?m=Live&do=profileRoom&roomid={room_id}");
    let value = get_json(&url).await?;
    if value["status"].as_i64() != Some(200) {
        return Err(format!(
            "huya room: status={} message={}",
            value["status"],
            value["message"].as_str().unwrap_or("")
        ));
    }
    let data = &value["data"];
    let live_status = data["liveStatus"].as_str().unwrap_or("");
    if live_status != "ON" && live_status != "1" {
        return Err("主播当前未开播".to_string());
    }
    let profile = &data["profileInfo"];
    let host_uid = text(&profile["uid"]);
    let lines = data["stream"]["hls"]["multiLine"]
        .as_array()
        .cloned()
        .unwrap_or_default();
    // HS is the CDN line that is reachable from the test device; TX/AL
    // often return 403 for anonymous clients. Fall back to the first line if
    // HS is absent.
    let chosen = lines
        .iter()
        .find(|line| line["cdnType"].as_str() == Some("HS"))
        .or_else(|| lines.first())
        .cloned();
    let Some(chosen) = chosen else {
        return Err("虎牙房间没有可用 HLS 播放地址".to_string());
    };
    let play_url = text(&chosen["url"]);
    if play_url.is_empty() {
        return Err("虎牙房间没有可用 HLS 播放地址".to_string());
    }
    Ok(json!({
        "platform": "huya",
        "room_id": text(&profile["profileRoom"]).if_empty(&room_id),
        "host_uid": host_uid,
        "title": text(&data["liveData"]["introduction"]),
        "anchor": text(&profile["nick"]),
        "avatar": normalize_image_url(&text(&profile["avatar180"])),
        "video_url": play_url,
        "orientation": 1,
    })
    .to_string())
}

trait IfEmpty {
    fn if_empty(self, fallback: &str) -> String;
}
impl IfEmpty for String {
    fn if_empty(self, fallback: &str) -> String {
        if self.is_empty() {
            fallback.to_string()
        } else {
            self
        }
    }
}
