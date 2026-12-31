use memo_core::{Body, BodyPoint};
use serde_json::{Value, json};

fn table(rows: usize, columns: usize) -> Value {
    let cell =
        |text: String| json!({ "type": "tableCell", "content": [{ "type": "paragraph", "content": [{ "type": "text", "text": text }] }] });
    let rows: Vec<_> = (0..rows)
        .map(|row| json!({ "type": "tableRow", "content": (0..columns).map(|column| cell(format!("{row}{column}"))).collect::<Vec<_>>() }))
        .collect();
    json!({ "type": "table", "content": rows })
}

fn with_table() -> (Body, String) {
    let body = Body::open(Vec::new()).unwrap();
    let first = body.lines()[0].key.clone();
    body.insert_block(first, table(2, 2).to_string()).unwrap();
    let key = body.lines()[0].key.clone();
    (body, key)
}

fn texts(body: &Body, key: &str) -> Vec<String> {
    let parts = body.parts(key.to_owned());
    parts
        .iter()
        .map(|part| body.open_part(key.to_owned(), part.id.clone()).unwrap())
        .map(|part| {
            part.lines()
                .iter()
                .flat_map(|line| &line.runs)
                .map(|run| run.text.as_str())
                .collect()
        })
        .collect()
}

#[test]
fn a_cell_is_written_like_a_text() {
    let (body, key) = with_table();
    let parts = body.parts(key.clone());
    assert_eq!(
        parts.iter().map(|part| part.path.clone()).collect::<Vec<_>>(),
        [[0, 0], [0, 1], [1, 0], [1, 1]]
    );
    let cell = body.open_part(key.clone(), parts[1].id.clone()).unwrap();
    let line = cell.lines()[0].key.clone();
    let change = cell.insert_text(BodyPoint { key: line, at: 2 }, "!\nnext".to_owned(), Vec::new());
    assert!(change.update.is_some());
    assert_eq!(cell.lines().len(), 2);
    assert_eq!(texts(&body, &key), ["00", "01!next", "10", "11"]);
}

#[test]
fn a_change_of_the_lines_around_keeps_what_a_cell_has_got() {
    let (body, key) = with_table();
    let cell = body.open_part(key.clone(), body.parts(key.clone())[0].id.clone()).unwrap();
    let line = cell.lines()[0].key.clone();
    cell.insert_text(BodyPoint { key: line, at: 0 }, "a".to_owned(), Vec::new());
    let change = body.append_paragraph();
    assert_eq!(change.splice.unwrap().start, 0);
    assert_eq!(texts(&body, &key)[0], "a00");
    assert!(body.refresh().splice.is_none());
    body.undo();
    body.undo();
    assert_eq!(texts(&body, &key)[0], "00");
    assert!(cell.refresh().splice.is_some());
}

#[test]
fn a_row_more_leaves_the_cells_that_are_there() {
    let (body, key) = with_table();
    let before = body.parts(key.clone());
    let mut wanted: Value = serde_json::from_str(body.lines()[0].content.as_ref().unwrap()).unwrap();
    let row = json!({ "type": "tableRow", "content": [{ "type": "tableCell", "content": [{ "type": "paragraph" }] }, { "type": "tableCell", "content": [{ "type": "paragraph" }] }] });
    wanted["content"].as_array_mut().unwrap().insert(1, row);
    body.exchange_block(key.clone(), wanted.to_string()).unwrap();
    let after = body.parts(key.clone());
    assert_eq!(after.len(), 6);
    assert_eq!(
        [&after[0].id, &after[1].id, &after[4].id, &after[5].id],
        [&before[0].id, &before[1].id, &before[2].id, &before[3].id]
    );
    assert_eq!(texts(&body, &key), ["00", "01", "", "", "10", "11"]);
}

#[test]
fn a_block_goes_away() {
    let (body, key) = with_table();
    body.remove_block(key);
    assert_eq!(body.lines().len(), 1);
    assert_eq!(body.snippet(), "");
}

fn written(texts: &[&str]) -> Body {
    let body = Body::open(Vec::new()).unwrap();
    let blocks: Vec<_> = texts.iter().map(|text| paragraph(text)).collect();
    let first = body.lines()[0].key.clone();
    body.exchange_blocks(first.clone(), first, 0, Value::from(blocks).to_string())
        .unwrap();
    body
}

fn paragraph(text: &str) -> Value {
    json!({ "type": "paragraph", "content": [{ "type": "text", "text": text }] })
}

fn shown(body: &Body) -> Vec<String> {
    let text = |line: &memo_core::BodyLine| line.runs.iter().map(|run| run.text.as_str()).collect::<String>();
    body.lines()
        .iter()
        .map(|line| format!("{}{}", "-".repeat(line.path.len()), text(line)))
        .collect()
}

