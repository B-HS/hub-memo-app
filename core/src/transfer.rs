//! What it takes to bring texts of other applications in, and to take the memos out.

use std::fmt::Write as _;

use pulldown_cmark::{Event, LinkType, Options, Parser, Tag, TagEnd, html::push_html};
use serde_json::Value;
use yrs::{Doc, ReadTxn, Transact};

use crate::{
    body::{BodyError, ROOT, apply},
    node::Node,
    rewrite::Rewriter,
};

const FILE_ADDRESS: &str = "/app/f/";
/// Blocks that take any other block below their line. The cells of a table do not.
const HOLDERS: [&str; 8] = [
    "column",
    "tab",
    "callout",
    "detailsContent",
    "listItem",
    "taskItem",
    "blockquote",
    "syncedBlock",
];
/// Tags that the hub writes, with those that every browser knows. Any other tag in a text is something that somebody has typed.
const TAGS: [(&str, &str); 10] = [
    ("details", "details"),
    ("summary", "summary"),
    ("columns", "div"),
    ("column", "div"),
    ("tabs", "div"),
    ("tab", "section"),
    ("synced", "div"),
    ("u", "u"),
    ("mark", "mark"),
    ("br", "br"),
];
const UNSAFE_ADDRESSES: [&str; 3] = ["javascript:", "vbscript:", "data:text"];

/// A part of a Markdown text that may have to change when the text moves. The places count bytes.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct MarkdownPart {
    pub kind: MarkdownPartKind,
    pub start: u64,
    pub end: u64,
}

#[derive(Clone, Debug, PartialEq, uniffi::Enum)]
pub enum MarkdownPartKind {
    /// Tags that stand among letters.
    LineTag,
    /// Lines that begin with a tag.
    BlockTag,
    Image {
        address: String,
        label: String,
    },
    /// `inside` is where the words of the link end.
    Link {
        address: String,
        inside: u64,
    },
    Definition {
        address: String,
        label: String,
    },
}

fn options() -> Options {
    Options::ENABLE_TABLES | Options::ENABLE_STRIKETHROUGH | Options::ENABLE_TASKLISTS
}

/// Finds the addresses and the tags of a Markdown text.
#[uniffi::export]
pub fn list_markdown_parts(markdown: &str) -> Vec<MarkdownPart> {
    let parser = Parser::new_ext(markdown, options());
    let mut parts: Vec<_> = parser
        .reference_definitions()
        .iter()
        .map(|(label, definition)| MarkdownPart {
            kind: MarkdownPartKind::Definition {
                address: definition.dest.to_string(),
                label: label.to_owned(),
            },
            start: definition.span.start as u64,
            end: definition.span.end as u64,
        })
        .collect();
    // The pictures and links that are open, by their places among the parts.
    let mut picture: Option<usize> = None;
    let mut links: Vec<Option<usize>> = Vec::new();
    for (event, range) in parser.into_offset_iter() {
        let (start, end) = (range.start as u64, range.end as u64);
        if !matches!(event, Event::End(TagEnd::Link)) {
            for link in links.iter().flatten() {
                if let MarkdownPartKind::Link { inside, .. } = &mut parts[*link].kind {
                    *inside = end.max(*inside);
                }
            }
        }
        let next = parts.len();
        let mut add = |kind| parts.push(MarkdownPart { kind, start, end });
        match event {
            Event::Start(Tag::Image {
                link_type: LinkType::Inline,
                dest_url,
                ..
            }) if picture.is_none() => {
                picture = Some(next);
                add(MarkdownPartKind::Image {
                    address: dest_url.to_string(),
                    label: String::new(),
                });
            }
            Event::End(TagEnd::Image) => picture = None,
            Event::Start(Tag::Link {
                link_type: LinkType::Inline,
                dest_url,
                ..
            }) => {
                links.push(Some(next));
                add(MarkdownPartKind::Link {
                    address: dest_url.to_string(),
                    inside: start + 1,
                });
            }
            Event::Start(Tag::Link { .. }) => links.push(None),
            Event::End(TagEnd::Link) => drop(links.pop()),
            Event::Start(Tag::HtmlBlock) => add(MarkdownPartKind::BlockTag),
            Event::InlineHtml(_) if picture.is_none() => add(MarkdownPartKind::LineTag),
            Event::Text(text) | Event::Code(text) => {
                if let Some(MarkdownPartKind::Image { label, .. }) = picture.map(|place| &mut parts[place].kind) {
                    label.push_str(&text);
                }
            }
            _ => {}
        }
    }
    parts
}

