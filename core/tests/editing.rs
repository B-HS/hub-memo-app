use memo_core::{Body, BodyChange, BodyPoint};

fn body(text: &str) -> Body {
    let body = Body::open(Vec::new()).unwrap();
    let key = body.lines()[0].key.clone();
    body.insert_text(BodyPoint { key, at: 0 }, text.to_owned(), Vec::new());
    body
}

fn key(body: &Body, index: usize) -> String {
    body.lines()[index].key.clone()
}

fn at(body: &Body, index: usize, at: u32) -> BodyPoint {
    BodyPoint { key: key(body, index), at }
}

/// One line for each, with a letter for everything that it lies in.
fn outline(body: &Body) -> Vec<String> {
    let lines = body.lines();
    let outline = lines.iter().map(|line| {
        let is_head = line.path.last().is_some_and(|last| last.list.is_some() && last.key == line.key);
        let count = line.path.len();
        let path: String = line
            .path
            .iter()
            .enumerate()
            .map(|(index, container)| match container.list.as_deref() {
                Some(_) if !(is_head && index + 1 == count) => ' ',
                Some("orderedList") => '1',
                Some("taskList") if container.attributes.contains("true") => 'x',
                Some("taskList") => 'o',
                Some(_) => '-',
                None => container.kind.chars().next().unwrap(),
            })
            .collect();
        let text: String = line
            .runs
            .iter()
            .map(|run| if run.atom.is_some() { "|" } else { &run.text })
            .collect();
        let kind = match &*line.kind {
            "paragraph" => "",
            "heading" => "# ",
            "codeBlock" => "` ",
            "detailsSummary" => "> ",
            other => other,
        };
        format!("{path}{kind}{text}")
    });
    outline.collect()
}

fn check(body: &Body, expected: &[&str]) {
    assert_eq!(outline(body), expected);
    // Another device sees the same.
    let other = Body::open(vec![body.encode()]).unwrap();
    assert_eq!(outline(&other), expected);
}

#[test]
fn writes_lines_and_joins_them() {
    let body = body("하나\n둘\n셋");
    check(&body, &["하나", "둘", "셋"]);
    body.split(at(&body, 1, 1));
    check(&body, &["하나", "둘", "", "셋"]);
    body.join_back(key(&body, 3));
    check(&body, &["하나", "둘", "셋"]);
    let change = body.remove(at(&body, 0, 1), at(&body, 2, 0));
    check(&body, &["하셋"]);
    assert_eq!(change.caret.unwrap().at, 1);
}

#[test]
fn counts_letters_as_the_system_does() {
    let body = body("가😀나");
    body.replace(at(&body, 0, 3), 1, "다".to_owned(), Vec::new());
    check(&body, &["가😀다"]);
}

#[test]
fn text_stays_with_its_name_when_a_line_comes_before_it() {
    let body = body("제목");
    let name = key(&body, 0);
    body.split(at(&body, 0, 0));
    check(&body, &["", "제목"]);
    assert_eq!(key(&body, 1), name);
}

