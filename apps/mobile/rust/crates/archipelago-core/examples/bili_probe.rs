use std::fs;

use serde_json::Value;

fn cookie() -> String {
    let raw = fs::read_to_string("/tmp/archipelago-bili-session.json").expect("session file");
    let value: Value = serde_json::from_str(&raw).expect("session json");
    value["cookie"].as_str().unwrap_or_default().to_string()
}

fn print_page(tag: &str, raw: &str) {
    let value: Value = serde_json::from_str(raw).expect("page json");
    println!(
        "{tag}: total={} has_more={} next={} items={}",
        value["total"],
        value["has_more"],
        value["next"],
        value["items"].as_array().map_or(0, |a| a.len())
    );
    for item in value["items"].as_array().into_iter().flatten().take(3) {
        println!(
            "  {} | {} | {} | replies={} | {}",
            item["id"],
            item["user_name"],
            item["text"].as_str().unwrap_or("").chars().take(40).collect::<String>(),
            item["reply_count"],
            item["like_count"]
        );
    }
}

#[tokio::main]
async fn main() {
    let mode = std::env::args().nth(1).unwrap_or_else(|| "comments".to_string());
    let session = cookie();
    match mode.as_str() {
        "recommend" => {
            let raw = archipelago_core::bilibili::recommend_json(session, 1)
                .await
                .expect("recommend");
            std::fs::write("/tmp/bili_recommend.json", &raw).expect("write recommend");
            let v: Value = serde_json::from_str(&raw).expect("json");
            let items = v["data"]["item"].as_array().cloned().unwrap_or_default();
            println!("items={} data_keys={:?}", items.len(), v["data"].as_object().map(|o| o.keys().collect::<Vec<_>>()));
            for it in items.iter().take(40) {
                let ad = it.get("ad_info");
                let promo = it.get("promotion");
                let business = it.get("business_info");
                let ad_like = ad.is_some() || promo.is_some() || business.is_some() || it["is_ad"].as_bool() == Some(true);
                if ad_like || it["goto"].as_str() == Some("ad") || it["card_type"].as_str().map(|s| s.contains("ad")).unwrap_or(false) {
                    println!("AD item keys={:?} id={} title={} goto={} ad_info={} promo={} business={}", it.as_object().map(|o| o.keys().collect::<Vec<_>>()), it["id"], it["title"], it["goto"], it["ad_info"], it["promotion"], it["business_info"]);
                }
            }
            let first = items.first().cloned().unwrap_or(Value::Null);
            println!("first_keys={:?}", first.as_object().map(|o| o.keys().collect::<Vec<_>>()));
            return;
        }
        "comments" => {
            let aid: i64 = std::env::args().nth(2).expect("aid").parse().unwrap();
            let raw = archipelago_core::bilibili::comments_json(
                session,
                aid,
                1,
                5,
            )
            .await
            .expect("comments");
            print_page("comments", &raw);
        }
        "replies" => {
            let aid: i64 = std::env::args().nth(2).expect("aid").parse().unwrap();
            let root = std::env::args().nth(3).expect("root");
            let raw = archipelago_core::bilibili::comment_replies_json(
                session,
                aid,
                root,
                1,
                5,
            )
            .await
            .expect("replies");
            print_page("replies", &raw);
        }
        "has_like" => {
            let bvid = std::env::args().nth(2).expect("bvid");
            let raw = archipelago_core::bilibili::has_like_json(session, bvid)
                .await
                .expect("has_like");
            let value: Value = serde_json::from_str(&raw).expect("json");
            println!("has_like code={} data={}", value["code"], value["data"]);
        }
        "like_toggle" => {
            let bvid = std::env::args().nth(2).expect("bvid");
            let csrf = session
                .split(';')
                .find_map(|part| {
                    let (key, value) = part.trim().split_once('=')?;
                    (key == "bili_jct").then(|| value.to_string())
                })
                .expect("csrf");
            let before = {
                let raw = archipelago_core::bilibili::has_like_json(
                    session.clone(),
                    bvid.clone(),
                )
                .await
                .expect("has_like");
                let value: Value = serde_json::from_str(&raw).expect("json");
                value["data"].as_i64().unwrap_or(0)
            };
            println!("before={before}");
            let target = before == 0;
            let raw = archipelago_core::bilibili::like_json(
                session.clone(),
                csrf.clone(),
                bvid.clone(),
                target,
            )
            .await
            .expect("like");
            println!("action={target} response={raw}");
            let raw = archipelago_core::bilibili::has_like_json(
                session.clone(),
                bvid.clone(),
            )
            .await
            .expect("has_like");
            let value: Value = serde_json::from_str(&raw).expect("json");
            println!("after_action={}", value["data"]);
            // Put the account back in its original state.
            let raw = archipelago_core::bilibili::like_json(
                session,
                csrf,
                bvid,
                !target,
            )
            .await
            .expect("restore");
            println!("restore_response={raw}");
            let raw = archipelago_core::bilibili::has_like_json(
                cookie(),
                std::env::args().nth(2).expect("bvid"),
            )
            .await
            .expect("has_like");
            let value: Value = serde_json::from_str(&raw).expect("json");
            println!("restored={}", value["data"]);
        }
        "author" => {
            let mid = std::env::args().nth(2).expect("mid");
            let raw = archipelago_core::bilibili::author_json(
                mid,
                session,
                1,
                5,
            )
            .await
            .expect("author");
            let value: Value = serde_json::from_str(&raw).expect("json");
            println!("profile={}", value["profile"]);
            println!(
                "has_more={} next={} total={} videos={}",
                value["has_more"],
                value["next"],
                value["total"],
                value["videos"].as_array().map_or(0, |v| v.len())
            );
            if let Some(video) = value["videos"].as_array().and_then(|v| v.first()) {
                println!("first_video={video}");
            }
        }
        "comment_add_delete" => {
            let aid: i64 = std::env::args().nth(2).expect("aid").parse().unwrap();
            let csrf = session
                .split(';')
                .find_map(|part| {
                    let (key, value) = part.trim().split_once('=')?;
                    (key == "bili_jct").then(|| value.to_string())
                })
                .expect("csrf");
            let message = format!("群岛测试评论，将立即删除 {}", aid);
            let raw = archipelago_core::bilibili::comment_add_json(
                session.clone(),
                csrf.clone(),
                aid,
                message,
                String::new(),
                String::new(),
                String::new(),
            )
            .await
            .expect("add");
            println!("add_response={raw}");
            let value: Value = serde_json::from_str(&raw).expect("json");
            let rpid = value["rpid"]
                .as_str()
                .map(str::to_owned)
                .or_else(|| value["rpid"].as_i64().map(|value| value.to_string()))
                .unwrap_or_default();
            if rpid.is_empty() {
                println!("no rpid, nothing to delete");
                return;
            }
            let raw = archipelago_core::bilibili::comment_delete_json(
                session,
                csrf,
                aid,
                rpid,
            )
            .await
            .expect("delete");
            println!("delete_response={raw}");
        }
        other => panic!("unknown mode {other}"),
    }
}
