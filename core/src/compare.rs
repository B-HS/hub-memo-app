//! What has changed between two states of a memo, and who has written its lines.

use std::sync::{Arc, Mutex, PoisonError};

use serde_json::Value;

use crate::{
    body::{Body, BodyError},
    line::{CODE, DETAILS, HEADING, PARAGRAPH, SUMMARY},
    node::{ID, Node},
};

/// The attribute that says what has become of a block: `added`, `removed`, or `same` on the outermost ones in which nothing is different.
const CHANGE: &str = "change";
const ADDED: &str = "added";
const REMOVED: &str = "removed";
const SAME: &str = "same";
/// The attribute with the place of the author of a line in the list of authors.
const AUTHOR: &str = "author";
/// Above this the device would stand still, so everything between the first and the last change counts as different.
const MAX_CELLS: usize = 4_000_000;

/// Both states of a text in one, with what was removed before what took its place.
#[derive(uniffi::Record)]
pub struct BodyComparison {
    pub body: Arc<Body>,
    /// Without the blocks in which nothing is different.
    pub changed: Arc<Body>,
    pub added_lines: u32,
    pub removed_lines: u32,
}

/// Puts two states of a text together, line by line. Without `earlier` there is nothing to compare, and nothing is marked.
#[uniffi::export]
pub fn compare_bodies(earlier: Option<Vec<u8>>, later: Vec<u8>) -> Result<BodyComparison, BodyError> {
    let body = Body::read_nodes(&later)?;
    let Some(earlier) = earlier else {
        let body = Arc::new(Body::of_nodes(&body)?);
        return Ok(BodyComparison {
            changed: Arc::clone(&body),
            body,
            added_lines: 0,
            removed_lines: 0,
        });
    };
    let mut merged = merge(&Body::read_nodes(&earlier)?, &body);
    let mut lines = Lines::default();
    settle(&mut merged, false, &mut lines);
    let body = Arc::new(Body::of_nodes(&merged)?);
    leave_changed(&mut merged);
    Ok(BodyComparison {
        body,
        changed: Arc::new(Body::of_nodes(&merged)?),
        added_lines: lines.added,
        removed_lines: lines.removed,
    })
}

#[derive(Default)]
struct Lines {
    added: u32,
    removed: u32,
}

/// Their children are compared one by one. Everything else has changed as a whole.
fn is_container(kind: &str) -> bool {
    matches!(
        kind,
        "bulletList" | "orderedList" | "taskList" | "table" | "detailsContent" | "columnList" | "column" | "tabList" | "tab" | "callout"
    )
}

/// Their first line says which one they are. What is below it is compared.
fn is_headed_container(kind: &str) -> bool {
    matches!(kind, "listItem" | "taskItem" | DETAILS)
}

fn is_text_block(kind: &str) -> bool {
    matches!(kind, PARAGRAPH | HEADING | CODE | SUMMARY)
}

fn is_line(node: &Node) -> bool {
    is_text_block(&node.kind) || &*node.kind == "tableRow" || node.children.is_empty()
}

/// Two blocks with the same key look the same. Their names do not matter, because a block that was typed again has a new one.
fn key(node: &Node) -> String {
    fn forget_names(value: &mut Value) {
        match value {
            Value::Object(fields) => {
                fields.remove(ID);
                fields.values_mut().for_each(forget_names);
            }
            Value::Array(items) => items.iter_mut().for_each(forget_names),
            _ => {}
        }
    }
    let mut json = node.to_json();
    forget_names(&mut json);
    json.to_string()
}

/// The longest row of keys that both have in the same order, as pairs of places.
fn match_keys(left: &[&String], right: &[&String]) -> Vec<(usize, usize)> {
    if left.is_empty() || right.is_empty() || left.len() * right.len() > MAX_CELLS {
        return Vec::new();
    }
    let width = right.len() + 1;
    let mut lengths = vec![0_u32; (left.len() + 1) * width];
    for row in (0..left.len()).rev() {
        for column in (0..right.len()).rev() {
            lengths[row * width + column] = if left[row] == right[column] {
                lengths[(row + 1) * width + column + 1] + 1
            } else {
                lengths[(row + 1) * width + column].max(lengths[row * width + column + 1])
            };
        }
    }
    let mut pairs = Vec::new();
    let (mut row, mut column) = (0, 0);
    while row < left.len() && column < right.len() {
        if left[row] == right[column] {
            pairs.push((row, column));
            row += 1;
            column += 1;
        } else if lengths[(row + 1) * width + column] >= lengths[row * width + column + 1] {
            row += 1;
        } else {
            column += 1;
        }
    }
    pairs
}

