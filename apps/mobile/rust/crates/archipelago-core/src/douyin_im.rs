//! Read-only Douyin PC IM support.
//!
//! The PC web client talks to `imapi.douyin.com` with a small protobuf
//! envelope.  Conversation/history reads only need the logged-in cookie and
//! browser headers; the richer TicketGuard signing is reserved for sending.

use std::cmp::Ordering;
use std::collections::{HashMap, HashSet};
use std::sync::OnceLock;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use reqwest::redirect::Policy;
use reqwest::Client;
use serde_json::{json, Value};

use crate::douyin_login;

const UA: &str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/155.0.0.0 Safari/537.36";
const SEC_CH_UA: &str = "\"Google Chrome\";v=\"155\", \"Chromium\";v=\"155\", \"Not(A:Brand\";v=\"24\"";
const SEC_CH_UA_PLATFORM: &str = "\"Windows\"";
const ACCEPT_LANGUAGE: &str = "zh-CN,zh;q=0.9,en;q=0.8,zh-TW;q=0.7,ja;q=0.6";
const IM_ORIGIN: &str = "https://www.douyin.com";
const IM_USER_REFERER: &str = "https://www.douyin.com/chat?isPopup=1";
const IM_USER_INFO_URL: &str = "https://www.douyin.com/aweme/v1/web/im/user/info/";
const DESKTOP_IM_ORIGIN: &str = "https://imdesktop.douyin.com";
const DESKTOP_FAMILIAR_LIST_URL: &str =
    "https://imdesktop.douyin.com/aweme/v1/web/familiar/list/";
const DESKTOP_UA: &str = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) douyinim/1.2.1 Chrome/130.0.6723.58 Electron/33.2.0 Safari/537.36";
const CONVERSATION_COMMAND: u32 = 2043;
const HISTORY_COMMAND: u32 = 301;

#[derive(Clone, Debug)]
enum PbValue {
    Varint(u64),
    Bytes(Vec<u8>),
    Fixed64,
    Fixed32,
}

type Fields = HashMap<u32, Vec<PbValue>>;

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|duration| duration.as_millis() as u64)
        .unwrap_or(0)
}

fn push_varint(out: &mut Vec<u8>, mut value: u64) {
    while value >= 0x80 {
        out.push((value as u8 & 0x7f) | 0x80);
        value >>= 7;
    }
    out.push(value as u8);
}

fn push_tag(out: &mut Vec<u8>, field: u32, wire: u8) {
    push_varint(out, ((field as u64) << 3) | wire as u64);
}

fn put_varint_field(out: &mut Vec<u8>, field: u32, value: u64) {
    push_tag(out, field, 0);
    push_varint(out, value);
}

fn put_bytes_field(out: &mut Vec<u8>, field: u32, value: &[u8]) {
    push_tag(out, field, 2);
    push_varint(out, value.len() as u64);
    out.extend_from_slice(value);
}

fn put_string_field(out: &mut Vec<u8>, field: u32, value: &str) {
    put_bytes_field(out, field, value.as_bytes());
}

fn put_message_field(out: &mut Vec<u8>, field: u32, body: &[u8]) {
    put_bytes_field(out, field, body);
}

fn message_bytes(field: u32, body: &[u8]) -> Vec<u8> {
    let mut out = Vec::new();
    put_message_field(&mut out, field, body);
    out
}

fn build_im_envelope(command: u32, inbox_type: u32, body: &[u8]) -> Vec<u8> {
    build_im_envelope_with(
        command,
        inbox_type,
        body,
        "0d50935:feat/pc-im-group",
        1,
    )
}

fn build_im_envelope_with(
    command: u32,
    inbox_type: u32,
    body: &[u8],
    build_number: &str,
    auth_type: u64,
) -> Vec<u8> {
    build_im_envelope_field(command, inbox_type, command, body, build_number, auth_type)
}

fn build_im_envelope_field(
    command: u32,
    inbox_type: u32,
    body_field: u32,
    body: &[u8],
    build_number: &str,
    auth_type: u64,
) -> Vec<u8> {
    let mut envelope = Vec::new();
    put_varint_field(&mut envelope, 1, command as u64);
    // The browser uses a four-digit sequence; a short random-ish value in the
    // same range is enough for request correlation.
    put_varint_field(
        &mut envelope,
        2,
        10000 + (now_ms() % 1000),
    );
    put_string_field(&mut envelope, 3, "0.1.8");
    put_varint_field(&mut envelope, 5, 3);
    put_varint_field(&mut envelope, 6, inbox_type as u64);
    put_string_field(&mut envelope, 7, build_number);
    let wrapper = message_bytes(body_field, body);
    put_message_field(&mut envelope, 8, &wrapper);
    put_string_field(&mut envelope, 9, "0");
    put_string_field(&mut envelope, 11, "douyin_pc");
    put_string_field(&mut envelope, 14, "360000");

    let browser_version = UA.strip_prefix("Mozilla/").unwrap_or(UA);
    let headers = [
        ("session_aid", "6383"),
        ("session_did", "0"),
        ("app_name", "douyin_pc"),
        ("priority_region", "cn"),
        ("user_agent", UA),
        ("cookie_enabled", "true"),
        ("browser_language", "zh-CN"),
        ("browser_platform", "Win32"),
        ("browser_name", "Mozilla"),
        ("browser_version", browser_version),
        ("browser_online", "true"),
        ("screen_width", "2560"),
        ("screen_height", "1440"),
        ("referer", "https://www.douyin.com/jingxuan"),
        ("timezone_name", "Asia/Shanghai"),
        ("deviceId", "0"),
        ("is-retry", "0"),
    ];
    for (key, value) in headers {
        let mut entry = Vec::new();
        put_string_field(&mut entry, 1, key);
        put_string_field(&mut entry, 2, value);
        put_message_field(&mut envelope, 15, &entry);
    }

    put_varint_field(&mut envelope, 18, auth_type);
    put_string_field(&mut envelope, 21, "douyin_web");
    put_string_field(&mut envelope, 22, "web_sdk");
    envelope
}

fn read_varint(data: &[u8], pos: &mut usize) -> Result<u64, String> {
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
    Err("私信响应 varint 不完整".to_string())
}

