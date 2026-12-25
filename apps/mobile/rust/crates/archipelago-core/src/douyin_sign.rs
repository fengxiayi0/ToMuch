//! Douyin Web signing primitives.
//!
//! The main-site `a_bogus` generator and the `x-secsdk-web-signature` query
//! signature are separate layers. Both are reproduced here without a browser
//! runtime so the app can call `www.douyin.com` directly.

use std::time::{SystemTime, UNIX_EPOCH};

use md5::compute as md5_hex;
use percent_encoding::percent_decode_str;
use sm3::{Digest as Sm3Digest, Sm3};
use uuid::Uuid;

const S3: &[u8; 64] =
    b"ckdp1h4ZKsUB80/Mfvw36XIgR25+WQAlEi7NLboqYTOPuzmFjJnryx9HVGDaStCe";
const S4: &[u8; 64] =
    b"Dkdpgh2ZmsQB80/MfvV36XI1R45-WUAlEixNLwoqYTOPuzKFjJnry79HbGcaStCe";
const SALT: &str = "dhzx";
const HEADER_TAG: [u8; 2] = [3, 82];
const SDK_FIX: [u8; 4] = [1, 0, 1, 0];
const SDK_V20: [u8; 4] = [1, 0, 1, 20];
const PAYLOAD_KEY: u8 = 0xD3;
const FORTNIGHT_EPOCH_MS: u64 = 1_721_836_800_000;
const FORTNIGHT_MS: u64 = 14 * 24 * 60 * 60 * 1000;
const WEB_SIGN_SALT: &str = "A96D855A08C0A9707F8BEF0D9A527E4E";
const BROWSER_INFO: &str = "1536|742|1536|864|1536|864|1536|864|MacIntel";
const MAIN_BROWSER_INFO: &str = "2560|1215|2560|1392|2560|1392|2560|1440|Win32";
const NOISE_MASKS: [u8; 3] = [0x91, 0x42, 0x2C];
const DATA_MASKS: [u8; 3] = [0x6E, 0xBD, 0xD3];
const FIELD_ORDER: [usize; 50] = [
    34, 44, 56, 61, 73, 29, 70, 45, 35, 49, 38, 66, 51, 68, 28, 48, 64, 47, 30, 71, 26, 55, 31,
    69, 59, 40, 62, 63, 27, 72, 41, 74, 57, 52, 42, 39, 33, 67, 53, 43, 65, 46, 36, 24, 60, 32,
    79, 80, 84, 85,
];
const CANARIES: [(usize, u8, u8); 3] = [(3, 11, 12), (4, 8, 9), (5, 12, 13)];

fn clock_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

fn sm3_sum(data: &[u8]) -> [u8; 32] {
    let mut hasher = Sm3::new();
    Sm3Digest::update(&mut hasher, data);
    Sm3Digest::finalize(hasher).into()
}

fn digest_with_salt(text: &str) -> [u8; 32] {
    let mut first = Vec::with_capacity(text.len() + SALT.len());
    first.extend_from_slice(text.as_bytes());
    first.extend_from_slice(SALT.as_bytes());
    sm3_sum(&sm3_sum(&first))
}

fn utf16_bytes(text: &str) -> Vec<u8> {
    let mut out = Vec::with_capacity(text.len());
    for unit in text.encode_utf16() {
        if unit & 0xFF00 != 0 {
            out.push((unit >> 8) as u8);
        }
        out.push(unit as u8);
    }
    out
}

fn custom_base64(data: &[u8], alphabet: &[u8; 64]) -> String {
    let mut out = String::with_capacity((data.len() + 2) / 3 * 4);
    for chunk in data.chunks(3) {
        let mut block = 0u32;
        for (i, byte) in chunk.iter().enumerate() {
            block |= u32::from(*byte) << (16 - 8 * i);
        }
        for shift in [18, 12, 6, 0].iter().take(chunk.len() + 1) {
            out.push(alphabet[((block >> shift) & 63) as usize] as char);
        }
    }
    while out.len() % 4 != 0 {
        out.push('=');
    }
    out
}

