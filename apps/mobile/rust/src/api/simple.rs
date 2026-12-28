#[flutter_rust_bridge::frb(sync)] // Synchronous mode for simplicity of the demo
pub fn greet(name: String) -> String {
    format!("Hello, {name}!")
}

#[flutter_rust_bridge::frb(sync)]
pub fn core_info_json() -> String {
    archipelago_core::core_info_json()
}

#[flutter_rust_bridge::frb(sync)]
pub fn ping(input: String) -> String {
    archipelago_core::ping(input)
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_live_list_json(cookie: String, page: u32) -> Result<String, String> {
    archipelago_core::bilibili::live_list_json(cookie, page).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_live_room_json(cookie: String, room_id: String) -> Result<String, String> {
    archipelago_core::bilibili::live_room_json(cookie, room_id).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_live_danmaku_json(cookie: String, room_id: String) -> Result<String, String> {
    archipelago_core::bilibili::live_danmaku_json(cookie, room_id).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_live_send_danmaku_json(
    cookie: String,
    csrf: String,
    room_id: String,
    text: String,
) -> Result<String, String> {
    archipelago_core::bilibili::live_send_danmaku_json(cookie, csrf, room_id, text).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_recommend_json(cookie: String, fresh_idx: u32) -> Result<String, String> {
    archipelago_core::bilibili::recommend_json(cookie, fresh_idx).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_popular_json(ps: u32) -> Result<String, String> {
    archipelago_core::bilibili::popular_json(ps).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_live_followed_json(cookie: String) -> Result<String, String> {
    archipelago_core::bilibili::live_followed_json(cookie).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_search_json(keyword: String, page: u32, page_size: u32) -> Result<String, String> {
    archipelago_core::bilibili::search_json(keyword, page, page_size).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_search_bangumi_json(
    keyword: String,
    page: u32,
    page_size: u32,
) -> Result<String, String> {
    archipelago_core::bilibili::search_bangumi_json(keyword, page, page_size).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_search_media_json(
    keyword: String,
    page: u32,
    page_size: u32,
) -> Result<String, String> {
    archipelago_core::bilibili::search_media_json(keyword, page, page_size).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_pgc_season_json(
    season_id: String,
    cookie: String,
) -> Result<String, String> {
    archipelago_core::bilibili::pgc_season_json(season_id, cookie).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_video_play_json(
    bvid: String,
    qn: u32,
    cookie: String,
) -> Result<String, String> {
    archipelago_core::bilibili::video_play_json(bvid, qn, cookie).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_tags_json(cookie: String, bvid: String) -> Result<String, String> {
    archipelago_core::bilibili::tags_json(bvid, cookie).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_has_like_json(cookie: String, bvid: String) -> Result<String, String> {
    archipelago_core::bilibili::has_like_json(cookie, bvid).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_like_json(
    cookie: String,
    csrf: String,
    bvid: String,
    like: bool,
) -> Result<String, String> {
    archipelago_core::bilibili::like_json(cookie, csrf, bvid, like).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_comments_json(
    cookie: String,
    aid: i64,
    page: u32,
    page_size: u32,
) -> Result<String, String> {
    archipelago_core::bilibili::comments_json(cookie, aid, page, page_size).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_comment_replies_json(
    cookie: String,
    aid: i64,
    root: String,
    page: u32,
    page_size: u32,
) -> Result<String, String> {
    archipelago_core::bilibili::comment_replies_json(cookie, aid, root, page, page_size).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_author_json(
    mid: String,
    cookie: String,
    page: u32,
    page_size: u32,
) -> Result<String, String> {
    archipelago_core::bilibili::author_json(mid, cookie, page, page_size).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_follow_json(
    cookie: String,
    csrf: String,
    mid: String,
    follow: bool,
) -> Result<String, String> {
    archipelago_core::bilibili::follow_json(cookie, csrf, mid, follow).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_comment_add_json(
    cookie: String,
    csrf: String,
    aid: i64,
    message: String,
    root: String,
    parent: String,
    pictures: String,
) -> Result<String, String> {
    archipelago_core::bilibili::comment_add_json(
        cookie, csrf, aid, message, root, parent, pictures,
    )
    .await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_feed_items_json(
    cookie: String,
    refresh_index: u32,
    quality: u32,
) -> Result<String, String> {
    archipelago_core::douyin::feed_items_json(cookie, refresh_index, quality).await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_module_feed_items_json(
    cookie: String,
    refresh_index: u32,
    quality: u32,
) -> Result<String, String> {
    archipelago_core::douyin::module_feed_items_json(cookie, refresh_index, quality).await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_author_json(
    sec_uid: String,
    cookie: String,
    cursor: String,
    count: u32,
    quality: u32,
) -> Result<String, String> {
    archipelago_core::douyin::author_json(sec_uid, cookie, cursor, count, quality).await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_resolve_video_url(url: String) -> Result<String, String> {
    archipelago_core::douyin::resolve_play_url(url).await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_comments_page_json(
    cookie: String,
    aweme_id: String,
    cursor: String,
    count: u32,
) -> Result<String, String> {
    archipelago_core::douyin::comments_page_json(cookie, aweme_id, cursor, count).await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_replies_page_json(
    cookie: String,
    aweme_id: String,
    comment_id: String,
    cursor: String,
    count: u32,
) -> Result<String, String> {
    archipelago_core::douyin::replies_page_json(cookie, aweme_id, comment_id, cursor, count).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_qrcode_generate_json() -> Result<String, String> {
    archipelago_core::bilibili::qrcode_generate_json().await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_qrcode_poll_json(qrcode_key: String) -> Result<String, String> {
    archipelago_core::bilibili::qrcode_poll_json(qrcode_key).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_dm_sessions_json(cookie: String, session_type: u32) -> Result<String, String> {
    archipelago_core::bilibili::dm_sessions_json(cookie, session_type).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_dm_messages_json(
    cookie: String,
    talker_id: u64,
    session_type: u32,
    size: u32,
) -> Result<String, String> {
    archipelago_core::bilibili::dm_messages_json(cookie, talker_id, session_type, size).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_dm_ack_json(
    cookie: String,
    talker_id: u64,
    session_type: u32,
    ack_seqno: u64,
    csrf: String,
) -> Result<String, String> {
    archipelago_core::bilibili::dm_ack_json(cookie, talker_id, session_type, ack_seqno, csrf).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_dm_messages_page_json(
    cookie: String,
    talker_id: u64,
    session_type: u32,
    size: u32,
    end_seqno: u64,
) -> Result<String, String> {
    archipelago_core::bilibili::dm_messages_page_json(
        cookie,
        talker_id,
        session_type,
        size,
        end_seqno,
    )
    .await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_dm_send_json(cookie: String, receiver_id: u64, text: String) -> Result<String, String> {
    archipelago_core::bilibili::dm_send_json(cookie, receiver_id, text).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_dm_mutual_sessions_json(cookie: String) -> Result<String, String> {
    archipelago_core::bilibili::dm_mutual_sessions_json(cookie).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_popular_page_json(ps: u32, pn: u32) -> Result<String, String> {
    archipelago_core::bilibili::popular_page_json(ps, pn).await
}



#[flutter_rust_bridge::frb]
pub async fn douyin_dm_conversations_json() -> Result<String, String> {
    archipelago_core::douyin_im::conversations_json().await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_dm_mark_read_json(
    conversation_id: String,
    conversation_short_id: String,
    conversation_type: u32,
    read_index: u64,
    read_index_v2: u64,
    server_message_id: u64,
    ticket: String,
    read_badge_count: u32,
) -> Result<String, String> {
    archipelago_core::douyin_im::mark_read_json(
        conversation_id,
        conversation_short_id,
        conversation_type,
        read_index,
        read_index_v2,
        server_message_id,
        ticket,
        read_badge_count,
    )
    .await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_video_detail_json(
    cookie: String,
    aweme_id: String,
    quality: u32,
) -> Result<String, String> {
    archipelago_core::douyin::video_detail_json(cookie, aweme_id, quality).await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_dm_messages_json(
    conversation_id: String,
    conversation_short_id: String,
    conversation_type: u32,
    cursor: String,
    count: u32,
) -> Result<String, String> {
    archipelago_core::douyin_im::messages_json(
        conversation_id,
        conversation_short_id,
        conversation_type,
        cursor,
        count,
    )
    .await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_live_chat_json(
    room_id: String,
    cursor: String,
    internal_ext: String,
) -> Result<String, String> {
    archipelago_core::douyin_login::live_chat_json(room_id, cursor, internal_ext).await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_live_list_json(maxtime: u64) -> Result<String, String> {
    archipelago_core::douyin_login::live_list_json(maxtime).await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_live_follow_top_json() -> Result<String, String> {
    archipelago_core::douyin_login::live_follow_top_json().await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_live_send_chat_json(
    room_id: String,
    text: String,
) -> Result<String, String> {
    archipelago_core::douyin_login::live_send_chat_json(room_id, text).await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_dm_send_text_json(
    conversation_id: String,
    conversation_short_id: String,
    conversation_type: i32,
    ticket: String,
    text: String,
) -> Result<String, String> {
    archipelago_core::douyin_im::send_text_json(
        conversation_id,
        conversation_short_id,
        conversation_type,
        ticket,
        text,
    )
    .await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_comment_publish_json(
    aweme_id: String,
    text: String,
    reply_id: String,
    reply_to_reply_id: String,
) -> Result<String, String> {
    archipelago_core::douyin_login::comment_publish_json(
        aweme_id,
        text,
        reply_id,
        reply_to_reply_id,
    )
    .await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_like_json(aweme_id: String, like: bool) -> Result<String, String> {
    archipelago_core::douyin_login::like_json(aweme_id, like).await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_comment_delete_json(
    aweme_id: String,
    comment_id: String,
) -> Result<String, String> {
    archipelago_core::douyin_login::comment_delete_json(aweme_id, comment_id).await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_following_feed_items_json(
    cookie: String,
    cursor: String,
    quality: u32,
) -> Result<String, String> {
    archipelago_core::douyin::following_feed_items_json(cookie, cursor, quality).await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_comment_digg_json(
    aweme_id: String,
    comment_id: String,
    like: bool,
) -> Result<String, String> {
    archipelago_core::douyin_login::comment_digg_json(aweme_id, comment_id, like).await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_follow_json(
    sec_user_id: String,
    user_id: String,
    follow: bool,
) -> Result<String, String> {
    archipelago_core::douyin_login::follow_json(sec_user_id, user_id, follow).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_user_cards_json(cookie: String, uids: String) -> Result<String, String> {
    archipelago_core::bilibili::user_cards_json(cookie, uids).await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_login_start_json() -> Result<String, String> {
    archipelago_core::douyin_login::login_start_json().await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_login_poll_json() -> Result<String, String> {
    archipelago_core::douyin_login::login_poll_json().await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_sms_start_json() -> Result<String, String> {
    archipelago_core::douyin_login::sms_start_json().await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_sms_send_code_json(phone: String) -> Result<String, String> {
    archipelago_core::douyin_login::sms_send_code_json(phone).await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_sms_login_json(phone: String, code: String) -> Result<String, String> {
    archipelago_core::douyin_login::sms_login_json(phone, code).await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_sms_mfa_send_json(
    encrypt_uid: String,
    verify_ticket: String,
    verify_way: String,
    verify_type: i64,
    verify_scene: String,
    verify_flow_id: String,
) -> Result<String, String> {
    archipelago_core::douyin_login::sms_mfa_send_json(
        encrypt_uid,
        verify_ticket,
        verify_way,
        verify_type,
        verify_scene,
        verify_flow_id,
    )
    .await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_sms_mfa_verify_json(
    encrypt_uid: String,
    verify_ticket: String,
    verify_way: String,
    verify_scene: String,
    verify_flow_id: String,
    code: String,
) -> Result<String, String> {
    archipelago_core::douyin_login::sms_mfa_verify_json(
        encrypt_uid,
        verify_ticket,
        verify_way,
        verify_scene,
        verify_flow_id,
        code,
    )
    .await
}

#[flutter_rust_bridge::frb(sync)]
pub fn douyin_session_status_json() -> String {
    archipelago_core::douyin_login::session_status_json()
}

#[flutter_rust_bridge::frb(sync)]
pub fn douyin_session_export_json() -> Result<String, String> {
    archipelago_core::douyin_login::session_export_json()
}

#[flutter_rust_bridge::frb(sync)]
pub fn douyin_session_import_json(json: String) -> Result<String, String> {
    archipelago_core::douyin_login::session_import_json(json)
}

#[flutter_rust_bridge::frb]
pub async fn douyin_logout_json() -> Result<String, String> {
    archipelago_core::douyin_login::logout_json().await
}

#[flutter_rust_bridge::frb(init)]
pub fn init_app() {
    // Default utilities - feel free to customize
    flutter_rust_bridge::setup_default_user_utils();
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_notifications_json(cookie: String, uid: u64) -> Result<String, String> {
    archipelago_core::bilibili::notifications_json(cookie, uid).await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_notifications_json() -> Result<String, String> {
    archipelago_core::douyin::notifications_json().await
}

#[flutter_rust_bridge::frb]
pub async fn douyu_search_show_json(keyword: String, page: u32) -> Result<String, String> {
    archipelago_core::douyu::search_show_json(keyword, page).await
}

#[flutter_rust_bridge::frb]
pub async fn douyu_search_user_json(keyword: String, page: u32) -> Result<String, String> {
    archipelago_core::douyu::search_user_json(keyword, page).await
}

#[flutter_rust_bridge::frb]
pub async fn douyu_search_video_json(keyword: String, page: u32) -> Result<String, String> {
    archipelago_core::douyu::search_video_json(keyword, page).await
}

#[flutter_rust_bridge::frb]
pub async fn douyu_live_list_json(page: u32) -> Result<String, String> {
    archipelago_core::douyu::live_list_json(page).await
}

#[flutter_rust_bridge::frb]
pub async fn huya_live_list_json(page: u32) -> Result<String, String> {
    archipelago_core::huya::live_list_json(page).await
}

#[flutter_rust_bridge::frb]
pub async fn huya_search_json(keyword: String) -> Result<String, String> {
    archipelago_core::huya::search_json(keyword).await
}

#[flutter_rust_bridge::frb]
pub async fn huya_live_room_json(room_id: String) -> Result<String, String> {
    archipelago_core::huya::live_room_json(room_id).await
}

#[flutter_rust_bridge::frb]
pub async fn douyu_live_room_json(
    room_id: String,
    cookie: String,
) -> Result<String, String> {
    archipelago_core::douyu::live_room_json(room_id, cookie).await
}

#[flutter_rust_bridge::frb]
pub async fn douyu_qrcode_generate_json() -> Result<String, String> {
    archipelago_core::douyu::qrcode_generate_json().await
}

#[flutter_rust_bridge::frb]
pub async fn douyu_qrcode_poll_json(code: String) -> Result<String, String> {
    archipelago_core::douyu::qrcode_poll_json(code).await
}

#[flutter_rust_bridge::frb]
pub async fn douyu_live_followed_json(cookie: String) -> Result<String, String> {
    archipelago_core::douyu::live_followed_json(cookie).await
}

#[flutter_rust_bridge::frb]
pub async fn douyu_room_json(room_id: String) -> Result<String, String> {
    archipelago_core::douyu::room_json(room_id).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_search_users_json(
    keyword: String,
    page: u32,
    page_size: u32,
) -> Result<String, String> {
    archipelago_core::bilibili::search_users_json(keyword, page, page_size).await
}

#[flutter_rust_bridge::frb]
pub async fn bilibili_search_live_json(
    keyword: String,
    page: u32,
    page_size: u32,
) -> Result<String, String> {
    archipelago_core::bilibili::search_live_json(keyword, page, page_size).await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_search_general_json(
    keyword: String,
    offset: u32,
    count: u32,
) -> Result<String, String> {
    archipelago_core::douyin::search_general_json(keyword, offset, count).await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_search_user_json(
    keyword: String,
    offset: u32,
    count: u32,
) -> Result<String, String> {
    archipelago_core::douyin::search_user_json(keyword, offset, count).await
}

#[flutter_rust_bridge::frb]
pub async fn douyin_search_live_json(
    keyword: String,
    offset: u32,
    count: u32,
) -> Result<String, String> {
    archipelago_core::douyin::search_live_json(keyword, offset, count).await
}
