use std::collections::HashSet;

use serde_json::{Map, Value};

use crate::{
    line::{CHECKED, CODE, Container, DETAILS, HEADING, Line, List, PARAGRAPH, SUMMARY, TASK_ITEM, TASK_LIST, new_id},
    node::{ID, Mark, Node},
};

const TEXT_STYLE: &str = "textStyle";

/// A place in the text. In front of something that is no text it is 0, and after it 1.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Point {
    pub key: String,
    pub at: usize,
}

impl Point {
    fn new(key: &str, at: usize) -> Self {
        Self { key: key.to_owned(), at }
    }
}

/// The lines of a body while they are being changed. Every change returns where the caret goes, or `None` if there was nothing to do.
pub struct Draft {
    pub lines: Vec<Line>,
}

impl Draft {
    pub fn find(&self, key: &str) -> Option<usize> {
        self.lines.iter().position(|line| line.key == key)
    }

    /// Exchanges letters within a line.
    pub fn replace(&mut self, point: &Point, removed: usize, letters: Vec<Node>) -> Option<Point> {
        let index = self.find(&point.key)?;
        let line = &mut self.lines[index];
        if !line.is_text() {
            return None;
        }
        let at = point.at.min(line.length());
        let (before, _) = line.split_letters(at);
        let (_, after) = line.split_letters(at + removed);
        let length: usize = letters.iter().map(Node::length).sum();
        line.set_letters(before.into_iter().chain(letters).chain(after));
        Some(Point::new(&point.key, at + length))
    }

    /// Writes text with several lines. Within code they stay one block.
    pub fn insert_text(&mut self, point: &Point, text: &str, marks: &[Mark]) -> Option<Point> {
        let index = self.find(&point.key)?;
        let write = |text: &str, marks: &[Mark]| {
            if text.is_empty() {
                Vec::new()
            } else {
                vec![Node::letters(text, marks.to_vec())]
            }
        };
        if &*self.lines[index].kind == CODE {
            return self.replace(point, 0, write(text, &[]));
        }
        let mut parts = text.split('\n');
        let mut point = self.replace(point, 0, write(parts.next()?, marks))?;
        for part in parts {
            point = self.split_plainly(&point)?;
            point = self.replace(&point, 0, write(part, marks))?;
        }
        Some(point)
    }

    /// What the return key does.
    pub fn split(&mut self, point: &Point) -> Option<Point> {
        let index = self.find(&point.key)?;
        let line = &self.lines[index];
        if &*line.kind == CODE {
            return self.replace(point, 0, vec![Node::letters("\n", Vec::new())]);
        }
        if line.is_text() && line.length() == 0 && &*line.kind != SUMMARY {
            if line.is_item_head() {
                return self.outdent(&point.key);
            }
            let is_last = line
                .path
                .last()
                .is_some_and(|last| self.lines.get(index + 1).is_none_or(|next| !next.lies_in(&last.key)));
            if is_last {
                self.lines[index].path.pop();
                return Some(Point::new(&point.key, 0));
            }
        }
        self.split_plainly(point)
    }

