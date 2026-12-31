use std::{collections::HashSet, sync::Arc};

use serde_json::{Map, Value};
use uuid::Uuid;
use yrs::{ReadTxn, XmlElementRef, XmlFragment, XmlFragmentRef, XmlOut};

use crate::node::{ID, Mark, Node};

pub const PARAGRAPH: &str = "paragraph";
pub const HEADING: &str = "heading";
pub const CODE: &str = "codeBlock";
pub const SUMMARY: &str = "detailsSummary";
pub const DETAILS: &str = "details";
const DETAILS_CONTENT: &str = "detailsContent";
const LIST_ITEM: &str = "listItem";
pub const TASK_ITEM: &str = "taskItem";
pub const TASK_LIST: &str = "taskList";
pub const CHECKED: &str = "checked";
const HARD_BREAK: &str = "hardBreak";

/// One line of text or one thing that stands between them, with everything that it lies in.
#[derive(Clone, Debug, PartialEq)]
pub struct Line {
    pub key: String,
    pub kind: Arc<str>,
    pub attributes: Map<String, Value>,
    /// Letters and what stands among them, such as a tag.
    pub letters: Vec<Node>,
    /// From the outside to the inside.
    pub path: Vec<Container>,
    /// What the line is, if it is no text.
    pub object: Option<Node>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Container {
    pub key: String,
    pub kind: Arc<str>,
    pub attributes: Map<String, Value>,
    /// Only items lie in a list.
    pub list: Option<List>,
    /// Which item of its list it is, from 0.
    pub place: u32,
}

#[derive(Clone, Debug, PartialEq)]
pub struct List {
    /// `None` joins the list next to it.
    pub key: Option<String>,
    pub kind: Arc<str>,
    pub attributes: Map<String, Value>,
}

pub fn new_id() -> String {
    Uuid::new_v4().to_string()
}

fn is_text_block(kind: &str) -> bool {
    matches!(kind, PARAGRAPH | HEADING | CODE)
}

fn is_list(kind: &str) -> bool {
    matches!(kind, "bulletList" | "orderedList" | TASK_LIST)
}

fn is_flat_container(kind: &str) -> bool {
    matches!(kind, "blockquote" | "callout")
}

impl Container {
    pub fn new(key: String, kind: &str) -> Self {
        Self {
            key,
            kind: kind.into(),
            attributes: Map::new(),
            list: None,
            place: 0,
        }
    }

    pub fn item(key: String, list: List) -> Self {
        let is_task = &*list.kind == TASK_LIST;
        let mut item = Self::new(key, if is_task { TASK_ITEM } else { LIST_ITEM });
        if is_task {
            item.attributes.insert(CHECKED.to_owned(), Value::Bool(false));
        }
        item.list = Some(list);
        item
    }

    pub fn is_item(&self) -> bool {
        self.list.is_some()
    }
}

impl List {
    pub fn new(kind: &str) -> Self {
        Self {
            key: None,
            kind: kind.into(),
            attributes: Map::new(),
        }
    }

    fn joins(&self, other: &Self) -> bool {
        self.kind == other.kind && (self.key == other.key || self.key.is_none() || other.key.is_none())
    }
}

impl Line {
    pub fn paragraph(key: String, path: Vec<Container>) -> Self {
        Self {
            key,
            kind: PARAGRAPH.into(),
            attributes: Map::new(),
            letters: Vec::new(),
            path,
            object: None,
        }
    }

    /// The letters alone.
    pub fn text(&self) -> String {
        self.letters
            .iter()
            .map(|part| if &*part.kind == "hardBreak" { "\n" } else { &*part.text })
            .collect()
    }

    pub fn is_text(&self) -> bool {
        self.object.is_none()
    }

    pub fn length(&self) -> usize {
        self.letters.iter().map(Node::length).sum()
    }

