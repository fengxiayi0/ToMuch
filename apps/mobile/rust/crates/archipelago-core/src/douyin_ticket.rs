//! TicketGuard, dtrait and P-256 helpers shared by Douyin login and writes.
//!
//! These are pure protocol primitives: a client key pair, the server's ECDH
//! certificate, the dtrait header and the per-request TicketGuard header.

use aes::cipher::{block_padding::Pkcs7, BlockEncryptMut, KeyIvInit};
use base64::{engine::general_purpose::STANDARD, Engine as _};
use p256::elliptic_curve::sec1::ToEncodedPoint;
use p256::pkcs8::DecodePublicKey as _;
use p256::{PublicKey, SecretKey};
use percent_encoding::{utf8_percent_encode, NON_ALPHANUMERIC};
use ring::hmac;
use ring::rand::{SecureRandom, SystemRandom};
use rsa::pkcs1::DecodeRsaPublicKey;
use rsa::{Pkcs1v15Encrypt, RsaPublicKey};
use serde::{Deserialize, Serialize};
use std::time::{SystemTime, UNIX_EPOCH};

pub const DTRAIT_PK1_VERSION: &str = "d0";
pub const DTRAIT_SDK_VERSION: &str = "1.0.0.16";
pub const DTRAIT_BLOB: &str = include_str!("douyin_dtrait_blob.txt");
const DTRAIT_PK1_PEM: &str = include_str!("douyin_dtrait_pk1.pem");
const CLIENT_WEB_DOMAIN_COOKIE: &str = "bd_ticket_guard_client_web_domain";
const CLIENT_DATA_COOKIE: &str = "bd_ticket_guard_client_data";

fn now_seconds() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

#[derive(Clone, Serialize, Deserialize)]
pub struct DouyinKey {
    /// 32-byte P-256 scalar, lowercase hex.
    pub scalar_hex: String,
}

impl DouyinKey {
    pub fn generate() -> Result<Self, String> {
        let rng = SystemRandom::new();
        let mut bytes = [0u8; 32];
        for _ in 0..16 {
            rng.fill(&mut bytes)
                .map_err(|_| "system random unavailable".to_string())?;
            if SecretKey::from_slice(&bytes).is_ok() {
                return Ok(Self {
                    scalar_hex: hex::encode(bytes),
                });
            }
        }
        Err("could not generate a P-256 key".to_string())
    }

    pub fn from_hex(value: &str) -> Result<Self, String> {
        let bytes = hex::decode(value).map_err(|_| "invalid P-256 key hex".to_string())?;
        if bytes.len() != 32 {
            return Err("P-256 key must be 32 bytes".to_string());
        }
        SecretKey::from_slice(&bytes).map_err(|_| "invalid P-256 key".to_string())?;
        Ok(Self {
            scalar_hex: hex::encode(bytes),
        })
    }

    pub fn secret(&self) -> Result<SecretKey, String> {
        let bytes = hex::decode(&self.scalar_hex).map_err(|_| "invalid P-256 key hex".to_string())?;
        SecretKey::from_slice(&bytes).map_err(|_| "invalid P-256 key".to_string())
    }

    pub fn public_b64(&self) -> Result<String, String> {
        let secret = self.secret()?;
        let point = secret.public_key().to_encoded_point(false);
        Ok(STANDARD.encode(point.as_bytes()))
    }

    /// Value of the `bd_ticket_guard_client_data` cookie.
    pub fn client_data_cookie(&self) -> Result<String, String> {
        #[derive(Serialize)]
        struct ClientData<'a> {
            #[serde(rename = "bd-ticket-guard-version")]
            version: u8,
            #[serde(rename = "bd-ticket-guard-iteration-version")]
            iteration: u8,
            #[serde(rename = "bd-ticket-guard-ree-public-key")]
            public_key: &'a str,
            #[serde(rename = "bd-ticket-guard-web-version")]
            web_version: u8,
        }
        let public = self.public_b64()?;
        let raw = serde_json::to_vec(&ClientData {
            version: 2,
            iteration: 1,
            public_key: &public,
            web_version: 2,
        })
        .map_err(|e| e.to_string())?;
        let encoded = STANDARD.encode(raw);
        Ok(utf8_percent_encode(&encoded, NON_ALPHANUMERIC).to_string())
    }

    pub fn client_data_v2_cookie(
        &self,
        sec_ts: &str,
        server_cert: &str,
        ts_sign: &str,
    ) -> Result<String, String> {
        let ecdh = derive_hmac_key(&self.secret()?, server_cert)?;
        let message = format!("sec_ts={sec_ts}");
        let req_sign = STANDARD.encode(hmac::sign(&ecdh, message.as_bytes()).as_ref());
        let public = self.public_b64()?;
        #[derive(Serialize)]
        struct ClientDataV2<'a> {
            ree_public_key: &'a str,
            #[serde(skip_serializing_if = "Option::is_none")]
            ts_sign: Option<&'a str>,
            req_content: &'a str,
            req_sign: &'a str,
            sec_ts: &'a str,
        }
        let raw = serde_json::to_vec(&ClientDataV2 {
            ree_public_key: &public,
            ts_sign: (!ts_sign.is_empty()).then_some(ts_sign),
            req_content: "sec_ts",
            req_sign: &req_sign,
            sec_ts,
        })
        .map_err(|e| e.to_string())?;
        let encoded = STANDARD.encode(raw);
        Ok(utf8_percent_encode(&encoded, NON_ALPHANUMERIC).to_string())
    }
}