/// RC4 variant used by the current bdms payload.
fn rc4_payload(key: &[u8], data: &[u8]) -> Vec<u8> {
    let mut s = [0u8; 256];
    for (i, slot) in s.iter_mut().rev().enumerate() {
        *slot = i as u8;
    }
    let mut j = 0usize;
    for i in 0..256 {
        j = (j
            .wrapping_mul(s[i] as usize)
            .wrapping_add(j)
            .wrapping_add(key[i % key.len()] as usize))
            % 256;
        s.swap(i, j);
    }
    let (mut i, mut j) = (0usize, 0usize);
    data.iter()
        .map(|byte| {
            i = (i + 1) % 256;
            j = (j + s[i] as usize) % 256;
            s.swap(i, j);
            byte ^ s[(s[i] as usize + s[j] as usize) % 256]
        })
        .collect()
}

fn user_agent_digest(user_agent: &str, sdk_minor: u8) -> [u8; 32] {
    let key = [0u8, 1, sdk_minor];
    let sealed = rc4_payload(&key, &utf16_bytes(user_agent.trim()));
    sm3_sum(custom_base64(&sealed, S3).as_bytes())
}

fn canary_hash(digest: &[u8; 32], from: usize, skip: u8, fallback: u8) -> u8 {
    digest[from..]
        .iter()
        .copied()
        .find(|byte| *byte != skip)
        .unwrap_or(fallback)
}

struct Noise(u64);

impl Noise {
    fn from_clock() -> Self {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos() as u64)
            .unwrap_or(0);
        let seed = Uuid::new_v4().as_u128() as u64;
        Self((nanos ^ seed ^ 0x9E37_79B9_7F4A_7C15) | 1)
    }

    fn level(&mut self) -> f64 {
        let mut x = self.0;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.0 = x;
        (x >> 11) as f64 / (1u64 << 53) as f64
    }

    fn bytes(&mut self, len: usize) -> Vec<u8> {
        let mut out = Vec::with_capacity(len);
        while out.len() < len {
            out.extend_from_slice(&self.0.to_le_bytes());
            self.level();
        }
        out.truncate(len);
        out
    }
}

fn masked_pair(
    pair: [u8; 2],
    noise: &mut dyn FnMut() -> f64,
    fixed_low: Option<u8>,
    fixed_high: Option<u8>,
) -> [u8; 4] {
    let rolled = (noise() * 65535.0) as u32;
    let low = fixed_low.unwrap_or((rolled & 255) as u8);
    let high = fixed_high.unwrap_or(((rolled >> 8) & 255) as u8);
    [
        (low & 0xAA) | (pair[0] & 0x55),
        (low & 0x55) | (pair[0] & 0xAA),
        (high & 0xAA) | (pair[1] & 0x55),
        (high & 0x55) | (pair[1] & 0xAA),
    ]
}

fn probe_byte(noise: &mut dyn FnMut() -> f64) -> u8 {
    let value = (noise() * 240.0) as u32;
    let adjusted = if value > 109 {
        value + value % 2 + 1
    } else {
        value
    };
    adjusted as u8
}

fn tripwire_byte(noise: &mut dyn FnMut() -> f64) -> u8 {
    (((noise() * 255.0) as u32 as u8) & 0x4D) | 0xB2
}

fn ua_bucket(user_agent: &str, noise: &mut dyn FnMut() -> f64) -> u8 {
    let ua = user_agent.to_ascii_lowercase();
    let base = if ua.contains("edg") {
        125
    } else if ua.contains("huawei") {
        170
    } else if ua.contains("firefox") {
        40
    } else if ua.contains("chrome") {
        0
    } else if ua.contains("safari") {
        81
    } else {
        210
    };
    ((base + (noise() * 40.0) as u32) & 255) as u8
}

