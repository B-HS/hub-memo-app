//! Reads and writes the HTML by which programs give each other text, as the editor of the web does.

use std::fmt::Write as _;

use ego_tree::NodeRef;
use scraper::{Html, node::Element, node::Node as Part};
use serde_json::{Map, Value, json};

use crate::{
    markdown::{ADDRESSES, finish, paragraph},
    node::{Mark, Node, TEXT},
};

const NODE: &str = "data-body-node";
const VALUES: &str = "data-body-values";
const SLICE: &str = "data-pm-slice";
const SOURCE_PAGE: &str = "data-source-page-id";
const SOURCE_BLOCK: &str = "data-source-block-id";
const COLORS: [&str; 9] = ["gray", "brown", "orange", "yellow", "green", "blue", "purple", "pink", "red"];
const FONTS: [&str; 2] = ["serif", "mono"];
const SIZES: [&str; 6] = ["11px", "12px", "16px", "18px", "24px", "32px"];
const ALIGNS: [&str; 3] = ["center", "right", "justify"];
const DIRECTIONS: [&str; 2] = ["ltr", "rtl"];
const LIST_STYLES: [&str; 4] = ["disc", "dash", "alpha", "roman"];
/// What lies deeper is read as plain letters.
const MAX_DEPTH: usize = 200;
/// How many blocks may lie in each other. Tags around more of them are left out.
const MAX_OPEN: usize = 48;

/// The blocks that go along when they are copied, with what goes along of them.
const COPIED: [(&str, &[&str]); 16] = [
    ("callout", &["icon", "color", "background"]),
    ("columnList", &[]),
    ("column", &["width"]),
    ("tabList", &[]),
    ("tab", &["title", "icon"]),
    ("blockMath", &["latex"]),
    ("tableOfContents", &["color"]),
    ("breadcrumb", &[]),
    ("pageLink", &["pageId", "blockId"]),
    ("bookmark", &["url", "title", "description", "imageUrl"]),
    ("embed", &["url", "height"]),
    ("map", &["latitude", "longitude", "zoom", "name", "height", "placeId"]),
    ("inlineMath", &["latex"]),
    ("pageMention", &["pageId", "blockId"]),
    ("dateMention", &["from", "to", "timeZone"]),
    ("tag", &["name"]),
];
const INLINE: [&str; 6] = [TEXT, "hardBreak", "inlineMath", "pageMention", "dateMention", "tag"];
const CONTAINERS: [&str; 5] = ["callout", "columnList", "column", "tabList", "tab"];

#[derive(Clone, Copy)]
struct Place<'a> {
    marks: &'a [Mark],
    depth: usize,
    open: usize,
    keeps_spaces: bool,
}

/// Reads blocks. They have no names yet.
pub fn parse(html: &str) -> Vec<Node> {
    let document = Html::parse_document(html);
    let is_own = html.contains(SLICE);
    let place = Place {
        marks: &[],
        depth: 0,
        open: 0,
        keeps_spaces: is_own,
    };
    let mut parts = Vec::new();
    read_children(document.tree.root(), place, &mut parts);
    into_blocks(parts, "paragraph")
}

/// Reads letters and blocks as they come.
fn read_children(parent: NodeRef<'_, Part>, place: Place<'_>, parts: &mut Vec<Node>) {
    for child in parent.children() {
        match child.value() {
            Part::Text(text) => push_text(parts, text, place),
            Part::Element(element) if place.depth < MAX_DEPTH => {
                let place = Place {
                    depth: place.depth + 1,
                    ..place
                };
                read_element(child, element, place, parts);
            }
            Part::Element(_) => {
                for text in child.descendants().filter_map(|part| part.value().as_text()) {
                    push_text(parts, text, place);
                }
            }
            _ => {}
        }
    }
}