    fn split_plainly(&mut self, point: &Point) -> Option<Point> {
        let index = self.find(&point.key)?;
        let line = self.lines[index].clone();
        if !line.is_text() {
            return Some(self.insert_paragraph(index + usize::from(point.at > 0), &line.path, line.is_item_head()));
        }
        let (before, after) = line.split_letters(point.at);
        let id = new_id();
        if &*line.kind == SUMMARY {
            let mut content = Line::paragraph(id.clone(), line.path.clone());
            content.attributes.insert(ID.to_owned(), Value::from(&*id));
            content.set_letters(after);
            self.lines[index].set_letters(before);
            self.lines.insert(index + 1, content);
            return Some(Point::new(&id, 0));
        }

        let mut added = line.clone();
        added.key.clone_from(&id);
        // What comes before the text gets a new name, so that comments and links stay with the text.
        let is_before = point.at == 0 && !after.is_empty();
        if is_before || after.is_empty() && &*line.kind == HEADING {
            added.become_kind(PARAGRAPH);
        }
        if line.is_item_head() {
            if let Some(item) = added.path.last_mut() {
                item.key.clone_from(&id);
                item.attributes.insert(ID.to_owned(), Value::from(&*id));
                if &*item.kind == TASK_ITEM {
                    item.attributes.insert(CHECKED.to_owned(), Value::Bool(false));
                }
            }
        } else {
            added.attributes.insert(ID.to_owned(), Value::from(&*id));
        }
        if is_before {
            added.letters.clear();
            self.lines.insert(index, added);
            return Some(Point::new(&point.key, 0));
        }

        added.set_letters(after);
        self.lines[index].set_letters(before);
        if line.is_item_head() {
            // What is below the item stays below the text that is now next to it.
            let container = added.path.last().cloned();
            for below in self.lines[index + 1..].iter_mut().take_while(|below| below.lies_in(&line.key)) {
                for place in &mut below.path {
                    if place.key == line.key
                        && let Some(container) = &container
                    {
                        place.clone_from(container);
                    }
                }
            }
        }
        self.lines.insert(index + 1, added);
        Some(Point::new(&id, 0))
    }

    /// Puts an empty line somewhere.
    pub fn insert_paragraph(&mut self, index: usize, path: &[Container], is_item: bool) -> Point {
        let id = new_id();
        let mut path = path.to_vec();
        if is_item {
            path.pop();
        }
        let mut line = Line::paragraph(id.clone(), path);
        line.attributes.insert(ID.to_owned(), Value::from(&*id));
        self.lines.insert(index.min(self.lines.len()), line);
        Point::new(&id, 0)
    }

    /// What the backspace key does at the start of a line.
    pub fn join_back(&mut self, key: &str) -> Option<Point> {
        let index = self.find(key)?;
        let line = &self.lines[index];
        if line.is_item_head() {
            return self.outdent(key);
        }
        if &*line.kind == SUMMARY {
            let container = line.path.last()?.key.clone();
            return self.unwrap(&container).or(Some(Point::new(key, 0)));
        }
        if &*line.kind != PARAGRAPH && line.is_text() {
            self.lines[index].become_kind(PARAGRAPH);
            return Some(Point::new(key, 0));
        }
        let previous = index.checked_sub(1).map(|previous| &self.lines[previous]);
        if let Some(last) = line.path.last()
            && previous.is_none_or(|previous| !previous.lies_in(&last.key))
        {
            self.lines[index].path.pop();
            return Some(Point::new(key, 0));
        }
        let previous = previous?;
        let place = Point::new(&previous.key, if previous.is_text() { previous.length() } else { 1 });
        if !previous.is_text() {
            if line.is_text() && line.length() == 0 {
                self.lines.remove(index);
            }
            return Some(place);
        }
        if !line.is_text() {
            return None;
        }
        let gone = self.lines.remove(index);
        self.append(index - 1, gone);
        Some(place)
    }

    /// Puts the letters of a line behind those of another.
    fn append(&mut self, index: usize, mut added: Line) {
        let target = &mut self.lines[index];
        if &*target.kind == CODE || &*added.kind == CODE {
            let kind = target.kind.clone();
            added.become_kind(&kind);
        }
        let letters = std::mem::take(&mut target.letters);
        target.set_letters(letters.into_iter().chain(added.letters));
    }

