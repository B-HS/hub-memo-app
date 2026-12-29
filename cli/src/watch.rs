use std::{
    io::{Write as _, stderr},
    thread::sleep,
    time::Duration,
};

use serde_json::{Value, json};

use crate::{
    api::Hub,
    args::Watch,
    failure::{Exit, Result},
    output::{items, line, text},
};

const BATCH: &str = "500";

/// Writes a line for everything that changes, until somebody stops it.
pub fn watch(hub: &Hub, watch: &Watch) -> Result<()> {
    let mut cursor = match &watch.cursor {
        Some(cursor) => cursor.clone(),
        None => catch_up(hub)?,
    };
    line(&json!({ "type": "cursor", "cursor": cursor }).to_string())?;
    loop {
        if !watch.once {
            sleep(Duration::from_secs(watch.interval));
        }
        match report(hub, &mut cursor) {
            Ok(()) => {}
            // The way to the hub comes back, and nothing is lost meanwhile.
            Err(failure) if !watch.once && matches!(failure.exit, Exit::Unreachable | Exit::Limited) => {
                let _ = writeln!(stderr(), "{failure}");
            }
            Err(failure) => return Err(failure),
        }
        if watch.once {
            return Ok(());
        }
    }
}

fn read(hub: &Hub, cursor: Option<&str>) -> Result<Value> {
    let mut query = vec![("limit", BATCH.to_owned())];
    query.extend(cursor.map(|cursor| ("cursor", cursor.to_owned())));
    hub.get("/changes", &query)
}

/// Skips what is there already.
fn catch_up(hub: &Hub) -> Result<String> {
    let mut cursor: Option<String> = None;
    loop {
        let changes = read(hub, cursor.as_deref())?;
        let next = text(&changes, "nextCursor").to_owned();
        if changes["hasMore"] != true {
            return Ok(next);
        }
        cursor = Some(next);
    }
}

fn report(hub: &Hub, cursor: &mut String) -> Result<()> {
    loop {
        let changes = read(hub, Some(cursor))?;
        for event in events(&changes) {
            line(&event.to_string())?;
        }
        let next = text(&changes, "nextCursor");
        if next != cursor {
            // Whoever starts again with this misses nothing.
            next.clone_into(cursor);
            line(&json!({ "type": "cursor", "cursor": cursor }).to_string())?;
        }
        if changes["hasMore"] != true {
            return Ok(());
        }
    }
}

fn events(changes: &Value) -> Vec<Value> {
    let mut events = Vec::new();
    let mut add_pages = |found: &Value| {
        for page in items(found, "pages") {
            let mut event = json!({ "type": "page", "page": page });
            let values = &found["values"][text(page, "id")];
            if !values.is_null() {
                event["values"] = values.clone();
            }
            events.push(event);
        }
    };
    add_pages(changes);
    for received in items(changes, "received") {
        add_pages(received);
    }
    let kinds = [("sources", "source"), ("views", "view"), ("schedules", "schedule")];
    for (field, kind) in kinds {
        events.extend(items(changes, field).iter().map(|thing| json!({ "type": kind, kind: thing })));
    }
    events.extend(
        items(changes, "deleted")
            .iter()
            .map(|gone| json!({ "type": "deleted", "entity": gone["entity"], "id": gone["id"] })),
    );
    events
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn makes_a_line_of_everything() {
        let changes = json!({
            "pages": [{ "id": "a" }, { "id": "b" }],
            "values": { "b": { "x": { "number": 1 } } },
            "sources": [{ "id": "s" }],
            "deleted": [{ "entity": "page", "id": "c" }],
            "received": [{ "pages": [{ "id": "d" }], "values": {} }],
        });
        let events = events(&changes);
        let kinds: Vec<_> = events.iter().map(|event| text(event, "type")).collect();
        assert_eq!(kinds, ["page", "page", "page", "source", "deleted"]);
        assert_eq!(events[1]["values"]["x"]["number"], 1);
        assert_eq!(events[4], json!({ "type": "deleted", "entity": "page", "id": "c" }));
    }
}