/// Whether two blocks are the same one with other things in it.
fn is_same_container(left: &Node, right: &Node) -> bool {
    if left.kind != right.kind {
        return false;
    }
    if is_container(&left.kind) {
        return true;
    }
    if !is_headed_container(&left.kind) || left.attributes.get("checked") != right.attributes.get("checked") {
        return false;
    }
    matches!((left.children.first(), right.children.first()), (Some(left), Some(right)) if key(left) == key(right))
}

fn marked(nodes: &[Node], change: &'static str) -> impl Iterator<Item = Node> {
    nodes.iter().map(move |node| node.clone().with(CHANGE, Value::from(change)))
}

/// Puts together what stands between two blocks that have not changed.
fn merge_changed(left: &[Node], right: &[Node]) -> Vec<Node> {
    let pair = right.iter().enumerate().find_map(|(right_index, node)| {
        let left_index = left.iter().position(|other| is_same_container(other, node))?;
        Some((left_index, right_index))
    });
    let Some((left_index, right_index)) = pair else {
        return marked(left, REMOVED).chain(marked(right, ADDED)).collect();
    };
    let mut node = right[right_index].clone();
    node.children = merge(&left[left_index].children, &node.children);
    let mut merged = merge_changed(&left[..left_index], &right[..right_index]);
    merged.push(node);
    merged.extend(merge_changed(&left[left_index + 1..], &right[right_index + 1..]));
    merged
}

fn merge(left: &[Node], right: &[Node]) -> Vec<Node> {
    let left_keys: Vec<_> = left.iter().map(key).collect();
    let right_keys: Vec<_> = right.iter().map(key).collect();
    let shorter = left.len().min(right.len());
    let head = (0..shorter).take_while(|&index| left_keys[index] == right_keys[index]).count();
    let tail = (1..=shorter - head)
        .take_while(|&distance| left_keys[left.len() - distance] == right_keys[right.len() - distance])
        .count();
    let (left_end, right_end) = (left.len() - tail, right.len() - tail);
    let mut pairs = match_keys(
        &left_keys[head..left_end].iter().collect::<Vec<_>>(),
        &right_keys[head..right_end].iter().collect::<Vec<_>>(),
    );
    pairs.push((left_end - head, right_end - head));

    let mut merged = right[..head].to_vec();
    let (mut left_start, mut right_start) = (head, head);
    for (left_place, right_place) in pairs {
        let (left_place, right_place) = (left_place + head, right_place + head);
        merged.extend(merge_changed(&left[left_start..left_place], &right[right_start..right_place]));
        merged.extend(right[right_place..right_end].first().cloned());
        (left_start, right_start) = (left_place + 1, right_place + 1);
    }
    merged.extend_from_slice(&right[right_end..]);
    merged
}

fn count_lines(node: &Node) -> u32 {
    if is_line(node) {
        1
    } else {
        node.children.iter().map(count_lines).sum()
    }
}

fn has_change(node: &Node) -> bool {
    node.attributes.contains_key(CHANGE) || (!is_text_block(&node.kind) && node.children.iter().any(has_change))
}

/// Counts the lines that are different, and marks the blocks in which nothing is.
fn settle(nodes: &mut [Node], is_headed: bool, lines: &mut Lines) {
    for (index, node) in nodes.iter_mut().enumerate() {
        match node.string(CHANGE) {
            Some(ADDED) => lines.added += count_lines(node),
            Some(_) => lines.removed += count_lines(node),
            None if has_change(node) => {
                let is_headed = is_headed_container(&node.kind);
                settle(&mut node.children, is_headed, lines);
            }
            None => {
                // A changed block below it would make no sense without the line of its item, or the names of the columns of its table.
                let is_head = index == 0 && (is_headed || node.children.first().is_some_and(|child| &*child.kind == "tableHeader"));
                if !is_head {
                    node.attributes.insert(CHANGE.to_owned(), Value::from(SAME));
                }
            }
        }
    }
}

