use reqwest::Method;
use serde_json::{Map, Value, json};

use crate::{
    api::{Change, Hub, given},
    args::{Add, Database, DatabasePage, Query, Set},
    failure::{Exit, Failure, Result},
    output::{Answer, flat, items, text, title, with_more},
    read::show,
};

/// Properties that a page has by itself. Nobody sets them.
const READ_ONLY: [&str; 7] = [
    "unique_id",
    "created_time",
    "created_by",
    "edited_time",
    "edited_by",
    "rollup",
    "formula",
];

pub fn run(hub: &Hub, database: &Database) -> Result<Answer> {
    match database {
        Database::Show(page) => describe(hub, page),
        Database::Query(rows) => query(hub, rows),
        Database::Add(row) => add(hub, row),
        Database::Set(row) => set(hub, row),
    }
}

/// Takes what somebody has named, by its id or by its name when only one has it.
fn pick<'a>(things: &'a [Value], field: &str, wanted: &str, kind: &str) -> Result<&'a Value> {
    if let Some(thing) = things.iter().find(|thing| text(thing, "id") == wanted) {
        return Ok(thing);
    }
    let mut fitting = things.iter().filter(|thing| text(thing, field) == wanted);
    let Some(first) = fitting.next() else {
        let names: Vec<_> = things.iter().map(|thing| text(thing, field)).collect();
        return Err(Failure::missing(format!("{kind}: '{wanted}' 은(는) 없습니다")).next(format!("있는 것: {}", names.join(", "))));
    };
    if fitting.next().is_some() {
        return Err(Failure::new(Exit::Usage, "NAME_AMBIGUOUS", format!("{kind}: '{wanted}' 이(가) 여럿입니다")).next("id 로 고르세요"));
    }
    Ok(first)
}

fn read_database(hub: &Hub, page: &DatabasePage) -> Result<Value> {
    hub.get(&format!("/databases/{}", page.page), &[])
}

fn pick_source<'a>(database: &'a Value, page: &DatabasePage) -> Result<&'a Value> {
    let sources = items(database, "sources");
    match &page.source {
        Some(wanted) => pick(sources, "title", wanted, "소스"),
        None => sources
            .first()
            .ok_or_else(|| Failure::missing("이 데이터베이스에는 소스가 없습니다")),
    }
}

/// Those that were not deleted.
fn properties(source: &Value) -> Vec<Value> {
    let properties = items(source, "properties").iter();
    properties.filter(|property| property["deletedAt"].is_null()).cloned().collect()
}

fn describe(hub: &Hub, page: &DatabasePage) -> Result<Answer> {
    let database = read_database(hub, page)?;
    let mut lines = Vec::new();
    for source in items(&database, "sources") {
        lines.push(format!("{}  {}", title(source), text(source, "id")));
        for property in properties(source) {
            let options: Vec<_> = items(&property, "options").iter().map(|option| text(option, "name")).collect();
            let options = if options.is_empty() {
                String::new()
            } else {
                format!(": {}", options.join(", "))
            };
            lines.push(format!("  {} ({}){options}", text(&property, "name"), text(&property, "type")));
        }
    }
    for view in items(&database, "views") {
        lines.push(format!(
            "보기 {} ({})  {}",
            text(view, "name"),
            text(view, "type"),
            text(view, "id")
        ));
    }
    Ok(Answer::new(database, lines.join("\n")))
}

