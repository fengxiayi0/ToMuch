#[tokio::main]
async fn main() {
    match archipelago_core::douyin_login::sms_start_json().await {
        Ok(value) => {
            println!("START {value}");
            if let Ok(phone) = std::env::var("DY_PROBE_PHONE") {
                match archipelago_core::douyin_login::sms_send_code_json(phone).await {
                    Ok(value) => println!("SEND {value}"),
                    Err(error) => eprintln!("SEND_ERR {error}"),
                }
            }
        }
        Err(error) => eprintln!("START_ERR {error}"),
    }
}
