#[tokio::main]
async fn main() {
    match archipelago_core::douyin_login::login_start_json().await {
        Ok(value) => {
            println!("START {value}");
            match archipelago_core::douyin_login::login_poll_json().await {
                Ok(status) => println!("POLL {status}"),
                Err(error) => eprintln!("POLL_ERR {error}"),
            }
        }
        Err(error) => eprintln!("START_ERR {error}"),
    }
}