/// Writes a Markdown text for browsers. Nothing in it can run.
#[uniffi::export]
pub fn write_markdown_as_html(markdown: &str) -> String {
    let events = Parser::new_ext(markdown, options()).map(|event| match event {
        Event::Html(html) => Event::Html(write_tags(&html).into()),
        Event::InlineHtml(html) => Event::InlineHtml(write_tags(&html).into()),
        Event::Start(Tag::Link { dest_url, .. }) if is_unsafe(&dest_url) => Event::Start(Tag::Link {
            link_type: LinkType::Inline,
            dest_url: "".into(),
            title: "".into(),
            id: "".into(),
        }),
        Event::Start(Tag::Image { dest_url, .. }) if is_unsafe(&dest_url) => Event::Start(Tag::Image {
            link_type: LinkType::Inline,
            dest_url: "".into(),
            title: "".into(),
            id: "".into(),
        }),
        other => other,
    });
    let mut html = String::new();
    push_html(&mut html, events);
    html
}

fn is_unsafe(address: &str) -> bool {
    let address = address.trim_start().to_ascii_lowercase();
    UNSAFE_ADDRESSES.iter().any(|start| address.starts_with(start))
}

fn write_tags(html: &str) -> String {
    let mut result = String::new();
    let mut rest = html;
    while let Some(place) = rest.find('<') {
        result.push_str(&rest[..place]);
        rest = &rest[place..];
        if let Some(comment) = rest.strip_prefix("<!--") {
            rest = comment.split_once("-->").map_or("", |(_, rest)| rest);
            continue;
        }
        let end = rest[1..]
            .find(['<', '>'])
            .map(|end| end + 1)
            .filter(|end| rest.as_bytes()[*end] == b'>');
        let Some(end) = end else {
            result.push('<');
            rest = &rest[1..];
            continue;
        };
        write_tag(&rest[1..end], &mut result);
        rest = &rest[end + 1..];
    }
    result + rest
}

fn write_tag(tag: &str, html: &mut String) {
    let inside = tag.strip_suffix('/').unwrap_or(tag).trim_end();
    let (is_end, inside) = inside.strip_prefix('/').map_or((false, inside), |inside| (true, inside));
    let (name, attributes) = inside.split_once(char::is_whitespace).unwrap_or((inside, ""));
    let Some((name, known)) = TAGS.iter().find(|(known, _)| *known == name) else {
        let _ = write!(html, "&lt;{}&gt;", tag.replace('&', "&amp;"));
        return;
    };
    if is_end {
        let _ = write!(html, "</{known}>");
        return;
    }
    let class = if name == known {
        String::new()
    } else {
        format!(" class=\"{name}\"")
    };
    let _ = write!(html, "<{known}{class}>");
    if *name == "tab"
        && let Some((title, _)) = attributes.split_once("title=\"").and_then(|(_, rest)| rest.split_once('"'))
    {
        let _ = write!(html, "<h3>{title}</h3>");
    }
}

/// A block, as JSON, for a file that a text links to.
#[derive(Clone, Debug, uniffi::Record)]
pub struct LinkedFile {
    pub id: String,
    pub block: String,
}

/// Markdown can only link to a video, a sound or another file. This puts a block for each of them in the place of its link, or below its line.
/// Gives what has to be added to the text, or `None` when it has no such link.
#[uniffi::export]
pub fn place_linked_files(update: Vec<u8>, files: Vec<LinkedFile>) -> Result<Option<Vec<u8>>, BodyError> {
    let files: Vec<(String, Node)> = files
        .into_iter()
        .filter_map(|file| Some((file.id, Node::from_json(&serde_json::from_str::<Value>(&file.block).ok()?)?)))
        .collect();
    let doc = Doc::new();
    let root = doc.get_or_insert_xml_fragment(ROOT);
    apply(&doc, &update)?;
    let (known, mut nodes) = {
        let transaction = doc.transact();
        (transaction.state_vector(), Node::read_all(&transaction, &root))
    };
    let before = nodes.clone();
    place_in(&mut nodes, &files, true, true);
    if nodes == before {
        return Ok(None);
    }
    let mut transaction = doc.transact_mut();
    Rewriter {
        transaction: &mut transaction,
    }
    .rewrite(&root, &nodes);
    drop(transaction);
    Ok(Some(doc.transact().encode_state_as_update_v1(&known)))
}

fn linked_file<'a>(letters: &Node, files: &'a [(String, Node)]) -> Option<&'a (String, Node)> {
    let id = letters
        .marks
        .iter()
        .find(|mark| mark.kind == "link")?
        .string("href")?
        .strip_prefix(FILE_ADDRESS)?;
    files.iter().find(|(known, _)| known == id)
}

