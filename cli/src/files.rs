use std::fs;

use reqwest::{
    Method,
    blocking::multipart::{Form, Part},
};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};

use crate::{
    api::{Change, Hub, Outcome},
    args::Upload,
    failure::{Exit, Failure, Result},
    output::{Answer, text},
};

pub fn upload(hub: &Hub, upload: &Upload) -> Result<Answer> {
    let path = &upload.path;
    let content = fs::read(path).map_err(|error| Failure::usage(format!("{} 를 읽을 수 없습니다: {error}", path.display())))?;
    let name = path.file_name().map_or_default(|name| name.to_string_lossy().into_owned());
    let mime_type = mime_guess::from_path(path).first_or_octet_stream().essence_str().to_owned();
    if content.is_empty() {
        return Err(Failure::usage("빈 파일은 올릴 수 없습니다"));
    }
    if upload.page.is_some() && !mime_type.starts_with("image/") {
        return Err(
            Failure::usage(format!("메모에 넣을 수 있는 것은 그림뿐입니다. 이 파일은 {mime_type} 입니다"))
                .next("--page 없이 올린 뒤 데이터베이스의 파일 속성에 넣거나, 메모 앱에서 넣으세요"),
        );
    }
    let hash: Vec<_> = Sha256::digest(&content).iter().map(|byte| format!("{byte:02x}")).collect();
    let hash = hash.concat();
    let mut body = json!({ "id": hub.new_id(), "name": name, "mimeType": mime_type, "sizeBytes": content.len(), "fileHash": hash });
    if let Some(page) = upload.page {
        body["pageId"] = json!(page);
    }
    let summary = format!("'{name}' ({} B) 올리기", content.len());
    let prepared = match hub.change(Change::new(Method::POST, "/files/prepare", body, summary))? {
        Outcome::Done(prepared) => prepared,
        trial @ Outcome::Trial(..) => return Ok(Answer::of(trial, |_| String::new())),
    };
    if let Some(ticket) = prepared["upload"].as_object() {
        send(hub, &Value::Object(ticket.clone()), content, name, &mime_type)?;
    }
    let file = &prepared["file"];
    let id = text(file, "id");
    let mut data = json!({ "file": file, "written": null });
    if let Some(page) = upload.page {
        let caption = upload.caption.as_deref().unwrap_or_default().replace(['[', ']', '\n'], " ");
        // The name of the file is that of the request as well, so that the picture is there once however often this runs.
        let picture = json!({ "id": id, "markdown": format!("![{caption}](/app/f/{id})"), "position": "end" });
        let change = Change::new(Method::POST, format!("/pages/{page}/blocks"), picture, "그림 넣기");
        if let Outcome::Done(written) = hub.change(change)? {
            data["written"] = written;
        }
    }
    Ok(Answer::new(data, id))
}

fn send(hub: &Hub, ticket: &Value, content: Vec<u8>, name: String, mime_type: &str) -> Result<()> {
    let broken = |error: reqwest::Error| Failure::new(Exit::Broken, "UPLOAD_FORM", error.to_string());
    let file = Part::bytes(content).file_name(name).mime_str(mime_type).map_err(broken)?;
    let form = Form::new()
        .text("assetId", ticket["assetId"].to_string())
        .text("s3Key", text(ticket, "s3Key").to_owned())
        .text("uploadToken", text(ticket, "uploadToken").to_owned())
        .part("file", file);
    hub.upload(text(ticket, "uploadUrl"), form)
}
