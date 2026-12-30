use std::{
    fs,
    io::{IsTerminal, Read as _, stdin},
    path::Path,
};

use reqwest::Method;
use serde_json::{Value, json};
use uuid::Uuid;

use crate::{
    api::{Change, Hub, Outcome, given},
    args::{Append, Check, Create, Move, Page, Rename, Replace, Tag, Text, Write},
    failure::{Exit, Failure, Result},
    output::{Answer, text, title},
    read::{open, show},
    text::{diff, replace as replace_in},
};

impl Text {
    /// The text that was given in some way, or nothing. This never waits for somebody to type.
    fn given(&self) -> Result<Option<String>> {
        match (&self.text, &self.file) {
            (Some(text), _) => Ok(Some(text.clone())),
            (None, Some(path)) if path == Path::new("-") => read_input().map(Some),
            (None, Some(path)) => fs::read_to_string(path)
                .map(Some)
                .map_err(|error| Failure::usage(format!("{} 를 읽을 수 없습니다: {error}", path.display()))),
            (None, None) => Ok(None),
        }
    }

    fn required(&self) -> Result<String> {
        let text = match self.given()? {
            Some(text) => text,
            None => read_input()?,
        };
        if text.trim().is_empty() {
            return Err(Failure::usage("글이 비어 있습니다"));
        }
        Ok(text)
    }
}

fn read_input() -> Result<String> {
    if stdin().is_terminal() {
        return Err(Failure::usage("글이 없습니다").next("--text 나 --file 로 주거나 표준 입력으로 보내세요"));
    }
    let mut text = String::new();
    match stdin().read_to_string(&mut text) {
        Ok(_) => Ok(text),
        Err(error) => Err(Failure::usage(format!("표준 입력을 읽을 수 없습니다: {error}"))),
    }
}

fn written(outcome: Outcome) -> Answer {
    Answer::of(outcome, |written| format!("적었습니다. revision {}", written["revision"]))
}

fn added(text: &str) -> String {
    diff("", text)
}

pub fn create(hub: &Hub, create: &Create) -> Result<Answer> {
    let markdown = create.body.given()?;
    let body = given([
        ("id", Some(json!(hub.new_id()))),
        ("kind", Some(json!("page"))),
        ("title", Some(json!(create.title))),
        ("parentId", create.folder.map(|folder| json!(folder))),
        ("markdown", markdown.as_ref().map(|markdown| json!(markdown))),
    ]);
    let mut change = Change::new(Method::POST, "/pages", body, format!("메모 '{}' 만들기", create.title));
    if let Some(markdown) = &markdown {
        change = change.with_diff(added(markdown));
    }
    Ok(Answer::of(hub.change(change)?, |page| text(page, "id").to_owned()))
}

pub fn append(hub: &Hub, append: &Append) -> Result<Answer> {
    let markdown = append.body.required()?;
    let place = &append.place;
    let position = match (&place.heading, &place.after) {
        (Some(heading), _) => json!({ "heading": heading }),
        (None, Some(block)) => json!({ "after": block }),
        (None, None) if place.start => json!("start"),
        (None, None) => json!("end"),
    };
    let body = json!({ "id": hub.new_id(), "markdown": markdown, "position": position });
    let change = Change::new(Method::POST, format!("/pages/{}/blocks", append.page), body, "글 더하기");
    hub.change(change.with_diff(added(&markdown))).map(written)
}

fn rewrite(hub: &Hub, page: Uuid, revision: u32, markdown: &str, diff: String) -> Result<Answer> {
    let body = json!({ "id": hub.new_id(), "markdown": markdown, "revision": revision });
    let change = Change::new(Method::PUT, format!("/pages/{page}/markdown"), body, "글 바꾸기");
    hub.change(change.with_diff(diff)).map(written)
}

fn changed_since(read: u32, now: u64) -> Failure {
    let message = format!("읽은 뒤에 글이 바뀌었습니다. 읽은 것은 revision {read}, 지금은 {now} 입니다");
    Failure::new(Exit::Changed, "MEMO_CONFLICT", message).next("`memo read` 로 다시 읽고 새 revision 으로 다시 하세요")
}

pub fn replace(hub: &Hub, replace: &Replace) -> Result<Answer> {
    let reading = open(hub, replace.page)?;
    if reading.revision != u64::from(replace.revision) {
        // The request may be the reason, if it is sent again. The hub knows it by its name then, and refuses it otherwise.
        return match hub.request_id {
            Some(_) => rewrite(hub, replace.page, replace.revision, &reading.markdown, String::new()),
            None => Err(changed_since(replace.revision, reading.revision)),
        };
    }
    let markdown = replace_in(&reading.markdown, &replace.find, &replace.with, replace.all)?;
    let difference = diff(&reading.markdown, &markdown);
    rewrite(hub, replace.page, replace.revision, &markdown, difference)
}

pub fn write(hub: &Hub, write: &Write) -> Result<Answer> {
    let markdown = write.body.required()?;
    let reading = open(hub, write.page)?;
    if reading.revision != u64::from(write.revision) && hub.request_id.is_none() {
        return Err(changed_since(write.revision, reading.revision));
    }
    rewrite(hub, write.page, write.revision, &markdown, diff(&reading.markdown, &markdown))
}