fn read_element(part: NodeRef<'_, Part>, element: &Element, place: Place<'_>, parts: &mut Vec<Node>) {
    let inner = Place {
        open: place.open + 1,
        ..place
    };
    let is_deep = place.open >= MAX_OPEN;
    if let Some(kind) = element.attr(NODE) {
        return read_own(kind, part, element, place, parts);
    }
    match element.name() {
        "script" | "style" | "head" | "title" | "template" | "noscript" | "svg" | "button" | "select" | "textarea" | "input" | "label"
        | "iframe" | "object" => {}
        "br" => parts.push(Node::new("hardBreak")),
        "hr" => parts.push(Node::new("horizontalRule")),
        "p" => parts.extend(read_lines(part, element, "paragraph", place)),
        "h1" | "h2" | "h3" | "h4" => {
            let level = element.name().as_bytes()[1] - b'0';
            let lines = read_lines(part, element, "heading", place);
            parts.extend(lines.into_iter().map(|line| match &*line.kind {
                "heading" => line.with("level", json!(level)),
                _ => line,
            }));
        }
        "pre" => {
            let mut text = String::new();
            for letters in part.descendants().filter_map(|part| part.value().as_text()) {
                text.push_str(letters);
            }
            let code = part
                .children()
                .find_map(|child| child.value().as_element().filter(|child| child.name() == "code"));
            let language = code.and_then(|code| code.classes().find_map(|class| class.strip_prefix("language-")));
            let mut block = Node::new("codeBlock");
            if let Some(language) = language {
                block = block.with("language", json!(language));
            }
            parts.extend(finish(block.containing(vec![Node::letters(&text, Vec::new())]), ""));
        }
        "blockquote" if !is_deep => {
            let mut children = read_blocks(part, inner);
            if children.is_empty() {
                children.push(paragraph());
            }
            parts.push(styled(Node::new("blockquote").containing(children), element));
        }
        "ul" | "ol" if !is_deep => parts.extend(read_list(part, element, inner)),
        "details" if !is_deep => parts.push(read_details(part, element, inner)),
        "table" if !is_deep => parts.extend(read_table(part, inner)),
        name => {
            let marks = marks_of(element, place.marks);
            let place = Place {
                marks: &marks,
                keeps_spaces: place.keeps_spaces || element.attr("style").is_some_and(|style| style.contains("white-space: pre")),
                ..place
            };
            if is_block(name) {
                let mut inside = Vec::new();
                read_children(part, place, &mut inside);
                parts.extend(into_blocks(inside, "paragraph"));
            } else {
                read_children(part, place, parts);
            }
        }
    }
}

fn is_block(name: &str) -> bool {
    matches!(
        name,
        "html"
            | "body"
            | "div"
            | "section"
            | "article"
            | "main"
            | "aside"
            | "header"
            | "footer"
            | "nav"
            | "address"
            | "figure"
            | "figcaption"
            | "form"
            | "fieldset"
            | "center"
            | "dl"
            | "dt"
            | "dd"
            | "li"
            | "summary"
            | "h5"
            | "h6"
            | "caption"
            | "ul"
            | "ol"
            | "blockquote"
            | "details"
            | "table"
            | "thead"
            | "tbody"
            | "tfoot"
            | "tr"
            | "td"
            | "th"
    )
}

/// Reads a block of this app that HTML has no tag for.
fn read_own(kind: &str, part: NodeRef<'_, Part>, element: &Element, place: Place<'_>, parts: &mut Vec<Node>) {
    if kind == "syncedBlock" {
        if let (Some(page), Some(block)) = (element.attr(SOURCE_PAGE), element.attr(SOURCE_BLOCK)) {
            return parts.push(
                Node::new(kind)
                    .with("sourcePageId", json!(page))
                    .with("sourceBlockId", json!(block)),
            );
        }
        return parts.extend(read_blocks(part, place));
    }
    let Some((_, names)) = COPIED.iter().find(|(name, _)| *name == kind) else {
        return;
    };
    let values: Map<String, Value> = element
        .attr(VALUES)
        .and_then(|values| serde_json::from_str(values).ok())
        .unwrap_or_default();
    let mut node = Node::new(kind);
    node.attributes = values
        .into_iter()
        .filter(|(name, value)| {
            names.contains(&name.as_str())
                && (value.is_string() || value.is_number() || value.is_boolean() || name == "icon" && value.is_object())
        })
        .collect();
    if !CONTAINERS.contains(&kind) {
        return parts.push(node);
    }
    if place.open >= MAX_OPEN {
        return parts.extend(read_blocks(part, place));
    }
    node.children = read_blocks(
        part,
        Place {
            open: place.open + 1,
            ..place
        },
    );
    if kind == "callout" && node.children.is_empty() {
        node.children.push(paragraph());
    }
    let parent = part
        .ancestors()
        .find_map(|parent| parent.value().as_element()?.attr(NODE))
        .unwrap_or_default();
    parts.extend(finish(node, parent));
}