fn parse_fields(data: &[u8]) -> Result<Fields, String> {
    let mut fields: Fields = HashMap::new();
    let mut pos = 0usize;
    while pos < data.len() {
        let tag = read_varint(data, &mut pos)?;
        let field = (tag >> 3) as u32;
        if field == 0 {
            return Err("私信响应包含非法 protobuf 字段".to_string());
        }
        let value = match tag & 7 {
            0 => PbValue::Varint(read_varint(data, &mut pos)?),
            1 => {
                if pos + 8 > data.len() {
                    return Err("私信响应 fixed64 不完整".to_string());
                }
                pos += 8;
                PbValue::Fixed64
            }
            2 => {
                let len = read_varint(data, &mut pos)? as usize;
                let end = pos
                    .checked_add(len)
                    .ok_or_else(|| "私信响应长度溢出".to_string())?;
                if end > data.len() {
                    return Err("私信响应 length-delimited 不完整".to_string());
                }
                let bytes = data[pos..end].to_vec();
                pos = end;
                PbValue::Bytes(bytes)
            }
            5 => {
                if pos + 4 > data.len() {
                    return Err("私信响应 fixed32 不完整".to_string());
                }
                pos += 4;
                PbValue::Fixed32
            }
            other => return Err(format!("私信响应不支持 wire type {other}")),
        };
        fields.entry(field).or_default().push(value);
    }
    Ok(fields)
}

fn as_varint(fields: &Fields, field: u32) -> Option<u64> {
    fields.get(&field).and_then(|values| {
        values.iter().find_map(|value| match value {
            PbValue::Varint(value) => Some(*value),
            _ => None,
        })
    })
}

fn as_bytes(fields: &Fields, field: u32) -> Option<&[u8]> {
    fields.get(&field).and_then(|values| {
        values.iter().find_map(|value| match value {
            PbValue::Bytes(bytes) => Some(bytes.as_slice()),
            _ => None,
        })
    })
}

fn as_text(fields: &Fields, field: u32) -> String {
    as_bytes(fields, field)
        .map(|value| String::from_utf8_lossy(value).trim().to_string())
        .unwrap_or_default()
}

fn nested(fields: &Fields, field: u32) -> Option<Fields> {
    as_bytes(fields, field).and_then(|bytes| parse_fields(bytes).ok())
}

fn nested_list(fields: &Fields, field: u32) -> Vec<Fields> {
    fields
        .get(&field)
        .into_iter()
        .flat_map(|values| values.iter())
        .filter_map(|value| match value {
            PbValue::Bytes(bytes) => parse_fields(bytes).ok(),
            _ => None,
        })
        .collect()
}

fn parse_im_response(data: &[u8], command: u32) -> Result<Fields, String> {
    let envelope = parse_fields(data).map_err(|error| {
        let preview = String::from_utf8_lossy(&data[..data.len().min(180)]);
        format!("{error}（响应：{}）", preview.replace('\n', " "))
    })?;
    let error_code = as_varint(&envelope, 3).unwrap_or(0);
    let error_message = as_text(&envelope, 4);
    if error_code != 0 {
        return Err(im_error_message(error_code, &error_message));
    }
    let Some(body) = nested(&envelope, 6) else {
        if command == 2002 {
            // Mark-read uses command 2002 with RequestBody field 604 and may
            // return an empty success body.
            return Ok(Fields::new());
        }
        return Err("私信响应缺少 body".to_string());
    };
    if let Some(data) = nested(&body, command) {
        return Ok(data);
    }
    if command == 2002 {
        return Ok(Fields::new());
    }
    Err(format!("私信响应缺少 command={command} 的数据"))
}

fn im_error_message(code: u64, message: &str) -> String {
    let lowered = message.to_lowercase();
    if lowered.contains("session length") {
        return "抖音私信会话校验失败，请在官方 App 重新登录后再扫码".to_string();
    }
    if code == 8
        || message.contains("未登录")
        || lowered.contains("not login")
        || lowered.contains("login")
    {
        return format!("抖音登录态已失效，请重新登录（私信错误 {code}: {message}）");
    }
    if message.is_empty() {
        format!("抖音私信接口错误 {code}")
    } else {
        format!("抖音私信接口错误 {code}: {message}")
    }
}

fn im_client() -> Result<Client, String> {
    static CLIENT: OnceLock<Client> = OnceLock::new();
    if let Some(client) = CLIENT.get() {
        return Ok(client.clone());
    }
    let client = Client::builder()
        .redirect(Policy::none())
        .timeout(Duration::from_secs(35))
        .build()
        .map_err(|error| format!("抖音私信 HTTP 客户端初始化失败: {error}"))?;
    let _ = CLIENT.set(client.clone());
    Ok(client)
}

fn add_browser_headers(
    request: reqwest::RequestBuilder,
    referer: &str,
    accept: &str,
    content_type: Option<&str>,
) -> reqwest::RequestBuilder {
    let mut request = request
        .header("user-agent", UA)
        .header("accept", accept)
        .header("sec-ch-ua", SEC_CH_UA)
        .header("sec-ch-ua-mobile", "?0")
        .header("sec-ch-ua-platform", SEC_CH_UA_PLATFORM)
        .header("accept-language", ACCEPT_LANGUAGE)
        .header("priority", "u=1, i")
        .header("sec-fetch-dest", "empty")
        .header("sec-fetch-mode", "cors")
        .header("sec-fetch-site", "same-origin")
        .header("origin", IM_ORIGIN)
        .header("referer", referer);
    if let Some(content_type) = content_type {
        request = request.header("content-type", content_type);
    }
    request
}

fn risk_header_error(headers: &reqwest::header::HeaderMap) -> Option<String> {
    if headers.get("x-vc-bdturing-parameters").is_some() {
        return Some("抖音私信触发了人机验证（bdturing），请稍后重试".to_string());
    }
    if headers.get("x-tt-verify-passport-decision").is_some() {
        let scene = headers
            .get("x-tt-verify-passport-decision")
            .and_then(|value| value.to_str().ok())
            .and_then(|raw| serde_json::from_str::<Value>(raw).ok())
            .and_then(|value| {
                value
                    .get("event_params")
                    .and_then(|params| params.get("verify_scene"))
                    .and_then(Value::as_str)
                    .map(str::to_string)
            })
            .unwrap_or_default();
        let suffix = if scene.is_empty() {
            String::new()
        } else {
            format!("（scene={scene}）")
        };
        return Some(format!(
            "抖音要求二次身份验证{suffix}，可能需要短信/刷脸验证或在官方 App 重新登录"
        ));
    }
    None
}