pub fn maybe_add_client_cookies(
    cookies: &mut Vec<(String, String)>,
    key: &DouyinKey,
) -> Result<(), String> {
    let client_data = key.client_data_cookie()?;
    set_cookie(cookies, CLIENT_DATA_COOKIE, &client_data);
    set_cookie(cookies, CLIENT_WEB_DOMAIN_COOKIE, "2");
    Ok(())
}

pub fn set_cookie(cookies: &mut Vec<(String, String)>, name: &str, value: &str) {
    if let Some(item) = cookies.iter_mut().find(|(k, _)| k == name) {
        item.1 = value.to_string();
    } else {
        cookies.push((name.to_string(), value.to_string()));
    }
}

fn unquote(value: &str) -> String {
    percent_encoding::percent_decode_str(value)
        .decode_utf8_lossy()
        .into_owned()
}

pub fn parse_ticket_guard_server_data(raw: &str) -> Option<TicketGuardServerData> {
    let value = unquote(raw.trim());
    if value.is_empty() {
        return None;
    }
    let padded = match value.len() % 4 {
        0 => value,
        2 => format!("{value}=="),
        3 => format!("{value}="),
        _ => value,
    };
    let bytes = STANDARD
        .decode(padded.as_bytes())
        .or_else(|_| base64::engine::general_purpose::URL_SAFE.decode(padded.as_bytes()))
        .ok()?;
    let value: serde_json::Value = serde_json::from_slice(&bytes).ok()?;
    let ticket = value.get("ticket")?.as_str()?.to_string();
    if ticket.is_empty() {
        return None;
    }
    Some(TicketGuardServerData {
        ticket,
        ts_sign: value
            .get("ts_sign")
            .and_then(|v| v.as_str())
            .unwrap_or_default()
            .to_string(),
        client_cert: value
            .get("client_cert")
            .and_then(|v| v.as_str())
            .unwrap_or_default()
            .to_string(),
        create_time: value.get("create_time").and_then(|v| v.as_i64()),
        log_id: value
            .get("log_id")
            .and_then(|v| v.as_str())
            .unwrap_or_default()
            .to_string(),
    })
}

#[derive(Clone, Serialize, Deserialize, Default)]
pub struct TicketGuardServerData {
    pub ticket: String,
    pub ts_sign: String,
    pub client_cert: String,
    #[serde(default)]
    pub create_time: Option<i64>,
    #[serde(default)]
    pub log_id: String,
}

pub fn ticket_guard_version(ts_sign: &str) -> u8 {
    if ts_sign.starts_with("ts.1") {
        1
    } else {
        2
    }
}

pub fn parse_server_public_key(cert: &str) -> Result<PublicKey, String> {
    let cert = cert.trim();
    if cert.len() > 16384 {
        return Err("server certificate is too long".to_string());
    }
    if let Some(point) = cert.strip_prefix("pub.") {
        let raw = STANDARD
            .decode(point.trim())
            .map_err(|_| "invalid server public key base64".to_string())?;
        return PublicKey::from_sec1_bytes(&raw)
            .map_err(|_| "invalid server P-256 public key".to_string());
    }
    if let Ok(public) = PublicKey::from_public_key_pem(cert) {
        return Ok(public);
    }
    // Login-origin certificates may arrive as an X.509 PEM. Locate the unique
    // P-256 SubjectPublicKeyInfo prefix and take its uncompressed point.
    let body: String = cert
        .lines()
        .filter(|line| !line.starts_with("-----"))
        .collect();
    let der = STANDARD
        .decode(body.as_bytes())
        .map_err(|_| "invalid server certificate base64".to_string())?;
    const PREFIX: &[u8] = &[
        0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01, 0x06,
        0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00, 0x04,
    ];
    let positions: Vec<_> = der
        .windows(PREFIX.len())
        .enumerate()
        .filter_map(|(index, window)| (window == PREFIX).then_some(index))
        .collect();
    if positions.len() != 1 {
        return Err("no unique P-256 public key in server certificate".to_string());
    }
    let start = positions[0] + PREFIX.len() - 1;
    let raw = der
        .get(start..start + 65)
        .ok_or_else(|| "server certificate is truncated".to_string())?;
    PublicKey::from_sec1_bytes(raw).map_err(|_| "invalid server P-256 public key".to_string())
}