fn read_blocks(part: NodeRef<'_, Part>, place: Place<'_>) -> Vec<Node> {
    let mut parts = Vec::new();
    read_children(part, place, &mut parts);
    into_blocks(parts, "paragraph")
}

/// Reads what is meant to be one line. Blocks in it end it, and it goes on behind them.
fn read_lines(part: NodeRef<'_, Part>, element: &Element, kind: &str, place: Place<'_>) -> Vec<Node> {
    let mut parts = Vec::new();
    read_children(part, place, &mut parts);
    let mut lines = into_blocks(parts, kind);
    if lines.is_empty() {
        lines.push(Node::new(kind));
    }
    lines
        .into_iter()
        .map(|line| if &*line.kind == kind { styled(line, element) } else { line })
        .collect()
}

/// Puts letters that stand by themselves into lines.
fn into_blocks(parts: Vec<Node>, kind: &str) -> Vec<Node> {
    let mut blocks: Vec<Node> = Vec::new();
    let mut line: Vec<Node> = Vec::new();
    for part in parts {
        if INLINE.contains(&&*part.kind) {
            line.push(part);
        } else {
            end_line(&mut line, kind, &mut blocks);
            blocks.push(part);
        }
    }
    end_line(&mut line, kind, &mut blocks);
    blocks
}

fn end_line(line: &mut Vec<Node>, kind: &str, blocks: &mut Vec<Node>) {
    let mut children = std::mem::take(line);
    if let Some(first) = children.first_mut().filter(|first| first.is_text()) {
        first.text = first.text.strip_prefix(' ').unwrap_or(&first.text).to_owned();
    }
    if let Some(last) = children.last_mut().filter(|last| last.is_text()) {
        last.text = last.text.strip_suffix(' ').unwrap_or(&last.text).to_owned();
    }
    children.retain(|child| !child.is_text() || !child.text.is_empty());
    if children.last().is_some_and(|last| &*last.kind == "hardBreak") {
        children.pop();
    }
    if !children.is_empty() {
        blocks.push(Node::new(kind).containing(children));
    }
}

fn read_list(part: NodeRef<'_, Part>, element: &Element, place: Place<'_>) -> Vec<Node> {
    let is_tasks = element.attr("data-type") == Some("taskList");
    let kind = if is_tasks {
        "taskList"
    } else if element.name() == "ol" {
        "orderedList"
    } else {
        "bulletList"
    };
    let mut items: Vec<Node> = Vec::new();
    for child in part.children() {
        let Some(item) = child.value().as_element() else { continue };
        if item.name() != "li" {
            let mut parts = Vec::new();
            read_element(child, item, place, &mut parts);
            let mut children = into_blocks(parts, "paragraph");
            // Some programs put a list beside the item that it belongs to.
            match items.last_mut() {
                Some(last) => last.children.append(&mut children),
                None if !children.is_empty() => items.push(Node::new(if is_tasks { "taskItem" } else { "listItem" }).containing(children)),
                None => {}
            }
            continue;
        }
        let node = if is_tasks {
            Node::new("taskItem").with("checked", json!(matches!(item.attr("data-checked"), Some("" | "true"))))
        } else {
            Node::new("listItem")
        };
        items.push(styled(node.containing(read_blocks(child, place)), item));
    }
    if items.is_empty() {
        return Vec::new();
    }
    let items = items.into_iter().flat_map(|item| finish(item, kind)).collect();
    let mut list = Node::new(kind).containing(items);
    if let Some(start) = element
        .attr("start")
        .and_then(|start| start.parse::<i64>().ok())
        .filter(|start| kind == "orderedList" && *start != 1)
    {
        list = list.with("start", json!(start));
    }
    if let Some(style) = known(element.attr("data-list-style"), &LIST_STYLES).filter(|_| !is_tasks) {
        list = list.with("style", json!(style));
    }
    vec![list]
}

fn read_details(part: NodeRef<'_, Part>, element: &Element, place: Place<'_>) -> Node {
    let mut summary = Vec::new();
    let mut content = Vec::new();
    for child in part.children() {
        if child.value().as_element().is_some_and(|child| child.name() == "summary") {
            let lines = read_blocks(child, place);
            summary.extend(
                lines
                    .into_iter()
                    .flat_map(|line| line.children)
                    .filter(|child| INLINE.contains(&&*child.kind)),
            );
        } else if let Some(element) = child.value().as_element() {
            read_element(child, element, place, &mut content);
        } else if let Some(text) = child.value().as_text() {
            push_text(&mut content, text, place);
        }
    }
    let mut content = into_blocks(content, "paragraph");
    if content.is_empty() {
        content.push(paragraph());
    }
    styled(
        Node::new("details").containing(vec![
            Node::new("detailsSummary").containing(summary),
            Node::new("detailsContent").containing(content),
        ]),
        element,
    )
}

