use std::fmt::{self, Display, Formatter};

use serde_json::{Value, json};

pub type Result<T> = std::result::Result<T, Failure>;

/// Why a command has ended, in the way that scripts tell apart by its number.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum Exit {
    /// The hub or this program is broken.
    Broken = 1,
    Usage = 2,
    Forbidden = 3,
    Missing = 4,
    /// Somebody else has changed it in the meantime.
    Changed = 5,
    Limited = 6,
    Unreachable = 7,
}

#[derive(Debug)]
pub struct Failure {
    pub exit: Exit,
    pub code: String,
    pub message: String,
    /// What helps.
    pub next: Option<String>,
}

impl Failure {
    pub fn new(exit: Exit, code: &str, message: impl Into<String>) -> Self {
        Self {
            exit,
            code: code.to_owned(),
            message: message.into(),
            next: None,
        }
    }

    pub fn usage(message: impl Into<String>) -> Self {
        Self::new(Exit::Usage, "USAGE", message)
    }

    pub fn missing(message: impl Into<String>) -> Self {
        Self::new(Exit::Missing, "NOT_FOUND", message)
    }

    pub fn next(mut self, next: impl Into<String>) -> Self {
        self.next = Some(next.into());
        self
    }

    /// Reads the answer of the hub to a request that it has refused.
    pub fn refused(status: u16, body: &Value) -> Self {
        let error = &body["error"];
        let text = |value: &Value| value.as_str().map(str::to_owned);
        let code = text(&error["code"])
            .or_else(|| text(&body["code"]))
            .unwrap_or_else(|| format!("HTTP_{status}"));
        let mut message = text(&error["message"])
            .or_else(|| text(error))
            .unwrap_or_else(|| format!("hub 가 {status} 로 답했습니다"));
        for field in error["fields"].as_array().into_iter().flatten() {
            let (path, reason) = (field["path"].as_str().unwrap_or("?"), field["reason"].as_str().unwrap_or("?"));
            message += " [";
            message += path;
            message += ": ";
            message += reason;
            message += "]";
        }
        let exit = match (status, code.as_str()) {
            (_, "MEMO_CONFLICT" | "MEMO_STALE_DOCUMENT" | "MEMO_DOCUMENT_BEHIND") => Exit::Changed,
            (_, "MEMO_PAGE_LOCKED" | "MEMO_PAGE_READ_ONLY" | "MEMO_SYSTEM_FOLDER") | (401 | 403, _) => Exit::Forbidden,
            (404, _) => Exit::Missing,
            (413 | 422 | 429, _) => Exit::Limited,
            (400..500, _) => Exit::Usage,
            _ => Exit::Broken,
        };
        let failure = Self::new(exit, &code, message);
        match advice(exit, &code) {
            Some(next) => failure.next(next),
            None => failure,
        }
    }

    pub fn describe(&self) -> Value {
        json!({
            "success": false,
            "error": { "code": self.code, "message": self.message, "next": self.next, "exit": self.exit as u8 },
        })
    }
}

impl Display for Failure {
    fn fmt(&self, formatter: &mut Formatter<'_>) -> fmt::Result {
        write!(formatter, "오류: {} ({})", self.message, self.code)?;
        match &self.next {
            Some(next) => write!(formatter, "\n다음: {next}"),
            None => Ok(()),
        }
    }
}

fn advice(exit: Exit, code: &str) -> Option<&'static str> {
    Some(match (exit, code) {
        (_, "API_TOKEN_INVALID" | "UNAUTHORIZED") => {
            "gumyo.net 의 설정에서 토큰을 새로 발급하고 `memo login` 이나 MEMO_TOKEN 으로 넣으세요"
        }
        (_, "API_TOKEN_PERMISSION_MISSING") => "이 권한이 있는 토큰이 필요합니다. 토큰의 권한은 바꿀 수 없으니 새로 발급하세요",
        (_, "API_TOKEN_NOT_ACCEPTED") => "토큰으로는 할 수 없는 일입니다. 메모 앱에서 하세요",
        (_, "MEMO_PAGE_LOCKED") => "잠긴 메모는 메모 앱에서만 열 수 있습니다",
        (_, "MEMO_PAGE_READ_ONLY") => "읽기 전용으로 둔 메모입니다. 메모 앱에서 풀 수 있습니다",
        (_, "MEMO_TEXT_AMBIGUOUS") => "찾을 글을 더 길게 적거나, 모두 바꾸려면 --all 을 더하세요",
        (_, "MEMO_TEXT_NOT_FOUND") => "`memo read` 로 지금의 글을 다시 읽으세요. 찾을 글은 마크다운에 있는 그대로여야 합니다",
        (Exit::Changed, _) => "`memo read` 로 다시 읽고 새 revision 으로 다시 하세요",
        (Exit::Missing, _) => "`memo search` 나 `memo list` 로 id 를 확인하세요",
        (Exit::Limited, "RATE_LIMIT_EXCEEDED") => "1분쯤 뒤에 다시 하세요",
        _ => return None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tells_apart_what_scripts_have_to_do() {
        let exit = |status, code: &str| Failure::refused(status, &json!({ "error": { "code": code, "message": "" } })).exit;
        assert_eq!(exit(409, "MEMO_CONFLICT"), Exit::Changed);
        assert_eq!(exit(409, "MEMO_TEXT_AMBIGUOUS"), Exit::Usage);
        assert_eq!(exit(409, "MEMO_PAGE_LOCKED"), Exit::Forbidden);
        assert_eq!(exit(401, "API_TOKEN_INVALID"), Exit::Forbidden);
        assert_eq!(exit(404, "MEMO_PAGE_NOT_FOUND"), Exit::Missing);
        assert_eq!(exit(422, "MEMO_LIMIT_REACHED"), Exit::Limited);
        assert_eq!(exit(500, "INTERNAL_ERROR"), Exit::Broken);
    }

    #[test]
    fn reads_every_kind_of_refusal() {
        let refused = Failure::refused(
            400,
            &json!({ "error": { "code": "VALIDATION_ERROR", "message": "틀림", "fields": [{ "path": "title", "reason": "too_long" }] } }),
        );
        assert_eq!(refused.message, "틀림 [title: too_long]");
        let upload = Failure::refused(401, &json!({ "success": false, "error": "Unauthorized" }));
        assert_eq!((upload.code.as_str(), upload.message.as_str()), ("HTTP_401", "Unauthorized"));
        assert_eq!(Failure::refused(502, &Value::Null).code, "HTTP_502");
    }
}