pub fn check(hub: &Hub, check: &Check) -> Result<Answer> {
    let blocks = hub.get(&format!("/pages/{}/blocks", check.page), &[])?;
    let task = find_task(&blocks, &check.task)?;
    let (verb, is_checked) = if check.off {
        ("체크 풀기", false)
    } else {
        ("체크하기", true)
    };
    let summary = format!("'{}' {verb}", text(task, "text"));
    let path = format!("/pages/{}/blocks/{}", check.page, text(task, "id"));
    let body = json!({ "id": hub.new_id(), "isChecked": is_checked });
    hub.change(Change::new(Method::PATCH, path, body, summary)).map(written)
}

/// Finds a task by its name for programs or by what is written in it.
fn find_task<'a>(blocks: &'a Value, wanted: &str) -> Result<&'a Value> {
    let tasks = || {
        blocks
            .as_array()
            .into_iter()
            .flatten()
            .filter(|block| block["isChecked"].is_boolean())
    };
    if let Some(task) = tasks().find(|task| text(task, "id") == wanted) {
        return Ok(task);
    }
    let mut fitting = tasks().filter(|task| text(task, "text").trim() == wanted.trim());
    let first = fitting
        .next()
        .ok_or_else(|| Failure::missing(format!("'{wanted}' 이라는 할 일이 없습니다")).next("`memo blocks` 로 할 일의 id 를 확인하세요"))?;
    if fitting.next().is_some() {
        return Err(
            Failure::new(Exit::Usage, "TASK_AMBIGUOUS", format!("'{wanted}' 이라는 할 일이 여럿입니다"))
                .next("`memo blocks` 에 있는 id 로 고르세요"),
        );
    }
    Ok(first)
}

pub fn relocate(hub: &Hub, relocation: &Move) -> Result<Answer> {
    let target = match relocation.to {
        Some(folder) => format!("'{}' 안으로", title(&show(hub, folder)?)),
        None => "맨 위로".to_owned(),
    };
    let body = json!({ "parentId": relocation.to });
    let change = Change::new(
        Method::POST,
        format!("/pages/{}/move", relocation.page),
        body,
        format!("{target} 옮기기"),
    );
    Ok(Answer::of(hub.change(change)?, |_| format!("{target} 옮겼습니다")))
}

pub fn rename(hub: &Hub, rename: &Rename) -> Result<Answer> {
    let summary = format!("제목을 '{}' 로 바꾸기", rename.title);
    let change = Change::new(
        Method::PATCH,
        format!("/pages/{}", rename.page),
        json!({ "title": rename.title }),
        summary,
    );
    Ok(Answer::of(hub.change(change)?, |page| format!("제목은 '{}' 입니다", title(page))))
}

pub fn tag(hub: &Hub, tag: &Tag) -> Result<Answer> {
    let names = tag.names.iter().map(|name| name.trim_start_matches('#'));
    let page = show(hub, tag.page)?;
    let has = |name: &str| crate::output::items(&page, "tags").iter().any(|known| known == name);
    let mut line = Vec::new();
    for name in names {
        if name.is_empty() || name.contains(char::is_whitespace) || name.chars().all(|letter| letter.is_ascii_digit()) {
            return Err(Failure::usage(format!("태그로 쓸 수 없는 이름입니다: '{name}'")).next("빈칸이 없고 숫자만이 아닌 이름을 쓰세요"));
        }
        if !has(name) {
            line.push(format!("#{name}"));
        }
    }
    if line.is_empty() {
        return Ok(Answer::new(
            json!({ "revision": page["documentRevision"], "blockIds": [] }),
            "이미 있는 태그입니다",
        ));
    }
    let markdown = line.join(" ");
    let body = json!({ "id": hub.new_id(), "markdown": markdown, "position": "end" });
    let change = Change::new(Method::POST, format!("/pages/{}/blocks", tag.page), body, "글의 끝에 태그 적기");
    hub.change(change.with_diff(added(&markdown))).map(written)
}

pub fn trash(hub: &Hub, page: &Page) -> Result<Answer> {
    let name = title(&show(hub, page.page)?);
    let change = Change::new(
        Method::POST,
        format!("/pages/{}/trash", page.page),
        json!({}),
        format!("휴지통에 넣기: {name}"),
    );
    Ok(Answer::of(hub.change(change)?, |_| format!("휴지통에 넣었습니다: {name}")).note(format!("되돌리려면: memo restore {}", page.page)))
}

pub fn restore(hub: &Hub, page: &Page) -> Result<Answer> {
    let change = Change::new(
        Method::POST,
        format!("/pages/{}/restore", page.page),
        json!({}),
        "휴지통에서 되돌리기",
    );
    Ok(Answer::of(hub.change(change)?, |page| format!("되돌렸습니다: {}", title(page))))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn finds_a_task_only_when_it_is_clear_which() {
        let blocks = json!([
            { "id": "a", "text": "우유", "isChecked": false },
            { "id": "b", "text": "우유" },
            { "id": "c", "text": "빵", "isChecked": true },
            { "id": "d", "text": "빵", "isChecked": false },
        ]);
        assert_eq!(find_task(&blocks, " 우유").unwrap()["id"], "a");
        assert_eq!(find_task(&blocks, "d").unwrap()["id"], "d");
        assert_eq!(find_task(&blocks, "빵").unwrap_err().code, "TASK_AMBIGUOUS");
        assert_eq!(find_task(&blocks, "b").unwrap_err().exit, Exit::Missing);
    }
}