fn little_bytes(value: u64, count: usize) -> Vec<u8> {
    (0..count)
        .map(|i| (value >> (8 * i)) as u8)
        .collect()
}

fn tail_bytes(now_ms: u64) -> String {
    format!("{},", (now_ms + 3) & 0xFF)
}

#[derive(Clone, Copy)]
pub struct BogusProfile {
    pub page_id: u32,
    pub aid: u32,
    pub sdk_minor: u8,
    pub flags: u8,
    pub host_40: u8,
    pub host_41: u8,
    pub host_42: u8,
    pub browser_info: &'static str,
    pub sdk_version: [u8; 4],
}

pub const PROFILE_LEGACY: BogusProfile = BogusProfile {
    page_id: 6241,
    aid: 6383,
    sdk_minor: 14,
    flags: 0x21,
    host_40: 0,
    host_41: 0,
    host_42: 0,
    browser_info: BROWSER_INFO,
    sdk_version: SDK_FIX,
};

pub const PROFILE_MAIN_SITE: BogusProfile = BogusProfile {
    page_id: 11881,
    aid: 6383,
    sdk_minor: 8,
    flags: 1,
    host_40: 132,
    host_41: 1,
    host_42: 1,
    browser_info: MAIN_BROWSER_INFO,
    sdk_version: SDK_FIX,
};

pub const PROFILE_MAIN_SITE_V20: BogusProfile = BogusProfile {
    sdk_version: SDK_V20,
    ..PROFILE_MAIN_SITE
};

/// live.douyin.com XHR profile: page_id 7571, the host defaults for the
/// environment bytes and the newer SDK minor version.
pub const PROFILE_LIVE: BogusProfile = BogusProfile {
    page_id: 7571,
    aid: 6383,
    sdk_minor: 12,
    flags: 1,
    host_40: 0,
    host_41: 0,
    host_42: 0,
    browser_info: MAIN_BROWSER_INFO,
    sdk_version: SDK_FIX,
};

/// Current login.douyin.com passport SDK profile. The page id and the UA
/// minor version differ from the main-site XHR profile.
pub const PROFILE_LOGIN: BogusProfile = BogusProfile {
    page_id: 6241,
    aid: 6383,
    sdk_minor: 14,
    flags: 1,
    host_40: 0,
    host_41: 0,
    host_42: 0,
    browser_info: MAIN_BROWSER_INFO,
    sdk_version: SDK_FIX,
};

fn fields(query: &str, body: &str, user_agent: &str, now_ms: u64, profile: BogusProfile) -> [u8; 86] {
    let mut f = [0u8; 86];
    f[24] = 41;
    f[26] = ((now_ms.saturating_sub(FORTNIGHT_EPOCH_MS)) / FORTNIGHT_MS) as u8;
    f[27] = 6;
    f[28] = 3;
    f[35] = 1;
    f[38] = profile.flags;
    f[40] = profile.host_40;
    f[41] = profile.host_41;
    f[42] = profile.host_42;
    f[66] = 3;

    let info_len = utf16_bytes(profile.browser_info).len();
    let tail = tail_bytes(now_ms);
    let tail_len = utf16_bytes(&tail).len();
    f[79] = info_len as u8;
    f[80] = (info_len >> 8) as u8;
    f[84] = tail_len as u8;
    f[85] = (tail_len >> 8) as u8;

    for (i, b) in little_bytes(now_ms, 6).into_iter().enumerate() {
        f[29 + i] = b;
    }
    for (i, b) in little_bytes(profile.sdk_minor as u64, 4).into_iter().enumerate() {
        f[44 + i] = b;
    }
    for (i, b) in little_bytes(now_ms.saturating_sub(1), 6).into_iter().enumerate() {
        f[60 + i] = b;
    }
    for (i, b) in little_bytes(profile.page_id as u64, 4).into_iter().enumerate() {
        f[67 + i] = b;
    }
    for (i, b) in little_bytes(profile.aid as u64, 4).into_iter().enumerate() {
        f[71 + i] = b;
    }

    let chains: [([usize; 3], [usize; 2], (usize, u8, u8), [u8; 32]); 3] = [
        ([48, 49, 51], [9, 18], CANARIES[0], digest_with_salt(query)),
        ([52, 53, 55], [10, 19], CANARIES[1], digest_with_salt(body)),
        (
            [56, 57, 59],
            [11, 21],
            CANARIES[2],
            user_agent_digest(user_agent, profile.sdk_minor),
        ),
    ];
    for (slots, picks, canary, digest) in chains {
        f[slots[0]] = digest[picks[0]];
        f[slots[1]] = digest[picks[1]];
        f[slots[2]] = canary_hash(&digest, canary.0, canary.1, canary.2);
    }
    f
}