async fn im_post(
    cookie: &str,
    path: &str,
    command: u32,
    inbox_type: u32,
    body: &[u8],
) -> Result<Fields, String> {
    im_post_field(cookie, path, command, inbox_type, command, body).await
}

async fn im_post_field(
    cookie: &str,
    path: &str,
    command: u32,
    inbox_type: u32,
    body_field: u32,
    body: &[u8],
) -> Result<Fields, String> {
    let envelope = build_im_envelope_field(
        command,
        inbox_type,
        body_field,
        body,
        "0d50935:feat/pc-im-group",
        1,
    );
    let referer = if path.contains("get_message_by_init") {
        "https://www.douyin.com/"
    } else {
        IM_USER_REFERER
    };
    let client = im_client()?;
    let request = add_browser_headers(
        client
            .post(format!("https://imapi.douyin.com{path}"))
            .header("cookie", cookie),
        referer,
        "application/x-protobuf",
        Some("application/x-protobuf"),
    );
    let response = request
        .body(envelope)
        .send()
        .await
        .map_err(|error| format!("抖音私信请求失败: {error}"))?;
    let status = response.status();
    let headers = response.headers().clone();
    let bytes = response
        .bytes()
        .await
        .map_err(|error| format!("抖音私信响应读取失败: {error}"))?;
    if let Some(error) = risk_header_error(&headers) {
        return Err(error);
    }
    if !status.is_success() {
        let preview = String::from_utf8_lossy(&bytes[..bytes.len().min(200)]);
        return Err(format!(
            "抖音私信 HTTP {}: {}",
            status.as_u16(),
            preview.replace('\n', " ")
        ));
    }
    if bytes.is_empty() {
        return Err("抖音私信返回空响应（可能被风控拦截）".to_string());
    }
    if bytes[0] == b'{' {
        let preview = String::from_utf8_lossy(&bytes);
        return Err(format!("抖音私信返回 JSON 错误: {preview}"));
    }
    parse_im_response(&bytes, command)
}

fn json_content(raw: &str) -> Value {
    if raw.is_empty() {
        return Value::Null;
    }
    serde_json::from_str(raw).unwrap_or(Value::Null)
}

fn system_message_text(content: &Value) -> Option<String> {
    let resources = content.get("locale_resources")?.as_array()?;
    let text = resources
        .iter()
        .find(|item| item.get("lang").and_then(Value::as_str) == Some("zh-Hans"))
        .or_else(|| resources.first())?
        .get("text")?
        .as_str()?
        .trim();
    if text.is_empty() {
        return None;
    }
    let user_name = |key: &str| -> String {
        content
            .get(key)
            .and_then(Value::as_array)
            .and_then(|users| users.first())
            .and_then(|user| user.get("nickname"))
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string()
    };
    let mut out = text.to_string();
    out = out.replace("{0}", &user_name("active_users"));
    out = out.replace("{1}", &user_name("passive_users"));
    Some(out)
}

fn message_preview(message_type: u64, content: &Value, raw: &str) -> String {
    if let Some(text) = content.get("text").and_then(Value::as_str) {
        if text.trim().eq_ignore_ascii_case("Recall Content Hided") {
            return "消息已撤回".to_string();
        }
        if !text.trim().is_empty() {
            return text.to_string();
        }
    }
    if let Some(text) = system_message_text(content) {
        return text;
    }
    if let Some(tips) = content.get("tips").and_then(Value::as_str) {
        if !tips.trim().is_empty() {
            return tips.to_string();
        }
    }
    match message_type {
        7 => {
            let trimmed = raw.trim();
            if trimmed.is_empty()
                || trimmed.starts_with('{')
                || trimmed.starts_with('[')
            {
                "该消息暂不支持".to_string()
            } else {
                trimmed.to_string()
            }
        }
        5 => "[表情]".to_string(),
        8 => {
            let title = content
                .get("content_title")
                .or_else(|| content.get("title"))
                .and_then(Value::as_str)
                .unwrap_or("");
            if title.is_empty() {
                "[分享视频]".to_string()
            } else {
                format!("[视频] {title}")
            }
        }
        77 => {
            let title = content
                .get("content_title")
                .or_else(|| content.get("title"))
                .and_then(Value::as_str)
                .unwrap_or("");
            if title.is_empty() {
                "[分享图文]".to_string()
            } else {
                format!("[图文] {title}")
            }
        }
        26 => {
            let title = content
                .get("title")
                .and_then(Value::as_str)
                .unwrap_or("");
            if title.is_empty() {
                "[分享链接]".to_string()
            } else {
                format!("[链接] {title}")
            }
        }
        25 => {
            let name = content
                .get("name")
                .or_else(|| content.get("nickname"))
                .and_then(Value::as_str)
                .unwrap_or("");
            if name.is_empty() {
                "[分享用户]".to_string()
            } else {
                format!("[用户] {name}")
            }
        }
        27 => "[图片]".to_string(),
        30 => "[视频]".to_string(),
        17 | 109 | 501 => "[语音]".to_string(),
        73 => "[语音通话]".to_string(),
        6 => "[文件]".to_string(),
        105 | 110 => "[分享]".to_string(),
        168 => {
            let title = content
                .get("content_title")
                .or_else(|| content.get("title"))
                .or_else(|| content.get("desc"))
                .and_then(Value::as_str)
                .unwrap_or("");
            if title.is_empty() {
                "[文章]".to_string()
            } else {
                format!("[文章] {title}")
            }
        }
        1 | 1001 | 40001 => "系统消息".to_string(),
        _ => "该消息暂不支持".to_string(),
    }
}