fn query(hub: &Hub, rows: &Query) -> Result<Answer> {
    let database = read_database(hub, &rows.database)?;
    let view = rows
        .view
        .as_deref()
        .map(|name| pick(items(&database, "views"), "name", name, "보기"))
        .transpose()?;
    let source = match view {
        Some(view) if rows.database.source.is_none() => pick(items(&database, "sources"), "title", text(view, "sourceId"), "소스")?,
        _ => pick_source(&database, &rows.database)?,
    };
    let properties = properties(source);
    let filter = match &rows.filter {
        Some(filter) => Some(parse_json(filter, "--filter")?),
        None if rows.conditions.is_empty() => None,
        None => {
            let conditions = rows.conditions.iter().map(|condition| condition_of(&properties, condition));
            Some(json!({ "match": "all", "conditions": conditions.collect::<Result<Vec<_>>>()? }))
        }
    };
    let sorts = rows
        .sort
        .iter()
        .map(|sort| sort_of(&properties, sort))
        .collect::<Result<Vec<_>>>()?;
    let body = given([
        ("viewId", view.map(|view| view["id"].clone())),
        ("filter", filter),
        ("sorts", (!sorts.is_empty()).then(|| json!(sorts))),
        ("text", rows.text.as_ref().map(|text| json!(text))),
        ("limit", Some(json!(rows.paging.limit))),
        ("cursor", rows.paging.cursor.as_ref().map(|cursor| json!(cursor))),
    ]);
    let found = hub.ask(&format!("/sources/{}/query", text(source, "id")), &body)?;
    let mut lines = Vec::new();
    for group in items(&found, "groups") {
        lines.push(format!("[{}] {}", group_name(&properties, &group["key"]), group["count"]));
        lines.extend(items(group, "items").iter().map(|row| row_line(&properties, row)));
    }
    lines.extend(items(&found, "items").iter().map(|row| row_line(&properties, row)));
    let is_empty = lines.is_empty();
    let answer = with_more(Answer::new(found, lines.join("\n")));
    Ok(if is_empty {
        answer.note("맞는 행이 없습니다")
    } else {
        answer
    })
}

fn group_name(properties: &[Value], key: &Value) -> String {
    let options = properties.iter().flat_map(|property| items(property, "options"));
    let option = options.into_iter().find(|option| option["id"] == *key);
    match (option, key) {
        (Some(option), _) => text(option, "name").to_owned(),
        (None, Value::Null) => "비어 있음".to_owned(),
        (None, Value::String(key)) => key.clone(),
        (None, key) => key.to_string(),
    }
}

fn row_line(properties: &[Value], row: &Value) -> String {
    let values = properties.iter().filter_map(|property| {
        let value = &row["values"][text(property, "id")];
        let shown = if value.is_null() {
            return None;
        } else {
            show_value(property, value)
        };
        Some(format!("{}={}", text(property, "name"), flat(&shown)))
    });
    let values: Vec<_> = values.collect();
    format!("{}  {}  {}", text(row, "id"), title(row), values.join("  "))
        .trim_end()
        .to_owned()
}

/// Words a value, with the names of options instead of their ids.
fn show_value(property: &Value, value: &Value) -> String {
    let Some((kind, content)) = value.as_object().and_then(|value| value.iter().next()) else {
        return value.to_string();
    };
    let option = |id: &Value| {
        let option = items(property, "options").iter().find(|option| option["id"] == *id);
        option.map_or_else(|| plain(id), |option| text(option, "name").to_owned())
    };
    match (kind.as_str(), content) {
        ("select", id) => option(id),
        ("multi_select", Value::Array(ids)) => ids.iter().map(option).collect::<Vec<_>>().join(", "),
        ("date", date) => match date["to"].as_str() {
            Some(to) => format!("{}..{to}", text(date, "from")),
            None => text(date, "from").to_owned(),
        },
        ("place", place) => text(place, "name").to_owned(),
        ("formula" | "rollup", inner) if inner.is_object() => show_value(property, inner),
        ("list", Value::Array(parts)) => parts.iter().map(|part| show_value(property, part)).collect::<Vec<_>>().join(", "),
        (_, Value::Array(parts)) => parts.iter().map(plain).collect::<Vec<_>>().join(", "),
        (_, content) => plain(content),
    }
}

fn plain(value: &Value) -> String {
    match value {
        Value::String(text) => text.clone(),
        Value::Object(_) if value["title"].is_string() => title(value),
        value => value.to_string(),
    }
}