fn noisy_frame(body: &[u8], noise: &mut dyn FnMut() -> f64) -> Vec<u8> {
    let mut out = Vec::with_capacity(body.len() / 3 * 4 + 2);
    for group in body.chunks(3) {
        if group.len() < 3 {
            out.push(group[0]);
            if group.len() > 1 && group[1] != 0 {
                out.push(group[1]);
            }
            continue;
        }
        let roll = ((noise() * 1000.0) as u32 & 255) as u8;
        for i in 0..3 {
            out.push((roll & NOISE_MASKS[i]) | (group[i] & DATA_MASKS[i]));
        }
        out.push(
            (group[0] & NOISE_MASKS[0])
                | (group[1] & NOISE_MASKS[1])
                | (group[2] & NOISE_MASKS[2]),
        );
    }
    out
}

fn sign_with_noise(
    query: &str,
    body: &str,
    user_agent: &str,
    now_ms: u64,
    profile: BogusProfile,
    noise: &mut dyn FnMut() -> f64,
) -> String {
    let now_ms = now_ms.max(FORTNIGHT_EPOCH_MS);
    let f = fields(query, body, user_agent, now_ms, profile);
    let mut version = [0u8; 8];
    version[..4].copy_from_slice(&masked_pair(
        [profile.sdk_version[0], profile.sdk_version[1]],
        noise,
        None,
        None,
    ));
    let probe = probe_byte(noise);
    let tripwire = tripwire_byte(noise);
    version[4..].copy_from_slice(&masked_pair(
        [profile.sdk_version[2], profile.sdk_version[3]],
        noise,
        Some(probe),
        Some(tripwire),
    ));

    let selected: Vec<u8> = FIELD_ORDER.iter().map(|i| f[*i]).collect();
    let mut checksum = version.iter().fold(0u8, |acc, b| acc ^ b);
    for b in &selected {
        checksum ^= b;
    }
    let mut raw = selected;
    raw.extend_from_slice(&utf16_bytes(profile.browser_info));
    raw.extend_from_slice(&utf16_bytes(&tail_bytes(now_ms)));
    raw.push(checksum);

    let high = ua_bucket(user_agent, noise);
    let header = masked_pair(HEADER_TAG, noise, None, Some(high));
    let frame = noisy_frame(&raw, noise);
    let mut plain = version.to_vec();
    plain.extend_from_slice(&frame);
    let sealed = rc4_payload(&[PAYLOAD_KEY], &plain);
    let mut out = header.to_vec();
    out.extend_from_slice(&sealed);
    custom_base64(&out, S4)
}

/// Generate `a_bogus` for the legacy `login.douyin.com` page profile.
pub fn a_bogus(query: &str, body: &str, user_agent: &str) -> String {
    let mut noise = Noise::from_clock();
    sign_with_noise(
        query,
        body,
        user_agent,
        clock_ms(),
        PROFILE_LEGACY,
        &mut || noise.level(),
    )
}