fn parse_message(fields: &Fields) -> Value {
    let raw = as_text(fields, 8);
    let content = json_content(&raw);
    let message_type = as_varint(fields, 6).unwrap_or(0);
    json!({
        "id": as_varint(fields, 3).unwrap_or(0).to_string(),
        "index": as_varint(fields, 4).unwrap_or(0),
        "indexV2": as_varint(fields, 17).unwrap_or(0).to_string(),
        "conversationId": as_text(fields, 1),
        "conversationType": as_varint(fields, 2).unwrap_or(1),
        "conversationShortId": as_varint(fields, 5).unwrap_or(0).to_string(),
        "type": message_type,
        "senderUid": as_varint(fields, 7).unwrap_or(0).to_string(),
        "senderSecUid": as_text(fields, 14),
        "timestampMs": as_varint(fields, 10).unwrap_or(0),
        "content": content,
        "contentRaw": raw,
        "displayText": message_preview(message_type, &content, &raw),
    })
}

fn message_timestamp(message: &Value) -> u64 {
    message.get("timestampMs").and_then(Value::as_u64).unwrap_or(0)
}

#[derive(Default)]
struct Conversation {
    id: String,
    short_id: u64,
    conversation_type: u64,
    ticket: String,
    name: String,
    participants: Vec<(u64, String)>,
    metadata_uid: u64,
    metadata_sec_uid: String,
    last_messages: Vec<Value>,
    peer_sec_uid: String,
    peer_uid: u64,
    nickname: String,
    remark_name: String,
    avatar: String,
    spark_raw: String,
    spark_data_raw: String,
    unread_count: u64,
    read_badge_count: u64,
    read_index_v2: u64,
    min_index_v2: u64,
    inbox_type: u64,
}

fn parse_conversation(entry: &Fields) -> Option<Conversation> {
    let core = nested(entry, 1)?;
    let id = as_text(&core, 1);
    if id.is_empty() {
        return None;
    }
    let mut conversation = Conversation {
        id,
        short_id: as_varint(&core, 2).unwrap_or(0),
        conversation_type: as_varint(&core, 3).unwrap_or(1),
        ticket: as_text(&core, 4),
        name: as_text(&core, 5),
        unread_count: as_varint(&core, 10)
            .or_else(|| as_varint(&core, 20))
            .unwrap_or(0),
        ..Default::default()
    };
    if let Some(block) = nested(&core, 6) {
        for value in nested_list(&block, 1) {
            let uid = as_varint(&value, 1).unwrap_or(0);
            let sec_uid = as_text(&value, 5);
            if uid != 0 || !sec_uid.is_empty() {
                conversation.participants.push((uid, sec_uid));
            }
        }
    }
    if let Some(metadata) = nested(&core, 50) {
        let meta_name = [as_text(&metadata, 5), as_text(&metadata, 6)]
            .into_iter()
            .find(|value| !value.is_empty());
        if let Some(meta_name) = meta_name {
            conversation.name = meta_name;
        }
        conversation.metadata_uid = as_varint(&metadata, 12).unwrap_or(0);
        conversation.metadata_sec_uid = as_text(&metadata, 13);
        for item in nested_list(&metadata, 11) {
            match as_text(&item, 1).as_str() {
                "a:consecutive_chat" => conversation.spark_raw = as_text(&item, 2),
                "a:consecutive_chat_data" => {
                    conversation.spark_data_raw = as_text(&item, 2)
                }
                _ => {}
            }
        }
    }
    if let Some(setting) = nested(&core, 51) {
        conversation.read_badge_count = as_varint(&setting, 16).unwrap_or(0);
        conversation.read_index_v2 = as_varint(&setting, 14).unwrap_or(0);
        conversation.min_index_v2 = as_varint(&setting, 15).unwrap_or(0);
        conversation.inbox_type = as_varint(&setting, 8).unwrap_or(0);
    }
    if conversation.inbox_type == 0 {
        conversation.inbox_type = as_varint(&core, 9).unwrap_or(0);
    }
    for raw in nested_list(entry, 2) {
        conversation.last_messages.push(parse_message(&raw));
    }
    Some(conversation)
}

fn extract_avatar(value: &Value) -> String {
    if let Some(text) = value.as_str() {
        return text.to_string();
    }
    value
        .get("url_list")
        .and_then(Value::as_array)
        .and_then(|list| list.iter().find_map(Value::as_str))
        .unwrap_or_default()
        .to_string()
}

fn user_avatar(user: &Value) -> String {
    for key in [
        "avatar_thumb",
        "avatar_medium",
        "avatar_larger",
        "avatar_168x168",
        "avatar_300x300",
        "avatar_url",
    ] {
        if let Some(value) = user.get(key) {
            let avatar = extract_avatar(value);
            if !avatar.is_empty() {
                return avatar;
            }
        }
    }
    String::new()
}

#[derive(Clone, Default)]
struct ImUserProfile {
    nickname: String,
    remark_name: String,
    avatar: String,
}

#[derive(Clone, Default)]
struct FriendRemarks {
    by_uid: HashMap<String, String>,
    by_sec: HashMap<String, String>,
}

fn json_scalar_text(value: &Value) -> String {
    match value {
        Value::String(text) => text.clone(),
        Value::Number(number) => number.to_string(),
        _ => String::new(),
    }
}

fn json_bool(value: &Value) -> bool {
    match value {
        Value::Bool(flag) => *flag,
        Value::Number(number) => number.as_i64().unwrap_or(0) == 1,
        Value::String(text) => text == "1" || text == "true",
        _ => false,
    }
}