    /// Whether this is the text of an item rather than something further down in it.
    pub fn is_item_head(&self) -> bool {
        self.path.last().is_some_and(|last| last.is_item() && last.key == self.key)
    }

    pub fn lies_in(&self, key: &str) -> bool {
        self.path.iter().any(|container| container.key == key)
    }

    /// The line in other surroundings. Of what it lies in, the first `depth` things are left behind.
    pub fn moved_into(mut self, outer: &[Container], depth: usize) -> Self {
        let mut inner = self.path.split_off(depth.min(self.path.len()));
        if let Some(list) = inner.first_mut().and_then(|container| container.list.as_mut()) {
            list.key = None;
        }
        self.path = [outer, &inner].concat();
        self
    }

    /// The letters before and after a place.
    pub fn split_letters(&self, at: usize) -> (Vec<Node>, Vec<Node>) {
        let (mut before, mut after) = (Vec::new(), Vec::new());
        let mut place = 0;
        for node in &self.letters {
            let length = node.length();
            if place + length <= at {
                before.push(node.clone());
            } else if place >= at || !node.is_text() {
                after.push(node.clone());
            } else {
                let (start, end) = node.text.split_at(byte_of(&node.text, at - place));
                before.extend((!start.is_empty()).then(|| Node::letters(start, node.marks.clone())));
                after.push(Node::letters(end, node.marks.clone()));
            }
            place += length;
        }
        (before, after)
    }

    /// Puts letters with the same marks together, as they come back from the document.
    pub fn set_letters(&mut self, parts: impl IntoIterator<Item = Node>) {
        let mut letters: Vec<Node> = Vec::new();
        for part in parts {
            match letters.last_mut() {
                Some(last) if last.is_text() && part.is_text() && last.marks == part.marks => last.text.push_str(&part.text),
                _ if part.is_text() && part.text.is_empty() => {}
                _ => letters.push(part),
            }
        }
        self.letters = letters;
    }

    /// Changes what the line is. Code has no marks and breaks its lines with a letter of their own.
    pub fn become_kind(&mut self, kind: &str) {
        if &*self.kind == kind {
            return;
        }
        let was_code = &*self.kind == CODE;
        let letters = std::mem::take(&mut self.letters);
        if kind == CODE {
            let text: String = letters
                .iter()
                .map(|node| if &*node.kind == HARD_BREAK { "\n" } else { &node.text })
                .collect();
            self.set_letters([Node::letters(&text, Vec::new())]);
        } else if was_code {
            let text: String = letters.iter().map(|node| node.text.as_str()).collect();
            self.set_letters(text_with_breaks(&text, &[]));
        } else {
            self.letters = letters;
        }
        self.kind = kind.into();
        let keeps = |name: &str| name == ID || kind != CODE && !was_code && matches!(name, "color" | "background" | "textAlign" | "dir");
        self.attributes.retain(|name, _| keeps(name));
    }
}

/// Letters for a line that is no code.
pub fn text_with_breaks(text: &str, marks: &[Mark]) -> Vec<Node> {
    let mut letters = Vec::new();
    for (index, part) in text.split('\n').enumerate() {
        if index > 0 {
            letters.push(Node::new(HARD_BREAK));
        }
        if !part.is_empty() {
            letters.push(Node::letters(part, marks.to_vec()));
        }
    }
    letters
}

/// Where a place that the system counts lies in a text.
fn byte_of(text: &str, at: usize) -> usize {
    let mut units = 0;
    for (byte, letter) in text.char_indices() {
        if units >= at {
            return byte;
        }
        units += letter.len_utf16();
    }
    text.len()
}

/// The lines of a document, and the element that has the text of each.
pub fn flatten<T: ReadTxn>(transaction: &T, body: &XmlFragmentRef) -> (Vec<Line>, Vec<Option<XmlElementRef>>) {
    let mut flat = Flat {
        lines: Vec::new(),
        elements: Vec::new(),
        names: HashSet::new(),
    };
    flat.read(transaction, body, &[], None);
    (flat.lines, flat.elements)
}

struct Flat {
    lines: Vec<Line>,
    elements: Vec<Option<XmlElementRef>>,
    names: HashSet<String>,
}

impl Flat {
    /// Names a block. Two devices that change the same block at once leave it twice, and the second one gets a name that is the same on both.
    fn name(&mut self, node: &mut Node) -> String {
        let Some(name) = node.id().map(str::to_owned) else {
            return format!("?{}", self.lines.len());
        };
        let mut unique = name.clone();
        for count in 1.. {
            if self.names.insert(unique.clone()) {
                break;
            }
            unique = Uuid::parse_str(&name).map_or_else(
                |_| format!("{name}~{count}"),
                |id| Uuid::from_u128(id.as_u128() ^ count).to_string(),
            );
        }
        if unique != name {
            node.attributes.insert(ID.to_owned(), Value::from(unique.clone()));
        }
        unique
    }

