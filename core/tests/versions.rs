use memo_core::{AuthorSearch, Body, compare_bodies, read_markdown};

fn write(markdown: &str) -> Vec<u8> {
    let body = Body::open(Vec::new()).unwrap();
    let key = body.lines()[0].key.clone();
    body.exchange_blocks(key.clone(), key, 0, read_markdown(markdown).unwrap()).unwrap();
    body.encode()
}

/// The text of each line behind a sign for what has become of it. What has changed as a whole gives its sign to everything in it.
fn outline(body: &Body) -> Vec<String> {
    let find = |attributes: &str| match attributes {
        _ if attributes.contains(r#""change":"added""#) => Some('+'),
        _ if attributes.contains(r#""change":"removed""#) => Some('-'),
        _ if attributes.contains(r#""change":"same""#) => Some('='),
        _ => None,
    };
    let lines = body.lines();
    let outline = lines.iter().map(|line| {
        let sign = line
            .path
            .iter()
            .map(|container| &container.attributes)
            .chain([&line.attributes])
            .find_map(|it| find(it));
        let text: String = line.runs.iter().map(|run| &*run.text).collect();
        format!("{}{text}", sign.unwrap_or(' '))
    });
    outline.collect()
}

#[test]
fn two_states_are_put_together_line_by_line() {
    let earlier = write("# 장보기\n\n- 우유\n- 빵\n- 달걀\n\n그대로\n\n지울 줄");
    let later = write("# 장보기\n\n- 우유\n- 사과\n- 달걀\n\n그대로\n\n새 줄\n\n끝");
    let comparison = compare_bodies(Some(earlier.clone()), later.clone()).unwrap();
    assert_eq!(
        outline(&comparison.body),
        ["=장보기", "=우유", "-빵", "+사과", "=달걀", "=그대로", "-지울 줄", "+새 줄", "+끝"]
    );
    assert_eq!(outline(&comparison.changed), ["-빵", "+사과", "-지울 줄", "+새 줄", "+끝"]);
    assert_eq!((comparison.added_lines, comparison.removed_lines), (3, 2));

    let same = compare_bodies(Some(later.clone()), later.clone()).unwrap();
    assert_eq!((same.added_lines, same.removed_lines), (0, 0));
    assert!(
        outline(&compare_bodies(None, later).unwrap().body)
            .iter()
            .all(|line| line.starts_with(' '))
    );
}

#[test]
fn what_is_below_an_item_is_compared_with_its_line_kept() {
    let earlier = write("- 여행\n    - 숙소\n    - 표");
    let later = write("- 여행\n    - 숙소\n    - 렌터카");
    let comparison = compare_bodies(Some(earlier), later).unwrap();
    assert_eq!(outline(&comparison.body), [" 여행", "=숙소", "-표", "+렌터카"]);
    assert_eq!(outline(&comparison.changed), [" 여행", "-표", "+렌터카"]);
}

#[test]
fn a_changed_row_of_a_table_keeps_the_names_of_its_columns() {
    let earlier = write("| 이름 | 값 |\n| --- | --- |\n| 하나 | 1 |\n| 둘 | 2 |");
    let later = write("| 이름 | 값 |\n| --- | --- |\n| 하나 | 1 |\n| 둘 | 3 |");
    let comparison = compare_bodies(Some(earlier), later).unwrap();
    assert_eq!((comparison.added_lines, comparison.removed_lines), (1, 1));
    let table = comparison.changed.lines()[0].content.clone().unwrap();
    assert!(table.contains("이름") && !table.contains("하나"));
    assert!(table.contains("removed") && table.contains("added"));
}

#[test]
fn a_line_belongs_to_whoever_has_left_the_first_version_with_it() {
    let name = |name: &str| Some(name.to_owned());
    let search = AuthorSearch::new(write("하나\n\n둘\n\n셋\n\n넷"), name("지우")).unwrap();
    search.read_earlier(write("하나\n\n둘\n\n셋"), name("하준")).unwrap();
    search.read_earlier(write("하나\n\n둘"), name("지우")).unwrap();
    search.read_earlier(write("하나"), None).unwrap();
    assert!(search.is_open());
    let found = search.finish().unwrap();
    assert_eq!(found.authors, ["지우", "하준"]);
    let authors: Vec<_> = found.body.lines().iter().map(|line| line.attributes.clone()).collect();
    assert!(!authors[0].contains("author"));
    assert!(authors[1].contains(r#""author":0"#) && authors[2].contains(r#""author":1"#) && authors[3].contains(r#""author":0"#));
}
