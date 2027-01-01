//! Runs the command against a server that answers like the hub, and looks at what it sends and how it ends.

use std::{
    collections::VecDeque,
    io::Write,
    net::SocketAddr,
    process::{Command, Output, Stdio},
    sync::{Arc, Mutex},
};

use axum::{
    Router,
    body::Bytes,
    extract::State,
    http::{HeaderMap, Method, StatusCode, Uri, header::AUTHORIZATION},
    response::{IntoResponse, Response},
};
use serde_json::{Value, json};
use tokio::{net::TcpListener, runtime::Runtime};

const TOKEN: &str = "hub_00000000000000000000000000000000000000000000000000000000000000aa";
const PAGE: &str = "6a1f0000-0000-4000-8000-000000000001";
const NAME: &str = "0d6b0000-0000-4000-8000-000000000002";

#[derive(Clone, Debug)]
struct Seen {
    method: Method,
    address: String,
    token: Option<String>,
    body: Bytes,
}

type Answers = Arc<Mutex<VecDeque<(u16, Value)>>>;

/// Gives its answers one after the other, whatever it is asked.
struct Hub {
    _runtime: Runtime,
    address: SocketAddr,
    answers: Answers,
    seen: Arc<Mutex<Vec<Seen>>>,
}

impl Seen {
    fn json(&self) -> Value {
        serde_json::from_slice(&self.body).unwrap_or_default()
    }

    fn line(&self) -> String {
        format!("{} {}", self.method, self.address)
    }
}

async fn answer(
    State((answers, seen)): State<(Answers, Arc<Mutex<Vec<Seen>>>)>,
    method: Method,
    uri: Uri,
    headers: HeaderMap,
    body: Bytes,
) -> Response {
    seen.lock().unwrap().push(Seen {
        method,
        address: uri.to_string(),
        token: headers.get(AUTHORIZATION).map(|value| value.to_str().unwrap().to_owned()),
        body,
    });
    let (status, body) = answers.lock().unwrap().pop_front().unwrap_or((500, json!({})));
    (StatusCode::from_u16(status).unwrap(), body.to_string()).into_response()
}

impl Hub {
    fn start(answers: impl IntoIterator<Item = (u16, Value)>) -> Self {
        let runtime = Runtime::new().unwrap();
        let answers = Arc::new(Mutex::new(answers.into_iter().collect::<VecDeque<_>>()));
        let seen = Arc::default();
        let router = Router::new().fallback(answer).with_state((Arc::clone(&answers), Arc::clone(&seen)));
        let listener = runtime.block_on(TcpListener::bind(("127.0.0.1", 0))).unwrap();
        let address = listener.local_addr().unwrap();
        runtime.spawn(async move { axum::serve(listener, router).await });
        Self {
            _runtime: runtime,
            address,
            answers,
            seen,
        }
    }

    fn url(&self) -> String {
        format!("http://{}", self.address)
    }

    fn command(&self, arguments: &[&str]) -> Command {
        let mut command = Command::new(env!("CARGO_BIN_EXE_memo"));
        command.args(arguments).env("MEMO_API", self.url()).env("MEMO_TOKEN", TOKEN);
        // A proxy of the machine has no way to the server here.
        for name in ["http_proxy", "HTTP_PROXY", "all_proxy", "ALL_PROXY"] {
            command.env_remove(name);
        }
        command
    }

    fn run(&self, arguments: &[&str]) -> Output {
        self.command(arguments).stdin(Stdio::null()).output().unwrap()
    }

    fn seen(&self) -> Vec<Seen> {
        self.seen.lock().unwrap().clone()
    }

    fn lines(&self) -> Vec<String> {
        self.seen().iter().map(Seen::line).collect()
    }
}

fn data(data: Value) -> (u16, Value) {
    let mut answer = json!({ "success": true });
    answer["data"] = data;
    (200, answer)
}

fn refusal(status: u16, code: &str) -> (u16, Value) {
    (
        status,
        json!({ "success": false, "error": { "code": code, "message": "안 됩니다" } }),
    )
}

/// A page with its text, which are read one after the other.
fn page(revision: u32, markdown: &str) -> [(u16, Value); 2] {
    [
        data(json!({ "id": PAGE, "title": "회의", "path": [], "documentRevision": revision })),
        data(json!({ "markdown": markdown })),
    ]
}

fn out(output: &Output) -> String {
    String::from_utf8(output.stdout.clone()).unwrap()
}

