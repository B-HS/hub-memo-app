use std::sync::{
    Arc, Mutex, MutexGuard, PoisonError,
    atomic::{AtomicBool, AtomicU64, Ordering},
};

use serde_json::{Map, Value};
use yrs::{
    Assoc, Doc, IndexedSequence, Options, ReadTxn, StateVector, StickyIndex, Transact, UndoManager, Update, XmlElementRef, XmlFragment,
    XmlFragmentRef, XmlOut, XmlTextRef,
    branch::Branch,
    undo::Options as UndoOptions,
    updates::{decoder::Decode, encoder::Encode},
};

use crate::{
    edit::{Draft, Point},
    line::{Line, build, flatten, new_id, text_with_breaks, to_node},
    node::{ID, Mark, Node, read_text},
    rewrite::Rewriter,
    summary,
};

/// The version of `contract/memo/schema.json` of the hub that this engine knows.
pub const SCHEMA_VERSION: u32 = 4;
pub(crate) const ROOT: &str = "body";
const LOCAL: &str = "local";

#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum BodyError {
    #[error("the update cannot be read")]
    Unreadable,
    #[error("the block cannot be read")]
    InvalidBlock,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct BodyMark {
    pub kind: String,
    /// JSON.
    pub attributes: String,
}

/// Letters with the same marks, or one thing among them, such as a tag. That counts as one letter and has its JSON in `atom`.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct BodyRun {
    pub text: String,
    pub marks: Vec<BodyMark>,
    pub atom: Option<String>,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct BodyContainer {
    pub key: String,
    pub kind: String,
    /// JSON.
    pub attributes: String,
    /// The kind of the list, for an item.
    pub list: Option<String>,
    /// JSON.
    pub list_attributes: String,
    pub place: u32,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct BodyLine {
    pub key: String,
    pub kind: String,
    /// JSON.
    pub attributes: String,
    pub runs: Vec<BodyRun>,
    pub path: Vec<BodyContainer>,
    /// Whether this is no text. `content` has the JSON of everything that is in it.
    pub is_object: bool,
    pub content: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct BodyPoint {
    pub key: String,
    /// In units of UTF-16, as the text views of the system count.
    pub at: u32,
}

/// Which lines are different now.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct BodySplice {
    pub start: u32,
    pub removed: u32,
    pub lines: Vec<BodyLine>,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct BodyChange {
    /// What others need to know of the change.
    pub update: Option<Vec<u8>>,
    pub splice: Option<BodySplice>,
    pub caret: Option<BodyPoint>,
}

/// Something in a block that has lines of its own, such as a cell or a column.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct BodyPart {
    /// Stays the same while the part is in the document, wherever it moves in its block.
    pub id: String,
    /// The way to it from the block, as the numbers of the elements.
    pub path: Vec<u32>,
    pub kind: String,
    /// JSON.
    pub attributes: String,
}

/// The text of a memo, which several devices can change at the same time. The lines of a part are a `Body` as well, in the same document.
#[derive(uniffi::Object)]
pub struct Body {
    state: Mutex<State>,
}

struct State {
    doc: Doc,
    root: XmlFragmentRef,
    lines: Vec<Line>,
    elements: Vec<Option<XmlElementRef>>,
    undo: Arc<Mutex<UndoManager>>,
    updates: Arc<Mutex<Vec<Vec<u8>>>>,
    /// Several changes are one step for the user meanwhile.
    is_step_open: Arc<AtomicBool>,
    /// Counts the changes of the document, and `seen` those that `lines` has.
    changes: Arc<AtomicU64>,
    seen: u64,
}

fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

#[uniffi::export]
impl Body {
    /// Puts a body together from what is stored of it.
    #[uniffi::constructor]
    pub fn open(updates: Vec<Vec<u8>>) -> Result<Self, BodyError> {
        let doc = Doc::with_options(Options::default());
        let root = doc.get_or_insert_xml_fragment(ROOT);
        for update in &updates {
            apply(&doc, update)?;
        }
        let collected = Arc::new(Mutex::new(Vec::new()));
        let collector = Arc::clone(&collected);
        let changes = Arc::new(AtomicU64::new(0));
        let counter = Arc::clone(&changes);
        doc.observe_update_v1(LOCAL, move |_, event| {
            counter.fetch_add(1, Ordering::Relaxed);
            lock(&collector).push(event.update.clone());
        })
        .map_err(|_| BodyError::Unreadable)?;
        let mut undo = UndoManager::with_options(UndoOptions::default());
        undo.expand_scope(&doc, &root);
        undo.include_origin(LOCAL);
        let mut state = State {
            doc,
            root,
            lines: Vec::new(),
            elements: Vec::new(),
            undo: Arc::new(Mutex::new(undo)),
            updates: collected,
            is_step_open: Arc::new(AtomicBool::new(false)),
            changes,
            seen: 0,
        };
        state.read();
        Ok(Self { state: Mutex::new(state) })
    }

    /// What in a block has lines of its own.
    pub fn parts(&self, key: String) -> Vec<BodyPart> {
        let state = lock(&self.state);
        let Some(element) = state.element(&key) else { return Vec::new() };
        let mut parts = Vec::new();
        find_parts(&state.doc.transact(), element, &mut Vec::new(), &mut parts);
        parts
    }

    /// The lines of a part, to be read and changed like those of a whole text.
    pub fn open_part(&self, key: String, id: String) -> Option<Arc<Self>> {
        let state = lock(&self.state);
        let element = state.element(&key)?;
        let part = find_part(&state.doc.transact(), element, &id)?;
        Some(Arc::new(Self {
            state: Mutex::new(state.of_part(&part)),
        }))
    }

    /// Whether the document has the block, wherever it stands, that copies show elsewhere.
    pub fn has_shared(&self, id: String) -> bool {
        let state = lock(&self.state);
        state.find_shared(&id).is_some()
    }

    /// The lines of the block that copies show elsewhere.
    pub fn open_shared(&self, id: String) -> Option<Arc<Self>> {
        let state = lock(&self.state);
        let part = state.find_shared(&id)?;
        Some(Arc::new(Self {
            state: Mutex::new(state.of_part(&part)),
        }))
    }

    /// Finds out what has changed through another part of the document.
    pub fn refresh(&self) -> BodyChange {
        let mut state = lock(&self.state);
        if state.is_current() {
            return BodyChange::nothing();
        }
        state.settle(None)
    }

    pub fn lines(&self) -> Vec<BodyLine> {
        lock(&self.state).lines.iter().map(to_view).collect()
    }

    /// Takes in what was written elsewhere.
    pub fn apply(&self, update: Vec<u8>) -> Result<BodyChange, BodyError> {
        let mut state = lock(&self.state);
        apply(&state.doc, &update)?;
        lock(&state.updates).clear();
        Ok(BodyChange {
            update: None,
            ..state.settle(None)
        })
    }

    /// The parts of the text between its dividers. One in which nothing is written is left out, but not the first one, which stands under the title.
    pub fn slides(&self) -> Result<Vec<Arc<Self>>, BodyError> {
        let nodes = lock(&self.state).nodes();
        let is_written = |node: &Node| &*node.kind != "paragraph" || !node.children.is_empty();
        nodes
            .split(|node| &*node.kind == "horizontalRule")
            .enumerate()
            .filter(|(index, slide)| *index == 0 || slide.iter().any(is_written))
            .map(|(_, slide)| Ok(Arc::new(Self::of_nodes(slide)?)))
            .collect()
    }

    /// Everything as one update.
    pub fn encode(&self) -> Vec<u8> {
        lock(&self.state).doc.transact().encode_state_as_update_v1(&StateVector::default())
    }

    pub fn state_vector(&self) -> Vec<u8> {
        lock(&self.state).doc.transact().state_vector().encode_v1()
    }

    /// What somebody lacks who has told what they have.
    pub fn encode_since(&self, state_vector: Vec<u8>) -> Result<Vec<u8>, BodyError> {
        let known = StateVector::decode_v1(&state_vector).map_err(|_| BodyError::Unreadable)?;
        Ok(lock(&self.state).doc.transact().encode_state_as_update_v1(&known))
    }

    /// The beginning of the text, as the lists show it.
    pub fn snippet(&self) -> String {
        summary::snippet(&lock(&self.state).lines)
    }

    /// The names of the tags in the text, each of them once.
    pub fn tags(&self) -> Vec<String> {
        summary::tags(&lock(&self.state).nodes())
    }

    /// Writes a place in the text so that it stays right while others write before it, as the web app does.
    pub fn place(&self, point: BodyPoint) -> Option<Vec<u8>> {
        let state = lock(&self.state);
        let element = state.element(&point.key)?;
        let transaction = state.doc.transact();
        let mut at = point.at;
        for child in element.children(&transaction) {
            let XmlOut::Text(text) = &child else {
                at = at.checked_sub(1)?;
                continue;
            };
            let letters = letters_in(&transaction, text);
            let length = count_units(&letters);
            if at <= length {
                let index = text.sticky_index(&transaction, bytes_before(&letters, at), Assoc::After)?;
                return Some(index.encode_v1());
            }
            at -= length;
        }
        None
    }

    /// Finds such a place again. `None` where it cannot be read, or its text is not here.
    pub fn find_place(&self, place: Vec<u8>) -> Option<BodyPoint> {
        let index = StickyIndex::decode_v1(&place).ok()?;
        let state = lock(&self.state);
        let transaction = state.doc.transact();
        let offset = index.get_offset(&transaction)?;
        let wanted = offset.branch.id();
        state.lines.iter().zip(&state.elements).find_map(|(line, element)| {
            let element = element.as_ref().filter(|_| line.is_text())?;
            let mut at = 0;
            for (child, number) in element.children(&transaction).zip(0..) {
                if AsRef::<Branch>::as_ref(element).id() == wanted && number == offset.index {
                    return Some(BodyPoint { key: line.key.clone(), at });
                }
                let XmlOut::Text(text) = &child else {
                    at += 1;
                    continue;
                };
                let letters = letters_in(&transaction, text);
                if AsRef::<Branch>::as_ref(text).id() == wanted {
                    let inside = if index.is_relative() {
                        units_before(&letters, offset.index)
                    } else {
                        count_units(&letters)
                    };
                    return Some(BodyPoint {
                        key: line.key.clone(),
                        at: at + inside,
                    });
                }
                at += count_units(&letters);
            }
            None
        })
    }

    /// Exchanges letters within a line. A line break among them stays within the line.
    pub fn replace(&self, point: BodyPoint, removed: u32, text: String, marks: Vec<BodyMark>) -> BodyChange {
        let mut state = lock(&self.state);
        let is_code = state
            .lines
            .iter()
            .any(|line| line.key == point.key && &*line.kind == crate::line::CODE);
        let marks = read_marks(&marks);
        let letters = if is_code {
            vec![Node::letters(&text, Vec::new())]
        } else {
            text_with_breaks(&text, &marks)
        };
        state.change_line(point, removed, letters)
    }

    /// Puts something among the letters, such as a tag.
    pub fn insert_atom(&self, point: BodyPoint, removed: u32, atom: String) -> Result<BodyChange, BodyError> {
        let atom = read_block(&atom)?;
        Ok(lock(&self.state).change_line(point, removed, vec![atom]))
    }

    /// Writes text whose line breaks begin new blocks.
    pub fn insert_text(&self, point: BodyPoint, text: String, marks: Vec<BodyMark>) -> BodyChange {
        let marks = read_marks(&marks);
        lock(&self.state).change(true, |draft| draft.insert_text(&point.into(), &text, &marks))
    }

    pub fn split(&self, point: BodyPoint) -> BodyChange {
        lock(&self.state).change(true, |draft| draft.split(&point.into()))
    }

    pub fn join_back(&self, key: String) -> BodyChange {
        lock(&self.state).change(true, |draft| draft.join_back(&key))
    }

    pub fn remove(&self, from: BodyPoint, to: BodyPoint) -> BodyChange {
        lock(&self.state).change(true, |draft| draft.remove(&from.into(), &to.into()))
    }

    /// Puts text in place of what lies between two places, in one step that can be undone.
    pub fn exchange(&self, from: BodyPoint, to: BodyPoint, text: String, marks: Vec<BodyMark>) -> BodyChange {
        let marks = read_marks(&marks);
        lock(&self.state).change(true, |draft| {
            let place = draft.remove(&from.into(), &to.into())?;
            draft.insert_text(&place, &text, &marks)
        })
    }

    pub fn set_kind(&self, from: String, to: String, kind: String, attributes: String) -> BodyChange {
        let attributes = read_attributes(&attributes);
        lock(&self.state).change(true, |draft| draft.set_kind(&from, &to, &kind, &attributes))
    }

    /// `list` is `bulletList`, `orderedList` or `taskList`, and `None` for text that is in no list.
    pub fn set_list(&self, from: String, to: String, list: Option<String>) -> BodyChange {
        lock(&self.state).change(true, |draft| draft.set_list(&from, &to, list.as_deref()))
    }

    pub fn indent(&self, key: String) -> BodyChange {
        lock(&self.state).change(true, |draft| draft.indent(&key))
    }

    pub fn outdent(&self, key: String) -> BodyChange {
        lock(&self.state).change(true, |draft| draft.outdent(&key))
    }

    /// `kind` is `blockquote`, `callout` or `details`.
    pub fn wrap(&self, from: String, to: String, kind: String) -> BodyChange {
        lock(&self.state).change(true, |draft| draft.wrap(&from, &to, &kind))
    }

    pub fn unwrap(&self, container: String) -> BodyChange {
        lock(&self.state).change(true, |draft| draft.unwrap(&container))
    }

    pub fn set_attributes(&self, key: String, attributes: String) -> BodyChange {
        let attributes = read_attributes(&attributes);
        lock(&self.state).change(true, |draft| draft.set_attributes(&key, &attributes))
    }

    /// Changes the list that an item is in.
    pub fn set_list_attributes(&self, item: String, attributes: String) -> BodyChange {
        let attributes = read_attributes(&attributes);
        lock(&self.state).change(true, |draft| draft.set_list_attributes(&item, &attributes))
    }

    /// Gives letters a mark with the attributes in JSON, or takes it away with `None`. The attributes of `textStyle` come to those that letters
    /// have already, and `null` takes one away.
    pub fn set_mark(&self, from: BodyPoint, to: BodyPoint, kind: String, attributes: Option<String>) -> BodyChange {
        let attributes = attributes.map(|attributes| read_attributes(&attributes));
        lock(&self.state).change(true, |draft| draft.set_mark(&from.into(), &to.into(), &kind, attributes.as_ref()))
    }

    /// Puts a block that is no text behind a line. It gets a name if it has none.
    pub fn insert_block(&self, key: String, block: String) -> Result<BodyChange, BodyError> {
        let mut block = read_block(&block)?;
        block.attributes.entry(ID).or_insert_with(|| Value::from(new_id()));
        Ok(lock(&self.state).change(true, |draft| draft.insert_object(&key, block)))
    }

    /// Exchanges a block that is no text, or puts any block in the place of a line. What is the same in both stays as it is in the document.
    pub fn exchange_block(&self, key: String, block: String) -> Result<BodyChange, BodyError> {
        let block = read_block(&block)?;
        Ok(lock(&self.state).change(true, |draft| draft.exchange_object(&key, block)))
    }

    /// The blocks that some lines make, as a JSON array. The first `depth` things that the lines lie in are left out.
    pub fn blocks(&self, from: String, to: String, depth: u32) -> String {
        let state = lock(&self.state);
        let find = |key: &str| state.lines.iter().position(|line| line.key == key);
        let (Some(start), Some(end)) = (find(&from), find(&to)) else {
            return "[]".to_owned();
        };
        let lines: Vec<_> = state.lines[start..(end + 1).max(start)]
            .iter()
            .map(|line| line.clone().moved_into(&[], depth as usize))
            .collect();
        Value::Array(build(&lines).iter().map(Node::to_json).collect()).to_string()
    }

    /// The blocks between two places, as a JSON array for `paste`. Of the first and the last line only what lies between is there.
    pub fn copy(&self, from: BodyPoint, to: BodyPoint) -> String {
        let state = lock(&self.state);
        let find = |key: &str| state.lines.iter().position(|line| line.key == key);
        let (Some(start), Some(end)) = (find(&from.key), find(&to.key)) else {
            return "[]".to_owned();
        };
        let mut lines = state.lines[start..(end + 1).max(start)].to_vec();
        if let Some(last) = lines.last_mut().filter(|line| line.is_text()) {
            let (before, _) = last.split_letters(to.at as usize);
            last.set_letters(before);
        }
        let is_single = lines.len() == 1;
        if let Some(first) = lines.first_mut().filter(|line| line.is_text()) {
            let (_, after) = first.split_letters(from.at as usize);
            if is_single && &*first.kind != crate::line::CODE {
                *first = Line::paragraph(first.key.clone(), Vec::new());
            }
            first.set_letters(after);
        }
        if !is_single && to.at == 0 && lines.last().is_some_and(Line::is_text) {
            lines.pop();
        }
        let Some(first) = lines.first() else { return "[]".to_owned() };
        let mut depth = first
            .path
            .iter()
            .enumerate()
            .take_while(|(depth, container)| {
                let is_there = |line: &Line| line.path.get(*depth).is_some_and(|other| other.key == container.key);
                lines.iter().all(is_there)
            })
            .count();
        // An item goes with its text.
        if depth > 0 && first.is_item_head() && depth == first.path.len() {
            depth -= 1;
        }
        let lines: Vec<_> = lines.into_iter().map(|line| line.moved_into(&[], depth)).collect();
        Value::Array(build(&lines).iter().map(Node::to_json).collect()).to_string()
    }

    /// Puts copied blocks, a JSON array, in the place of what lies between two places. They get new names.
    pub fn paste(&self, from: BodyPoint, to: BodyPoint, blocks: String) -> Result<BodyChange, BodyError> {
        let lines = read_lines(&blocks, true)?;
        Ok(lock(&self.state).change(true, |draft| {
            let point = if from == to {
                from.into()
            } else {
                draft.remove(&from.into(), &to.into())?
            };
            draft.paste(&point, lines)
        }))
    }

    /// Puts blocks, a JSON array, in the place of some lines.
    pub fn exchange_blocks(&self, from: String, to: String, depth: u32, blocks: String) -> Result<BodyChange, BodyError> {
        let lines = read_lines(&blocks, false)?;
        Ok(lock(&self.state).change(true, |draft| draft.exchange_lines(&from, &to, depth as usize, lines)))
    }

    /// Puts blocks, a JSON array, behind a line. They get new names, so that a copy is no second one of the same.
    pub fn insert_blocks(&self, key: String, depth: u32, blocks: String) -> Result<BodyChange, BodyError> {
        let lines = read_lines(&blocks, true)?;
        Ok(lock(&self.state).change(true, |draft| draft.insert_lines(&key, depth as usize, lines)))
    }

    /// Moves lines before or behind the line `target`, into the first `target_depth` things that it lies in. What they lie in from `depth` on
    /// goes along.
    pub fn move_lines(&self, from: String, to: String, depth: u32, target: String, is_after: bool, target_depth: u32) -> BodyChange {
        lock(&self.state).change(true, |draft| {
            draft.move_lines(&from, &to, depth as usize, &target, is_after, target_depth as usize)
        })
    }

    /// Takes a block away.
    pub fn remove_block(&self, key: String) -> BodyChange {
        lock(&self.state).change(true, |draft| draft.remove_line(&key))
    }

    /// Puts an empty line at the end.
    pub fn append_paragraph(&self) -> BodyChange {
        lock(&self.state).change(true, |draft| {
            let end = draft.lines.len();
            Some(draft.insert_paragraph(end, &[], false))
        })
    }

    /// Everything until `end_step` is undone at once.
    pub fn begin_step(&self) {
        let state = lock(&self.state);
        lock(&state.undo).reset();
        state.is_step_open.store(true, Ordering::Relaxed);
    }

    pub fn end_step(&self) {
        let state = lock(&self.state);
        state.is_step_open.store(false, Ordering::Relaxed);
        lock(&state.undo).reset();
    }

    pub fn undo(&self) -> BodyChange {
        let mut state = lock(&self.state);
        lock(&state.undo).undo_blocking();
        state.settle(None)
    }

    pub fn redo(&self) -> BodyChange {
        let mut state = lock(&self.state);
        lock(&state.undo).redo_blocking();
        state.settle(None)
    }

    pub fn can_undo(&self) -> bool {
        lock(&lock(&self.state).undo).can_undo()
    }

    pub fn can_redo(&self) -> bool {
        lock(&lock(&self.state).undo).can_redo()
    }
}

#[uniffi::export]
pub fn body_schema_version() -> u32 {
    SCHEMA_VERSION
}

/// The blocks that a Markdown text describes, as a JSON array. `None` when they lie too deep in each other.
#[uniffi::export]
pub fn read_markdown(text: &str) -> Option<String> {
    let blocks = crate::markdown::parse(text).ok()?;
    Some(blocks.iter().map(Node::to_json).collect::<Value>().to_string())
}

/// The blocks that the HTML of another program describes, as a JSON array.
#[uniffi::export]
pub fn read_html(html: &str) -> String {
    crate::html::parse(html).iter().map(Node::to_json).collect::<Value>().to_string()
}

/// Writes blocks, a JSON array, as the HTML that other programs and the web take.
#[uniffi::export]
pub fn write_html(blocks: &str) -> String {
    let Ok(Value::Array(blocks)) = serde_json::from_str(blocks) else {
        return String::new();
    };
    let blocks: Vec<_> = blocks.iter().filter_map(Node::from_json).collect();
    crate::html::write(&blocks)
}

/// Puts several updates of one body together.
#[uniffi::export]
pub fn merge_body_updates(updates: Vec<Vec<u8>>) -> Result<Vec<u8>, BodyError> {
    yrs::merge_updates_v1(updates).map_err(|_| BodyError::Unreadable)
}

#[uniffi::export]
pub fn body_state_vector(update: Vec<u8>) -> Result<Vec<u8>, BodyError> {
    yrs::encode_state_vector_from_update_v1(&update).map_err(|_| BodyError::Unreadable)
}

impl Body {
    /// The blocks of a stored text.
    pub(crate) fn read_nodes(update: &[u8]) -> Result<Vec<Node>, BodyError> {
        let doc = Doc::new();
        let root = doc.get_or_insert_xml_fragment(ROOT);
        apply(&doc, update)?;
        Ok(Node::read_all(&doc.transact(), &root))
    }

    /// A text that consists of these blocks.
    pub(crate) fn of_nodes(nodes: &[Node]) -> Result<Self, BodyError> {
        let body = Self::open(Vec::new())?;
        let mut state = lock(&body.state);
        let mut transaction = state.doc.transact_mut();
        Rewriter {
            transaction: &mut transaction,
        }
        .rewrite(&state.root, nodes);
        drop(transaction);
        state.read();
        drop(state);
        Ok(body)
    }
}

pub(crate) fn apply(doc: &Doc, update: &[u8]) -> Result<(), BodyError> {
    let update = Update::decode_v1(update).map_err(|_| BodyError::Unreadable)?;
    doc.transact_mut().apply_update(update).map_err(|_| BodyError::Unreadable)
}

fn letters_in<T: ReadTxn>(transaction: &T, text: &XmlTextRef) -> String {
    let mut nodes = Vec::new();
    read_text(transaction, text, &mut nodes);
    nodes.iter().map(|node| &*node.text).collect()
}

/// The documents count bytes, and everybody else units of UTF-16.
fn count_units(letters: &str) -> u32 {
    letters.chars().map(|letter| if letter.len_utf16() == 2 { 2 } else { 1 }).sum()
}

fn bytes_before(letters: &str, at: u32) -> u32 {
    let mut units = 0;
    let end = letters.char_indices().find(|(_, letter)| {
        let is_there = units >= at;
        units += if letter.len_utf16() == 2 { 2 } else { 1 };
        is_there
    });
    u32::try_from(end.map_or(letters.len(), |(index, _)| index)).unwrap_or(u32::MAX)
}

fn units_before(letters: &str, bytes: u32) -> u32 {
    let end = usize::try_from(bytes).unwrap_or(usize::MAX).min(letters.len());
    count_units(letters.get(..end).unwrap_or(letters))
}

fn has_lines(kind: &str) -> bool {
    matches!(kind, "column" | "tab" | "tableCell" | "tableHeader" | "syncedBlock")
}

fn part_id(element: &XmlElementRef) -> String {
    format!("{:?}", AsRef::<Branch>::as_ref(element).id())
}

fn find_parts<T: ReadTxn>(transaction: &T, element: &XmlElementRef, path: &mut Vec<u32>, parts: &mut Vec<BodyPart>) {
    let node = Node::read_shallow(transaction, element);
    if has_lines(&node.kind) {
        parts.push(BodyPart {
            id: part_id(element),
            path: path.clone(),
            kind: node.kind.as_ref().to_owned(),
            attributes: write_attributes(&node.attributes),
        });
        return;
    }
    let children = element.children(transaction).filter_map(|child| match child {
        XmlOut::Element(child) => Some(child),
        _ => None,
    });
    for (child, index) in children.zip(0..) {
        path.push(index);
        find_parts(transaction, &child, path, parts);
        path.pop();
    }
}

fn find_part<T: ReadTxn>(transaction: &T, element: &XmlElementRef, id: &str) -> Option<XmlElementRef> {
    if part_id(element) == id {
        return Some(element.clone());
    }
    element.children(transaction).find_map(|child| match child {
        XmlOut::Element(child) => find_part(transaction, &child, id),
        _ => None,
    })
}

impl State {
    fn find_shared(&self, id: &str) -> Option<XmlElementRef> {
        let transaction = self.doc.transact();
        let root = transaction.get_xml_fragment(ROOT)?;
        root.successors(&transaction).find_map(|child| match child {
            XmlOut::Element(child) => {
                let node = Node::read_shallow(&transaction, &child);
                let is_found = node.kind.as_ref() == "syncedBlock" && node.id() == Some(id) && node.string("sourceBlockId").is_none();
                is_found.then_some(child)
            }
            _ => None,
        })
    }

    /// The lines of an element of the same document.
    fn of_part(&self, part: &XmlElementRef) -> Self {
        let root: &XmlFragmentRef = part.as_ref();
        let mut part = Self {
            doc: self.doc.clone(),
            root: root.clone(),
            lines: Vec::new(),
            elements: Vec::new(),
            undo: Arc::clone(&self.undo),
            updates: Arc::clone(&self.updates),
            is_step_open: Arc::clone(&self.is_step_open),
            changes: Arc::clone(&self.changes),
            seen: 0,
        };
        part.read();
        part
    }

    fn element(&self, key: &str) -> Option<&XmlElementRef> {
        let index = self.lines.iter().position(|line| line.key == key)?;
        self.elements[index].as_ref()
    }

    fn is_current(&self) -> bool {
        self.seen == self.changes.load(Ordering::Relaxed)
    }

    fn nodes(&self) -> Vec<Node> {
        Node::read_all(&self.doc.transact(), &self.root)
    }

    fn read(&mut self) {
        self.seen = self.changes.load(Ordering::Relaxed);
        let (lines, elements) = flatten(&self.doc.transact(), &self.root);
        self.lines = lines;
        self.elements = elements;
        if self.lines.is_empty() {
            // Nobody has written anything. The line gets into the document with the first letter.
            let id = new_id();
            let mut line = Line::paragraph(id.clone(), Vec::new());
            line.attributes.insert(ID.to_owned(), Value::from(id));
            self.lines.push(line);
            self.elements.push(None);
        }
    }

    /// Changes the letters of one line without reading the others again.
    fn change_line(&mut self, point: BodyPoint, removed: u32, letters: Vec<Node>) -> BodyChange {
        let Some(index) = self.lines.iter().position(|line| line.key == point.key) else {
            return BodyChange::nothing();
        };
        let Some(element) = self.elements[index].clone().filter(|_| self.lines[index].is_text()) else {
            return self.change(false, |draft| draft.replace(&point.into(), removed as usize, letters));
        };
        let mut draft = Draft {
            lines: vec![self.lines[index].clone()],
        };
        let caret = draft.replace(&point.into(), removed as usize, letters);
        let Some(line) = draft.lines.pop().filter(|line| *line != self.lines[index]) else {
            return BodyChange {
                caret: caret.map(Into::into),
                ..BodyChange::nothing()
            };
        };
        let mut transaction = self.doc.transact_mut_with(LOCAL);
        let wanted = to_node(&line);
        Rewriter {
            transaction: &mut transaction,
        }
        .update_element(&element, &wanted);
        let was_current = self.is_current();
        drop(transaction);
        if was_current {
            self.seen = self.changes.load(Ordering::Relaxed);
        }
        self.lines[index] = line;
        BodyChange {
            update: self.take_updates(),
            splice: Some(BodySplice {
                start: to_count(index),
                removed: 1,
                lines: vec![to_view(&self.lines[index])],
            }),
            caret: caret.map(Into::into),
        }
    }

    fn change(&mut self, is_own_step: bool, change: impl FnOnce(&mut Draft) -> Option<Point>) -> BodyChange {
        // What was written in a part of a block is not in the lines of the block yet, and must not be overwritten with what it was before.
        let told = self.lines.clone();
        if !self.is_current() {
            self.read();
        }
        let mut draft = Draft { lines: self.lines.clone() };
        let caret = change(&mut draft);
        if caret.is_none() || draft.lines == self.lines {
            return self.settle_from(&told, caret);
        }
        draft.repair();
        let is_own_step = is_own_step && !self.is_step_open.load(Ordering::Relaxed);
        if is_own_step {
            lock(&self.undo).reset();
        }
        let wanted = build(&draft.lines);
        let mut transaction = self.doc.transact_mut_with(LOCAL);
        Rewriter {
            transaction: &mut transaction,
        }
        .rewrite(&self.root, &wanted);
        drop(transaction);
        if is_own_step {
            lock(&self.undo).reset();
        }
        self.read();
        self.settle_from(&told, caret)
    }

    /// Finds out what is different now.
    fn settle(&mut self, caret: Option<Point>) -> BodyChange {
        let before = std::mem::take(&mut self.lines);
        self.read();
        self.settle_from(&before, caret)
    }

    fn settle_from(&self, before: &[Line], caret: Option<Point>) -> BodyChange {
        let after = &self.lines;
        let start = before.iter().zip(after).take_while(|(one, other)| one == other).count();
        let end = before[start..]
            .iter()
            .rev()
            .zip(after[start..].iter().rev())
            .take_while(|(one, other)| one == other)
            .count();
        let removed = before.len() - end - start;
        let lines: Vec<_> = after[start..after.len() - end].iter().map(to_view).collect();
        let splice = (removed > 0 || !lines.is_empty()).then(|| BodySplice {
            start: to_count(start),
            removed: to_count(removed),
            lines,
        });
        BodyChange {
            update: self.take_updates(),
            splice,
            caret: caret.map(Into::into),
        }
    }

    fn take_updates(&self) -> Option<Vec<u8>> {
        let mut updates = std::mem::take(&mut *lock(&self.updates));
        if updates.len() > 1 {
            yrs::merge_updates_v1(&updates).ok()
        } else {
            updates.pop()
        }
    }
}

impl BodyChange {
    fn nothing() -> Self {
        Self {
            update: None,
            splice: None,
            caret: None,
        }
    }
}

impl From<BodyPoint> for Point {
    fn from(point: BodyPoint) -> Self {
        Self {
            key: point.key,
            at: point.at as usize,
        }
    }
}

impl From<Point> for BodyPoint {
    fn from(point: Point) -> Self {
        Self {
            key: point.key,
            at: to_count(point.at),
        }
    }
}

fn to_count(count: usize) -> u32 {
    u32::try_from(count).unwrap_or(u32::MAX)
}

fn write_attributes(attributes: &Map<String, Value>) -> String {
    Value::Object(attributes.clone()).to_string()
}

fn read_attributes(json: &str) -> Map<String, Value> {
    match serde_json::from_str(json) {
        Ok(Value::Object(attributes)) => attributes,
        _ => Map::new(),
    }
}

fn read_marks(marks: &[BodyMark]) -> Vec<Mark> {
    let mut marks: Vec<_> = marks
        .iter()
        .map(|mark| Mark {
            kind: mark.kind.clone(),
            attributes: read_attributes(&mark.attributes),
        })
        .collect();
    marks.sort_by(|one, other| one.kind.cmp(&other.kind));
    marks
}

/// Reads blocks as lines. Those of a whole new text get names of their own.
fn read_lines(json: &str, is_renamed: bool) -> Result<Vec<Line>, BodyError> {
    let Ok(Value::Array(blocks)) = serde_json::from_str(json) else {
        return Err(BodyError::InvalidBlock);
    };
    let mut nodes = Vec::new();
    for block in &blocks {
        let mut node = Node::from_json(block).ok_or(BodyError::InvalidBlock)?;
        name_all(&mut node, is_renamed);
        nodes.push(node);
    }
    let doc = Doc::with_options(Options::default());
    let root = doc.get_or_insert_xml_fragment(ROOT);
    let mut transaction = doc.transact_mut();
    Rewriter {
        transaction: &mut transaction,
    }
    .rewrite(&root, &nodes);
    Ok(flatten(&transaction, &root).0)
}

/// The blocks that have a name in the contract.
fn has_name(kind: &str) -> bool {
    !matches!(
        kind,
        "text"
            | "bulletList"
            | "orderedList"
            | "taskList"
            | "detailsSummary"
            | "detailsContent"
            | "columnList"
            | "column"
            | "tableRow"
            | "tableCell"
            | "tableHeader"
            | "hardBreak"
            | "inlineMath"
            | "pageMention"
            | "dateMention"
            | "tag"
    )
}

fn name_all(node: &mut Node, is_renamed: bool) {
    if has_name(&node.kind) && (is_renamed || node.id().is_none()) {
        node.attributes.insert(ID.to_owned(), Value::from(new_id()));
    }
    for child in &mut node.children {
        name_all(child, is_renamed);
    }
}

fn read_block(json: &str) -> Result<Node, BodyError> {
    let json = serde_json::from_str(json).map_err(|_| BodyError::InvalidBlock)?;
    Node::from_json(&json).ok_or(BodyError::InvalidBlock)
}

fn to_view(line: &Line) -> BodyLine {
    let runs = line.letters.iter().map(|node| BodyRun {
        text: node.text.clone(),
        marks: node
            .marks
            .iter()
            .map(|mark| BodyMark {
                kind: mark.kind.clone(),
                attributes: write_attributes(&mark.attributes),
            })
            .collect(),
        atom: (!node.is_text()).then(|| node.to_json().to_string()),
    });
    let path = line.path.iter().map(|container| BodyContainer {
        key: container.key.clone(),
        kind: container.kind.as_ref().to_owned(),
        attributes: write_attributes(&container.attributes),
        list: container.list.as_ref().map(|list| list.kind.as_ref().to_owned()),
        list_attributes: container
            .list
            .as_ref()
            .map_or_else(|| "{}".to_owned(), |list| write_attributes(&list.attributes)),
        place: container.place,
    });
    BodyLine {
        key: line.key.clone(),
        kind: line.kind.as_ref().to_owned(),
        attributes: write_attributes(&line.attributes),
        runs: runs.collect(),
        path: path.collect(),
        is_object: !line.is_text(),
        content: line
            .object
            .as_ref()
            .filter(|object| !object.children.is_empty())
            .map(|object| object.to_json().to_string()),
    }
}