#[test]
fn blocks_move_and_are_copied() {
    let body = written(&["a", "b", "c", "d"]);
    let keys: Vec<_> = body.lines().iter().map(|line| line.key.clone()).collect();
    body.move_lines(keys[2].clone(), keys[3].clone(), 0, keys[0].clone(), false, 0);
    assert_eq!(shown(&body), ["c", "d", "a", "b"]);
    body.move_lines(keys[2].clone(), keys[2].clone(), 0, keys[1].clone(), true, 0);
    assert_eq!(shown(&body), ["d", "a", "b", "c"]);
    body.undo();
    assert_eq!(shown(&body), ["c", "d", "a", "b"]);

    body.set_list(keys[0].clone(), keys[1].clone(), Some("bulletList".to_owned()));
    let list = body.blocks(keys[0].clone(), keys[1].clone(), 0);
    body.insert_blocks(keys[1].clone(), 0, list).unwrap();
    assert_eq!(shown(&body), ["c", "d", "-a", "-b", "-a", "-b"]);
    let names: std::collections::HashSet<_> = body.lines().iter().map(|line| line.key.clone()).collect();
    assert_eq!(names.len(), 6);
    body.move_lines(keys[1].clone(), keys[1].clone(), 0, keys[0].clone(), false, 0);
    assert_eq!(shown(&body), ["c", "d", "-b", "-a", "-a", "-b"]);
    body.undo();
    body.move_lines(keys[3].clone(), keys[3].clone(), 0, keys[1].clone(), false, 0);
    assert_eq!(shown(&body), ["c", "-a", "d", "-b", "-a", "-b"]);

    body.set_list(keys[3].clone(), keys[3].clone(), Some("taskList".to_owned()));
    body.move_lines(keys[3].clone(), keys[3].clone(), 0, keys[0].clone(), true, 0);
    let moved = &body.lines()[2];
    assert_eq!(
        (moved.path[0].kind.as_str(), moved.path[0].list.as_deref()),
        ("listItem", Some("bulletList"))
    );
    assert!(!moved.path[0].attributes.contains("checked"));
}

#[test]
fn a_block_goes_into_columns() {
    let body = written(&["a", "b"]);
    let key = body.lines()[0].key.clone();
    let mut blocks: Value = serde_json::from_str(&body.blocks(key.clone(), key.clone(), 0)).unwrap();
    let columns = json!([{ "type": "columnList", "content": [
        { "type": "column", "content": blocks.as_array_mut().unwrap() },
        { "type": "column", "content": [{ "type": "paragraph" }] }
    ] }]);
    body.exchange_blocks(key.clone(), key, 0, columns.to_string()).unwrap();
    assert_eq!(body.lines()[0].kind, "columnList");
    assert_eq!(texts(&body, &body.lines()[0].key), ["a", ""]);
}

