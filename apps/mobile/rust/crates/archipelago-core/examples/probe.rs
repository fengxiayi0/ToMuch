#[tokio::main]
async fn main() {
    match archipelago_core::bilibili::popular_json(1).await {
        Ok(v) => println!("popular len={} head={}", v.len(), v.chars().take(300).collect::<String>()),
        Err(e) => println!("popular error: {e}"),
    }
    match archipelago_core::bilibili::search_json("古埃及".into(), 1, 3).await {
        Ok(v) => println!("search len={} head={}", v.len(), v.chars().take(500).collect::<String>()),
        Err(e) => println!("search error: {e}"),
    }
    match archipelago_core::bilibili::video_play_json("BV1VLUyzDEKZ".into(), 64, String::new()).await {
        Ok(v) => println!("play: {}", v),
        Err(e) => println!("play error: {e}"),
    }
}