    /// Takes out everything between two places.
    pub fn remove(&mut self, from: &Point, to: &Point) -> Option<Point> {
        let (start, end) = (self.find(&from.key)?, self.find(&to.key)?);
        if start == end && self.lines[start].is_text() {
            return self.replace(from, to.at.saturating_sub(from.at), Vec::new());
        }
        let is_start_kept = self.lines[start].is_text() || from.at > 0;
        let is_end_kept = self.lines[end].is_text() || to.at == 0;
        let mut end_line = self.lines[end].clone();
        if self.lines[start].is_text() {
            let (before, _) = self.lines[start].split_letters(from.at);
            self.lines[start].set_letters(before);
        }
        if end_line.is_text() {
            let (_, after) = end_line.split_letters(to.at);
            end_line.set_letters(after);
        }
        let first_gone = start + usize::from(is_start_kept);
        let path = self.lines[start].path.clone();
        self.lines.drain(first_gone..=end);
        if is_start_kept && self.lines[start].is_text() && end_line.is_text() {
            self.append(start, end_line);
            return Some(from.clone());
        }
        if is_end_kept {
            let place = Point::new(&end_line.key, 0);
            self.lines.insert(first_gone, end_line);
            return Some(if is_start_kept { from.clone() } else { place });
        }
        if is_start_kept {
            return Some(from.clone());
        }
        Some(self.insert_paragraph(start, &path, false))
    }

    /// Turns lines into paragraphs, headings or code. They leave their lists for that.
    pub fn set_kind(&mut self, from: &str, to: &str, kind: &str, attributes: &Map<String, Value>) -> Option<Point> {
        let (start, end) = (self.find(from)?, self.find(to)?);
        for index in start..=end {
            if !self.lines[index].is_text() || &*self.lines[index].kind == SUMMARY {
                continue;
            }
            self.leave_list(index);
            let line = &mut self.lines[index];
            line.become_kind(kind);
            for (name, value) in attributes {
                line.attributes.insert(name.clone(), value.clone());
            }
        }
        Some(Point::new(from, 0))
    }

    /// Takes the text of an item out of all lists that it is in.
    fn leave_list(&mut self, index: usize) {
        let line = &mut self.lines[index];
        if !line.is_item_head() {
            return;
        }
        let key = line.key.clone();
        line.path.retain(|container| !container.is_item());
        line.attributes.insert(ID.to_owned(), Value::from(&*key));
        for below in self.lines[index + 1..].iter_mut().take_while(|below| below.lies_in(&key)) {
            below.path.retain(|container| container.key != key);
        }
    }

    /// Makes lines the items of a list, or takes them out of it with `None`.
    pub fn set_list(&mut self, from: &str, to: &str, list: Option<&str>) -> Option<Point> {
        let (start, end) = (self.find(from)?, self.find(to)?);
        for index in start..=end {
            let line = &self.lines[index];
            if !line.is_text() || &*line.kind == SUMMARY {
                continue;
            }
            let Some(kind) = list else {
                self.leave_list(index);
                continue;
            };
            let key = line.key.clone();
            if line.is_item_head() {
                let is_other =
                    |container: &Container| container.key == key && container.list.as_ref().is_some_and(|list| &*list.kind != kind);
                for line in &mut self.lines[index..] {
                    for container in line.path.iter_mut().filter(|container| is_other(container)) {
                        let mut item = Container::item(key.clone(), List::new(kind));
                        for (name, value) in container.attributes.iter().filter(|(name, _)| *name != CHECKED) {
                            item.attributes.insert(name.clone(), value.clone());
                        }
                        *container = item;
                    }
                }
                continue;
            }
            let line = &mut self.lines[index];
            line.become_kind(PARAGRAPH);
            let id = line.attributes.shift_remove(ID).unwrap_or_else(|| Value::from(new_id()));
            let mut item = Container::item(id.as_str().unwrap_or(&key).to_owned(), List::new(kind));
            item.attributes.insert(ID.to_owned(), id);
            line.key.clone_from(&item.key);
            line.path.push(item);
        }
        Some(Point::new(from, 0))
    }