pub fn derive_hmac_key(secret: &SecretKey, server_cert: &str) -> Result<hmac::Key, String> {
    let public = parse_server_public_key(server_cert)?;
    let shared = p256::ecdh::diffie_hellman(secret.to_nonzero_scalar(), public.as_affine());
    let salt = hmac::Key::new(hmac::HMAC_SHA256, &[0u8; 32]);
    let extract = hmac::sign(&salt, shared.raw_secret_bytes().as_slice());
    let prk = hmac::Key::new(hmac::HMAC_SHA256, extract.as_ref());
    let expand = hmac::sign(&prk, &[1u8]);
    Ok(hmac::Key::new(hmac::HMAC_SHA256, expand.as_ref()))
}

pub fn sign_ticket_request(
    key: &DouyinKey,
    ticket: &str,
    ts_sign: &str,
    server_cert: &str,
    path: &str,
    timestamp: u64,
    t_trust: bool,
) -> Result<(String, String), String> {
    let ecdh = derive_hmac_key(&key.secret()?, server_cert)?;
    let message = format!("ticket={ticket}&path={path}&timestamp={timestamp}");
    let req_sign = STANDARD.encode(hmac::sign(&ecdh, message.as_bytes()).as_ref());
    let public = key.public_b64()?;
    #[derive(Serialize)]
    struct ClientData<'a> {
        ts_sign: &'a str,
        req_content: &'a str,
        req_sign: &'a str,
        timestamp: u64,
        #[serde(skip_serializing_if = "Option::is_none")]
        t_trust: Option<u8>,
    }
    let raw = serde_json::to_vec(&ClientData {
        ts_sign,
        req_content: "ticket,path,timestamp",
        req_sign: &req_sign,
        timestamp,
        t_trust: t_trust.then_some(1),
    })
    .map_err(|e| e.to_string())?;
    Ok((STANDARD.encode(raw), public))
}

#[derive(Clone)]
pub struct DtraitMaterial {
    blob: String,
    key: [u8; 16],
    encrypted_key: String,
    key_version: String,
    sdk_version: String,
}

impl DtraitMaterial {
    pub fn new() -> Result<Self, String> {
        let public = RsaPublicKey::from_pkcs1_pem(DTRAIT_PK1_PEM)
            .or_else(|_| RsaPublicKey::from_public_key_pem(DTRAIT_PK1_PEM))
            .map_err(|_| "invalid dtrait RSA public key".to_string())?;
        let rng = SystemRandom::new();
        let mut key = [0u8; 16];
        rng.fill(&mut key)
            .map_err(|_| "system random unavailable".to_string())?;
        let key_hex = hex::encode(key);
        let encrypted = public
            .encrypt(
                &mut rsa::rand_core::OsRng,
                Pkcs1v15Encrypt,
                key_hex.as_bytes(),
            )
            .map_err(|_| "could not wrap dtrait key".to_string())?;
        Ok(Self {
            blob: DTRAIT_BLOB.trim().to_string(),
            key,
            encrypted_key: STANDARD.encode(encrypted),
            key_version: DTRAIT_PK1_VERSION.to_string(),
            sdk_version: DTRAIT_SDK_VERSION.to_string(),
        })
    }

    pub fn header(&self, path: &str, timestamp: u64) -> Result<String, String> {
        #[derive(Serialize)]
        struct Payload<'a> {
            dtrait: &'a str,
            timestamp: u64,
            #[serde(rename = "sdkVersion")]
            sdk_version: &'a str,
            path: &'a str,
        }
        let plaintext = serde_json::to_vec(&Payload {
            dtrait: &self.blob,
            timestamp,
            sdk_version: &self.sdk_version,
            path,
        })
        .map_err(|e| e.to_string())?;
        let rng = SystemRandom::new();
        let mut iv = [0u8; 16];
        rng.fill(&mut iv)
            .map_err(|_| "system random unavailable".to_string())?;
        let ciphertext = cbc::Encryptor::<aes::Aes128>::new((&self.key).into(), (&iv).into())
            .encrypt_padded_vec_mut::<Pkcs7>(&plaintext);
        let mut data = iv.to_vec();
        data.extend_from_slice(&ciphertext);
        Ok(format!(
            "{}_{}_{}",
            self.key_version,
            self.encrypted_key,
            STANDARD.encode(data)
        ))
    }
}

pub fn current_timestamp() -> u64 {
    now_seconds()
}
