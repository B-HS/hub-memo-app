use reqwest::Method;
use serde_json::{Value, json};
use uuid::Uuid;

use crate::{
    api::{Change, Hub, given},
    args::{Files, History, HistoryAction, Page, Read},
    failure::Result,
    output::{Answer, flat, items, text, title, with_more},
    text::{outline, section},
};

/// A page with its text in Markdown.
pub struct Reading {
    pub page: Value,
    pub markdown: String,
    /// The number of the text. It was read before the text, so what is changed with it never hides what somebody has written since.
    pub revision: u64,
}

pub fn show(hub: &Hub, id: Uuid) -> Result<Value> {
    hub.get(&format!("/pages/{id}"), &[])
}

pub fn open(hub: &Hub, id: Uuid) -> Result<Reading> {
    let page = show(hub, id)?;
    let found = hub.get(&format!("/pages/{id}/markdown"), &[])?;
    Ok(Reading {
        revision: page["documentRevision"].as_u64().unwrap_or(0),
        markdown: text(&found, "markdown").to_owned(),
        page,
    })
}

pub fn read(hub: &Hub, read: &Read) -> Result<Answer> {
    let id = read.page;
    let reading = match read.version {
        None => open(hub, id)?,
        Some(version) => {
            let found = hub.get(&format!("/pages/{id}/versions/{version}/markdown"), &[])?;
            Reading {
                page: show(hub, id)?,
                markdown: text(&found, "markdown").to_owned(),
                revision: 0,
            }
        }
    };
    let content = match &read.section {
        Some(heading) => section(&reading.markdown, heading)?,
        None if read.outline => outline(&reading.markdown),
        None => reading.markdown,
    };
    let page = &reading.page;
    let path: Vec<_> = items(page, "path").iter().map(title).collect();
    let revision = read.version.is_none().then_some(reading.revision);
    let data = json!({
        "id": page["id"],
        "title": page["title"],
        "path": path,
        "tags": page["tags"],
        "values": page["values"],
        "updatedAt": page["updatedAt"],
        "revision": revision,
        "content": content,
    });
    let place = path.iter().flat_map(|name| [name, " / "]).collect::<String>();
    let mut head = format!("{place}{}", title(page));
    if let Some(revision) = revision {
        head += "  revision ";
        head += &revision.to_string();
    }
    Ok(Answer::new(data, content).note(head))
}

pub fn blocks(hub: &Hub, page: &Page) -> Result<Answer> {
    let blocks = hub.get(&format!("/pages/{}/blocks", page.page), &[])?;
    let lines = blocks.as_array().into_iter().flatten().map(|block| {
        let mark = match block["isChecked"].as_bool() {
            Some(true) => " [x]",
            Some(false) => " [ ]",
            None => "",
        };
        format!(
            "{}  {}{mark}  {}",
            text(block, "id"),
            text(block, "type"),
            flat(text(block, "text"))
        )
    });
    let lines: Vec<_> = lines.collect();
    Ok(Answer::new(blocks, lines.join("\n")))
}

pub fn backlinks(hub: &Hub, page: &Page) -> Result<Answer> {
    let found = hub.get(&format!("/pages/{}/backlinks", page.page), &[])?;
    let lines = found.as_array().into_iter().flatten();
    let lines: Vec<_> = lines
        .map(|link| format!("{}  {}\n    {}", text(link, "pageId"), title(link), flat(text(link, "text"))))
        .collect();
    let is_empty = lines.is_empty();
    let answer = Answer::new(found, lines.join("\n"));
    Ok(if is_empty {
        answer.note("가리키는 곳이 없습니다")
    } else {
        answer
    })
}

pub fn files(hub: &Hub, files: &Files) -> Result<Answer> {
    let mut query = files.paging.query();
    query.extend(files.page.map(|page| ("pageId", page.to_string())));
    let found = hub.get("/files", &query)?;
    let lines = items(&found, "items").iter();
    let lines: Vec<_> = lines
        .map(|file| {
            format!(
                "{}  {}  {}  {} B",
                text(file, "id"),
                text(file, "kind"),
                flat(text(file, "name")),
                file["sizeBytes"]
            )
        })
        .collect();
    let is_empty = lines.is_empty();
    let answer = with_more(Answer::new(found, lines.join("\n")));
    Ok(if is_empty { answer.note("첨부가 없습니다") } else { answer })
}

pub fn history(hub: &Hub, history: &History) -> Result<Answer> {
    if let Some(HistoryAction::Restore { page, version, block }) = &history.action {
        return restore_version(hub, *page, *version, block.as_deref());
    }
    let page = history.page.unwrap_or_default();
    let found = hub.get(&format!("/pages/{page}/history"), &history.paging.query())?;
    let lines: Vec<_> = items(&found, "items").iter().map(entry_line).collect();
    Ok(with_more(Answer::new(found, lines.join("\n"))))
}

fn entry_line(entry: &Value) -> String {
    let who = entry["tokenName"].as_str().or_else(|| entry["userName"].as_str()).unwrap_or("?");
    if text(entry, "type") == "version" {
        let name = entry["name"].as_str().map_or_default(|name| format!(" '{}'", flat(name)));
        return format!("{}  버전 {}{name}  {who}", text(entry, "createdAt"), text(entry, "id"));
    }
    format!("{}  {}  {who}", text(entry, "endedAt"), text(entry, "kind"))
}

fn restore_version(hub: &Hub, page: Uuid, version: Uuid, block: Option<&str>) -> Result<Answer> {
    let path = format!("/pages/{page}/versions/{version}");
    let before = open(hub, page)?.markdown;
    let after = hub.get(&format!("{path}/markdown"), &[])?;
    let body = given([("id", Some(json!(hub.new_id()))), ("blockId", block.map(|block| json!(block)))]);
    let summary = match block {
        Some(_) => "블록 하나를 그때의 것으로 되돌리기",
        None => "글과 제목을 그때의 것으로 되돌리기",
    };
    let mut change = Change::new(Method::POST, format!("{path}/restore"), body, summary);
    if block.is_none() {
        change = change.with_diff(crate::text::diff(&before, text(&after, "markdown")));
    }
    Ok(Answer::of(hub.change(change)?, |written| {
        format!("되돌렸습니다. revision {}", written["revision"])
    }))
}
