//! The files in a text. Locking a memo gives each of them another id.

use serde_json::Value;
use yrs::{Doc, ReadTxn, StateVector, Transact};

use crate::{
    body::{BodyError, ROOT, apply},
    node::Node,
    rewrite::Rewriter,
};

const FILE_ADDRESS: &str = "/app/f/";
/// The attributes of blocks that name a file.
const FILE_ATTRIBUTES: [&str; 2] = ["fileId", "sourceFileId"];

/// The file that an address leads to, wherever the address begins.
fn find_file(address: &str) -> Option<&str> {
    let start = address.find(FILE_ADDRESS)? + FILE_ADDRESS.len();
    let rest = &address[start..];
    let end = rest
        .find(|letter: char| !(letter.is_ascii_alphanumeric() || letter == '-' || letter == '_'))
        .unwrap_or(rest.len());
    (end > 0).then(|| &rest[..end])
}

/// Lets `change` say what stands in the place of each file.
fn visit(nodes: &mut [Node], change: &mut impl FnMut(&str) -> Option<String>) {
    for node in nodes {
        for name in FILE_ATTRIBUTES {
            let next = node.string(name).filter(|id| !id.is_empty()).and_then(&mut *change);
            if let Some(next) = next {
                node.attributes.insert(name.to_owned(), Value::from(next));
            }
        }
        for mark in node.marks.iter_mut().filter(|mark| mark.kind == "link") {
            let next = mark.string("href").and_then(|address| {
                let id = find_file(address)?;
                Some(address.replacen(id, &change(id)?, 1))
            });
            if let Some(next) = next {
                mark.attributes.insert("href".to_owned(), Value::from(next));
            }
        }
        visit(&mut node.children, change);
    }
}

/// The files that a text shows or links to, each of them once.
#[uniffi::export]
pub fn list_body_files(update: &[u8]) -> Result<Vec<String>, BodyError> {
    let doc = Doc::new();
    let root = doc.get_or_insert_xml_fragment(ROOT);
    apply(&doc, update)?;
    let mut nodes = Node::read_all(&doc.transact(), &root);
    let mut ids: Vec<String> = Vec::new();
    visit(&mut nodes, &mut |id| {
        if !ids.iter().any(|known| known == id) {
            ids.push(id.to_owned());
        }
        None
    });
    Ok(ids)
}

/// A file that takes the place of another one.
#[derive(Clone, Debug, uniffi::Record)]
pub struct ExchangedFile {
    pub id: String,
    pub new_id: String,
}

/// Lets a text show other files in the place of its own. Gives the whole text.
#[uniffi::export]
pub fn replace_body_files(update: &[u8], exchanged: &[ExchangedFile]) -> Result<Vec<u8>, BodyError> {
    let doc = Doc::new();
    let root = doc.get_or_insert_xml_fragment(ROOT);
    apply(&doc, update)?;
    let mut nodes = Node::read_all(&doc.transact(), &root);
    visit(&mut nodes, &mut |id| {
        exchanged.iter().find(|file| file.id == id).map(|file| file.new_id.clone())
    });
    let mut transaction = doc.transact_mut();
    Rewriter {
        transaction: &mut transaction,
    }
    .rewrite(&root, &nodes);
    drop(transaction);
    Ok(doc.transact().encode_state_as_update_v1(&StateVector::default()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::body::{Body, read_markdown};

    #[test]
    fn files_get_other_ids_everywhere() {
        let body = Body::open(Vec::new()).unwrap();
        let blocks = read_markdown("가 [표](/app/f/one-1) 나\n\n![그림](/app/f/two)\n\n끝").unwrap();
        let first = body.lines()[0].key.clone();
        body.exchange_blocks(first.clone(), first, 0, blocks).unwrap();
        let update = body.encode();
        assert_eq!(list_body_files(&update).unwrap(), ["one-1", "two"]);

        let exchanged = [("one-1", "a"), ("two", "b")].map(|(id, new_id)| ExchangedFile {
            id: id.to_owned(),
            new_id: new_id.to_owned(),
        });
        let changed = replace_body_files(&update, &exchanged).unwrap();
        assert_eq!(list_body_files(&changed).unwrap(), ["a", "b"]);
        let read = Body::open(vec![changed]).unwrap();
        assert_eq!(read.snippet(), body.snippet());
        assert_eq!(find_file("https://memo.gumyo.net/app/f/x_1?y"), Some("x_1"));
        assert_eq!(find_file("https://memo.gumyo.net/app/f/"), None);
    }
}
