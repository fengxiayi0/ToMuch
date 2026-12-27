use serde_json::Value;

#[tokio::main]
async fn main() {
    let mode = std::env::args().nth(1).unwrap_or_else(|| "feed".to_string());
    let cookie = std::env::args().nth(2).unwrap_or_default();
    let result = match mode.as_str() {
        "modulefeed" => {
            let index = std::env::args()
                .nth(3)
                .and_then(|v| v.parse::<u32>().ok())
                .unwrap_or(1);
            let raw = archipelago_core::douyin::module_feed_json(cookie, index)
                .await
                .expect("module feed");
            println!("{raw}");
            return;
        }
        "rawfeed" => {
            let raw = archipelago_core::douyin::feed_json(cookie, 1)
                .await
                .expect("raw feed");
            println!("{raw}");
            return;
        }
        "author" => {
            let sec_uid = std::env::args().nth(3).expect("sec_uid");
            let raw = archipelago_core::douyin::author_json(
                sec_uid,
                cookie,
                String::new(),
                12,
                64,
            )
            .await
            .expect("author");
            let value: Value = serde_json::from_str(&raw).expect("author json");
            println!("profile={}", value["profile"]);
            println!(
                "has_more={} next={} videos={} first_video={}",
                value["has_more"],
                value["next"],
                value["videos"].as_array().map_or(0, |v| v.len()),
                value["videos"]
                    .as_array()
                    .and_then(|v| v.first())
                    .cloned()
                    .unwrap_or(Value::Null)
            );
            return;
        }
        "normalfeed" => {
            let raw = archipelago_core::douyin::feed_items_json(cookie, 1, 64)
                .await
                .expect("normalized feed");
            println!("{raw}");
            return;
        }
        "feed" => {
            let index = std::env::args()
                .nth(3)
                .and_then(|v| v.parse::<u32>().ok())
                .unwrap_or(1);
            archipelago_core::douyin::feed_json(cookie, index).await
        }
        "feedloop" => {
            let mut seen = std::collections::HashSet::new();
            for index in 1..=10 {
                let raw = archipelago_core::douyin::feed_json(cookie.clone(), index)
                    .await
                    .expect("feed");
                let v: Value = serde_json::from_str(&raw).expect("json");
                let list = v["aweme_list"].as_array().cloned().unwrap_or_default();
                let ids: Vec<String> = list
                    .iter()
                    .filter_map(|i| i["aweme_id"].as_str().map(str::to_owned))
                    .collect();
                let fresh = ids.iter().filter(|id| seen.insert((*id).clone())).count();
                println!(
                    "index={index} has_more={} count={} fresh={} total_unique={} ids={:?}",
                    v["has_more"], list.len(), fresh, seen.len(), ids
                );
            }
            return;
        }
        "comments" => {
            let aweme = std::env::args().nth(3).expect("aweme id");
            let count = std::env::args()
                .nth(4)
                .and_then(|v| v.parse::<u32>().ok())
                .unwrap_or(20);
            archipelago_core::douyin::comments_json(cookie, aweme, 0, count).await
        }
        "replies" => {
            let aweme = std::env::args().nth(3).expect("aweme id");
            let comment = std::env::args().nth(4).expect("comment id");
            let count = std::env::args()
                .nth(5)
                .and_then(|v| v.parse::<u32>().ok())
                .unwrap_or(20);
            archipelago_core::douyin::comment_replies_json(cookie, aweme, comment, 0, count).await
        }
        other => panic!("unknown mode {other}"),
    };
    match result {
        Ok(raw) => {
            let v: Value = serde_json::from_str(&raw).expect("valid json");
            println!("status_code={}", v["status_code"]);
            println!("keys={:?}", v.as_object().map(|o| o.keys().collect::<Vec<_>>()));
            let list = v["aweme_list"]
                .as_array()
                .or_else(|| v["comments"].as_array())
                .cloned()
                .unwrap_or_default();
            println!("items={}", list.len());
            for item in list.iter().take(5) {
                let id = item["cid"]
                    .as_str()
                    .or_else(|| item["aweme_id"].as_str())
                    .unwrap_or_default();
                let title = item["desc"]
                    .as_str()
                    .or_else(|| item["text"].as_str())
                    .unwrap_or_default();
                let video = item["video"]["play_addr"]["url_list"].as_array();
                println!(
                    "- {id} | {title:.60} | video_urls={} | replies={}",
                    video.map_or(0, |a| a.len()),
                    item["reply_comment_total"]
                );
            }
            if let Some(first) = list.first() {
                println!(
                    "first_keys={:?}",
                    first.as_object().map(|o| o.keys().collect::<Vec<_>>())
                );
                println!(
                    "aweme_type={} media_type={} user_digged={}",
                    first["aweme_type"], first["media_type"], first["user_digged"]
                );
                println!(
                    "video_keys={:?} play_urls={:?}",
                    first["video"].as_object().map(|o| o.keys().collect::<Vec<_>>()),
                    first["video"]["play_addr"]["url_list"]
                );
                println!("cover={}", first["video"]["cover"]["url_list"]);
                println!("statistics={}", first["statistics"]);
                println!(
                    "author={} avatar={}",
                    first["author"]["nickname"],
                    first["author"]["avatar_thumb"]["url_list"]
                );
                println!("duration={}", first["video"]["duration"]);
                if let Some(inner) = first["reply_comment"].as_array() {
                    println!("reply_comment_preview_count={}", inner.len());
                    for reply in inner.iter().take(3) {
                        println!(
                            "  reply cid={} text={} user={}",
                            reply["cid"],
                            reply["text"].as_str().unwrap_or("").chars().take(60).collect::<String>(),
                            reply["user"]["nickname"]
                        );
                    }
                }
            }
        }
        Err(e) => {
            eprintln!("ERROR: {e}");
            std::process::exit(1);
        }
    }
}