fn parse_json(text: &str, name: &str) -> Result<Value> {
    serde_json::from_str(text).map_err(|error| Failure::usage(format!("{name} 의 JSON 이 맞지 않습니다: {error}")))
}

/// Splits `name=value`, and says whether the value is JSON as in `name:=value`. Names may have such signs as well, so the longest
/// name that a property has wins.
fn split<'a, 'b>(properties: &'a [Value], given: &'b str) -> Result<(&'a Value, &'b str, bool)> {
    let places = given.match_indices('=').map(|(place, _)| place);
    let mut places: Vec<_> = places.collect();
    if places.is_empty() {
        return Err(Failure::usage(format!("'{given}' 은 `이름=값` 이 아닙니다")));
    }
    places.reverse();
    let named = |name: &str| {
        properties
            .iter()
            .find(|property| text(property, "name") == name || text(property, "id") == name)
    };
    for place in &places {
        let (name, value) = (&given[..*place], &given[place + 1..]);
        if let Some(property) = named(name) {
            return Ok((property, value, false));
        }
        if let Some(property) = name.strip_suffix(':').and_then(named) {
            return Ok((property, value, true));
        }
    }
    let name = given[..places[places.len() - 1]].trim_end_matches(':');
    pick(properties, "name", name, "속성").map(|property| (property, "", false))
}

fn wrong_value(property: &Value, value: &str, expected: &str) -> Failure {
    let name = text(property, "name");
    Failure::usage(format!("'{name}' 에 넣을 수 없는 값입니다: '{value}'"))
        .next(format!("{expected}. JSON 으로 주려면 `{name}:=...` 로 적으세요"))
}

fn option_id(property: &Value, name: &str) -> Result<Value> {
    pick(items(property, "options"), "name", name.trim(), "선택지").map(|option| option["id"].clone())
}

fn parts(value: &str) -> impl Iterator<Item = &str> {
    value.split(',').map(str::trim).filter(|part| !part.is_empty())
}

fn is_checked(property: &Value, value: &str) -> Result<bool> {
    match value.trim().to_lowercase().as_str() {
        "true" | "yes" | "1" | "예" => Ok(true),
        "false" | "no" | "0" | "아니요" => Ok(false),
        _ => Err(wrong_value(property, value, "true 나 false 로 적으세요")),
    }
}

/// Turns what somebody has typed into a value that fits the property. Nothing empties it.
fn value_of(property: &Value, value: &str) -> Result<Value> {
    let kind = text(property, "type");
    if READ_ONLY.contains(&kind) {
        return Err(Failure::usage(format!("'{}' 은 고칠 수 없는 속성입니다", text(property, "name"))));
    }
    if value.trim().is_empty() {
        return Ok(Value::Null);
    }
    let ids = || parts(value).collect::<Vec<_>>();
    Ok(match kind {
        "text" | "url" | "email" | "phone" => json!({ "text": value }),
        "number" => {
            let number: f64 = value.trim().parse().map_err(|_| wrong_value(property, value, "숫자로 적으세요"))?;
            json!({ "number": number })
        }
        "checkbox" => json!({ "checkbox": is_checked(property, value)? }),
        "select" | "status" => json!({ "select": option_id(property, value)? }),
        "multi_select" => json!({ "multi_select": parts(value).map(|name| option_id(property, name)).collect::<Result<Vec<_>>>()? }),
        "date" => {
            let (from, to) = value.split_once("..").map_or((value, None), |(from, to)| (from, Some(to.trim())));
            let is_day = |text: &str| text.len() == 10 && text.bytes().filter(|byte| *byte == b'-').count() == 2;
            if !is_day(from.trim()) || to.is_some_and(|to| !is_day(to)) {
                return Err(wrong_value(property, value, "2027-02-03 이나 2027-02-03..2027-02-05 로 적으세요"));
            }
            json!({ "date": { "from": from.trim(), "to": to } })
        }
        "relation" => json!({ "relation": ids() }),
        "files" => json!({ "files": ids() }),
        "person" => json!({ "person": ids() }),
        "place" => json!({ "place": { "name": value } }),
        _ => return Err(wrong_value(property, value, "이 종류는 JSON 으로만 넣을 수 있습니다")),
    })
}