    fn push(&mut self, line: Line, element: Option<XmlElementRef>) {
        self.lines.push(line);
        self.elements.push(element);
    }

    /// `head` is the name of the item whose text comes first.
    fn read<T: ReadTxn>(&mut self, transaction: &T, parent: &XmlFragmentRef, path: &[Container], head: Option<&str>) {
        for (index, child) in parent.children(transaction).enumerate() {
            let XmlOut::Element(element) = child else { continue };
            let kind = element.try_tag().cloned().unwrap_or_default();
            if is_list(&kind) {
                self.read_list(transaction, &element, path);
            } else if &*kind == DETAILS {
                self.read_details(transaction, &element, path);
            } else if is_flat_container(&kind) {
                let container = self.container(transaction, &element);
                let path = [path, &[container]].concat();
                self.read(transaction, element.as_ref(), &path, None);
            } else {
                let mut node = Node::read(transaction, &element);
                let name = self.name(&mut node);
                let head = head.filter(|_| index == 0 && &*kind == PARAGRAPH);
                let key = head.map_or(name, str::to_owned);
                let is_text = is_text_block(&kind);
                let line = Line {
                    key,
                    kind,
                    attributes: node.attributes.clone(),
                    letters: if is_text { node.children.clone() } else { Vec::new() },
                    path: path.to_vec(),
                    object: (!is_text).then_some(node),
                };
                self.push(line, Some(element));
            }
        }
    }

    /// Reads what a container is without what lies in it.
    fn container<T: ReadTxn>(&mut self, transaction: &T, element: &XmlElementRef) -> Container {
        let mut node = Node::read_shallow(transaction, element);
        let key = self.name(&mut node);
        Container {
            attributes: node.attributes,
            ..Container::new(key, &node.kind)
        }
    }

    fn read_list<T: ReadTxn>(&mut self, transaction: &T, element: &XmlElementRef, path: &[Container]) {
        let node = Node::read_shallow(transaction, element);
        let mut list_key = None;
        for (item, place) in element.children(transaction).zip(0..) {
            let XmlOut::Element(item) = item else { continue };
            let mut container = self.container(transaction, &item);
            let key = list_key.get_or_insert_with(|| format!("list:{}", container.key));
            container.list = Some(List {
                key: Some(key.clone()),
                kind: node.kind.clone(),
                attributes: node.attributes.clone(),
            });
            container.place = place;
            let head = container.key.clone();
            let path = [path, &[container]].concat();
            self.read(transaction, item.as_ref(), &path, Some(&head));
        }
    }