    /// Puts an item below the one before it.
    pub fn indent(&mut self, key: &str) -> Option<Point> {
        let index = self.find(key)?;
        let line = &self.lines[index];
        if !line.is_item_head() {
            return None;
        }
        let depth = line.path.len() - 1;
        let is_beside = |other: &&Line| other.path.get(depth).is_some_and(Container::is_item) && other.path[..depth] == line.path[..depth];
        let previous = self.lines[..index].last().filter(is_beside)?;
        let above = previous.path[depth].clone();
        // The list below that item goes on, if it is one of the same kind.
        let list = previous.path.get(depth + 1).and_then(|next| next.list.clone());
        let is_same = list
            .as_ref()
            .is_some_and(|list| line.path[depth].list.as_ref().is_some_and(|own| own.kind == list.kind));
        for line in self.lines[index..]
            .iter_mut()
            .take_while(|line| line.key == key || line.lies_in(key))
        {
            line.path.insert(depth, above.clone());
            if let Some(own) = &mut line.path[depth + 1].list {
                own.key = list.as_ref().filter(|_| is_same).and_then(|list| list.key.clone());
            }
        }
        Some(Point::new(key, 0))
    }

    /// Puts an item beside the one that it is below, or takes it out of its list.
    pub fn outdent(&mut self, key: &str) -> Option<Point> {
        let index = self.find(key)?;
        let line = &self.lines[index];
        if !line.is_item_head() {
            return None;
        }
        let depth = line.path.len() - 1;
        let above = depth
            .checked_sub(1)
            .map(|above| line.path[above].clone())
            .filter(Container::is_item);
        let Some(above) = above else {
            self.leave_list(index);
            return Some(Point::new(key, 0));
        };
        let mut own = line.path[depth].clone();
        let is_task = above.list.as_ref().is_some_and(|list| &*list.kind == TASK_LIST);
        if own.kind != above.kind {
            own.kind = above.kind.clone();
            own.attributes.shift_remove(CHECKED);
            if is_task {
                own.attributes.insert(CHECKED.to_owned(), Value::Bool(false));
            }
        }
        own.list.clone_from(&above.list);
        for line in self.lines[index..].iter_mut().take_while(|line| line.lies_in(&above.key)) {
            line.path[depth - 1] = own.clone();
            if line.path.get(depth).is_some_and(|container| container.key == own.key) {
                line.path.remove(depth);
            }
        }
        Some(Point::new(key, 0))
    }

    /// Puts lines into a quote, a callout or a block that folds.
    pub fn wrap(&mut self, from: &str, to: &str, kind: &str) -> Option<Point> {
        let (start, end) = (self.find(from)?, self.find(to)?);
        let lines = &mut self.lines[start..=end];
        let first = lines.first()?.path.clone();
        let is_shared = |depth: &usize| {
            lines
                .iter()
                .all(|line| line.path.get(*depth).is_some_and(|other| other.key == first[*depth].key))
        };
        let mut depth = (0..first.len()).take_while(is_shared).count();
        if lines.len() == 1 && lines[0].is_item_head() {
            depth = first.len();
        }
        let id = new_id();
        let mut container = Container::new(id.clone(), kind);
        container.attributes.insert(ID.to_owned(), Value::from(&*id));
        for line in &mut *lines {
            line.path.insert(depth.min(line.path.len()), container.clone());
        }
        if kind != DETAILS {
            return Some(Point::new(from, 0));
        }
        let summary = &mut lines[0];
        if !summary.is_text() {
            return None;
        }
        summary.become_kind(SUMMARY);
        summary.attributes.clear();
        summary.path.truncate(depth + 1);
        summary.key = format!("{id}:summary");
        let key = summary.key.clone();
        Some(Point::new(&key, 0))
    }

    /// Takes away what lines lie in, and leaves the lines.
    pub fn unwrap(&mut self, container: &str) -> Option<Point> {
        let start = self.lines.iter().position(|line| line.lies_in(container))?;
        for line in self.lines.iter_mut().filter(|line| line.lies_in(container)) {
            line.path.retain(|other| other.key != container);
            if &*line.kind == SUMMARY && line.key == format!("{container}:summary") {
                line.become_kind(PARAGRAPH);
                container.clone_into(&mut line.key);
                line.attributes.insert(ID.to_owned(), Value::from(container));
            }
        }
        Some(Point::new(&self.lines[start].key, 0))
    }