/// The web session's `/im/user/info` response only exposes nickname fields.
/// Friend remarks live on the Desktop IM familiar-list endpoint, so fetch the
/// roster once and overlay `remark_name` onto conversations and senders.
async fn fetch_friend_remarks(cookie: &str) -> Result<FriendRemarks, String> {
    let client = im_client()?;
    let mut result = FriendRemarks::default();
    let mut cursor = "0".to_string();
    for _ in 0..20 {
        let params = vec![
            ("aid", "339757"),
            ("version_name", "1.2.1"),
            ("version_code", "21.6.0"),
            ("device_platform", "mac"),
            ("os_version", "14.5.0"),
            ("screen_width", "1728"),
            ("screen_height", "1117"),
            ("browser_language", "zh-CN"),
            ("browser_platform", "MacIntel"),
            ("browser_name", "Mozilla"),
            (
                "browser_version",
                "5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.6723.58 Electron/33.2.0 Safari/537.36",
            ),
            ("browser_online", "true"),
            ("cookie_enabled", "true"),
            ("device_id", "0"),
            ("did", "0"),
            ("iid", "0"),
            ("awemeim_guid", "0"),
            ("channel", "20002"),
            ("cursor", cursor.as_str()),
            ("vcd_count", "0"),
            ("hotsoon_has_more", "0"),
            ("only_total", "0"),
            ("count", "100"),
            ("order_by", "1"),
            ("need_all_friend", "1"),
            ("recommend_type", "22"),
        ];
        let response = client
            .get(DESKTOP_FAMILIAR_LIST_URL)
            .query(&params)
            .header("cookie", cookie)
            .header("user-agent", DESKTOP_UA)
            .header("accept", "application/json, text/plain, */*")
            .header("referer", DESKTOP_IM_ORIGIN)
            .header("bgint_json_parser", "2")
            .send()
            .await
            .map_err(|error| format!("抖音好友备注请求失败: {error}"))?;
        if !response.status().is_success() {
            return Err(format!(
                "抖音好友备注 HTTP {}",
                response.status().as_u16()
            ));
        }
        let payload = response
            .json::<Value>()
            .await
            .map_err(|error| format!("抖音好友备注解析失败: {error}"))?;
        if payload
            .get("status_code")
            .and_then(Value::as_i64)
            .unwrap_or(-1)
            != 0
        {
            return Err(format!(
                "抖音好友备注接口错误: {}",
                payload
                    .get("status_msg")
                    .and_then(Value::as_str)
                    .unwrap_or("")
            ));
        }
        for user in payload
            .get("user_list")
            .and_then(Value::as_array)
            .into_iter()
            .flat_map(|list| list.iter())
        {
            let uid = user
                .get("uid")
                .map(json_scalar_text)
                .unwrap_or_default();
            let sec_uid = user
                .get("sec_uid")
                .and_then(Value::as_str)
                .unwrap_or_default()
                .to_string();
            let remark = user
                .get("remark_name")
                .and_then(Value::as_str)
                .unwrap_or_default()
                .trim()
                .to_string();
            if remark.is_empty() {
                continue;
            }
            if !uid.is_empty() {
                result.by_uid.insert(uid, remark.clone());
            }
            if !sec_uid.is_empty() {
                result.by_sec.insert(sec_uid, remark);
            }
        }
        if !payload
            .get("has_more")
            .map(json_bool)
            .unwrap_or(false)
        {
            break;
        }
        let next = payload
            .get("cursor")
            .map(json_scalar_text)
            .unwrap_or_default();
        if next.is_empty() || next == cursor {
            break;
        }
        cursor = next;
    }
    Ok(result)
}

static FRIEND_REMARKS_CACHE: OnceLock<std::sync::Mutex<Option<(String, Instant, FriendRemarks)>>> =
    OnceLock::new();

async fn friend_remarks_cached(cookie: &str, owner_uid: &str) -> FriendRemarks {
    let cache = FRIEND_REMARKS_CACHE.get_or_init(|| std::sync::Mutex::new(None));
    if let Ok(guard) = cache.lock() {
        if let Some((owner, at, data)) = guard.as_ref() {
            if owner == owner_uid && at.elapsed() < Duration::from_secs(180) {
                return data.clone();
            }
        }
    }
    match fetch_friend_remarks(cookie).await {
        Ok(data) => {
            if let Ok(mut guard) = cache.lock() {
                *guard = Some((owner_uid.to_string(), Instant::now(), data.clone()));
            }
            data
        }
        Err(_) => {
            if let Ok(guard) = cache.lock() {
                if let Some((owner, _, data)) = guard.as_ref() {
                    if owner == owner_uid {
                        return data.clone();
                    }
                }
            }
            FriendRemarks::default()
        }
    }
}

async fn fetch_user_profiles(
    cookie: &str,
    sec_uids: &[String],
) -> HashMap<String, ImUserProfile> {
    if sec_uids.is_empty() {
        return HashMap::new();
    }
    let Ok(json_uids) = serde_json::to_string(sec_uids) else {
        return HashMap::new();
    };
    let body = url::form_urlencoded::Serializer::new(String::new())
        .append_pair("sec_user_ids", &json_uids)
        .finish();
    let Ok(client) = im_client() else {
        return HashMap::new();
    };
    let request = add_browser_headers(
        client
            .post(IM_USER_INFO_URL)
            .header("cookie", cookie),
        IM_USER_REFERER,
        "application/json, text/plain, */*",
        Some("application/x-www-form-urlencoded; charset=UTF-8"),
    );
    let Ok(response) = request.body(body).send().await else {
        return HashMap::new();
    };
    if !response.status().is_success() {
        return HashMap::new();
    }
    let Ok(payload) = response.json::<Value>().await else {
        return HashMap::new();
    };
    let mut result = HashMap::new();
    for user in payload
        .get("data")
        .and_then(Value::as_array)
        .into_iter()
        .flat_map(|list| list.iter())
    {
        let sec_uid = user
            .get("sec_uid")
            .and_then(Value::as_str)
            .unwrap_or_default()
            .to_string();
        if sec_uid.is_empty() {
            continue;
        }
        let nickname = user
            .get("nickname")
            .and_then(Value::as_str)
            .unwrap_or_default()
            .to_string();
        let remark_name = user
            .get("remark_name")
            .and_then(Value::as_str)
            .unwrap_or_default()
            .to_string();
        result.insert(
            sec_uid,
            ImUserProfile {
                nickname,
                remark_name,
                avatar: user_avatar(user),
            },
        );
    }
    result
}

fn parse_spark(raw: &str, data_raw: &str) -> (u64, String) {
    let mut days = 0u64;
    let mut state = String::new();
    if let Ok(data) = serde_json::from_str::<Value>(data_raw) {
        days = data["consecutive_count_info"]["consecutive_count"]
            .as_u64()
            .unwrap_or(0);
        if let Some(first) = data["flame_infos"].as_array().and_then(|list| list.first()) {
            state = match first["state"].as_u64() {
                Some(1) => "burning",
                Some(2) => "gray",
                Some(3) => "to_recover",
                _ => "",
            }
            .to_string();
        }
    }
    if days == 0 {
        days = raw
            .split(':')
            .next()
            .and_then(|value| value.parse::<u64>().ok())
            .unwrap_or(0);
    }
    if days > 0 && state.is_empty() && !raw.is_empty() {
        state = "burning".to_string();
    }
    if state.is_empty() {
        days = 0;
    }
    (days, state)
}