fn leave_changed(nodes: &mut Vec<Node>) {
    nodes.retain(|node| node.string(CHANGE) != Some(SAME));
    for node in nodes.iter_mut().filter(|node| !is_text_block(&node.kind)) {
        leave_changed(&mut node.children);
    }
}

/// A text whose lines say who has written them, by the place in `authors`. Lines that nobody is known for say nothing.
#[derive(uniffi::Record)]
pub struct AuthoredBody {
    pub body: Arc<Body>,
    pub authors: Vec<String>,
}

/// Finds out who has written each line of a text. A line belongs to the one who has left the version that it first stands in.
#[derive(uniffi::Object)]
pub struct AuthorSearch {
    state: Mutex<Search>,
}

struct Search {
    nodes: Vec<Node>,
    /// The lines that the versions that were read so far all have, with their places among all lines.
    open: Vec<(usize, String)>,
    /// Who has left the version that was read last.
    name: Option<String>,
    authors: Vec<String>,
    found: Vec<(usize, usize)>,
}

fn list_lines(nodes: &[Node], lines: &mut Vec<Node>) {
    for node in nodes {
        if is_line(node) {
            lines.push(node.clone());
        } else {
            list_lines(&node.children, lines);
        }
    }
}

fn sign_lines(nodes: &mut [Node], place: &mut usize, found: &[(usize, usize)]) {
    for node in nodes {
        if !is_line(node) {
            sign_lines(&mut node.children, place, found);
            continue;
        }
        if let Some((_, author)) = found.iter().find(|(line, _)| line == place) {
            node.attributes.insert(AUTHOR.to_owned(), Value::from(*author));
        }
        *place += 1;
    }
}

#[uniffi::export]
impl AuthorSearch {
    /// Begins with the newest version and the name of the one who has left it.
    #[uniffi::constructor]
    pub fn new(update: Vec<u8>, name: Option<String>) -> Result<Self, BodyError> {
        let nodes = Body::read_nodes(&update)?;
        let mut lines = Vec::new();
        list_lines(&nodes, &mut lines);
        let open = lines
            .iter()
            .enumerate()
            .filter(|(_, line)| !line.children.is_empty())
            .map(|(place, line)| (place, key(line)))
            .collect();
        Ok(Self {
            state: Mutex::new(Search {
                nodes,
                open,
                name,
                authors: Vec::new(),
                found: Vec::new(),
            }),
        })
    }

    /// Whether the version before could tell more.
    pub fn is_open(&self) -> bool {
        !self.state.lock().unwrap_or_else(PoisonError::into_inner).open.is_empty()
    }

    /// Reads the version before the one that was read last.
    pub fn read_earlier(&self, update: Vec<u8>, name: Option<String>) -> Result<(), BodyError> {
        let mut lines = Vec::new();
        list_lines(&Body::read_nodes(&update)?, &mut lines);
        let keys: Vec<_> = lines.iter().map(key).collect();
        let mut state = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        let state = &mut *state;
        let kept = match_keys(
            &state.open.iter().map(|(_, key)| key).collect::<Vec<_>>(),
            &keys.iter().collect::<Vec<_>>(),
        );
        let mut kept = kept.into_iter().map(|(index, _)| index).peekable();
        let author = std::mem::replace(&mut state.name, name);
        for (index, line) in std::mem::take(&mut state.open).into_iter().enumerate() {
            if kept.next_if_eq(&index).is_some() {
                state.open.push(line);
            } else if let Some(name) = &author {
                let author = state.authors.iter().position(|other| other == name).unwrap_or_else(|| {
                    state.authors.push(name.clone());
                    state.authors.len() - 1
                });
                state.found.push((line.0, author));
            }
        }
        Ok(())
    }

    /// The newest version with what was found out.
    pub fn finish(&self) -> Result<AuthoredBody, BodyError> {
        let state = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        let mut nodes = state.nodes.clone();
        sign_lines(&mut nodes, &mut 0, &state.found);
        Ok(AuthoredBody {
            body: Arc::new(Body::of_nodes(&nodes)?),
            authors: state.authors.clone(),
        })
    }
}