    /// Changes what a block has beside its text. `null` takes something away.
    pub fn set_attributes(&mut self, key: &str, changes: &Map<String, Value>) -> Option<Point> {
        // An item and its text have one name. Where letters stand belongs to the text.
        let is_of_text = changes.keys().all(|name| matches!(name.as_str(), "textAlign" | "dir"));
        let change = |attributes: &mut Map<String, Value>| {
            for (name, value) in changes.iter().filter(|(name, _)| *name != ID) {
                if value.is_null() {
                    attributes.shift_remove(name);
                } else {
                    attributes.insert(name.clone(), value.clone());
                }
            }
        };
        let mut is_found = false;
        for line in &mut self.lines {
            for container in line.path.iter_mut().filter(|container| !is_of_text && container.key == key) {
                change(&mut container.attributes);
                is_found = true;
            }
        }
        if !is_found {
            let index = self.find(key)?;
            let line = &mut self.lines[index];
            change(&mut line.attributes);
            if let Some(object) = &mut line.object {
                change(&mut object.attributes);
            }
        }
        Some(Point::new(key, 0))
    }

    pub fn set_list_attributes(&mut self, item: &str, changes: &Map<String, Value>) -> Option<Point> {
        let is_own = |container: &&mut Container| container.key == item;
        let list = self.lines.iter_mut().flat_map(|line| &mut line.path).find(is_own)?.list.clone()?;
        for own in self
            .lines
            .iter_mut()
            .flat_map(|line| &mut line.path)
            .filter_map(|container| container.list.as_mut())
        {
            if own.key == list.key {
                own.attributes.extend(changes.clone());
                own.attributes.retain(|_, value| !value.is_null());
            }
        }
        Some(Point::new(item, 0))
    }

    /// Gives letters a mark, or takes it away with `None`.
    pub fn set_mark(&mut self, from: &Point, to: &Point, kind: &str, attributes: Option<&Map<String, Value>>) -> Option<Point> {
        let (start, end) = (self.find(&from.key)?, self.find(&to.key)?);
        for (index, line) in self.lines.iter_mut().enumerate().take(end + 1).skip(start) {
            if !line.is_text() || &*line.kind == CODE {
                continue;
            }
            let first = if index == start { from.at } else { 0 };
            let last = if index == end { to.at } else { line.length() };
            let (before, _) = line.split_letters(first);
            let (_, after) = line.split_letters(last);
            let mut middle = line.clone();
            middle.set_letters(line.split_letters(last).0);
            let (_, mut middle) = middle.split_letters(first);
            for node in middle.iter_mut().filter(|node| node.is_text()) {
                let mut wanted = attributes.cloned();
                if let Some(wanted) = wanted.as_mut().filter(|_| kind == TEXT_STYLE) {
                    if let Some(mark) = node.marks.iter().find(|mark| mark.kind == kind) {
                        for (name, value) in &mark.attributes {
                            wanted.entry(name).or_insert_with(|| value.clone());
                        }
                    }
                    wanted.retain(|_, value| !value.is_null());
                }
                node.marks.retain(|mark| mark.kind != kind);
                if let Some(attributes) = wanted.filter(|wanted| kind != TEXT_STYLE || !wanted.is_empty()) {
                    node.marks.push(Mark {
                        kind: kind.to_owned(),
                        attributes,
                    });
                    node.marks.sort_by(|one, other| one.kind.cmp(&other.kind));
                }
            }
            line.set_letters(before.into_iter().chain(middle).chain(after));
        }
        Some(to.clone())
    }