fn sort_messages(messages: &mut [Value]) {
    messages.sort_by(|a, b| {
        let by_time = message_timestamp(a).cmp(&message_timestamp(b));
        if by_time == Ordering::Equal {
            return a
                .get("index")
                .and_then(Value::as_u64)
                .unwrap_or(0)
                .cmp(&b.get("index").and_then(Value::as_u64).unwrap_or(0));
        }
        by_time
    });
}

fn build_send_body(
    conversation_id: &str,
    conversation_type: i32,
    conversation_short_id: u64,
    content: &str,
    message_type: i32,
    ticket: &str,
    client_message_id: &str,
) -> Vec<u8> {
    let mut msg = Vec::new();
    put_string_field(&mut msg, 1, conversation_id);
    put_varint_field(&mut msg, 2, conversation_type as u64);
    put_varint_field(&mut msg, 3, conversation_short_id);
    put_string_field(&mut msg, 4, content);
    let now = now_ms();
    let ext = [
        ("s:mentioned_users".to_string(), String::new()),
        ("s:client_message_id".to_string(), client_message_id.to_string()),
        ("s:stime".to_string(), format!("{now}.{:05}", now % 100000)),
    ];
    for (key, value) in ext {
        let mut entry = Vec::new();
        put_string_field(&mut entry, 1, &key);
        put_string_field(&mut entry, 2, &value);
        put_message_field(&mut msg, 5, &entry);
    }
    put_varint_field(&mut msg, 6, message_type as u64);
    put_string_field(&mut msg, 7, ticket);
    put_string_field(&mut msg, 8, client_message_id);
    msg
}

fn build_send_envelope(
    conversation_id: &str,
    conversation_type: i32,
    conversation_short_id: u64,
    content: &str,
    ticket: &str,
    client_message_id: &str,
    identity_token: Option<&str>,
    identity_device_id: Option<&str>,
) -> Vec<u8> {
    let body = build_send_body(
        conversation_id,
        conversation_type,
        conversation_short_id,
        content,
        7,
        ticket,
        client_message_id,
    );
    let mut envelope = build_im_envelope_with(
        100,
        0,
        &body,
        "0d50935:feat/pc-im-groupB",
        4,
    );
    let mut headers: Vec<(String, String)> = Vec::new();
    if let Some(token) = identity_token.filter(|value| !value.is_empty()) {
        headers.push((
            "identity_security_token".to_string(),
            json!({"token": token}).to_string(),
        ));
    }
    if let Some(device) = identity_device_id.filter(|value| !value.is_empty()) {
        headers.push((
            "identity_security_device_id".to_string(),
            device.to_string(),
        ));
    }
    headers.push(("identity_security_aid".to_string(), String::new()));
    for (key, value) in headers {
        let mut entry = Vec::new();
        put_string_field(&mut entry, 1, &key);
        put_string_field(&mut entry, 2, &value);
        put_message_field(&mut envelope, 15, &entry);
    }
    envelope
}

fn check_send_response(data: &[u8]) -> Result<(), String> {
    let envelope = parse_fields(data).map_err(|error| {
        let preview = String::from_utf8_lossy(&data[..data.len().min(180)]);
        format!("{error}（响应：{}）", preview.replace('\n', " "))
    })?;
    let error_code = as_varint(&envelope, 3).unwrap_or(0);
    let message = as_text(&envelope, 4);
    if error_code != 0 {
        return Err(im_error_message(error_code, &message));
    }
    if !message.is_empty()
        && !message.eq_ignore_ascii_case("ok")
        && !message.eq_ignore_ascii_case("success")
    {
        return Err(format!("抖音私信发送失败：{message}"));
    }
    Ok(())
}

pub async fn send_text_json(
    conversation_id: String,
    conversation_short_id: String,
    conversation_type: i32,
    ticket: String,
    text: String,
) -> Result<String, String> {
    let conversation_id = conversation_id.trim().to_string();
    if conversation_id.is_empty() {
        return Err("无效的抖音会话 ID".to_string());
    }
    let text = text.trim().to_string();
    if text.is_empty() || text.len() > 2048 {
        return Err("私信文本不能为空且不超过 2048 字节".to_string());
    }
    let ticket = ticket.trim().to_string();
    if ticket.is_empty() {
        return Err("会话 ticket 缺失，请刷新消息箱后重试".to_string());
    }
    let short_id = conversation_short_id
        .trim()
        .parse::<u64>()
        .map_err(|_| "无效的抖音会话短 ID".to_string())?;
    let auth = douyin_login::prepare_im_send_auth().await?;
    let content = format!(
        "{{\"aweType\":700,\"type\":0,\"richTextInfos\":[],\"text\":{}}}",
        serde_json::to_string(&text).map_err(|e| e.to_string())?
    );
    let client_message_id = uuid::Uuid::new_v4().to_string();
    let envelope = build_send_envelope(
        &conversation_id,
        conversation_type,
        short_id,
        &content,
        &ticket,
        &client_message_id,
        auth.identity_security_token.as_deref(),
        auth.identity_security_device_id.as_deref(),
    );
    let url = format!("https://imapi.douyin.com/v1/message/send?{}", auth.query);
    let client = im_client()?;
    let mut request = add_browser_headers(
        client.post(url).header("cookie", &auth.cookie),
        "https://www.douyin.com/",
        "application/x-protobuf",
        Some("application/x-protobuf"),
    );
    for (key, value) in &auth.headers {
        let lower = key.to_ascii_lowercase();
        if lower.starts_with("bd-ticket-guard-")
            || lower == "x-tt-session-dtrait"
            || lower == "x-secsdk-csrf-token"
            || lower == "uifid"
        {
            request = request.header(key, value);
        }
    }
    let response = request
        .body(envelope)
        .send()
        .await
        .map_err(|error| format!("抖音私信发送失败: {error}"))?;
    let status = response.status();
    let headers = response.headers().clone();
    let bytes = response
        .bytes()
        .await
        .map_err(|error| format!("抖音私信发送响应读取失败: {error}"))?;
    if let Some(error) = risk_header_error(&headers) {
        return Err(format!("抖音私信发送失败：{error}"));
    }
    if !status.is_success() {
        let preview = String::from_utf8_lossy(&bytes[..bytes.len().min(200)]);
        return Err(format!(
            "抖音私信发送失败：HTTP {}: {}",
            status.as_u16(),
            preview.replace('\n', " ")
        ));
    }
    if bytes.is_empty() {
        return Err("抖音私信发送失败：返回空响应（可能被风控拦截）".to_string());
    }
    if bytes[0] == b'{' {
        let preview = String::from_utf8_lossy(&bytes);
        return Err(format!("抖音私信发送失败：{preview}"));
    }
    if let Err(error) = check_send_response(&bytes) {
        if let Some(identity_error) = auth.identity_security_error {
            return Err(format!("{error}；{identity_error}"));
        }
        return Err(error);
    }
    Ok(json!({
        "ok": true,
        "text": text,
        "ownUid": auth.own_uid,
    })
    .to_string())
}

