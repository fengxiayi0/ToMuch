#[tokio::main]
async fn main() {
    let path = std::env::args().nth(1).unwrap_or_else(|| "/tmp/douyin_session.json".to_string());
    let id = std::env::args().nth(2).unwrap_or_else(|| "7717045158419647780".to_string());
    let like = std::env::args().nth(3).map(|v| v == "1").unwrap_or(false);
    let raw = match std::fs::read_to_string(&path) {
        Ok(value) => value,
        Err(error) => {
            eprintln!("READ_ERR {error}");
            return;
        }
    };
    match archipelago_core::douyin_login::session_import_json(raw) {
        Ok(status) => println!("IMPORT {status}"),
        Err(error) => {
            eprintln!("IMPORT_ERR {error}");
            return;
        }
    }
    match archipelago_core::douyin_login::like_json(id, like).await {
        Ok(result) => println!("LIKE {result}"),
        Err(error) => eprintln!("LIKE_ERR {error}"),
    }
}