fn read_table(part: NodeRef<'_, Part>, place: Place<'_>) -> Vec<Node> {
    let mut before = Vec::new();
    let mut rows = Vec::new();
    let groups = part.children().flat_map(|child| {
        let is_group = child
            .value()
            .as_element()
            .is_some_and(|child| matches!(child.name(), "thead" | "tbody" | "tfoot"));
        if is_group { child.children().collect() } else { vec![child] }
    });
    for row in groups {
        let Some(element) = row.value().as_element() else { continue };
        if element.name() != "tr" {
            if element.name() == "caption" {
                before.extend(read_blocks(row, place));
            }
            continue;
        }
        let cells: Vec<_> = row
            .children()
            .filter_map(|cell| {
                let element = cell.value().as_element()?;
                let kind = match element.name() {
                    "th" => "tableHeader",
                    "td" => "tableCell",
                    _ => return None,
                };
                let mut node = styled(Node::new(kind).containing(read_blocks(cell, place)), element);
                for name in ["colspan", "rowspan"] {
                    if let Some(count) = element
                        .attr(name)
                        .and_then(|count| count.parse::<u32>().ok())
                        .filter(|count| (2..=1000).contains(count))
                    {
                        node = node.with(name, json!(count));
                    }
                }
                let widths: Option<Vec<u32>> = element
                    .attr("colwidth")
                    .and_then(|widths| widths.split(',').map(|width| width.parse().ok()).collect());
                if let Some(widths) = widths {
                    node = node.with("colwidth", json!(widths));
                }
                finish(node, "tableRow").into_iter().next()
            })
            .collect();
        if !cells.is_empty() {
            rows.push(Node::new("tableRow").containing(cells));
        }
    }
    if !rows.is_empty() {
        before.push(Node::new("table").containing(rows));
    }
    before
}

/// Adds letters. As on a page, spaces and line ends in a row count as one space.
fn push_text(parts: &mut Vec<Node>, text: &str, place: Place<'_>) {
    let mut letters = String::with_capacity(text.len());
    if place.keeps_spaces {
        letters.push_str(&text.replace("\r\n", " ").replace('\n', " "));
    } else {
        let is_at_edge = parts.last().is_none_or(|last| {
            if last.is_text() {
                last.text.ends_with(' ')
            } else {
                !INLINE.contains(&&*last.kind) || &*last.kind == "hardBreak"
            }
        });
        let mut is_space = is_at_edge;
        for letter in text.chars() {
            if matches!(letter, ' ' | '\t' | '\n' | '\r' | '\u{c}') {
                if !is_space {
                    letters.push(' ');
                }
                is_space = true;
            } else {
                letters.push(letter);
                is_space = false;
            }
        }
    }
    if letters.is_empty() {
        return;
    }
    match parts.last_mut() {
        Some(last) if last.is_text() && last.marks == place.marks => last.text.push_str(&letters),
        _ => parts.push(Node::letters(&letters, place.marks.to_vec())),
    }
}