pub async fn conversations_json() -> Result<String, String> {
    let (cookie, mut own_uid) = douyin_login::im_identity().await?;

    let mut request_body = Vec::new();
    put_varint_field(&mut request_body, 2, 0);
    let body = im_post(
        &cookie,
        "/v1/message/get_message_by_init",
        CONVERSATION_COMMAND,
        1,
        &request_body,
    )
    .await?;

    let mut conversations = Vec::new();
    for entry in nested_list(&body, 1) {
        if let Some(conversation) = parse_conversation(&entry) {
            conversations.push(conversation);
        }
    }

    // The metadata owner uid is a useful fallback for sessions that have not
    // resolved /query/user yet. Only fill it when we do not already have one.
    if own_uid.is_empty() {
        if let Some(uid) = conversations
            .iter()
            .map(|conversation| conversation.metadata_uid)
            .find(|uid| *uid != 0)
        {
            own_uid = uid.to_string();
        }
    }
    let own_uid_number = own_uid.parse::<u64>().unwrap_or(0);

    for conversation in conversations.iter_mut() {
        if conversation.conversation_type != 1 {
            if conversation.name.is_empty() {
                conversation.name = "抖音群聊".to_string();
            }
            continue;
        }
        let mut peer = conversation
            .participants
            .iter()
            .find(|(uid, sec_uid)| {
                *uid != 0
                    && *uid != own_uid_number
                    && !sec_uid.is_empty()
            })
            .cloned();
        if peer.is_none() {
            peer = conversation
                .participants
                .iter()
                .find(|(_, sec_uid)| !sec_uid.is_empty())
                .cloned();
        }
        if peer.is_none() && !conversation.metadata_sec_uid.is_empty() {
            peer = Some((conversation.metadata_uid, conversation.metadata_sec_uid.clone()));
        }
        if let Some((uid, sec_uid)) = peer {
            conversation.peer_uid = uid;
            conversation.peer_sec_uid = sec_uid;
        }
    }

    let mut sec_uids = Vec::new();
    let mut seen = HashSet::new();
    for conversation in &conversations {
        if conversation.conversation_type == 1
            && !conversation.peer_sec_uid.is_empty()
            && seen.insert(conversation.peer_sec_uid.clone())
        {
            sec_uids.push(conversation.peer_sec_uid.clone());
        }
    }
    let profiles = fetch_user_profiles(&cookie, &sec_uids).await;
    let friend_remarks = friend_remarks_cached(&cookie, &own_uid).await;

    let mut output = Vec::new();
    for mut conversation in conversations {
        if conversation.conversation_type == 1 {
            if let Some(profile) = profiles.get(&conversation.peer_sec_uid) {
                if !profile.nickname.is_empty() {
                    conversation.nickname = profile.nickname.clone();
                }
                if !profile.remark_name.is_empty() {
                    conversation.remark_name = profile.remark_name.clone();
                    conversation.name = profile.remark_name.clone();
                } else if conversation.name.is_empty() && !profile.nickname.is_empty() {
                    conversation.name = profile.nickname.clone();
                }
                conversation.avatar = profile.avatar.clone();
            }
            let peer_uid = conversation.peer_uid.to_string();
            let friend_remark = friend_remarks
                .by_uid
                .get(&peer_uid)
                .or_else(|| friend_remarks.by_sec.get(&conversation.peer_sec_uid));
            if let Some(remark) = friend_remark {
                conversation.remark_name = remark.clone();
                conversation.name = remark.clone();
            }
            if conversation.name.is_empty() {
                conversation.name = "抖音用户".to_string();
            }
        }
        sort_messages(&mut conversation.last_messages);
        let last_message = conversation.last_messages.last().cloned();
        output.push(json!({
            "conversationId": conversation.id,
            "conversationShortId": conversation.short_id.to_string(),
            "conversationType": conversation.conversation_type,
            "ticket": conversation.ticket,
            "name": conversation.name,
            "remarkName": conversation.remark_name,
            "nickname": conversation.nickname,
            "peerUid": conversation.peer_uid.to_string(),
            "peerSecUid": conversation.peer_sec_uid,
            "avatar": conversation.avatar,
            "lastMessage": last_message,
            "lastMessageTimestamp": conversation.last_messages.last().map(message_timestamp).unwrap_or(0),
            "unreadCount": conversation.unread_count,
            "unread_count": conversation.unread_count,
            "unreadBadgeReadCount": conversation.read_badge_count,
            "readIndexV2": conversation.read_index_v2,
            "minIndexV2": conversation.min_index_v2,
            "inboxType": conversation.inbox_type,
            "serverUnreadCount": conversation.unread_count,
            "sparkDays": parse_spark(&conversation.spark_raw, &conversation.spark_data_raw).0.to_string(),
            "sparkState": parse_spark(&conversation.spark_raw, &conversation.spark_data_raw).1,
        }));
    }
    output.sort_by(|a, b| {
        b.get("lastMessageTimestamp")
            .and_then(Value::as_u64)
            .unwrap_or(0)
            .cmp(
                &a.get("lastMessageTimestamp")
                    .and_then(Value::as_u64)
                    .unwrap_or(0),
            )
    });

    Ok(json!({
        "ownUid": own_uid,
        "conversations": output,
    })
    .to_string())
}

