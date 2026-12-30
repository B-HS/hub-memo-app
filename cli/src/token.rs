use std::env;

use keyring::{Entry, Error};
use url::Url;

use crate::failure::{Exit, Failure, Result};

const VARIABLE: &str = "MEMO_TOKEN";
const SERVICE: &str = "memo-cli";
const PREFIX: &str = "hub_";

/// Where a token was found.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Origin {
    Environment,
    Keychain,
}

impl Origin {
    pub fn name(self) -> &'static str {
        match self {
            Self::Environment => "environment",
            Self::Keychain => "keychain",
        }
    }
}

pub fn find(hub: &Url) -> Result<(String, Origin)> {
    if let Ok(token) = env::var(VARIABLE)
        && !token.trim().is_empty()
    {
        return Ok((check(&token)?, Origin::Environment));
    }
    match entry(hub).and_then(|entry| entry.get_password()) {
        Ok(token) => Ok((token, Origin::Keychain)),
        Err(Error::NoEntry | Error::NoDefaultStore) => Err(Failure::new(Exit::Forbidden, "NO_TOKEN", "토큰이 없습니다")
            .next("gumyo.net 의 설정에서 API 토큰을 발급해 MEMO_TOKEN 에 넣거나 `memo login` 으로 저장하세요")),
        Err(error) => Err(unusable(&error)),
    }
}

/// Keeps a token for this address of the hub alone.
pub fn keep(hub: &Url, token: &str) -> Result<()> {
    entry(hub)
        .and_then(|entry| entry.set_password(token))
        .map_err(|error| unusable(&error))
}

/// Returns whether there was one.
pub fn forget(hub: &Url) -> Result<bool> {
    match entry(hub).and_then(|entry| entry.delete_credential()) {
        Ok(()) => Ok(true),
        Err(Error::NoEntry) => Ok(false),
        Err(error) => Err(unusable(&error)),
    }
}

pub fn check(token: &str) -> Result<String> {
    let token = token.trim();
    if token.starts_with(PREFIX) && token.bytes().all(|byte| byte.is_ascii_graphic()) {
        return Ok(token.to_owned());
    }
    Err(Failure::new(
        Exit::Usage,
        "TOKEN_MALFORMED",
        format!("API 토큰은 {PREFIX} 로 시작하는 한 줄입니다"),
    ))
}

fn entry(hub: &Url) -> std::result::Result<Entry, Error> {
    Entry::new(SERVICE, hub.as_str())
}

fn unusable(error: &Error) -> Failure {
    Failure::new(
        Exit::Broken,
        "KEYCHAIN_UNAVAILABLE",
        format!("운영체제의 보관함을 쓸 수 없습니다: {error}"),
    )
    .next("보관함이 없는 곳에서는 MEMO_TOKEN 환경변수를 쓰세요")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn takes_only_what_can_be_a_token() {
        assert_eq!(check(" hub_abc\n").unwrap(), "hub_abc");
        for wrong in ["", "abc", "hub_a b", "hub_a\nhub_b"] {
            assert_eq!(check(wrong).unwrap_err().exit, Exit::Usage, "{wrong:?}");
        }
    }
}
