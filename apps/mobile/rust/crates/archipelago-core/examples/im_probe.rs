use serde_json::Value;

#[tokio::main]
async fn main() {
    let path = std::env::args().nth(1).unwrap_or_else(|| "/tmp/douyin_session.json".to_string());
    let raw = match std::fs::read_to_string(&path) { Ok(v) => v, Err(e) => { eprintln!("READ_ERR {e}"); return; } };
    if let Err(e) = archipelago_core::douyin_login::session_import_json(raw) { eprintln!("IMPORT_ERR {e}"); return; }
    match archipelago_core::douyin_im::conversations_json().await {
        Ok(result) => {
            let value: Value = serde_json::from_str(&result).unwrap_or(Value::Null);
            for c in value["conversations"].as_array().cloned().unwrap_or_default().iter().filter(|c| c["conversationType"].as_u64() == Some(1)).take(8) {
                println!("{} | {} | spark={} | state={}", c["name"], c["conversationShortId"], c["sparkDays"], c["sparkState"]);
            }
        }
        Err(e) => eprintln!("DM_ERR {e}"),
    }
}
