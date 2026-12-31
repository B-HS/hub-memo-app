use std::sync::Arc;

use serde_json::{Map, Value};
use yrs::{Any, Out, ReadTxn, Text, Xml, XmlElementRef, XmlFragment, XmlOut, XmlTextRef, types::text::YChange};

/// The name of letters among the names of nodes.
pub const TEXT: &str = "text";
pub const ID: &str = "id";

/// A part of a document, as the editor of the web knows it.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Node {
    pub kind: Arc<str>,
    pub attributes: Map<String, Value>,
    pub children: Vec<Self>,
    /// Only letters have a text and marks.
    pub text: String,
    pub marks: Vec<Mark>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Mark {
    pub kind: String,
    pub attributes: Map<String, Value>,
}

impl Node {
    pub fn new(kind: &str) -> Self {
        Self {
            kind: kind.into(),
            ..Self::default()
        }
    }

    pub fn letters(text: &str, marks: Vec<Mark>) -> Self {
        Self {
            text: text.to_owned(),
            marks,
            ..Self::new(TEXT)
        }
    }

    pub fn with(mut self, name: &str, value: Value) -> Self {
        self.attributes.insert(name.to_owned(), value);
        self
    }

    pub fn containing(mut self, children: Vec<Self>) -> Self {
        self.children = children;
        self
    }

    pub fn is_text(&self) -> bool {
        &*self.kind == TEXT
    }

    pub fn string(&self, name: &str) -> Option<&str> {
        self.attributes.get(name)?.as_str()
    }

    pub fn id(&self) -> Option<&str> {
        self.attributes.get(ID)?.as_str()
    }

    /// Letters count as the text views of the system count them, and everything else in a line counts as one.
    pub fn length(&self) -> usize {
        if self.is_text() { self.text.encode_utf16().count() } else { 1 }
    }

    pub fn read_all<T: ReadTxn>(transaction: &T, parent: &impl XmlFragment) -> Vec<Self> {
        let mut nodes = Vec::new();
        for child in parent.children(transaction) {
            match child {
                XmlOut::Element(element) => nodes.push(Self::read(transaction, &element)),
                XmlOut::Text(text) => read_text(transaction, &text, &mut nodes),
                XmlOut::Fragment(_) => {}
            }
        }
        nodes
    }

    pub fn read<T: ReadTxn>(transaction: &T, element: &XmlElementRef) -> Self {
        Self {
            children: Self::read_all(transaction, element),
            ..Self::read_shallow(transaction, element)
        }
    }

    pub fn read_shallow<T: ReadTxn>(transaction: &T, element: &XmlElementRef) -> Self {
        let mut attributes: Vec<_> = element
            .attributes(transaction)
            .filter_map(|(name, value)| match value {
                Out::Any(value) => Some((name.to_owned(), to_json(&value)?)),
                _ => None,
            })
            .collect();
        attributes.sort_by(|(one, _), (other, _)| one.cmp(other));
        Self {
            kind: element.try_tag().cloned().unwrap_or_default(),
            attributes: attributes.into_iter().collect(),
            ..Self::default()
        }
    }

    pub fn to_json(&self) -> Value {
        let mut json = Map::new();
        json.insert("type".to_owned(), Value::from(&*self.kind));
        if self.is_text() {
            json.insert("text".to_owned(), Value::from(&*self.text));
            if !self.marks.is_empty() {
                json.insert("marks".to_owned(), self.marks.iter().map(Mark::to_json).collect());
            }
            return Value::Object(json);
        }
        if !self.attributes.is_empty() {
            json.insert("attrs".to_owned(), Value::Object(self.attributes.clone()));
        }
        if !self.children.is_empty() {
            json.insert("content".to_owned(), self.children.iter().map(Self::to_json).collect());
        }
        Value::Object(json)
    }

    pub fn from_json(json: &Value) -> Option<Self> {
        let kind = json.get("type")?.as_str()?;
        let list = |name: &str| json.get(name).and_then(Value::as_array).into_iter().flatten();
        if kind == TEXT {
            return Some(Self::letters(
                json.get("text")?.as_str()?,
                list("marks").filter_map(Mark::from_json).collect(),
            ));
        }
        let attributes = json.get("attrs").and_then(Value::as_object).cloned().unwrap_or_default();
        Some(Self {
            attributes: attributes.into_iter().filter(|(_, value)| !value.is_null()).collect(),
            children: list("content").filter_map(Self::from_json).collect(),
            ..Self::new(kind)
        })
    }
}

impl Mark {
    pub fn new(kind: &str) -> Self {
        Self {
            kind: kind.to_owned(),
            attributes: Map::new(),
        }
    }

    pub fn with(mut self, name: &str, value: Value) -> Self {
        self.attributes.insert(name.to_owned(), value);
        self
    }

    pub fn string(&self, name: &str) -> Option<&str> {
        self.attributes.get(name)?.as_str()
    }

    fn to_json(&self) -> Value {
        let mut json = Map::new();
        json.insert("type".to_owned(), Value::from(&*self.kind));
        if !self.attributes.is_empty() {
            json.insert("attrs".to_owned(), Value::Object(self.attributes.clone()));
        }
        Value::Object(json)
    }

    fn from_json(json: &Value) -> Option<Self> {
        Some(Self {
            kind: json.get("type")?.as_str()?.to_owned(),
            attributes: json.get("attrs").and_then(Value::as_object).cloned().unwrap_or_default(),
        })
    }
}

pub fn read_text<T: ReadTxn>(transaction: &T, text: &XmlTextRef, nodes: &mut Vec<Node>) {
    for part in text.diff(transaction, YChange::identity) {
        let Out::Any(Any::String(letters)) = part.insert else { continue };
        let mut marks: Vec<_> = part
            .attributes
            .iter()
            .flat_map(|attributes| attributes.iter())
            .filter_map(|(name, value)| {
                let attributes = match to_json(value)? {
                    Value::Object(attributes) => attributes,
                    _ => Map::new(),
                };
                Some(Mark {
                    kind: name.as_ref().to_owned(),
                    attributes,
                })
            })
            .collect();
        marks.sort_by(|one: &Mark, other| one.kind.cmp(&other.kind));
        nodes.push(Node::letters(&letters, marks));
    }
}

/// What is `null` for the editor is the same as what is not there.
fn to_json(value: &Any) -> Option<Value> {
    if matches!(value, Any::Null | Any::Undefined) {
        return None;
    }
    let mut value = serde_json::to_value(value).ok()?;
    if let Value::Object(fields) = &mut value {
        fields.retain(|_, field| !field.is_null());
        fields.sort_keys();
    }
    Some(value)
}
