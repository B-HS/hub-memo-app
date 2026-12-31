//! Reads a page of the web, or of another application, as the blocks of a memo. What a memo has no block for stays there as text.

use ego_tree::NodeRef;
use scraper::{Html, node::Element, node::Node as Part};
use serde_json::{Value, json};

use crate::{
    markdown::paragraph,
    node::{Mark, Node},
};

/// The same order as in the hub, so that a mark that goes on stays around the others.
const MARKS: [&str; 7] = ["link", "bold", "italic", "strike", "underline", "highlight", "code"];
/// The title of a link that a quote begins with, when both of them stand for a card.
const CARD: &str = "bookmark";
/// Where Notion has the text of a page.
const NOTION_BODY: &str = "page-body";
/// What lies deeper is read as plain letters.
const MAX_DEPTH: usize = 200;

/// A page as it is written. The addresses in the blocks still lead to where the page was, and `media` stands for a file of an Evernote note.
#[derive(Clone, Debug, uniffi::Record)]
pub struct ReadPage {
    pub title: String,
    pub blocks: String,
}

type Tag<'a> = NodeRef<'a, Part>;

#[uniffi::export]
pub fn read_page(html: &str) -> ReadPage {
    let document = Html::parse_document(html);
    let root = document.tree.root();
    let title = find(root, &|element| element.name() == "title").or_else(|| find(root, &|element| element.name() == "h1"));
    let body = find(root, &|element| has_class(element, NOTION_BODY)).unwrap_or(root);
    let blocks = read_blocks(&body.children().collect::<Vec<_>>(), 0);
    ReadPage {
        title: title.map_or_default(|title| tidy(&text_of(title))),
        blocks: blocks.iter().map(Node::to_json).collect::<Value>().to_string(),
    }
}

fn tidy(text: &str) -> String {
    text.split_ascii_whitespace().collect::<Vec<_>>().join(" ")
}

fn text_of(part: Tag<'_>) -> String {
    part.descendants()
        .filter_map(|part| part.value().as_text())
        .map(|text| &**text)
        .collect()
}

fn find<'a>(part: Tag<'a>, is_wanted: &dyn Fn(&Element) -> bool) -> Option<Tag<'a>> {
    part.descendants().find(|part| part.value().as_element().is_some_and(is_wanted))
}

fn has_class(element: &Element, name: &str) -> bool {
    element.classes().any(|class| class == name)
}

fn name_of(part: Tag<'_>) -> &str {
    part.value().as_element().map_or("", |element| element.name())
}

fn style_of(element: &Element) -> String {
    element
        .attr("style")
        .unwrap_or_default()
        .chars()
        .filter(|letter| !letter.is_whitespace())
        .collect::<String>()
        .to_ascii_lowercase()
}

fn is_skipped(name: &str) -> bool {
    matches!(
        name,
        "head" | "script" | "style" | "title" | "meta" | "link" | "template" | "noscript" | "svg" | "colgroup" | "button" | "select"
    )
}

fn is_block_name(name: &str) -> bool {
    matches!(
        name,
        "address"
            | "article"
            | "aside"
            | "blockquote"
            | "body"
            | "center"
            | "dd"
            | "details"
            | "div"
            | "dl"
            | "dt"
            | "en-note"
            | "fieldset"
            | "figcaption"
            | "figure"
            | "footer"
            | "form"
            | "h1"
            | "h2"
            | "h3"
            | "h4"
            | "h5"
            | "h6"
            | "header"
            | "hr"
            | "html"
            | "iframe"
            | "img"
            | "li"
            | "main"
            | "nav"
            | "ol"
            | "p"
            | "pre"
            | "section"
            | "summary"
            | "table"
            | "tbody"
            | "td"
            | "tfoot"
            | "th"
            | "thead"
            | "tr"
            | "ul"
            | "video"
            | "audio"
            | "en-media"
    )
}

fn is_block(part: Tag<'_>) -> bool {
    find(part, &|element| is_block_name(element.name())).is_some()
}

