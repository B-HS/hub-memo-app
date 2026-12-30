use std::collections::HashMap;

use serde_json::{Value, json};

use crate::{
    api::{Hub, given},
    args::{List, Paging, Passages, Scope, Search, View},
    failure::Result,
    output::{Answer, flat, items, text, title, with_more},
};

impl View {
    fn name(self) -> &'static str {
        match self {
            Self::All => "all",
            Self::Favorite => "favorite",
            Self::Recent => "recent",
            Self::Archived => "archived",
            Self::Shared => "shared",
            Self::Trash => "trash",
        }
    }
}

impl Paging {
    pub fn query(&self) -> Vec<(&'static str, String)> {
        let mut query = vec![("limit", self.limit.to_string())];
        query.extend(self.cursor.clone().map(|cursor| ("cursor", cursor)));
        query
    }
}

impl Scope {
    fn filter(&self) -> Option<Value> {
        let condition = |field: &str, value: Value| json!({ "field": field, "operator": "any_of", "value": value });
        let mut conditions = Vec::new();
        if !self.folder.is_empty() {
            conditions.push(condition("folder", json!(self.folder)));
        }
        if !self.tag.is_empty() {
            let names: Vec<_> = self.tag.iter().map(|name| name.trim_start_matches('#')).collect();
            conditions.push(condition("tag", json!(names)));
        }
        (!conditions.is_empty()).then(|| json!({ "match": "all", "conditions": conditions }))
    }
}

/// A line for a page in a list: its name for programs, when it was edited, its title and what else is worth knowing.
fn page_line(page: &Value) -> String {
    let edited = text(page, "updatedAt").get(..10).unwrap_or_default();
    let mark = match text(page, "kind") {
        "folder" => " [폴더]",
        "smart_folder" => " [스마트 폴더]",
        "database" => " [데이터베이스]",
        _ => "",
    };
    let excerpt = Some(text(page, "excerpt"))
        .filter(|excerpt| !excerpt.is_empty())
        .unwrap_or(text(page, "snippet"));
    let mut line = format!("{}  {edited}  {}{mark}", text(page, "id"), title(page));
    if !excerpt.is_empty() {
        line += "\n    ";
        line += &flat(excerpt);
    }
    line
}

fn page_list(found: Value) -> Answer {
    let lines: Vec<_> = items(&found, "items").iter().map(page_line).collect();
    let is_empty = lines.is_empty();
    let answer = with_more(Answer::new(found, lines.join("\n")));
    if is_empty { answer.note("없습니다") } else { answer }
}

pub fn search(hub: &Hub, search: &Search) -> Result<Answer> {
    let body = given([
        ("text", Some(json!(search.words.join(" ")))),
        ("filter", search.scope.filter()),
        ("limit", Some(json!(search.paging.limit))),
        ("cursor", search.paging.cursor.as_ref().map(|cursor| json!(cursor))),
    ]);
    hub.ask("/pages/query", &body).map(page_list)
}

pub fn find_passages(hub: &Hub, question: &str, scope: &Scope, limit: u32) -> Result<Value> {
    let body = given([
        ("query", Some(json!(question))),
        ("scope", scope.filter().map(|filter| json!({ "filter": filter }))),
        ("limit", Some(json!(limit))),
    ]);
    hub.ask("/passages", &body)
}

pub fn passages(hub: &Hub, passages: &Passages) -> Result<Answer> {
    let found = find_passages(hub, &passages.question, &passages.scope, passages.limit)?;
    let parts = items(&found, "items").iter().zip(1..);
    let parts: Vec<_> = parts
        .map(|(part, number)| {
            let page_title = flat(text(part, "pageTitle"));
            format!(
                "[{number}] {page_title}  {}\n{}",
                text(part, "pageId"),
                text(part, "content").trim()
            )
        })
        .collect();
    let has_vectors = found["usedVectors"] == true;
    let (is_empty, answer) = (parts.is_empty(), Answer::new(found, parts.join("\n\n")));
    Ok(if is_empty {
        answer.note("맞는 글이 없습니다")
    } else if has_vectors {
        answer
    } else {
        answer.note("색인을 쓰지 않아 낱말로만 찾았습니다")
    })
}

pub fn list(hub: &Hub, list: &List) -> Result<Answer> {
    let mut query = list.paging.query();
    query.push(match list.folder {
        Some(folder) => ("parentId", folder.to_string()),
        None => ("view", list.view.name().to_owned()),
    });
    hub.get("/pages", &query).map(page_list)
}

pub fn recent(hub: &Hub, paging: &Paging) -> Result<Answer> {
    let mut query = paging.query();
    query.push(("view", "all".to_owned()));
    hub.get("/pages", &query).map(page_list)
}

pub fn tree(hub: &Hub) -> Result<Answer> {
    let overview = hub.get("/bootstrap", &[])?;
    let folders = &overview["folders"];
    let mut below: HashMap<Option<&str>, Vec<&Value>> = HashMap::new();
    let ids: Vec<_> = items(&overview, "folders").iter().map(|folder| text(folder, "id")).collect();
    for folder in items(&overview, "folders") {
        // One whose place is no folder stands at the top, so that it is not lost.
        let parent = folder["parentId"].as_str().filter(|parent| ids.contains(parent));
        below.entry(parent).or_default().push(folder);
    }
    for folders in below.values_mut() {
        folders.sort_by_key(|folder| text(folder, "position"));
    }
    let mut lines = Vec::new();
    let mut waiting: Vec<_> = below.get(&None).into_iter().flatten().rev().map(|folder| (0, *folder)).collect();
    while let Some((depth, folder)) = waiting.pop() {
        let mark = match text(folder, "kind") {
            "smart_folder" => " [스마트 폴더]",
            "database" => " [데이터베이스]",
            _ => "",
        };
        lines.push(format!("{}{}{mark}  {}", "  ".repeat(depth), title(folder), text(folder, "id")));
        let children = below.get(&folder["id"].as_str()).into_iter().flatten().rev();
        waiting.extend(children.map(|child| (depth + 1, *child)));
    }
    Ok(Answer::new(json!({ "folders": folders }), lines.join("\n")))
}

pub fn tags(hub: &Hub) -> Result<Answer> {
    let tags = hub.get("/tags", &[])?;
    let lines = tags.as_array().into_iter().flatten();
    let lines: Vec<_> = lines.map(|tag| format!("#{}  {}", text(tag, "name"), tag["pageCount"])).collect();
    Ok(Answer::new(tags, lines.join("\n")))
}