    /// Puts something that is no text behind a line, or in place of one that is empty.
    pub fn insert_object(&mut self, key: &str, object: Node) -> Option<Point> {
        let index = self.find(key)?;
        let line = &self.lines[index];
        let id = object.id()?.to_owned();
        let is_item = line.is_item_head();
        let is_replaced = !is_item && &*line.kind == PARAGRAPH && line.is_text() && line.length() == 0;
        let added = Line {
            kind: object.kind.clone(),
            attributes: object.attributes.clone(),
            object: Some(object),
            ..Line::paragraph(id.clone(), line.path.clone())
        };
        let place = if is_replaced {
            self.lines[index] = added;
            index
        } else {
            self.lines.insert(index + 1, added);
            index + 1
        };
        if place + 1 == self.lines.len() {
            self.insert_paragraph(place + 1, &[], false);
        }
        Some(Point::new(&id, 1))
    }

    /// Puts a block that is no text where a line is, under the name of the line.
    pub fn exchange_object(&mut self, key: &str, mut object: Node) -> Option<Point> {
        let index = self.find(key)?;
        object.attributes.insert(ID.to_owned(), Value::from(key));
        let line = &mut self.lines[index];
        *line = Line {
            kind: object.kind.clone(),
            attributes: object.attributes.clone(),
            object: Some(object),
            ..Line::paragraph(key.to_owned(), std::mem::take(&mut line.path))
        };
        Some(Point::new(key, 0))
    }

    pub fn remove_line(&mut self, key: &str) -> Option<Point> {
        let index = self.find(key)?;
        self.lines.remove(index);
        if self.lines.is_empty() {
            return Some(self.insert_paragraph(0, &[], false));
        }
        if let Some(before) = index.checked_sub(1) {
            let before = &self.lines[before];
            return Some(Point::new(&before.key, before.length()));
        }
        Some(Point::new(&self.lines[0].key, 0))
    }

    /// Puts other lines in the place of some. They lie in the first `depth` things that the old ones lie in.
    pub fn exchange_lines(&mut self, from: &str, to: &str, depth: usize, added: Vec<Line>) -> Option<Point> {
        let (start, end) = (self.find(from)?, self.find(to)?);
        let outer = self.lines[start].path.get(..depth)?.to_vec();
        let count = added.len();
        self.lines
            .splice(start..=end, added.into_iter().map(|line| line.moved_into(&outer, 0)));
        if self.lines.is_empty() {
            return Some(self.insert_paragraph(0, &[], false));
        }
        let first = &self.lines[start.min(self.lines.len() - 1)];
        let at = if count == 0 { 0 } else { first.length() };
        Some(Point::new(&first.key, at))
    }

    /// Puts lines behind a line, in the first `depth` things that it lies in. Items that come to a list of their kind become a part of it.
    pub fn insert_lines(&mut self, key: &str, depth: usize, added: Vec<Line>) -> Option<Point> {
        let index = self.find(key)?;
        let outer = self.lines[index].path.get(..depth)?.to_vec();
        let last = added.last()?;
        let caret = Point::new(&last.key, if last.is_text() { last.length() } else { 1 });
        let list = self.lines[index].path.get(depth).and_then(|container| container.list.clone());
        let mut added: Vec<_> = added.into_iter().map(|line| line.moved_into(&outer, 0)).collect();
        if let Some(list) = list {
            let containers = added.iter_mut().map_while(|line| line.path.get_mut(depth));
            for own in containers.map_while(|container| container.list.as_mut().filter(|own| own.kind == list.kind)) {
                *own = list.clone();
            }
        }
        self.lines.splice((index + 1)..=index, added);
        Some(caret)
    }