fn error(output: &Output) -> String {
    String::from_utf8(output.stderr.clone()).unwrap()
}

#[test]
fn ends_with_a_number_that_scripts_can_tell_apart() {
    let cases = [
        (401, "API_TOKEN_INVALID", 3),
        (403, "API_TOKEN_PERMISSION_MISSING", 3),
        (404, "MEMO_PAGE_NOT_FOUND", 4),
        (409, "MEMO_CONFLICT", 5),
        (500, "INTERNAL_ERROR", 1),
    ];
    for (status, code, exit) in cases {
        let hub = Hub::start([refusal(status, code)]);
        let output = hub.run(&["blocks", PAGE, "--json"]);
        assert_eq!(output.status.code(), Some(exit), "{code}: {}", error(&output));
        assert_eq!(hub.lines().len(), 1, "{code} is not worth another try");
        let told: Value = serde_json::from_str(&error(&output)).unwrap();
        assert_eq!(told["error"]["code"], code);
        assert_eq!(told["error"]["exit"], exit);
        assert_eq!(out(&output), "", "what was asked for does not mix with what went wrong");
    }
}

#[test]
fn tries_again_when_the_hub_has_no_time() {
    let blocks = data(json!([{ "id": "b1", "type": "paragraph", "text": "글" }]));
    let hub = Hub::start([(502, Value::Null), blocks]);
    let output = hub.run(&["blocks", PAGE]);
    assert!(output.status.success(), "{}", error(&output));
    assert_eq!(hub.lines().len(), 2);

    let hub = Hub::start([(503, Value::Null), (503, Value::Null), (503, Value::Null)]);
    assert_eq!(hub.run(&["blocks", PAGE]).status.code(), Some(7));
    assert_eq!(hub.lines().len(), 3);
}

#[test]
fn shows_a_change_without_making_it() {
    let hub = Hub::start(page(7, "예산은 300만 원이다.\n"));
    let arguments = ["replace", PAGE, "--find", "300", "--with", "350", "--revision", "7", "--dry-run"];
    let output = hub.run(&arguments);
    assert!(output.status.success(), "{}", error(&output));
    assert!(
        out(&output).contains("- 예산은 300만 원이다.\n+ 예산은 350만 원이다."),
        "{}",
        out(&output)
    );
    assert!(hub.seen().iter().all(|seen| seen.method == Method::GET), "{:?}", hub.lines());
}

#[test]
fn does_not_write_over_what_it_has_not_seen() {
    let hub = Hub::start(page(8, "예산은 300만 원이다.\n"));
    let output = hub.run(&["replace", PAGE, "--find", "300", "--with", "350", "--revision", "7"]);
    assert_eq!(output.status.code(), Some(5), "{}", error(&output));
    assert!(hub.seen().iter().all(|seen| seen.method == Method::GET));

    let hub = Hub::start(page(7, "300 과 300"));
    let output = hub.run(&["replace", PAGE, "--find", "300", "--with", "350", "--revision", "7"]);
    assert_eq!(output.status.code(), Some(2), "nobody knows which of the two is meant");
}

#[test]
fn sends_the_revision_and_the_name_of_the_request() {
    let written = data(json!({ "revision": 8 }));
    let hub = Hub::start(page(7, "예산은 300만 원이다.\n").into_iter().chain([written]));
    let output = hub.run(&["replace", PAGE, "--find", "300", "--with", "350", "--revision", "7", "--id", NAME]);
    assert!(output.status.success(), "{}", error(&output));
    let seen = hub.seen();
    let change = seen.last().unwrap();
    assert_eq!(change.line(), format!("PUT /api/memo/pages/{PAGE}/markdown"));
    let body = change.json();
    assert_eq!(body["id"], NAME);
    assert_eq!(body["revision"], 7);
    assert_eq!(body["markdown"].as_str().unwrap().trim_end(), "예산은 350만 원이다.");
}

#[test]
fn reads_a_text_from_the_standard_input() {
    let hub = Hub::start([data(json!({ "id": PAGE, "title": "장보기" }))]);
    let mut command = hub.command(&["create", "장보기", "--file", "-", "--json"]);
    let mut child = command
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    child.stdin.take().unwrap().write_all("- [ ] 우유\n".as_bytes()).unwrap();
    let output = child.wait_with_output().unwrap();
    assert!(output.status.success(), "{}", error(&output));
    assert_eq!(serde_json::from_str::<Value>(&out(&output)).unwrap()["id"], PAGE);
    let body = hub.seen()[0].json();
    assert_eq!(body["title"], "장보기");
    assert_eq!(body["markdown"].as_str().unwrap().trim_end(), "- [ ] 우유");
}

