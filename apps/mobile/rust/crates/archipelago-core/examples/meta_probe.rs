use serde_json::Value;
#[tokio::main]
async fn main() {
    if let Ok(raw) = archipelago_core::bilibili::recommend_json(String::new(), 1).await {
        let v: Value = serde_json::from_str(&raw).unwrap_or(Value::Null);
        if let Some(first) = v["data"]["item"].as_array().and_then(|a| a.first()) {
            println!("BILI keys={:?}", first.as_object().map(|o| o.keys().cloned().collect::<Vec<_>>()));
            for k in ["tname","tid","desc","duration","tag","tags","rcmd_reason","bvid","title","ctime","pubdate"] { println!("  {k}: {}", first[k]); }
        } else { println!("BILI no items code={} message={}", v["code"], v["message"]); }
    } else { println!("BILI fetch err"); }
    if let Ok(raw) = archipelago_core::douyin::feed_items_json(String::new(), 1, 64).await {
        let v: Value = serde_json::from_str(&raw).unwrap_or(Value::Null);
        if let Some(first) = v["items"].as_array().and_then(|a| a.first()) {
            println!("DY keys={:?}", first.as_object().map(|o| o.keys().cloned().collect::<Vec<_>>()));
            println!("  title={} platform={} duration={}", first["title"], first["platform"], first["duration_ms"]);
        } else { println!("DY no items"); }
    } else { println!("DY fetch err"); }
}