/// The marks of the letters in a tag, sorted by their names.
fn marks_of(element: &Element, outer: &[Mark]) -> Vec<Mark> {
    let mut marks = outer.to_vec();
    let mut set = |mark: Mark| {
        marks.retain(|other| other.kind != mark.kind);
        marks.push(mark);
    };
    let style = element.attr("style").unwrap_or_default();
    let look = |name: &str| {
        style.split(';').find_map(|rule| {
            let (own, value) = rule.split_once(':')?;
            (own.trim() == name).then(|| value.trim())
        })
    };
    let weight = look("font-weight");
    let is_heavy = |weight: &str| weight.starts_with("bold") || weight.parse::<u32>().is_ok_and(|weight| weight >= 500);
    match element.name() {
        "strong" | "b" if weight.is_none_or(is_heavy) => set(Mark::new("bold")),
        "em" | "i" if look("font-style") != Some("normal") => set(Mark::new("italic")),
        "u" => set(Mark::new("underline")),
        "s" | "del" | "strike" => set(Mark::new("strike")),
        "code" => set(Mark::new("code")),
        "mark" => {
            let color = known(element.attr("data-paint"), &COLORS).unwrap_or("yellow");
            set(Mark::new("highlight").with("color", json!(color)));
        }
        "a" => {
            if let Some(address) = element
                .attr("href")
                .filter(|address| ADDRESSES.iter().any(|start| address.starts_with(start)))
            {
                set(Mark::new("link").with("href", json!(address)));
            }
        }
        "span" => {
            let own = [
                ("color", "data-ink", &COLORS[..]),
                ("fontFamily", "data-font", &FONTS),
                ("fontSize", "data-size", &SIZES),
            ];
            let mut mark = Mark::new("textStyle");
            for (name, attribute, values) in own {
                if let Some(value) = known(element.attr(attribute), values) {
                    mark = mark.with(name, json!(value));
                }
            }
            if !mark.attributes.is_empty() {
                set(mark);
            }
        }
        _ => {}
    }
    if weight.is_some_and(is_heavy) {
        set(Mark::new("bold"));
    }
    if look("font-style") == Some("italic") {
        set(Mark::new("italic"));
    }
    let line = look("text-decoration").or_else(|| look("text-decoration-line")).unwrap_or_default();
    if line.contains("underline") && element.name() != "a" {
        set(Mark::new("underline"));
    }
    if line.contains("line-through") {
        set(Mark::new("strike"));
    }
    marks.sort_by(|one, other| one.kind.cmp(&other.kind));
    marks
}

/// Takes over the looks that this app has set. Those of other programs stay behind.
fn styled(mut node: Node, element: &Element) -> Node {
    let looks = [
        ("color", "data-ink", &COLORS[..]),
        ("background", "data-paint", &COLORS),
        ("textAlign", "data-align", &ALIGNS),
        ("dir", "dir", &DIRECTIONS),
    ];
    let is_line = matches!(&*node.kind, "paragraph" | "heading");
    for (name, attribute, values) in looks {
        if (is_line || matches!(name, "color" | "background"))
            && let Some(value) = known(element.attr(attribute), values)
        {
            node.attributes.insert(name.to_owned(), json!(value));
        }
    }
    node
}

fn known<'a>(value: Option<&'a str>, values: &[&str]) -> Option<&'a str> {
    value.filter(|value| values.contains(value))
}

/// Writes blocks as the editor of the web puts them on the clipboard.
pub fn write(blocks: &[Node]) -> String {
    let is_open = |block: Option<&Node>| u8::from(block.is_some_and(|block| matches!(&*block.kind, "paragraph" | "heading")));
    let slice = format!("{} {} []", is_open(blocks.first()), is_open(blocks.last()));
    let mut html = String::new();
    write_all(blocks, &mut html);
    // The first tag says how far the ends of what was copied are open.
    let end = html.find(['>', ' ']).unwrap_or(0);
    if html.starts_with('<') {
        html.insert_str(end, &format!(" {SLICE}=\"{slice}\""));
    }
    html
}

fn write_all(nodes: &[Node], html: &mut String) {
    for node in nodes {
        write_node(node, html);
    }
}

