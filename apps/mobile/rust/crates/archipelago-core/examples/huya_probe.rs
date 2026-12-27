use serde_json::Value;

#[tokio::main]
async fn main() {
    let keyword = std::env::args().nth(1).unwrap_or_else(|| "英雄联盟".to_string());
    let raw = archipelago_core::huya::search_json(keyword).await.expect("huya search");
    let value: Value = serde_json::from_str(&raw).expect("json");
    let lives = value["lives"].as_array().cloned().unwrap_or_default();
    let users = value["users"].as_array().cloned().unwrap_or_default();
    println!("lives={} users={}", lives.len(), users.len());
    for item in lives.iter().take(5) {
        println!("live: {} | {} | {} | {}", item["room_id"], item["anchor"], item["title"], item["online"]);
    }
    for item in users.iter().take(5) {
        println!("user: {} | {} | live={}", item["room_id"], item["anchor"], item["live"]);
    }
}