#[test]
fn gives_the_token_to_nobody_but_the_hub() {
    let store = Hub::start([data(json!({}))]);
    let ticket = json!({ "assetId": 3, "s3Key": "files/a", "uploadToken": "ticket", "uploadUrl": format!("{}/uploads", store.url()) });
    let hub = Hub::start([
        data(json!({ "file": { "id": NAME, "name": "a.png" }, "upload": ticket })),
        data(json!({ "revision": 2 })),
    ]);
    let path = std::env::temp_dir().join(format!("memo-cli-{}.png", std::process::id()));
    std::fs::write(&path, b"picture").unwrap();
    let output = hub.run(&["upload", path.to_str().unwrap(), "--page", PAGE]);
    std::fs::remove_file(&path).unwrap();
    assert!(output.status.success(), "{}", error(&output));

    let bearer = format!("Bearer {TOKEN}");
    assert!(hub.seen().iter().all(|seen| seen.token.as_deref() == Some(&*bearer)));
    let uploaded = &store.seen()[0];
    assert_eq!(uploaded.token, None);
    assert!(uploaded.body.windows(7).any(|bytes| bytes == b"picture"));
    let blocks = hub.seen()[1].json();
    assert_eq!(blocks["markdown"], format!("![](/app/f/{NAME})"));
}

/// Needs the vault of a system that somebody is signed in to, so only a release runs it. The token belongs to the address of this server alone.
#[test]
#[ignore = "writes to the vault of the system"]
fn keeps_a_token_in_the_vault_of_the_system() {
    let overview = json!({ "spaceId": "space", "counts": { "pages": 3, "trash": 1 } });
    let hub = Hub::start([data(overview.clone()), data(overview)]);
    let command = |arguments: &[&str]| {
        let mut command = hub.command(arguments);
        command.env_remove("MEMO_TOKEN");
        command
    };

    let mut login = command(&["login"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    writeln!(login.stdin.take().unwrap(), "{TOKEN}").unwrap();
    let login = login.wait_with_output().unwrap();
    assert!(login.status.success(), "{}", error(&login));

    let known = command(&["whoami", "--json"]).output().unwrap();
    let removed = command(&["logout", "--json"]).output().unwrap();
    assert!(out(&known).contains("keychain"), "{}", error(&known));
    assert!(out(&removed).contains("true"), "{}", error(&removed));
    assert_eq!(
        hub.seen().last().unwrap().token.as_deref(),
        Some(format!("Bearer {TOKEN}").as_str())
    );

    let after = command(&["whoami"]).output().unwrap();
    assert!(error(&after).contains("NO_TOKEN"), "{}", error(&after));
}

#[test]
fn goes_nowhere_else() {
    let hub = Hub::start([]);
    let mut command = hub.command(&["whoami"]);
    let output = command.env("MEMO_API", "http://memo.example.test").output().unwrap();
    assert_eq!(output.status.code(), Some(2), "the token would go through the net unprotected");

    let mut command = hub.command(&["whoami"]);
    let output = command.env("MEMO_TOKEN", "not a token").output().unwrap();
    assert!(!output.status.success());
    assert!(!error(&output).contains("not a token"), "{}", error(&output));
    assert_eq!(hub.lines().len(), 0);
}

#[test]
fn tells_what_has_changed_a_line_at_a_time() {
    let changes = json!({ "pages": [{ "id": PAGE, "title": "장보기" }], "nextCursor": "b", "hasMore": false });
    let hub = Hub::start([data(changes)]);
    let output = hub.run(&["watch", "--once", "--cursor", "a"]);
    assert!(output.status.success(), "{}", error(&output));
    let lines: Vec<Value> = out(&output).lines().map(|line| serde_json::from_str(line).unwrap()).collect();
    assert_eq!(lines.first().unwrap(), &json!({ "type": "cursor", "cursor": "a" }));
    assert_eq!(lines.last().unwrap(), &json!({ "type": "cursor", "cursor": "b" }));
    assert!(
        lines.iter().any(|line| line["id"] == PAGE || line["page"]["id"] == PAGE),
        "{lines:?}"
    );
    assert!(hub.lines()[0].contains("cursor=a"));
    assert!(hub.answers.lock().unwrap().is_empty());
}
