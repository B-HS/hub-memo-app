use std::{env, thread::sleep, time::Duration};

use reqwest::{
    Method, StatusCode,
    blocking::{Client, RequestBuilder, Response, multipart::Form},
    header::RETRY_AFTER,
    redirect::Policy,
};
use serde_json::{Map, Value, json};
use url::Url;
use uuid::Uuid;

use crate::{
    failure::{Exit, Failure, Result},
    token::{self, Origin},
};

const ADDRESS_VARIABLE: &str = "MEMO_API";
const DEFAULT_ADDRESS: &str = "https://api.gumyo.net";
const CONNECT_TIMEOUT: Duration = Duration::from_secs(10);
const TIMEOUT: Duration = Duration::from_secs(60);
/// How long an AI may take for an answer, and a file for its way.
const LONG_TIMEOUT: Duration = Duration::from_secs(600);
/// The pauses after which something is tried again that did not get through.
const PAUSES: [Duration; 2] = [Duration::from_millis(500), Duration::from_secs(2)];
/// Nobody waits longer than this for the hub to have time again.
const LONGEST_PAUSE: Duration = Duration::from_secs(10);

pub struct Hub {
    client: Client,
    address: Url,
    token: String,
    pub origin: Origin,
    /// Only shows what would change.
    is_trial: bool,
    /// The name of the request, if the user has given it one.
    pub request_id: Option<Uuid>,
}

/// Something that is about to change.
pub struct Change {
    method: Method,
    path: String,
    body: Value,
    /// What happens, for people.
    summary: String,
    /// How the text looks afterwards, line by line.
    diff: Option<String>,
}

/// What has become of a change.
pub enum Outcome {
    Done(Value),
    /// Nothing has happened, because the user only wanted to see this.
    Trial(Value, String),
}

impl Change {
    pub fn new(method: Method, path: impl Into<String>, body: Value, summary: impl Into<String>) -> Self {
        Self {
            method,
            path: path.into(),
            body,
            summary: summary.into(),
            diff: None,
        }
    }

    pub fn with_diff(mut self, diff: String) -> Self {
        self.diff = Some(diff);
        self
    }
}

/// The address of the hub, which only travels in the open to this very machine.
pub fn address() -> Result<Url> {
    let text = env::var(ADDRESS_VARIABLE).unwrap_or_else(|_| DEFAULT_ADDRESS.to_owned());
    let wrong = |reason: &str| Failure::usage(format!("{ADDRESS_VARIABLE} 의 주소가 맞지 않습니다: {reason}"));
    let url = Url::parse(&text).map_err(|error| wrong(&error.to_string()))?;
    match url.scheme() {
        "https" => Ok(url),
        "http" if is_here(&url) => Ok(url),
        _ => Err(wrong("https 여야 합니다. http 는 이 컴퓨터의 주소만 됩니다")),
    }
}

fn is_here(url: &Url) -> bool {
    match url.host() {
        Some(url::Host::Domain(name)) => name == "localhost",
        Some(url::Host::Ipv4(address)) => address.is_loopback(),
        Some(url::Host::Ipv6(address)) => address.is_loopback(),
        None => false,
    }
}

pub fn client() -> Result<Client> {
    Client::builder()
        .user_agent(concat!("memo-cli/", env!("CARGO_PKG_VERSION")))
        .connect_timeout(CONNECT_TIMEOUT)
        .timeout(TIMEOUT)
        .redirect(Policy::none())
        .build()
        .map_err(|error| Failure::new(Exit::Broken, "NO_CLIENT", error.to_string()))
}

impl Hub {
    pub fn connect(is_trial: bool, request_id: Option<Uuid>) -> Result<Self> {
        let address = address()?;
        let (token, origin) = token::find(&address)?;
        Self::with_token(address, token, origin, is_trial, request_id)
    }

    pub fn with_token(address: Url, token: String, origin: Origin, is_trial: bool, request_id: Option<Uuid>) -> Result<Self> {
        Ok(Self {
            client: client()?,
            address,
            token,
            origin,
            is_trial,
            request_id,
        })
    }

    pub fn address(&self) -> &str {
        self.address.as_str().trim_end_matches('/')
    }

    /// Reads something about memos.
    pub fn get(&self, path: &str, query: &[(&str, String)]) -> Result<Value> {
        self.send(&Method::GET, &format!("/api/memo{path}"), query, None)
    }

    /// Asks something that needs more words than fit into an address. Nothing changes.
    pub fn ask(&self, path: &str, body: &Value) -> Result<Value> {
        self.send(&Method::POST, &format!("/api/memo{path}"), &[], Some(body))
    }

    /// Reads something that belongs to another part of the hub.
    pub fn get_elsewhere(&self, path: &str) -> Result<Value> {
        self.send(&Method::GET, path, &[], None)
    }

    /// Lets an AI of the user answer. This costs them something, so it is never sent twice.
    pub fn complete(&self, body: &Value) -> Result<Value> {
        let request = self.request(&Method::POST, "/api/ai/completions").json(body).timeout(LONG_TIMEOUT);
        read(request.send().map_err(|error| unreachable(&error))?)
    }