/// Reads several `name=value`. The title is no value but belongs to the page.
fn values_of(properties: &[Value], given: &[String]) -> Result<Map<String, Value>> {
    let mut values = Map::new();
    for given in given {
        let (property, value, is_json) = split(properties, given)?;
        if text(property, "type") == "title" {
            return Err(Failure::usage("제목은 값이 아닙니다").next("행의 제목은 `memo rename` 으로 바꾸세요"));
        }
        let value = if is_json {
            parse_json(value, given)?
        } else {
            value_of(property, value)?
        };
        values.insert(text(property, "id").to_owned(), value);
    }
    Ok(values)
}

fn condition_of(properties: &[Value], given: &str) -> Result<Value> {
    let (property, value, is_json) = split(properties, given)?;
    if is_json {
        return Err(Failure::usage("--where 에는 JSON 을 쓸 수 없습니다").next("복잡한 조건은 --filter 로 주세요"));
    }
    let id = &property["id"];
    if value.trim().is_empty() {
        return Ok(json!({ "propertyId": id, "operator": "empty" }));
    }
    let (operator, value) = match text(property, "type") {
        "title" | "text" | "url" | "email" | "phone" | "date" | "created_time" | "edited_time" => ("is", json!(value)),
        "number" | "unique_id" => {
            let number: f64 = value.trim().parse().map_err(|_| wrong_value(property, value, "숫자로 적으세요"))?;
            ("=", json!(number))
        }
        "checkbox" => ("is", json!(is_checked(property, value)?)),
        "select" | "status" | "multi_select" => {
            let options = parts(value).map(|name| option_id(property, name)).collect::<Result<Vec<_>>>()?;
            ("any_of", json!(options))
        }
        "relation" | "person" | "created_by" | "edited_by" => ("any_of", json!(parts(value).collect::<Vec<_>>())),
        _ => return Err(Failure::usage(format!("'{}' 은 --where 로 고를 수 없습니다", text(property, "name"))).next("--filter 로 주세요")),
    };
    Ok(json!({ "propertyId": id, "operator": operator, "value": value }))
}

fn sort_of(properties: &[Value], sort: &str) -> Result<Value> {
    let (name, direction) = match sort.rsplit_once(':') {
        Some((name, direction @ ("asc" | "desc"))) => (name, direction),
        _ => (sort, "asc"),
    };
    let property = pick(properties, "name", name, "속성")?;
    Ok(if text(property, "type") == "title" {
        json!({ "field": "title", "direction": direction })
    } else {
        json!({ "propertyId": property["id"], "direction": direction })
    })
}

fn add(hub: &Hub, row: &Add) -> Result<Answer> {
    let database = read_database(hub, &row.database)?;
    let source = pick_source(&database, &row.database)?;
    let values = values_of(&properties(source), &row.values)?;
    let body = json!({ "id": hub.new_id(), "kind": "page", "title": row.title, "sourceId": source["id"], "values": values });
    let change = Change::new(
        Method::POST,
        "/pages",
        body,
        format!("'{}' 에 행 '{}' 더하기", title(source), row.title),
    );
    Ok(Answer::of(hub.change(change)?, |page| text(page, "id").to_owned()))
}

