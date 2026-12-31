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