    /// Changes something, unless the user only wants to see what would happen.
    pub fn change(&self, change: Change) -> Result<Outcome> {
        let Change {
            method,
            path,
            body,
            summary,
            diff,
        } = change;
        let path = format!("/api/memo{path}");
        if self.is_trial {
            let mut text = format!("바꾸지 않았습니다. 할 일: {summary}\n{method} {path}");
            let mut answer =
                json!({ "isTrial": true, "summary": summary, "request": { "method": method.as_str(), "path": path, "body": body } });
            if let Some(diff) = diff {
                text = format!(
                    "{text}\n\n{}",
                    if diff.is_empty() {
                        "글은 그대로입니다"
                    } else {
                        diff.trim_end()
                    }
                );
                answer["diff"] = json!(diff);
            }
            return Ok(Outcome::Trial(answer, text));
        }
        let id = body["id"].as_str().map(str::to_owned);
        self.send(&method, &path, &[], Some(&body))
            .map(Outcome::Done)
            .map_err(|failure| match id {
                Some(id) if failure.exit == Exit::Unreachable => failure.next(format!(
                    "되었는지 알 수 없습니다. 같은 명령에 `--id {id}` 를 더해 다시 하면 두 번 하지 않습니다"
                )),
                _ => failure,
            })
    }

    /// The name that a request goes by, so that it only counts once.
    pub fn new_id(&self) -> String {
        self.request_id.unwrap_or_else(Uuid::new_v4).to_string()
    }

    /// Sends a file to where the hub wants it. The ticket is enough for that, so the token stays here.
    pub fn upload(&self, address: &str, form: Form) -> Result<()> {
        let url = Url::parse(address).map_err(|error| Failure::new(Exit::Broken, "UPLOAD_ADDRESS", error.to_string()))?;
        if url.scheme() != "https" && !is_here(&url) {
            return Err(Failure::new(Exit::Broken, "UPLOAD_ADDRESS", "올릴 주소가 https 가 아닙니다"));
        }
        let response = self.client.post(url).multipart(form).timeout(LONG_TIMEOUT).send();
        let response = response.map_err(|error| unreachable(&error))?;
        let status = response.status();
        if status.is_success() {
            return Ok(());
        }
        Err(Failure::refused(status.as_u16(), &response.json().unwrap_or_default()))
    }

    fn request(&self, method: &Method, path: &str) -> RequestBuilder {
        let address = format!("{}{path}", self.address());
        self.client.request(method.clone(), address).bearer_auth(&self.token)
    }

    /// Everything that comes through here does the same however often it is sent.
    fn send(&self, method: &Method, path: &str, query: &[(&str, String)], body: Option<&Value>) -> Result<Value> {
        let mut pauses = PAUSES.into_iter();
        loop {
            let mut request = self.request(method, path).query(query);
            if let Some(body) = body {
                request = request.json(body);
            }
            let (failure, pause) = match request.send() {
                Ok(response) if is_worth_waiting(response.status()) => {
                    let asked = response
                        .headers()
                        .get(RETRY_AFTER)
                        .and_then(|value| value.to_str().ok()?.parse().ok());
                    (read(response).err(), asked.map(Duration::from_secs))
                }
                Ok(response) => return read(response),
                Err(error) => (Some(unreachable(&error)), None),
            };
            let failure = failure.unwrap_or_else(|| Failure::new(Exit::Unreachable, "UNREACHABLE", "hub 가 답하지 않습니다"));
            match (pauses.next(), pause) {
                (Some(_), Some(asked)) if asked <= LONGEST_PAUSE => sleep(asked),
                (Some(usual), None) => sleep(usual),
                _ => return Err(failure),
            }
        }
    }
}

fn is_worth_waiting(status: StatusCode) -> bool {
    matches!(
        status,
        StatusCode::TOO_MANY_REQUESTS | StatusCode::BAD_GATEWAY | StatusCode::SERVICE_UNAVAILABLE | StatusCode::GATEWAY_TIMEOUT
    )
}

fn read(response: Response) -> Result<Value> {
    let status = response.status();
    let mut body: Value = response.json().unwrap_or_default();
    if status.is_success() && body["success"] == true {
        return Ok(body.as_object_mut().and_then(|body| body.remove("data")).unwrap_or_default());
    }
    if status.is_success() || status.is_redirection() {
        return Err(
            Failure::new(Exit::Broken, "NOT_THE_HUB", "hub 의 답이 아닙니다").next(format!("{ADDRESS_VARIABLE} 의 주소를 확인하세요"))
        );
    }
    let failure = Failure::refused(status.as_u16(), &body);
    let is_silent = matches!(status.as_u16(), 502..=504) && failure.code.starts_with("HTTP_");
    Err(if is_silent {
        Failure {
            exit: Exit::Unreachable,
            ..failure
        }
    } else {
        failure
    })
}

fn unreachable(error: &reqwest::Error) -> Failure {
    let reason = if error.is_timeout() {
        "제때 답하지 않습니다"
    } else if error.is_connect() {
        "연결되지 않습니다"
    } else {
        "연결이 끊겼습니다"
    };
    Failure::new(Exit::Unreachable, "UNREACHABLE", format!("hub 에 {reason}"))
}

/// Leaves out what was not given, because the hub takes `null` for an answer.
pub fn given(fields: impl IntoIterator<Item = (&'static str, Option<Value>)>) -> Value {
    let fields = fields.into_iter().filter_map(|(name, value)| Some((name.to_owned(), value?)));
    Value::Object(fields.collect::<Map<_, _>>())
}
