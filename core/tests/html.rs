use memo_core::{read_html, read_markdown, write_html};
use serde_json::{Value, json};

fn read(html: &str) -> Value {
    serde_json::from_str(&read_html(html)).unwrap()
}

fn line(text: &str) -> Value {
    json!({ "type": "paragraph", "content": [{ "type": "text", "text": text }] })
}

#[test]
fn what_is_written_reads_the_same() {
    let markdown = "# 제목\n\n**굵게** `코드` [글](https://gumyo.net)\n\n- 하나\n  - 둘\n\n3. 셋\n\n- [x] 끝\n- [ ] 남음\n\n> 인용\n\n```rust\nfn a() {}\n\n  <b>\n```\n\n---\n\n| 가 | 나 |\n|---|---|\n| 1 | 2 |\n\n<details>\n<summary>접기</summary>\n\n안\n\n</details>\n\n$$\nx < 1\n$$\n\n글 #태그 $a$";
    let mut blocks: Value = serde_json::from_str(&read_markdown(markdown).unwrap()).unwrap();
    // The web finds these by the cells.
    blocks
        .as_array_mut()
        .unwrap()
        .iter_mut()
        .filter(|block| block["type"] == "table")
        .for_each(|table| {
            table.as_object_mut().unwrap().remove("attrs");
        });
    assert_eq!(read(&write_html(&blocks.to_string())), blocks);
}

#[test]
fn the_blocks_of_the_web_come_along() {
    let html = r#"<meta charset='utf-8'><div data-body-values="{&quot;color&quot;:&quot;blue&quot;}" data-body-node="callout" data-pm-slice="0 0 []"><p data-ink="red" data-block-id="a">두  칸 <mark data-paint="green">칠</mark><span data-body-values="{&quot;name&quot;:&quot;일&quot;}" data-body-node="tag"></span></p></div><div data-body-node="columnList"><div data-body-values="{&quot;width&quot;:0.3}" data-body-node="column" style="flex-grow: 30"><p>왼쪽</p></div><div data-body-node="column"><p>오른쪽</p></div></div><div data-body-node="image"></div>"#;
    assert_eq!(
        read(html),
        json!([
            { "type": "callout", "attrs": { "color": "blue" }, "content": [
                { "type": "paragraph", "attrs": { "color": "red" }, "content": [
                    { "type": "text", "text": "두  칸 " },
                    { "type": "text", "text": "칠", "marks": [{ "type": "highlight", "attrs": { "color": "green" } }] },
                    { "type": "tag", "attrs": { "name": "일" } },
                ] },
            ] },
            { "type": "columnList", "content": [
                { "type": "column", "attrs": { "width": 0.3 }, "content": [line("왼쪽")] },
                { "type": "column", "content": [line("오른쪽")] },
            ] },
        ])
    );
}

#[test]
fn pages_of_others_lose_their_looks_and_keep_their_text() {
    let html = r#"<html><head><style>p { color: red }</style></head><body>
        <!--StartFragment--><b style="font-weight:normal;"><p style="color: #f00"><span style="font-weight: 700">굵게</span> 와
        <a href="javascript:alert(1)">나쁜 링크</a></p></b>
        <div>상자 <div>안쪽</div> 뒤</div>
        <ul><li>하나</li><ul><li>둘</li></ul></ul>
        <h6>작은 제목</h6><img src="https://a.b/c.png">
        <!--EndFragment--></body></html>"#;
    assert_eq!(
        read(html),
        json!([
            { "type": "paragraph", "content": [
                { "type": "text", "text": "굵게", "marks": [{ "type": "bold" }] },
                { "type": "text", "text": " 와 나쁜 링크" },
            ] },
            line("상자"),
            line("안쪽"),
            line("뒤"),
            { "type": "bulletList", "content": [
                { "type": "listItem", "content": [
                    line("하나"),
                    { "type": "bulletList", "content": [{ "type": "listItem", "content": [line("둘")] }] },
                ] },
            ] },
            line("작은 제목"),
        ])
    );
}

#[test]
fn deep_pages_are_read_as_letters() {
    let deep = format!("{}끝{}", "<div><ul><li>".repeat(300), "</li></ul></div>".repeat(300));
    assert!(read_html(&deep).contains('끝'));
}