#[test]
fn lists_nest_and_come_out_again() {
    let body = body("하나\n둘\n셋\n넷");
    body.set_list(key(&body, 0), key(&body, 3), Some("taskList".to_owned()));
    check(&body, &["o하나", "o둘", "o셋", "o넷"]);
    body.indent(key(&body, 1));
    body.indent(key(&body, 2));
    body.indent(key(&body, 2));
    check(&body, &["o하나", " o둘", "  o셋", "o넷"]);
    body.outdent(key(&body, 1));
    check(&body, &["o하나", "o둘", " o셋", "o넷"]);
    body.set_attributes(key(&body, 1), r#"{"checked":true}"#.to_owned());
    check(&body, &["o하나", "x둘", " o셋", "o넷"]);
    body.split(at(&body, 1, 1));
    check(&body, &["o하나", "x둘", "o", " o셋", "o넷"]);
    body.split(at(&body, 2, 0));
    check(&body, &["o하나", "x둘", "", "o셋", "o넷"]);
    body.set_list(key(&body, 3), key(&body, 3), Some("bulletList".to_owned()));
    check(&body, &["o하나", "x둘", "", "-셋", "o넷"]);
    body.set_kind(key(&body, 4), key(&body, 4), "heading".to_owned(), r#"{"level":1}"#.to_owned());
    check(&body, &["o하나", "x둘", "", "-셋", "# 넷"]);
}

#[test]
fn what_lay_below_a_deleted_item_moves_up() {
    let body = body("가\n나\n다\n라");
    body.set_list(key(&body, 1), key(&body, 3), Some("bulletList".to_owned()));
    body.indent(key(&body, 2));
    body.indent(key(&body, 3));
    check(&body, &["가", "-나", " -다", " -라"]);
    body.remove(at(&body, 0, 1), at(&body, 1, 1));
    check(&body, &["가", "-다", "-라"]);
}

#[test]
fn quotes_and_folded_blocks_open_and_close() {
    let body = body("가\n나\n다");
    body.wrap(key(&body, 1), key(&body, 1), "blockquote".to_owned());
    check(&body, &["가", "b나", "다"]);
    body.split(at(&body, 1, 1));
    check(&body, &["가", "b나", "b", "다"]);
    body.split(at(&body, 2, 0));
    check(&body, &["가", "b나", "", "다"]);
    body.wrap(key(&body, 2), key(&body, 3), "details".to_owned());
    check(&body, &["가", "b나", "d> ", "d다"]);
    let summary = key(&body, 2);
    body.replace(
        BodyPoint {
            key: summary.clone(),
            at: 0,
        },
        0,
        "접기".to_owned(),
        Vec::new(),
    );
    body.join_back(summary);
    check(&body, &["가", "b나", "접기", "다"]);
}

#[test]
fn code_keeps_its_lines_together() {
    let body = body("let a = 1;");
    body.set_kind(key(&body, 0), key(&body, 0), "codeBlock".to_owned(), "{}".to_owned());
    body.split(at(&body, 0, 10));
    body.replace(at(&body, 0, 11), 0, "a".to_owned(), Vec::new());
    check(&body, &["` let a = 1;\na"]);
    body.set_kind(key(&body, 0), key(&body, 0), "paragraph".to_owned(), "{}".to_owned());
    check(&body, &["let a = 1;|a"]);
}

#[test]
fn undoes_only_what_was_written_here() {
    let body = body("하나");
    let other = Body::open(vec![body.encode()]).unwrap();
    let theirs = other.replace(at(&other, 0, 0), 0, "남이 쓴 ".to_owned(), Vec::new());
    body.replace(at(&body, 0, 2), 0, " 둘".to_owned(), Vec::new());
    body.apply(theirs.update.unwrap()).unwrap();
    check(&body, &["남이 쓴 하나 둘"]);
    let change = body.undo();
    check(&body, &["남이 쓴 하나"]);
    other.apply(change.update.unwrap()).unwrap();
    body.redo();
    check(&body, &["남이 쓴 하나 둘"]);
    body.set_kind(key(&body, 0), key(&body, 0), "heading".to_owned(), r#"{"level":2}"#.to_owned());
    body.undo();
    check(&body, &["남이 쓴 하나 둘"]);
}

#[test]
fn both_devices_keep_what_they_wrote_offline() {
    let one = body("회의는 세 시");
    let other = Body::open(vec![one.encode()]).unwrap();
    let ours = one.replace(at(&one, 0, 4), 1, "네".to_owned(), Vec::new());
    let marks = other.set_mark(at(&other, 0, 0), at(&other, 0, 2), "bold".to_owned(), Some("{}".to_owned()));
    let theirs = other.split(at(&other, 0, 7));
    one.apply(marks.update.unwrap()).unwrap();
    let BodyChange { splice, .. } = one.apply(theirs.update.unwrap()).unwrap();
    other.apply(ours.update.unwrap()).unwrap();
    check(&one, &["회의는 네 시", ""]);
    check(&other, &["회의는 네 시", ""]);
    assert_eq!(one.lines()[0].runs[0].marks[0].kind, "bold");
    assert_eq!(splice.unwrap().lines.len(), 1);
}