/// Goes through what a holder has. The blocks of a line that is alone in its paragraph take its place.
fn place_in(nodes: &mut Vec<Node>, files: &[(String, Node)], is_holder: bool, is_root: bool) -> Vec<Node> {
    let mut index = 0;
    let mut waiting = Vec::new();
    while index < nodes.len() {
        let node = &mut nodes[index];
        let is_alone = &*node.kind == "paragraph"
            && (index > 0 || is_root)
            && matches!(&node.children[..], [only] if linked_file(only, files).is_some());
        let mut found = place_in_line(node, files, is_holder && is_alone);
        let holds = HOLDERS.contains(&&*node.kind);
        found.extend(place_in(&mut node.children, files, holds, false));
        if !is_holder {
            waiting.extend(found);
            index += 1;
            continue;
        }
        let count = found.len();
        let replaced = usize::from(is_alone && count > 0);
        nodes.splice(index..index + replaced, found);
        if replaced == 0 && count > 0 {
            // They stand below their line.
            nodes[index..=index + count].rotate_right(1);
        }
        index += count + 1 - replaced;
    }
    waiting
}

/// Takes the links to files out of a line, and gives their blocks.
fn place_in_line(line: &mut Node, files: &[(String, Node)], keeps_links: bool) -> Vec<Node> {
    let mut found: Vec<&(String, Node)> = Vec::new();
    for letters in &mut line.children {
        let Some(file) = linked_file(letters, files) else { continue };
        if !found.iter().any(|(id, _)| *id == file.0) {
            found.push(file);
        }
        if !keeps_links {
            letters.marks.retain(|mark| mark.kind != "link");
        }
    }
    found
        .into_iter()
        .map(|(_, block)| block.clone().with("id", Value::from(uuid::Uuid::new_v4().to_string())))
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn links_and_pictures_say_where_they_are() {
        let text = "가 [나 **다**](a.md) ![라](b.png) <u>마</u>\n\n<aside>\n바\n</aside>\n\n[사]: c.md\n";
        let parts = list_markdown_parts(text);
        let slice = |start: u64, end: u64| &text[usize::try_from(start).unwrap()..usize::try_from(end).unwrap()];
        let found: Vec<_> = parts.iter().map(|part| slice(part.start, part.end).trim()).collect();
        assert_eq!(
            found,
            [
                "[사]: c.md",
                "[나 **다**](a.md)",
                "![라](b.png)",
                "<u>",
                "</u>",
                "<aside>\n바\n</aside>"
            ]
        );
        assert!(matches!(&parts[1].kind, MarkdownPartKind::Link { inside, .. } if slice(*inside, parts[1].end) == "](a.md)"));
        assert!(matches!(&parts[2].kind, MarkdownPartKind::Image { label, .. } if label == "라"));
    }

    #[test]
    fn a_page_for_browsers_has_only_known_tags() {
        let html = write_markdown_as_html(
            "<tabs>\n\n<tab title=\"하나\">\n\n글 <mark>빛</mark> <b onclick=\"x\">\n\n</tab>\n\n</tabs>\n\n[나쁜](javascript:x)\n",
        );
        assert!(html.contains("<div class=\"tabs\">") && html.contains("<section class=\"tab\"><h3>하나</h3>"));
        assert!(html.contains("<mark>빛</mark> &lt;b onclick=") && !html.contains("javascript"));
    }

    #[test]
    fn dividers_make_slides() {
        let read = |markdown: &str| {
            let body = crate::body::Body::of_nodes(&crate::markdown::parse(markdown).unwrap()).unwrap();
            body.slides().unwrap().iter().map(|slide| slide.snippet()).collect::<Vec<_>>()
        };
        assert_eq!(read("하나\n\n---\n\n둘\n\n---\n\n---\n\n셋"), ["하나", "둘", "셋"]);
        assert_eq!(read("---\n\n둘"), ["", "둘"]);
    }

    #[test]
    fn files_get_blocks_where_their_links_are() {
        let nodes = crate::markdown::parse("[소리](/app/f/1)\n\n글 [영상](/app/f/2) 끝\n\n- [소리](/app/f/1)\n").unwrap();
        let body = crate::body::Body::of_nodes(&nodes).unwrap();
        let file = |id: &str, kind: &str| LinkedFile {
            id: id.to_owned(),
            block: format!("{{\"type\":\"{kind}\",\"attrs\":{{\"fileId\":\"{id}\"}}}}"),
        };
        let update = body.encode();
        let added = place_linked_files(update.clone(), vec![file("1", "audio"), file("2", "video")])
            .unwrap()
            .unwrap();
        let whole = crate::body::merge_body_updates(vec![update.clone(), added]).unwrap();
        let nodes = crate::body::Body::read_nodes(&whole).unwrap();
        let kinds: Vec<_> = nodes.iter().map(|node| &*node.kind).collect();
        assert_eq!(kinds, ["audio", "paragraph", "video", "bulletList"]);
        let item: Vec<_> = nodes[3].children[0].children.iter().map(|node| &*node.kind).collect();
        assert_eq!(item, ["paragraph", "audio"]);
        assert!(place_linked_files(update, Vec::new()).unwrap().is_none());
    }
}