/// Mark a Douyin conversation read up to the newest message. The web IM
/// request uses RequestBody field 604 for command 2002.
pub async fn mark_read_json(
    conversation_id: String,
    conversation_short_id: String,
    conversation_type: u32,
    read_index: u64,
    read_index_v2: u64,
    server_message_id: u64,
    _ticket: String,
    read_badge_count: u32,
) -> Result<String, String> {
    if conversation_id.trim().is_empty() {
        return Err("缺少抖音会话 ID".to_string());
    }
    let short_id = conversation_short_id
        .trim()
        .parse::<u64>()
        .map_err(|_| "无效的抖音会话短 ID".to_string())?;
    let (cookie, _) = douyin_login::im_identity().await?;
    let mut body = Vec::new();
    put_string_field(&mut body, 1, conversation_id.trim());
    put_varint_field(&mut body, 2, short_id);
    put_varint_field(&mut body, 3, conversation_type as u64);
    put_varint_field(&mut body, 4, read_index);
    put_varint_field(&mut body, 7, read_index_v2);
    put_varint_field(&mut body, 8, read_badge_count as u64);
    put_varint_field(&mut body, 10, server_message_id);
    let _ = im_post_field(
        &cookie,
        "/v1/conversation/mark_read",
        2002,
        1,
        604,
        &body,
    )
    .await?;
    Ok(serde_json::json!({"ok": true}).to_string())
}

pub async fn messages_json(
    conversation_id: String,
    conversation_short_id: String,
    conversation_type: u32,
    cursor: String,
    count: u32,
) -> Result<String, String> {
    if conversation_id.trim().is_empty() {
        return Err("缺少抖音会话 ID".to_string());
    }
    let short_id = conversation_short_id
        .trim()
        .parse::<u64>()
        .map_err(|_| "无效的抖音会话短 ID".to_string())?;
    let cursor = cursor.trim().parse::<u64>().unwrap_or(0);
    let count = count.clamp(1, 50);
    let (cookie, own_uid) = douyin_login::im_identity().await?;

    let mut request_body = Vec::new();
    put_string_field(&mut request_body, 1, conversation_id.trim());
    put_varint_field(&mut request_body, 2, conversation_type as u64);
    put_varint_field(&mut request_body, 3, short_id);
    put_varint_field(&mut request_body, 4, 1);
    put_varint_field(&mut request_body, 5, cursor);
    put_varint_field(&mut request_body, 6, count as u64);

    let body = im_post(
        &cookie,
        "/v1/message/get_by_conversation",
        HISTORY_COMMAND,
        0,
        &request_body,
    )
    .await?;

    let mut messages = Vec::new();
    for raw in nested_list(&body, 1) {
        messages.push(parse_message(&raw));
    }
    sort_messages(&mut messages);
    let mut sender_sec_uids = Vec::new();
    for message in &messages {
        let sender_uid = message
            .get("senderUid")
            .and_then(Value::as_str)
            .unwrap_or_default();
        if !own_uid.is_empty() && sender_uid == own_uid {
            continue;
        }
        let sec_uid = message
            .get("senderSecUid")
            .and_then(Value::as_str)
            .unwrap_or_default();
        if sec_uid.is_empty() || sender_sec_uids.iter().any(|value| value == sec_uid) {
            continue;
        }
        sender_sec_uids.push(sec_uid.to_string());
    }
    let profiles = fetch_user_profiles(&cookie, &sender_sec_uids).await;
    let friend_remarks = friend_remarks_cached(&cookie, &own_uid).await;
    for message in messages.iter_mut() {
        let sender_uid = message
            .get("senderUid")
            .and_then(Value::as_str)
            .unwrap_or_default();
        if !own_uid.is_empty() && sender_uid == own_uid {
            continue;
        }
        let sec_uid = message
            .get("senderSecUid")
            .and_then(Value::as_str)
            .unwrap_or_default();
        let Some(profile) = profiles.get(sec_uid) else {
            continue;
        };
        let display_name = if !profile.remark_name.is_empty() {
            profile.remark_name.clone()
        } else {
            profile.nickname.clone()
        };
        if let Some(object) = message.as_object_mut() {
            object.insert("senderName".to_string(), json!(display_name));
            object.insert("senderAvatar".to_string(), json!(&profile.avatar));
        }
    }
    for message in messages.iter_mut() {
        let sender_uid = message
            .get("senderUid")
            .and_then(Value::as_str)
            .unwrap_or_default()
            .to_string();
        if !own_uid.is_empty() && sender_uid == own_uid {
            continue;
        }
        let sender_sec_uid = message
            .get("senderSecUid")
            .and_then(Value::as_str)
            .unwrap_or_default()
            .to_string();
        let remark = friend_remarks
            .by_uid
            .get(&sender_uid)
            .or_else(|| friend_remarks.by_sec.get(&sender_sec_uid));
        if let Some(remark) = remark {
            if let Some(object) = message.as_object_mut() {
                object.insert("senderName".to_string(), json!(remark));
            }
        }
    }
    let next_cursor = as_varint(&body, 2).unwrap_or(0);

    Ok(json!({
        "ownUid": own_uid,
        "conversationId": conversation_id,
        "nextCursor": next_cursor.to_string(),
        "messages": messages,
    })
    .to_string())
}

#[cfg(test)]
mod preview_tests {
    use super::message_preview;
    use serde_json::json;

    #[test]
    fn preview_uses_explicit_fallbacks() {
        assert_eq!(
            message_preview(1001, &serde_json::Value::Null, ""),
            "系统消息"
        );
        assert_eq!(
            message_preview(
                7,
                &json!({"text": "Recall Content Hided"}),
                ""
            ),
            "消息已撤回"
        );
        assert_eq!(
            message_preview(
                1001,
                &json!({
                    "active_users": [{"nickname": "群主"}],
                    "passive_users": [{"nickname": "新成员"}],
                    "locale_resources": [{
                        "lang": "zh-Hans",
                        "text": "{1}通过{0}的个人主页加入了群聊"
                    }]
                }),
                ""
            ),
            "新成员通过群主的个人主页加入了群聊"
        );
        assert_eq!(
            message_preview(168, &json!({"content_title": "文章标题"}), ""),
            "[文章] 文章标题"
        );
        assert_eq!(message_preview(17, &json!({}), ""), "[语音]");
        assert_eq!(message_preview(7, &json!({"text": "你好"}), ""), "你好");
    }
}