fn set(hub: &Hub, row: &Set) -> Result<Answer> {
    let page = show(hub, row.row)?;
    let (Some(source_id), Some(database)) = (page["sourceId"].as_str(), page["parentId"].as_str()) else {
        return Err(Failure::usage("데이터베이스의 행이 아닙니다"));
    };
    let database = hub.get(&format!("/databases/{database}"), &[])?;
    let source = pick(items(&database, "sources"), "title", source_id, "소스")?;
    let properties = properties(source);
    let values = values_of(&properties, &row.values)?;
    let shown = values.iter().map(|(id, value)| {
        let property = properties
            .iter()
            .find(|property| text(property, "id") == id)
            .unwrap_or(&Value::Null);
        let shown = if value.is_null() {
            "비우기".to_owned()
        } else {
            show_value(property, value)
        };
        format!("{} = {shown}", text(property, "name"))
    });
    let shown = shown.collect::<Vec<_>>().join(", ");
    let path = format!("/pages/{}/values", row.row);
    let change = Change::new(
        Method::PATCH,
        path,
        json!({ "values": values }),
        format!("'{}' 의 {shown}", title(&page)),
    );
    Ok(Answer::of(hub.change(change)?, |_| format!("고쳤습니다: {shown}")))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn known() -> Vec<Value> {
        let property = |id: &str, name: &str, kind: &str| json!({ "id": id, "name": name, "type": kind, "options": [], "deletedAt": null });
        let mut state = property("s", "상태", "status");
        state["options"] = json!([{ "id": "o1", "name": "시작 전" }, { "id": "o2", "name": "완료" }]);
        vec![
            property("t", "이름", "title"),
            state,
            property("n", "값", "number"),
            property("e", "a=b", "text"),
            property("d", "기한", "date"),
            property("f", "합", "formula"),
        ]
    }

    #[test]
    fn reads_values_by_the_kind_of_the_property() {
        let value = |given: &str| values_of(&known(), &[given.to_owned()]).map(|values| Value::Object(values).to_string());
        assert_eq!(value("상태=완료").unwrap(), r#"{"s":{"select":"o2"}}"#);
        assert_eq!(value("값=12.5").unwrap(), r#"{"n":{"number":12.5}}"#);
        assert_eq!(value("값=").unwrap(), r#"{"n":null}"#);
        assert_eq!(value("값:={\"number\":1}").unwrap(), r#"{"n":{"number":1}}"#);
        assert_eq!(value("a=b=c=d").unwrap(), r#"{"e":{"text":"c=d"}}"#);
        assert_eq!(
            value("기한=2027-02-03..2027-02-05").unwrap(),
            r#"{"d":{"date":{"from":"2027-02-03","to":"2027-02-05"}}}"#
        );
        for (wrong, exit) in [
            ("상태=없음", Exit::Missing),
            ("없음=1", Exit::Missing),
            ("값=많이", Exit::Usage),
            ("기한=내일", Exit::Usage),
            ("합=1", Exit::Usage),
            ("이름=x", Exit::Usage),
            ("값", Exit::Usage),
        ] {
            assert_eq!(value(wrong).unwrap_err().exit, exit, "{wrong}");
        }
    }

    #[test]
    fn makes_conditions_and_sorts() {
        let known = known();
        assert_eq!(
            condition_of(&known, "상태=시작 전, 완료").unwrap(),
            json!({ "propertyId": "s", "operator": "any_of", "value": ["o1", "o2"] })
        );
        assert_eq!(
            condition_of(&known, "값=").unwrap(),
            json!({ "propertyId": "n", "operator": "empty" })
        );
        assert_eq!(
            sort_of(&known, "기한:desc").unwrap(),
            json!({ "propertyId": "d", "direction": "desc" })
        );
        assert_eq!(sort_of(&known, "이름").unwrap(), json!({ "field": "title", "direction": "asc" }));
    }

    #[test]
    fn words_values() {
        let known = known();
        assert_eq!(show_value(&known[1], &json!({ "select": "o1" })), "시작 전");
        assert_eq!(show_value(&known[5], &json!({ "formula": { "number": 3 } })), "3");
        assert_eq!(
            show_value(&known[4], &json!({ "date": { "from": "2027-02-03", "to": null } })),
            "2027-02-03"
        );
    }
}
