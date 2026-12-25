use serde_json::Value;

#[tokio::main]
async fn main() {
    match archipelago_core::douyin::feed_items_json(String::new(), 1, 64).await {
        Ok(raw) => match serde_json::from_str::<Value>(&raw) {
            Ok(value) => {
                for item in value["items"]
                    .as_array()
                    .cloned()
                    .unwrap_or_default()
                    .iter()
                    .take(5)
                {
                    println!("{} | {} | {}", item["id"], item["liked"], item["title"]);
                }
            }
            Err(error) => eprintln!("PARSE_ERR {error}"),
        },
        Err(error) => eprintln!("FEED_ERR {error}"),
    }
}