#[test]
fn looks_are_changed_in_one_step() {
    let body = written(&["abcd"]);
    let key = body.lines()[0].key.clone();
    let at = |at| BodyPoint { key: key.clone(), at };
    let style = |attributes: &str| Some(attributes.to_owned());
    body.begin_step();
    body.set_mark(at(0), at(3), "textStyle".to_owned(), style(r#"{"color":"red"}"#));
    body.set_mark(at(1), at(4), "textStyle".to_owned(), style(r#"{"fontFamily":"mono"}"#));
    body.set_mark(at(0), at(1), "textStyle".to_owned(), style(r#"{"color":null}"#));
    body.end_step();
    let runs: Vec<_> = body.lines()[0].runs.iter().map(|run| (run.text.clone(), run.marks.len())).collect();
    assert_eq!(runs, [("a".to_owned(), 0), ("bc".to_owned(), 1), ("d".to_owned(), 1)]);
    assert!(body.lines()[0].runs[1].marks[0].attributes.contains("red"));
    body.undo();
    assert_eq!(body.lines()[0].runs.len(), 1);
    body.set_list(key.clone(), key.clone(), Some("bulletList".to_owned()));
    body.set_list_attributes(key.clone(), r#"{"style":"dash"}"#.to_owned());
    assert_eq!(body.lines()[0].path[0].list_attributes, r#"{"style":"dash"}"#);
}

#[test]
fn a_copied_item_stays_in_its_list() {
    let body = written(&["a", "b", "c"]);
    let keys: Vec<_> = body.lines().iter().map(|line| line.key.clone()).collect();
    body.set_list(keys[0].clone(), keys[1].clone(), Some("orderedList".to_owned()));
    let item = body.blocks(keys[0].clone(), keys[0].clone(), 0);
    body.insert_blocks(keys[0].clone(), 0, item).unwrap();
    assert_eq!(shown(&body), ["-a", "-a", "-b", "c"]);
    let places: Vec<_> = body.lines()[..3].iter().map(|line| line.path[0].place).collect();
    assert_eq!(places, [0, 1, 2]);
    body.exchange_blocks(keys[0].clone(), keys[1].clone(), 0, "[]".to_owned()).unwrap();
    assert_eq!(shown(&body), ["c"]);
    body.exchange_blocks(keys[2].clone(), keys[2].clone(), 0, "[]".to_owned()).unwrap();
    assert_eq!(shown(&body), [""]);
}

#[test]
fn markdown_becomes_blocks() {
    let text = "# 제목\n\n글 **굵게** [집](https://example.com) [나쁨](javascript:a) #할일\n\n- 하나\n  - 둘\n- [x] 셋\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n> [기사](https://example.com/a \"bookmark\")\n>\n> 요약\n\n```rust\nlet a = 1;\n```\n\n---\n";
    let blocks: Value = serde_json::from_str(&memo_core::read_markdown(text).unwrap()).unwrap();
    let kinds: Vec<_> = blocks
        .as_array()
        .unwrap()
        .iter()
        .map(|block| block["type"].as_str().unwrap())
        .collect();
    assert_eq!(
        kinds,
        [
            "heading",
            "paragraph",
            "bulletList",
            "taskList",
            "table",
            "bookmark",
            "codeBlock",
            "horizontalRule"
        ]
    );
    assert_eq!(blocks[5]["attrs"]["description"], "요약");
    assert!(!blocks.to_string().contains("javascript"));
    let body = Body::open(Vec::new()).unwrap();
    let key = body.lines()[0].key.clone();
    body.exchange_blocks(key.clone(), key, 0, blocks.to_string()).unwrap();
    assert_eq!(body.tags(), ["할일"]);
}

#[test]
fn copied_blocks_are_pasted() {
    let body = written(&["abcd", "ef", "gh"]);
    let keys: Vec<_> = body.lines().iter().map(|line| line.key.clone()).collect();
    let at = |line: usize, at| BodyPoint {
        key: keys[line].clone(),
        at,
    };
    let letters = body.copy(at(0, 1), at(0, 3));
    body.paste(at(1, 1), at(1, 1), letters).unwrap();
    assert_eq!(shown(&body), ["abcd", "ebcf", "gh"]);

    body.set_list(keys[0].clone(), keys[1].clone(), Some("bulletList".to_owned()));
    let items = body.copy(at(0, 2), at(1, 4));
    body.paste(at(2, 1), at(2, 1), items.clone()).unwrap();
    assert_eq!(shown(&body), ["-abcd", "-ebcf", "g", "-cd", "-ebcf", "h"]);
    body.undo();
    body.paste(at(2, 0), at(2, 2), items.clone()).unwrap();
    assert_eq!(shown(&body), ["-abcd", "-ebcf", "-cd", "-ebcf"]);
    body.undo();
    body.paste(at(1, 0), at(1, 4), items).unwrap();
    assert_eq!(shown(&body), ["-abcd", "-cd", "-ebcf", "gh"]);

    let body = written(&["", "z"]);
    let first = BodyPoint {
        key: body.lines()[0].key.clone(),
        at: 0,
    };
    let markdown = memo_core::read_markdown("# a\n\nb").unwrap();
    body.paste(first.clone(), first, markdown).unwrap();
    assert_eq!(shown(&body), ["a", "b", "z"]);
    assert_eq!(body.lines()[0].kind, "heading");
}

#[test]
fn a_shared_block_is_found_wherever_it_stands() {
    let body = Body::open(Vec::new()).unwrap();
    let text = |text: &str| json!([{ "type": "paragraph", "content": [{ "type": "text", "text": text }] }]);
    let shared = json!({ "type": "syncedBlock", "attrs": { "id": "one" }, "content": text("shared") });
    let copy = json!({ "type": "syncedBlock", "attrs": { "id": "two", "sourcePageId": "page", "sourceBlockId": "one" } });
    let columns = json!({ "type": "columnList", "content": [
        { "type": "column", "content": [copy] },
        { "type": "column", "content": [shared] },
    ] });
    body.insert_block(body.lines()[0].key.clone(), columns.to_string()).unwrap();
    assert!(body.has_shared("one".to_owned()));
    assert!(!body.has_shared("two".to_owned()));
    let lines = body.open_shared("one".to_owned()).unwrap().lines();
    assert_eq!(lines[0].runs[0].text, "shared");
}