    fn read_details<T: ReadTxn>(&mut self, transaction: &T, element: &XmlElementRef, path: &[Container]) {
        let container = self.container(transaction, element);
        let key = format!("{}:summary", container.key);
        let path = [path, &[container]].concat();
        for child in element.children(transaction) {
            let XmlOut::Element(child) = child else { continue };
            if child.try_tag().is_some_and(|kind| &**kind == SUMMARY) {
                let node = Node::read(transaction, &child);
                let line = Line {
                    kind: SUMMARY.into(),
                    letters: node.children,
                    ..Line::paragraph(key.clone(), path.clone())
                };
                self.push(line, Some(child));
            } else {
                self.read(transaction, child.as_ref(), &path, None);
            }
        }
    }
}

/// Puts lines back into what they lie in.
pub fn build(lines: &[Line]) -> Vec<Node> {
    build_below(lines, 0)
}

fn build_below(lines: &[Line], depth: usize) -> Vec<Node> {
    let mut nodes: Vec<Node> = Vec::new();
    let mut open_list: Option<List> = None;
    let mut index = 0;
    while index < lines.len() {
        let line = &lines[index];
        let Some(container) = line.path.get(depth) else {
            nodes.push(to_node(line));
            open_list = None;
            index += 1;
            continue;
        };
        let is_inside = |line: &&Line| line.path.get(depth).is_some_and(|other| other.key == container.key);
        let count = lines[index..].iter().take_while(is_inside).count();
        let inside = &lines[index..index + count];
        index += count;

        let mut node = Node::new(&container.kind);
        node.attributes.clone_from(&container.attributes);
        let Some(list) = &container.list else {
            node.children = if &*container.kind == DETAILS {
                build_details(inside, depth + 1)
            } else {
                build_below(inside, depth + 1)
            };
            nodes.push(node);
            open_list = None;
            continue;
        };
        node.children = build_below(inside, depth + 1);
        if node.children.first().is_none_or(|first| &*first.kind != PARAGRAPH) {
            node.children.insert(0, Node::new(PARAGRAPH));
        }
        match (&mut open_list, nodes.last_mut()) {
            (Some(open), Some(parent)) if open.joins(list) => {
                parent.children.push(node);
                if open.key.is_none() {
                    open.key.clone_from(&list.key);
                }
            }
            _ => {
                let mut parent = Node::new(&list.kind);
                parent.attributes.clone_from(&list.attributes);
                nodes.push(parent.containing(vec![node]));
                open_list = Some(list.clone());
            }
        }
    }
    nodes
}

fn build_details(lines: &[Line], depth: usize) -> Vec<Node> {
    let has_summary = lines.first().is_some_and(|line| &*line.kind == SUMMARY && line.path.len() == depth);
    let (summary, content) = lines.split_at(usize::from(has_summary));
    let summary = summary.first().map_or_else(|| Node::new(SUMMARY), to_node);
    let mut content = build_below(content, depth);
    if content.is_empty() {
        content.push(named(PARAGRAPH));
    }
    vec![summary, Node::new(DETAILS_CONTENT).containing(content)]
}

pub fn named(kind: &str) -> Node {
    Node::new(kind).with(ID, Value::from(new_id()))
}

pub fn to_node(line: &Line) -> Node {
    if let Some(object) = &line.object {
        return object.clone();
    }
    let mut node = Node::new(&line.kind);
    node.attributes.clone_from(&line.attributes);
    node.containing(line.letters.clone())
}

#[cfg(test)]
mod tests {
    use base64::{Engine, prelude::BASE64_STANDARD};
    use yrs::{Doc, Transact, Update, updates::decoder::Decode};

    use super::*;

    #[test]
    fn every_kind_of_block_survives_the_way_through_lines() {
        let update = BASE64_STANDARD
            .decode(include_str!("../tests/contract/document.yjs.txt").trim())
            .unwrap();
        let doc = Doc::new();
        let root = doc.get_or_insert_xml_fragment("body");
        doc.transact_mut().apply_update(Update::decode_v1(&update).unwrap()).unwrap();
        let transaction = doc.transact();
        let nodes = Node::read_all(&transaction, &root);
        let (lines, _) = flatten(&transaction, &root);
        assert!(lines.len() > nodes.len());
        assert_eq!(build(&lines), nodes);
    }
}