fn write_node(node: &Node, html: &mut String) {
    let looks = looks_of(node);
    let wrap = |html: &mut String, tag: &str, more: &str| {
        let _ = write!(html, "<{tag}{more}{looks}>");
        write_all(&node.children, html);
        let _ = write!(html, "</{tag}>");
    };
    match &*node.kind {
        TEXT => write_text(node, html),
        "hardBreak" => html.push_str("<br>"),
        "horizontalRule" => html.push_str("<hr>"),
        "paragraph" => wrap(html, "p", ""),
        "heading" => {
            let level = node.attributes.get("level").and_then(Value::as_u64).unwrap_or(1).clamp(1, 4);
            wrap(html, &format!("h{level}"), "");
        }
        "blockquote" => wrap(html, "blockquote", ""),
        "codeBlock" => {
            html.push_str("<pre><code");
            if let Some(language) = node.string("language") {
                write_attribute("class", &format!("language-{language}"), html);
            }
            html.push('>');
            write_all(&node.children, html);
            html.push_str("</code></pre>");
        }
        "bulletList" => wrap(html, "ul", &attribute_of(node, "style", "data-list-style")),
        "orderedList" => {
            let start = node.attributes.get("start").and_then(Value::as_i64).filter(|start| *start != 1);
            let start = start.map_or_default(|start| format!(" start=\"{start}\""));
            wrap(html, "ol", &(start + &attribute_of(node, "style", "data-list-style")));
        }
        "listItem" => wrap(html, "li", ""),
        "taskList" => wrap(html, "ul", " data-type=\"taskList\""),
        "taskItem" => {
            let is_checked = node.attributes.get("checked").and_then(Value::as_bool).unwrap_or(false);
            let sign = if is_checked { " checked=\"checked\"" } else { "" };
            let _ = write!(
                html,
                "<li data-checked=\"{is_checked}\" data-type=\"taskItem\"{looks}><label><input type=\"checkbox\"{sign}><span></span></label><div>"
            );
            write_all(&node.children, html);
            html.push_str("</div></li>");
        }
        "details" => wrap(html, "details", ""),
        "detailsSummary" => wrap(html, "summary", ""),
        "detailsContent" => wrap(html, "div", " data-type=\"detailsContent\""),
        "table" => {
            html.push_str("<table><tbody>");
            write_all(&node.children, html);
            html.push_str("</tbody></table>");
        }
        "tableRow" => wrap(html, "tr", ""),
        "tableCell" | "tableHeader" => {
            let mut sizes = String::new();
            for name in ["colspan", "rowspan"] {
                if let Some(count) = node.attributes.get(name).and_then(Value::as_u64) {
                    let _ = write!(sizes, " {name}=\"{count}\"");
                }
            }
            if let Some(widths) = node.attributes.get("colwidth").and_then(Value::as_array) {
                let widths: Vec<_> = widths.iter().map(Value::to_string).collect();
                write_attribute("colwidth", &widths.join(","), &mut sizes);
            }
            wrap(html, if &*node.kind == "tableCell" { "td" } else { "th" }, &sizes);
        }
        kind => {
            let names = COPIED.iter().find(|(name, _)| *name == kind).map_or(&[][..], |(_, names)| names);
            let values: Map<String, Value> = node
                .attributes
                .clone()
                .into_iter()
                .filter(|(name, value)| names.contains(&name.as_str()) && !value.is_object())
                .collect();
            let mut more = String::new();
            if !values.is_empty() {
                write_attribute(VALUES, &Value::Object(values).to_string(), &mut more);
            }
            write_attribute(NODE, kind, &mut more);
            more += &attribute_of(node, "sourcePageId", SOURCE_PAGE);
            more += &attribute_of(node, "sourceBlockId", SOURCE_BLOCK);
            wrap(html, if INLINE.contains(&kind) { "span" } else { "div" }, &more);
        }
    }
}

fn write_text(node: &Node, html: &mut String) {
    let mut ends = Vec::new();
    for mark in &node.marks {
        let value = |name: &str| mark.string(name);
        let (tag, attributes) = match &*mark.kind {
            "bold" => ("strong", vec![]),
            "italic" => ("em", vec![]),
            "underline" => ("u", vec![]),
            "strike" => ("s", vec![]),
            "code" => ("code", vec![]),
            "highlight" => ("mark", vec![("data-paint", value("color"))]),
            "link" => ("a", vec![("href", value("href"))]),
            "textStyle" => (
                "span",
                vec![
                    ("data-ink", value("color")),
                    ("data-font", value("fontFamily")),
                    ("data-size", value("fontSize")),
                ],
            ),
            _ => continue,
        };
        html.push('<');
        html.push_str(tag);
        for (name, value) in attributes {
            if let Some(value) = value {
                write_attribute(name, value, html);
            }
        }
        html.push('>');
        ends.push(tag);
    }
    html.push_str(&escape(&node.text));
    for tag in ends.into_iter().rev() {
        let _ = write!(html, "</{tag}>");
    }
}

fn looks_of(node: &Node) -> String {
    [
        ("color", "data-ink"),
        ("background", "data-paint"),
        ("textAlign", "data-align"),
        ("dir", "dir"),
    ]
    .map(|(name, attribute)| attribute_of(node, name, attribute))
    .concat()
}

fn attribute_of(node: &Node, name: &str, attribute: &str) -> String {
    let mut html = String::new();
    if let Some(value) = node.string(name) {
        write_attribute(attribute, value, &mut html);
    }
    html
}

fn write_attribute(name: &str, value: &str, html: &mut String) {
    let _ = write!(html, " {name}=\"{}\"", escape(value).replace('"', "&quot;"));
}

fn escape(text: &str) -> String {
    text.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('\u{a0}', "&nbsp;")
}