    /// Writes blocks that were copied. The first one goes on in the line of the point if both are plain text, and the rest of that line comes
    /// behind the last one.
    pub fn paste(&mut self, point: &Point, mut added: Vec<Line>) -> Option<Point> {
        let index = self.find(&point.key)?;
        let line = &self.lines[index];
        if &*line.kind == CODE {
            let text: Vec<_> = added.iter().map(Line::text).collect();
            return self.replace(point, 0, vec![Node::letters(&text.join("\n"), Vec::new())]);
        }
        let is_plain = |line: &Line| &*line.kind == PARAGRAPH && line.path.is_empty();
        if line.is_text() && line.length() == 0 && !added.iter().all(is_plain) {
            let depth = line.path.len();
            if !line.is_item_head() && &*line.kind == PARAGRAPH {
                let last = added.last()?.key.clone();
                self.exchange_lines(&point.key, &point.key, depth, added)?;
                return self.end_of(&last);
            }
            let list = line.path.last().and_then(|item| item.list.as_ref());
            let first = added.first()?.path.first().and_then(|item| item.list.as_ref());
            if list.zip(first).is_some_and(|(own, other)| own.kind == other.kind) && line.is_item_head() {
                let caret = self.insert_lines(&point.key, depth - 1, added)?;
                self.lines.remove(index);
                return Some(caret);
            }
        }

        let (outer, is_open) = (line.path.len(), line.is_text());
        let mut point = point.clone();
        if is_open && is_plain(added.first()?) {
            point = self.replace(&point, 0, added.remove(0).letters)?;
        }
        let Some(last) = added.last().map(|line| line.key.clone()) else {
            return Some(point);
        };
        if is_open && point.at < self.lines[index].length() {
            self.split_plainly(&point)?;
        }
        self.insert_lines(&self.lines[index].key.clone(), outer, added)?;
        self.end_of(&last)
    }

    fn end_of(&self, key: &str) -> Option<Point> {
        let line = &self.lines[self.find(key)?];
        Some(Point::new(key, if line.is_text() { line.length() } else { 1 }))
    }

    /// Moves lines before or behind another one, into the first `target_depth` things that this one lies in. What they lie in from `depth` on goes
    /// along. An item that comes to the items of another list becomes one of those.
    pub fn move_lines(&mut self, from: &str, to: &str, depth: usize, target: &str, is_after: bool, target_depth: usize) -> Option<Point> {
        let (start, end, target) = (self.find(from)?, self.find(to)?, self.find(target)?);
        if (start..=end).contains(&target) || end < start {
            return None;
        }
        let outer = self.lines[target].path.get(..target_depth)?.to_vec();
        let list = self.lines[target]
            .path
            .get(target_depth)
            .and_then(|container| container.list.clone());
        let mut moved: Vec<_> = self.lines.drain(start..=end).map(|line| line.moved_into(&outer, depth)).collect();
        if let Some(list) = list {
            for container in moved.iter_mut().filter_map(|line| line.path.get_mut(target_depth)) {
                if container.list.as_ref().is_some_and(|own| own.kind != list.kind) {
                    let model = Container::item(String::new(), list.clone());
                    container.kind = model.kind;
                    container.attributes.remove(CHECKED);
                    container.attributes.extend(model.attributes);
                }
                if container.list.is_some() {
                    container.list = Some(list.clone());
                }
            }
        }
        let place = if target > end { target - moved.len() } else { target } + usize::from(is_after);
        self.lines.splice(place..place, moved);
        Some(Point::new(from, 0))
    }

    /// Lines can lose what they lie in, such as the text of an item that was deleted. What was below it moves up then.
    pub fn repair(&mut self) {
        let mut closed: HashSet<String> = HashSet::new();
        let mut open: Vec<String> = Vec::new();
        for line in &mut self.lines {
            let mut kept: Vec<String> = Vec::new();
            let key = line.key.clone();
            let is_summary = &*line.kind == SUMMARY;
            line.path.retain(|container| {
                let is_open = open.get(kept.len()).is_some_and(|other| *other == container.key) && open[..kept.len()] == kept[..];
                let begins = !closed.contains(&container.key)
                    && (!container.is_item() || container.key == key)
                    && (&*container.kind != DETAILS || is_summary);
                let is_kept = is_open || begins;
                if is_kept {
                    kept.push(container.key.clone());
                }
                is_kept
            });
            if is_summary && line.path.last().is_none_or(|last| &*last.kind != DETAILS) {
                line.become_kind(PARAGRAPH);
            }
            closed.extend(open.iter().filter(|other| !kept.contains(other)).cloned());
            open = kept;
        }
    }
}