fn elements(part: Tag<'_>) -> impl Iterator<Item = Tag<'_>> {
    part.children().filter(|child| child.value().is_element())
}

// Letters

fn add_mark(marks: &mut Vec<Mark>, mark: Mark) {
    if marks.iter().any(|known| known.kind == mark.kind) {
        return;
    }
    marks.push(mark);
    marks.sort_by_key(|mark| MARKS.iter().position(|kind| *kind == mark.kind));
}

fn add_marks_of(element: &Element, marks: &mut Vec<Mark>) {
    let mark = match element.name() {
        "strong" | "b" => "bold",
        "em" | "i" => "italic",
        "u" | "ins" => "underline",
        "s" | "del" | "strike" => "strike",
        "mark" => "highlight",
        "code" | "kbd" => "code",
        _ => "",
    };
    if !mark.is_empty() {
        add_mark(marks, Mark::new(mark));
    }
    if element.attr("style").is_none() {
        return;
    }
    let style = style_of(element);
    let decoration: Vec<_> = style.split(';').filter(|rule| rule.starts_with("text-decoration")).collect();
    let looks = [
        (
            ["bold", "600", "700", "800", "900"]
                .iter()
                .any(|weight| style.contains(&format!("font-weight:{weight}"))),
            "bold",
        ),
        (style.contains("font-style:italic"), "italic"),
        (decoration.iter().any(|rule| rule.contains("underline")), "underline"),
        (decoration.iter().any(|rule| rule.contains("line-through")), "strike"),
    ];
    for (_, mark) in looks.into_iter().filter(|(is_there, _)| *is_there) {
        add_mark(marks, Mark::new(mark));
    }
}

fn read_latex(part: Tag<'_>) -> Option<String> {
    let source = find(part, &|element| {
        element.name() == "annotation" && element.attr("encoding") == Some("application/x-tex")
    })?;
    Some(text_of(source).trim().to_owned())
}

fn read_inline(parts: &[Tag<'_>], marks: &[Mark], depth: usize, line: &mut Vec<Node>) {
    for part in parts {
        if let Some(text) = part.value().as_text() {
            line.push(Node::letters(text, marks.to_vec()));
            continue;
        }
        let Some(element) = part.value().as_element().filter(|element| !is_skipped(element.name())) else {
            continue;
        };
        if element.name() == "br" {
            line.push(Node::new("hardBreak"));
            continue;
        }
        if (has_class(element, "katex") || element.name() == "math")
            && let Some(latex) = read_latex(*part)
        {
            line.push(Node::new("inlineMath").with("latex", json!(latex)));
            continue;
        }
        if depth > MAX_DEPTH {
            line.push(Node::letters(&text_of(*part), marks.to_vec()));
            continue;
        }
        let mut inner = marks.to_vec();
        if element.name() == "a" {
            if let Some(address) = element.attr("href").filter(|address| !address.is_empty()) {
                add_mark(&mut inner, Mark::new("link").with("href", json!(address)));
            }
        } else {
            add_marks_of(element, &mut inner);
        }
        read_inline(&part.children().collect::<Vec<_>>(), &inner, depth + 1, line);
    }
}

/// Leaves one space between words and none at the ends of a line, as browsers show it.
fn read_line(parts: &[Tag<'_>], depth: usize) -> Vec<Node> {
    let mut found = Vec::new();
    read_inline(parts, &[], depth, &mut found);
    let mut line: Vec<Node> = Vec::new();
    for mut node in found {
        if node.is_text() {
            let mut is_space = line
                .last()
                .is_none_or(|last| &*last.kind == "hardBreak" || last.is_text() && last.text.ends_with(' '));
            let mut text = String::with_capacity(node.text.len());
            for letter in node.text.chars() {
                if letter.is_ascii_whitespace() {
                    if !is_space {
                        text.push(' ');
                    }
                    is_space = true;
                } else {
                    text.push(letter);
                    is_space = false;
                }
            }
            if text.is_empty() {
                continue;
            }
            node.text = text;
        }
        line.push(node);
    }
    while let Some(last) = line.last_mut() {
        if last.is_text() {
            last.text.truncate(last.text.trim_end().len());
        }
        if &*last.kind == "hardBreak" || last.is_text() && last.text.is_empty() {
            line.pop();
        } else {
            break;
        }
    }
    line
}

// Blocks

fn line_block(parts: &[Tag<'_>], kind: &str, depth: usize) -> Node {
    Node::new(kind).containing(read_line(parts, depth))
}

fn children(part: Tag<'_>) -> Vec<Tag<'_>> {
    part.children().collect()
}

fn read_picture(element: &Element, caption: &str) -> Vec<Node> {
    let Some(address) = element.attr("src").filter(|address| !address.is_empty()) else {
        return Vec::new();
    };
    let mut picture = Node::new("image").with("url", json!(address));
    if !caption.is_empty() {
        picture = picture.with("caption", json!(caption));
    }
    vec![picture]
}

fn read_link_of(part: Tag<'_>) -> Vec<Node> {
    let source = |part: Tag<'_>| {
        let address = part.value().as_element()?.attr("src")?;
        (!address.is_empty()).then(|| address.to_owned())
    };
    let Some(address) = source(part).or_else(|| elements(part).next().and_then(source)) else {
        return Vec::new();
    };
    let link = Mark::new("link").with("href", json!(address));
    vec![paragraph().containing(vec![Node::letters(&address, vec![link])])]
}

fn is_box(element: &Element) -> bool {
    element.name() == "input" && element.attr("type") == Some("checkbox")
}

fn read_item(item: Tag<'_>, is_task: bool, depth: usize) -> Node {
    let mut content = read_blocks(&children(item), depth + 1);
    if content.first().is_none_or(|first| &*first.kind != "paragraph") {
        content.insert(0, paragraph());
    }
    if !is_task {
        return Node::new("listItem").containing(content);
    }
    let is_checked = find(item, &is_box)
        .and_then(|found| found.value().as_element())
        .is_some_and(|found| found.attr("checked").is_some())
        || find(item, &|element| has_class(element, "checkbox-on")).is_some()
        || item
            .value()
            .as_element()
            .is_some_and(|element| style_of(element).contains("--en-checked:true"));
    Node::new("taskItem").with("checked", json!(is_checked)).containing(content)
}

/// A list may have both kinds of items, but the editor has a list of its own for each.
fn read_list(list: Tag<'_>, element: &Element, depth: usize) -> Vec<Node> {
    let is_task_list = style_of(element).contains("--en-todo:true") || has_class(element, "to-do-list");
    let plain = if element.name() == "ol" { "orderedList" } else { "bulletList" };
    let start: i64 = element.attr("start").and_then(|start| start.parse().ok()).unwrap_or(1);
    let mut lists: Vec<Node> = Vec::new();
    for child in elements(list) {
        let Some(inner) = child.value().as_element() else { continue };
        if matches!(inner.name(), "ul" | "ol") {
            let nested = read_list(child, inner, depth + 1);
            if lists.is_empty() {
                lists.push(Node::new(plain).containing(vec![Node::new("listItem").containing(vec![paragraph()])]));
            }
            if let Some(item) = lists.last_mut().and_then(|list| list.children.last_mut()) {
                item.children.extend(nested);
            }
            continue;
        }
        let is_there = |part: &Tag<'_>| part.value().as_text().is_none_or(|text| !text.trim().is_empty());
        let first = child.children().find(is_there);
        let holder = first.and_then(|first| {
            if matches!(name_of(first), "p" | "label") {
                first.children().next()
            } else {
                Some(first)
            }
        });
        let is_task = is_task_list || holder.is_some_and(|holder| holder.value().as_element().is_some_and(is_box));
        let kind = if is_task { "taskList" } else { plain };
        let item = read_item(child, is_task, depth);
        match lists.last_mut() {
            Some(last) if &*last.kind == kind => last.children.push(item),
            last => {
                let mut added = Node::new(kind).containing(vec![item]);
                if kind == "orderedList" && last.is_none() && start != 1 {
                    added = added.with("start", json!(start));
                }
                lists.push(added);
            }
        }
    }
    lists
}

fn list_rows<'a>(part: Tag<'a>, rows: &mut Vec<Tag<'a>>) {
    for child in elements(part) {
        if name_of(child) == "tr" {
            rows.push(child);
        } else {
            list_rows(child, rows);
        }
    }
}

fn read_table(table: Tag<'_>, depth: usize) -> Vec<Node> {
    let mut rows = Vec::new();
    list_rows(table, &mut rows);
    let rows: Vec<_> = rows
        .into_iter()
        .map(|row| {
            let cells = elements(row).map(|cell| {
                let span = cell.value().as_element().and_then(|cell| cell.attr("colspan")?.parse::<u32>().ok());
                let kind = if name_of(cell) == "th" { "tableHeader" } else { "tableCell" };
                Node::new(kind)
                    .with("colspan", json!(span.unwrap_or(1).clamp(1, 1000)))
                    .containing(read_blocks(&children(cell), depth + 1))
            });
            Node::new("tableRow").containing(cells.collect())
        })
        .collect();
    if rows.is_empty() {
        Vec::new()
    } else {
        vec![Node::new("table").containing(rows)]
    }
}

fn read_details(details: Tag<'_>, depth: usize) -> Vec<Node> {
    let summary = elements(details).find(|child| name_of(*child) == "summary");
    let rest: Vec<_> = details
        .children()
        .filter(|child| Some(child.id()) != summary.map(|summary| summary.id()))
        .collect();
    vec![Node::new("details").containing(vec![
        Node::new("detailsSummary").containing(summary.map_or_default(|summary| read_line(&children(summary), depth))),
        Node::new("detailsContent").containing(read_blocks(&rest, depth + 1)),
    ])]
}

fn read_callout(figure: Tag<'_>, depth: usize) -> Vec<Node> {
    let icon = find(figure, &|element| has_class(element, "icon"));
    let parts: Vec<_> = if icon.is_some() {
        elements(figure).skip(1).collect()
    } else {
        children(figure)
    };
    let sign = icon.map(|icon| text_of(icon).trim().to_owned()).filter(|sign| !sign.is_empty());
    let icon = json!({ "type": "emoji", "value": sign.unwrap_or_else(|| "💡".to_owned()) });
    vec![Node::new("callout").with("icon", icon).containing(read_blocks(&parts, depth + 1))]
}

fn read_figure(figure: Tag<'_>, element: &Element, depth: usize) -> Vec<Node> {
    if has_class(element, "callout") {
        return read_callout(figure, depth);
    }
    if let Some(latex) = read_latex(figure) {
        return vec![Node::new("blockMath").with("latex", json!(latex))];
    }
    let picture = find(figure, &|element| element.name() == "img").and_then(|picture| picture.value().as_element());
    if let Some(picture) = picture.filter(|_| find(figure, &|element| has_class(element, "bookmark")).is_none()) {
        let caption = find(figure, &|element| element.name() == "figcaption").map(|caption| text_of(caption).trim().to_owned());
        return read_picture(picture, caption.as_deref().or_else(|| picture.attr("alt")).unwrap_or_default());
    }
    read_blocks(&children(figure), depth + 1)
}

fn read_columns(list: Tag<'_>, depth: usize) -> Vec<Node> {
    let columns: Vec<_> = elements(list)
        .map(|column| Node::new("column").containing(read_blocks(&children(column), depth + 1)))
        .collect();
    if (2..=5).contains(&columns.len()) {
        vec![Node::new("columnList").containing(columns)]
    } else {
        columns.into_iter().flat_map(|column| column.children).collect()
    }
}

fn read_code(part: Tag<'_>, code: &mut String) {
    for child in part.children() {
        if let Some(text) = child.value().as_text() {
            code.push_str(text);
            continue;
        }
        match name_of(child) {
            "br" => code.push('\n'),
            "div" | "p" => {
                read_code(child, code);
                if !code.ends_with('\n') {
                    code.push('\n');
                }
            }
            _ => read_code(child, code),
        }
    }
}

fn read_pre(pre: Tag<'_>, element: &Element) -> Vec<Node> {
    let mut code = String::new();
    read_code(pre, &mut code);
    let code = code.strip_suffix('\n').unwrap_or(&code);
    let holder = elements(pre)
        .next()
        .and_then(|holder| holder.value().as_element())
        .unwrap_or(element);
    let language = element
        .classes()
        .chain(holder.classes())
        .find_map(|class| class.strip_prefix("language-").or_else(|| class.strip_prefix("lang-")));
    let mut block = Node::new("codeBlock");
    if let Some(language) = language {
        block = block.with("language", json!(language));
    }
    vec![block.containing(if code.is_empty() {
        Vec::new()
    } else {
        vec![Node::letters(code, Vec::new())]
    })]
}

/// A quote of a page of the web is the card of that page. With more than one line about it, it stays a quote around the card.
fn read_quote(quote: Tag<'_>, depth: usize) -> Node {
    read_card(quote, depth).unwrap_or_else(|| Node::new("blockquote").containing(read_blocks(&children(quote), depth + 1)))
}

fn read_card(quote: Tag<'_>, depth: usize) -> Option<Node> {
    let is_there = |part: &Tag<'_>| part.value().as_text().is_none_or(|text| !text.trim().is_empty());
    let mut parts = quote.children().filter(is_there);
    let line = parts.next().filter(|line| name_of(*line) == "p")?;
    let mut inside = line.children().filter(is_there);
    let link = inside.next().filter(|link| name_of(*link) == "a")?;
    let element = link.value().as_element()?;
    if inside.next().is_some() || element.attr("title") != Some(CARD) {
        return None;
    }
    let url = element.attr("href").filter(|url| !url.is_empty())?;
    let title = text_of(link).trim().to_owned();
    let mut card = Node::new("bookmark").with("url", json!(url));
    if title != url {
        card = card.with("title", json!(title));
    }
    let rest: Vec<_> = parts.filter(|part| part.value().is_element()).collect();
    Some(match &rest[..] {
        [] => card,
        [line] if name_of(*line) == "p" => card.with("description", json!(tidy(&text_of(*line)))),
        _ => {
            let mut content = vec![card];
            content.extend(read_blocks(&rest, depth + 1));
            Node::new("blockquote").containing(content)
        }
    })
}

fn read_block(part: Tag<'_>, element: &Element, depth: usize) -> Vec<Node> {
    let name = element.name();
    if is_skipped(name) {
        return Vec::new();
    }
    if depth > MAX_DEPTH {
        return vec![paragraph().containing(vec![Node::letters(&tidy(&text_of(part)), Vec::new())])];
    }
    match name {
        "h1" | "h2" | "h3" | "h4" | "h5" | "h6" => {
            vec![line_block(&children(part), "heading", depth).with("level", json!(name.as_bytes()[1] - b'0'))]
        }
        "hr" => vec![Node::new("horizontalRule")],
        "img" => read_picture(element, element.attr("alt").unwrap_or_default()),
        "pre" => read_pre(part, element),
        "ul" | "ol" => read_list(part, element, depth),
        "li" => vec![Node::new("bulletList").containing(vec![read_item(part, false, depth)])],
        "table" => read_table(part, depth),
        "blockquote" => vec![read_quote(part, depth)],
        "details" => read_details(part, depth),
        "figure" => read_figure(part, element, depth),
        "iframe" | "video" | "audio" => read_link_of(part),
        // HTML has no such tag, so that everything behind it counts as in it.
        "en-media" => {
            let hash = element.attr("hash").unwrap_or_default().to_ascii_lowercase();
            let mut blocks = vec![Node::new("media").with("hash", json!(hash))];
            blocks.extend(read_blocks(&children(part), depth + 1));
            blocks
        }
        _ if element.attr("style").is_some() && style_of(element).contains("-en-codeblock:true") => read_pre(part, element),
        _ if has_class(element, "column-list") => read_columns(part, depth),
        _ => read_blocks(&children(part), depth + 1),
    }
}

/// What stands in a line together. Evernote has a sign in the line for each task, and no list.
fn read_run(run: &mut Vec<Tag<'_>>, depth: usize, blocks: &mut Vec<Node>) {
    let parts = std::mem::take(run);
    let is_there = |part: &&Tag<'_>| part.value().as_text().is_none_or(|text| !text.trim().is_empty());
    if let Some(first) = parts.iter().find(is_there).filter(|first| name_of(**first) == "en-todo") {
        let is_checked = first
            .value()
            .as_element()
            .is_some_and(|element| element.attr("checked") == Some("true"));
        let line: Vec<_> = first
            .children()
            .chain(parts.iter().filter(|part| part.id() != first.id()).copied())
            .collect();
        let item = Node::new("taskItem")
            .with("checked", json!(is_checked))
            .containing(vec![line_block(&line, "paragraph", depth)]);
        return add_block(blocks, Node::new("taskList").containing(vec![item]));
    }
    let line = read_line(&parts, depth);
    if !line.is_empty() {
        add_block(blocks, paragraph().containing(line));
    }
}

/// Tasks that follow each other are one list.
fn add_block(blocks: &mut Vec<Node>, block: Node) {
    match blocks.last_mut() {
        Some(last) if &*last.kind == "taskList" && &*block.kind == "taskList" => last.children.extend(block.children),
        _ => blocks.push(block),
    }
}

/// What stands in a line together becomes a paragraph, and every block one of its own.
fn read_blocks(parts: &[Tag<'_>], depth: usize) -> Vec<Node> {
    let mut blocks = Vec::new();
    let mut run = Vec::new();
    for part in parts {
        match part.value().as_element() {
            Some(element) if is_block(*part) => {
                read_run(&mut run, depth, &mut blocks);
                for block in read_block(*part, element, depth) {
                    add_block(&mut blocks, block);
                }
            }
            _ => run.push(*part),
        }
    }
    read_run(&mut run, depth, &mut blocks);
    blocks
}

#[cfg(test)]
mod tests {
    use super::*;

    fn read(html: &str) -> String {
        read_page(html).blocks
    }

    #[test]
    fn notion_pages_become_blocks() {
        let html = "<html><head><title>제목</title></head><body><h1>제목</h1><div class=\"page-body\"><p>글 <strong>굵게</strong></p>\
            <figure class=\"callout\"><div><span class=\"icon\">🍎</span></div><div>사과</div></figure>\
            <div class=\"column-list\"><div class=\"column\"><p>가</p></div><div class=\"column\"><p>나</p></div></div>\
            <ul class=\"to-do-list\"><li><div class=\"checkbox checkbox-on\"></div><span>끝</span></li></ul></div></body></html>";
        let page = read_page(html);
        assert_eq!(page.title, "제목");
        let blocks: Vec<Value> = serde_json::from_str(&page.blocks).unwrap();
        let kinds: Vec<_> = blocks.iter().map(|block| block["type"].as_str().unwrap()).collect();
        assert_eq!(kinds, ["paragraph", "callout", "columnList", "taskList"]);
        assert_eq!(blocks[1]["attrs"]["icon"]["value"], "🍎");
        assert_eq!(blocks[3]["content"][0]["attrs"]["checked"], true);
    }

    #[test]
    fn evernote_notes_keep_tasks_and_files() {
        let html = "<en-note><div><en-todo checked=\"true\"/>우유</div><div><en-todo/>빵</div><div><en-media hash=\"AB\" type=\"image/png\"/></div><div>끝</div></en-note>";
        let blocks: Vec<Value> = serde_json::from_str(&read(html)).unwrap();
        let kinds: Vec<_> = blocks.iter().map(|block| block["type"].as_str().unwrap()).collect();
        assert_eq!(kinds, ["taskList", "media", "paragraph"]);
        assert_eq!(blocks[0]["content"].as_array().unwrap().len(), 2);
        assert_eq!(blocks[1]["attrs"]["hash"], "ab");
    }

    #[test]
    fn cards_and_links_keep_their_addresses() {
        let html = "<blockquote><p><a href=\"https://a.kr/\" title=\"bookmark\">가</a></p><p>나</p></blockquote><p><a href=\"b%20c.html\">다</a></p>";
        let blocks: Vec<Value> = serde_json::from_str(&read(html)).unwrap();
        assert_eq!(
            blocks[0]["attrs"],
            json!({ "url": "https://a.kr/", "title": "가", "description": "나" })
        );
        assert_eq!(blocks[1]["content"][0]["marks"][0]["attrs"]["href"], "b%20c.html");
    }
}