/// Generate `a_bogus` for login.douyin.com passport requests.
pub fn a_bogus_login(query: &str, body: &str, user_agent: &str) -> String {
    let mut noise = Noise::from_clock();
    sign_with_noise(
        query,
        body,
        user_agent,
        clock_ms(),
        PROFILE_LOGIN,
        &mut || noise.level(),
    )
}

/// Generate `a_bogus` for live.douyin.com webcast requests.
pub fn a_bogus_live(query: &str, body: &str, user_agent: &str) -> String {
    let mut noise = Noise::from_clock();
    sign_with_noise(
        query,
        body,
        user_agent,
        clock_ms(),
        PROFILE_LIVE,
        &mut || noise.level(),
    )
}

/// Generate `a_bogus` for www.douyin.com API requests.
pub fn a_bogus_main(query: &str, body: &str, user_agent: &str) -> String {
    let mut noise = Noise::from_clock();
    sign_with_noise(
        query,
        body,
        user_agent,
        clock_ms(),
        PROFILE_MAIN_SITE,
        &mut || noise.level(),
    )
}

/// Same main-site profile with the version block the stricter reply endpoint
/// expects.
pub fn a_bogus_main_v20(query: &str, body: &str, user_agent: &str) -> String {
    let mut noise = Noise::from_clock();
    sign_with_noise(
        query,
        body,
        user_agent,
        clock_ms(),
        PROFILE_MAIN_SITE_V20,
        &mut || noise.level(),
    )
}

/// Canonicalize a raw query using URLSearchParams-style encoding.
pub fn canonical_query(query: &str) -> Result<String, String> {
    let pairs = query
        .split('&')
        .filter(|part| !part.is_empty())
        .map(|part| {
            let (name, value) = part.split_once('=').unwrap_or((part, ""));
            let decode = |s: &str| -> Result<String, String> {
                percent_decode_str(s)
                    .decode_utf8()
                    .map(|v| v.into_owned())
                    .map_err(|_| "query is not UTF-8".to_string())
            };
            Ok((decode(name)?, decode(value)?))
        })
        .collect::<Result<Vec<_>, String>>()?;
    Ok(encode_pairs(&pairs))
}

fn encode_pairs(pairs: &[(String, String)]) -> String {
    pairs
        .iter()
        .map(|(name, value)| {
            format!(
                "{}={}",
                url::form_urlencoded::byte_serialize(name.as_bytes()).collect::<String>(),
                url::form_urlencoded::byte_serialize(value.as_bytes()).collect::<String>(),
            )
        })
        .collect::<Vec<_>>()
        .join("&")
}

/// Append the visitor timestamp and x-secsdk-web-signature to a query.
pub fn web_signature(query: &str, uifid: &str, timestamp_secs: u64) -> Result<String, String> {
    if uifid.is_empty() {
        return Err("missing uifid".to_string());
    }
    let mut pairs = query
        .split('&')
        .filter(|part| !part.is_empty())
        .map(|part| {
            let (name, value) = part.split_once('=').unwrap_or((part, ""));
            let decode = |s: &str| -> Result<String, String> {
                percent_decode_str(s)
                    .decode_utf8()
                    .map(|v| v.into_owned())
                    .map_err(|_| "query is not UTF-8".to_string())
            };
            Ok((decode(name)?, decode(value)?))
        })
        .collect::<Result<Vec<_>, String>>()?;
    if pairs
        .iter()
        .any(|(name, value)| name == "timestamp" || (name == "uifid" && value != uifid))
    {
        return Err("query conflicts with web signature fields".to_string());
    }
    if !pairs.iter().any(|(name, _)| name == "uifid") {
        pairs.push(("uifid".to_string(), uifid.to_string()));
    }
    pairs.push(("timestamp".to_string(), timestamp_secs.to_string()));
    let covered = encode_pairs(&pairs);
    let digest = md5_hex(format!("{uifid}_{timestamp_secs}_{WEB_SIGN_SALT}_{covered}"));
    Ok(format!(
        "{covered}&x-secsdk-web-signature={digest:x}"
    ))
}

