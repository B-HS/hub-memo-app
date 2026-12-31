use std::{collections::HashMap, sync::Arc};

use serde_json::Value;
use yrs::{
    Any, In, Text, TransactionMut, Xml, XmlElementPrelim, XmlElementRef, XmlFragment, XmlFragmentRef, XmlOut, XmlTextPrelim, XmlTextRef,
    types::{Attrs, Delta},
};

use crate::node::{Mark, Node, read_text};

/// Comparing longer lists with each other takes too much memory. What is in the middle of them is replaced then.
const MAX_COMPARED: usize = 4_000_000;

enum Part {
    Element(XmlElementRef, Node),
    Letters(XmlTextRef, Vec<Node>),
}

enum Piece<'a> {
    Element(&'a Node),
    Letters(&'a [Node]),
}

type Letter = (char, usize);

/// Changes documents the way the editor of the web does: only where something is different, so that what others write at the same time
/// stays.
pub struct Rewriter<'a, 'doc> {
    pub transaction: &'a mut TransactionMut<'doc>,
}

impl Rewriter<'_, '_> {
    pub fn rewrite(&mut self, parent: &XmlFragmentRef, wanted: &[Node]) {
        let known = self.parts(parent);
        let wanted = pieces(wanted);
        let start = known.iter().zip(&wanted).take_while(|(part, piece)| is_equal(part, piece)).count();
        let end = known[start..]
            .iter()
            .rev()
            .zip(wanted[start..].iter().rev())
            .take_while(|(part, piece)| is_equal(part, piece))
            .count();
        let known = &known[start..known.len() - end];
        let wanted = &wanted[start..wanted.len() - end];

        let mut index = u32::try_from(start).unwrap_or(u32::MAX);
        let (mut next_known, mut next_wanted) = (0, 0);
        for (part, piece) in pair(known, wanted).into_iter().chain([(known.len(), wanted.len())]) {
            let gone = u32::try_from(part - next_known).unwrap_or(u32::MAX);
            if gone > 0 {
                parent.remove_range(self.transaction, index, gone);
            }
            for piece in &wanted[next_wanted..piece] {
                self.insert_piece(parent, index, piece);
                index += 1;
            }
            if part < known.len() {
                self.update(&known[part], &wanted[piece]);
                index += 1;
            }
            (next_known, next_wanted) = (part + 1, piece + 1);
        }
    }

    pub fn update_element(&mut self, element: &XmlElementRef, wanted: &Node) {
        let known = Node::read(self.transaction, element);
        self.change_element(element, &known, wanted);
    }

    fn update(&mut self, part: &Part, piece: &Piece<'_>) {
        match (part, piece) {
            (Part::Element(element, known), Piece::Element(wanted)) if known != *wanted => self.change_element(element, known, wanted),
            (Part::Letters(text, known), Piece::Letters(wanted)) => self.write(text, known, wanted),
            _ => {}
        }
    }

    fn change_element(&mut self, element: &XmlElementRef, known: &Node, wanted: &Node) {
        for name in known.attributes.keys().filter(|name| !wanted.attributes.contains_key(*name)) {
            element.remove_attribute(self.transaction, &name.as_str());
        }
        for (name, value) in &wanted.attributes {
            if known.attributes.get(name) != Some(value) {
                self.set(element, name, value);
            }
        }
        if known.children != wanted.children {
            self.rewrite(element.as_ref(), &wanted.children);
        }
    }

    fn insert_piece(&mut self, parent: &XmlFragmentRef, index: u32, piece: &Piece<'_>) {
        match piece {
            Piece::Letters(letters) => {
                let text = parent.insert(self.transaction, index, XmlTextPrelim::new(""));
                self.write(&text, &[], letters);
            }
            Piece::Element(node) => {
                let element = parent.insert(self.transaction, index, XmlElementPrelim::empty(&*node.kind));
                for (name, value) in &node.attributes {
                    self.set(&element, name, value);
                }
                for (piece, index) in pieces(&node.children).iter().zip(0..) {
                    self.insert_piece(element.as_ref(), index, piece);
                }
            }
        }
    }

    fn set(&mut self, element: &XmlElementRef, name: &str, value: &Value) {
        if let Some(value) = to_any(value) {
            element.insert_attribute(self.transaction, name, value);
        }
    }

    fn parts(&self, parent: &XmlFragmentRef) -> Vec<Part> {
        let parts = parent.children(self.transaction).filter_map(|child| match child {
            XmlOut::Element(element) => {
                let node = Node::read(self.transaction, &element);
                Some(Part::Element(element, node))
            }
            XmlOut::Text(text) => {
                let mut letters = Vec::new();
                read_text(self.transaction, &text, &mut letters);
                Some(Part::Letters(text, letters))
            }
            XmlOut::Fragment(_) => None,
        });
        parts.collect()
    }

    /// Changes the letters first and then the marks of those that stay, so that a new mark does not replace what somebody else writes there.
    fn write(&mut self, text: &XmlTextRef, known: &[Node], wanted: &[Node]) {
        let mut marks = Vec::new();
        let known = letters_of(known, &mut marks);
        let wanted = letters_of(wanted, &mut marks);
        let is_same = |((one, _), (other, _)): &(&Letter, &Letter)| one == other;
        let start = known.iter().zip(&wanted).take_while(is_same).count();
        let end = known[start..]
            .iter()
            .rev()
            .zip(wanted[start..].iter().rev())
            .take_while(is_same)
            .count();
        let gone = &known[start..known.len() - end];
        let new = &wanted[start..wanted.len() - end];

        if !gone.is_empty() || !new.is_empty() {
            let mut changes: Vec<Delta<In>> = Vec::new();
            if start > 0 {
                changes.push(Delta::Retain(bytes_of(&known[..start]), None));
            }
            if !gone.is_empty() {
                changes.push(Delta::Deleted(bytes_of(gone)));
            }
            for run in new.chunk_by(|(_, one), (_, other)| one == other) {
                let letters: String = run.iter().map(|(letter, _)| letter).collect();
                let attributes = to_attributes(marks[run[0].1], &[]);
                changes.push(Delta::Inserted(
                    Any::from(letters).into(),
                    (!attributes.is_empty()).then(|| Box::new(attributes)),
                ));
            }
            text.apply_delta(self.transaction, changes);
        }

        let current = known[..start].iter().chain(new).chain(&known[known.len() - end..]);
        let pairs: Vec<_> = current
            .zip(&wanted)
            .map(|(&(_, now), &(letter, then))| (letter, (now, then)))
            .collect();
        let Some(last) = pairs.iter().rposition(|(_, (now, then))| now != then) else {
            return;
        };
        let changes = pairs[..=last].chunk_by(|(_, one), (_, other)| one == other).map(|run| {
            let (now, then) = run[0].1;
            let length = bytes_of(run);
            let attributes = (now != then).then(|| Box::new(to_attributes(marks[then], marks[now])));
            Delta::<In>::Retain(length, attributes)
        });
        text.apply_delta(self.transaction, changes.collect::<Vec<_>>());
    }
}

/// Which parts become which pieces, both from the first to the last.
fn pair(known: &[Part], wanted: &[Piece<'_>]) -> Vec<(usize, usize)> {
    let mut pairs = Vec::new();
    let (mut next_known, mut next_wanted) = (0, 0);
    for (part, piece) in align(known, wanted).into_iter().chain([(known.len(), wanted.len())]) {
        let mut candidate = next_known;
        for (offset, unmatched) in wanted[next_wanted..piece].iter().enumerate() {
            if let Some(found) = (candidate..part).find(|place| can_become(&known[*place], unmatched)) {
                pairs.push((found, next_wanted + offset));
                candidate = found + 1;
            }
        }
        if part < known.len() {
            pairs.push((part, piece));
        }
        (next_known, next_wanted) = (part + 1, piece + 1);
    }
    pairs
}

/// The longest list of parts that are the same blocks in the same order.
fn align(known: &[Part], wanted: &[Piece<'_>]) -> Vec<(usize, usize)> {
    let (rows, columns) = (known.len(), wanted.len());
    if rows * columns > MAX_COMPARED {
        return Vec::new();
    }
    let width = columns + 1;
    let mut counts = vec![0_u16; (rows + 1) * width];
    for row in (0..rows).rev() {
        for column in (0..columns).rev() {
            counts[row * width + column] = if is_same_block(&known[row], &wanted[column]) {
                counts[(row + 1) * width + column + 1] + 1
            } else {
                counts[(row + 1) * width + column].max(counts[row * width + column + 1])
            };
        }
    }
    let mut pairs = Vec::new();
    let (mut row, mut column) = (0, 0);
    while row < rows && column < columns {
        if is_same_block(&known[row], &wanted[column]) {
            pairs.push((row, column));
            row += 1;
            column += 1;
        } else if counts[(row + 1) * width + column] >= counts[row * width + column + 1] {
            row += 1;
        } else {
            column += 1;
        }
    }
    pairs
}

fn is_equal(part: &Part, piece: &Piece<'_>) -> bool {
    match (part, piece) {
        (Part::Element(_, known), Piece::Element(wanted)) => known == *wanted,
        (Part::Letters(_, known), Piece::Letters(wanted)) => known == wanted,
        _ => false,
    }
}

fn is_same_block(part: &Part, piece: &Piece<'_>) -> bool {
    match (part, piece) {
        (Part::Element(_, known), Piece::Element(wanted)) => {
            known.kind == wanted.kind
                && match (known.id(), wanted.id()) {
                    (None, None) => known == *wanted || first_id(known).is_some_and(|id| first_id(wanted) == Some(id)),
                    (known, wanted) => known == wanted,
                }
        }
        _ => is_equal(part, piece),
    }
}

fn can_become(part: &Part, piece: &Piece<'_>) -> bool {
    match (part, piece) {
        (Part::Element(_, known), Piece::Element(wanted)) => known.kind == wanted.kind && known.id().is_none() && wanted.id().is_none(),
        (Part::Letters(..), Piece::Letters(_)) => true,
        _ => false,
    }
}

/// A list has no name of its own and goes by its first item.
fn first_id(node: &Node) -> Option<&str> {
    node.children.first()?.id()
}

fn pieces(nodes: &[Node]) -> Vec<Piece<'_>> {
    nodes
        .chunk_by(|one, other| one.is_text() && other.is_text())
        .map(|run| {
            if run[0].is_text() {
                Piece::Letters(run)
            } else {
                Piece::Element(&run[0])
            }
        })
        .collect()
}

/// Every letter with the number of its marks.
fn letters_of<'a>(nodes: &'a [Node], known: &mut Vec<&'a [Mark]>) -> Vec<Letter> {
    let mut letters = Vec::new();
    for node in nodes {
        let number = known.iter().position(|marks| *marks == node.marks).unwrap_or_else(|| {
            known.push(&node.marks);
            known.len() - 1
        });
        letters.extend(node.text.chars().map(|letter| (letter, number)));
    }
    letters
}

fn bytes_of<T>(letters: &[(char, T)]) -> u32 {
    letters
        .iter()
        .map(|(letter, _)| u32::try_from(letter.len_utf8()).unwrap_or(0))
        .sum()
}

fn to_attributes(marks: &[Mark], gone: &[Mark]) -> Attrs {
    let gone = gone
        .iter()
        .filter(|mark| marks.iter().all(|kept| kept.kind != mark.kind))
        .map(|mark| (Arc::from(&*mark.kind), Any::Null));
    let marks = marks.iter().map(|mark| {
        let values = mark
            .attributes
            .iter()
            .filter_map(|(name, value)| Some((name.clone(), to_any(value)?)));
        (Arc::from(&*mark.kind), Any::from(values.collect::<HashMap<_, _>>()))
    });
    marks.chain(gone).collect()
}

fn to_any(value: &Value) -> Option<Any> {
    serde_json::from_value(value.clone()).ok()
}