/// A 107-character browser-style msToken.
pub fn ms_token(length: usize) -> String {
    let alphabet = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
    let mut rng = Noise::from_clock();
    rng.bytes(length)
        .into_iter()
        .map(|b| alphabet[b as usize % alphabet.len()] as char)
        .collect()
}

/// A browser-style `s_v_web_id`/verifyFp for the given millisecond time.
pub fn verify_fp(timestamp_ms: u64) -> String {
    let alphabet = b"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";
    let mut rng = Noise::from_clock();
    let raw = rng.bytes(36);
    let mut chars = [0u8; 36];
    for (i, slot) in chars.iter_mut().enumerate() {
        let c = match i {
            8 | 13 | 18 | 23 => b'_',
            14 => b'4',
            19 => alphabet[(raw[i] as usize & 3) | 8],
            _ => alphabet[raw[i] as usize % alphabet.len()],
        };
        *slot = c;
    }
    format!(
        "verify_{}_{}",
        base36(timestamp_ms),
        String::from_utf8_lossy(&chars)
    )
}

fn base36(mut value: u64) -> String {
    const DIGITS: &[u8] = b"0123456789abcdefghijklmnopqrstuvwxyz";
    if value == 0 {
        return "0".to_string();
    }
    let mut out = Vec::new();
    while value > 0 {
        out.push(DIGITS[(value % 36) as usize] as char);
        value /= 36;
    }
    out.reverse();
    out.into_iter().collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    const UA: &str = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/153.0.0.0 Safari/537.36";
    const QUERY: &str = "filter=127%2C127%2C127%2C127&page_count=10&page_index=0&query_type=0&query_word=%E5%8D%81%E6%97%A5%E7%BB%88%E7%84%89";

    fn fixed_noise() -> impl FnMut() -> f64 {
        let mut index = 0u64;
        move || {
            let value = ((index * 37) % 97) as f64 / 97.0;
            index += 1;
            value
        }
    }

    #[test]
    fn a_bogus_matches_protocol_vector() {
        let mut noise = fixed_noise();
        let signature = sign_with_noise(
            QUERY,
            "",
            UA,
            1_789_000_000_123,
            PROFILE_LEGACY,
            &mut noise,
        );
        assert_eq!(
            signature,
            "QJ4fhHyEm2WnCdFtmOJUeHdlq06/NBuyYzTxbN9PCxTELwFTJ8Nr/Oc6rowLsPxRRYBTh917sxUlbDVcp4UhpCnkKmkDuxkRCt5A9hmohqqgGes/LND0e0gFKwseUQJNeA91EIhRXsMN2jnR9r5MlpMay5FH5REgSNBCpMSy7EW6DSukkn3kOCkkiLNzUUIb"
        );
        assert_eq!(signature.len(), 192);
    }

    #[test]
    fn web_signature_matches_protocol_vector() {
        let signed = web_signature(
            "aid=6383&uifid=test_uifid&a_bogus=sig%2Bwith%2Fchars",
            "test_uifid",
            1_788_848_901,
        )
        .unwrap();
        assert_eq!(
            signed,
            "aid=6383&uifid=test_uifid&a_bogus=sig%2Bwith%2Fchars&timestamp=1788848901&x-secsdk-web-signature=06ce4e840d33306b0a4367ca0c7e718d"
        );
    }

    #[test]
    fn browser_tokens_have_expected_shape() {
        assert_eq!(ms_token(107).len(), 107);
        let fp = verify_fp(1_700_000_000_000);
        assert!(fp.starts_with("verify_loyw3v28_"));
        assert_eq!(fp.len(), 52);
    }
}
