use std::collections::HashSet;

use crate::{line::Line, node::Node};

const SNIPPET_LENGTH: usize = 200;
const TAG: &str = "tag";

pub fn snippet(lines: &[Line]) -> String {
    let words = lines.iter().flat_map(|line| match &line.object {
        Some(object) => words_of(std::slice::from_ref(object)),
        None => words_of(&line.letters),
    });
    let mut snippet = String::new();
    for word in words {
        let length = snippet.chars().count() + word.chars().count() + usize::from(!snippet.is_empty());
        if length > SNIPPET_LENGTH {
            if snippet.is_empty() {
                snippet = word.chars().take(SNIPPET_LENGTH).collect();
            }
            break;
        }
        if !snippet.is_empty() {
            snippet.push(' ');
        }
        snippet.push_str(&word);
    }
    snippet
}

fn words_of(nodes: &[Node]) -> Vec<String> {
    let mut words = Vec::new();
    for run in nodes.chunk_by(|one, other| one.is_text() && other.is_text()) {
        if run[0].is_text() {
            let text: String = run.iter().map(|node| node.text.as_str()).collect();
            words.extend(text.split_whitespace().map(str::to_owned));
        } else {
            words.extend(tag_of(&run[0]).map(|name| format!("#{name}")));
            words.extend(words_of(&run[0].children));
        }
    }
    words
}

fn tag_of(node: &Node) -> Option<&str> {
    (&*node.kind == TAG).then(|| node.attributes.get("name")?.as_str()).flatten()
}

pub fn tags(nodes: &[Node]) -> Vec<String> {
    let mut found = Vec::new();
    let mut known = HashSet::new();
    let mut open: Vec<&Node> = nodes.iter().rev().collect();
    while let Some(node) = open.pop() {
        if let Some(name) = tag_of(node)
            && known.insert(name.to_lowercase())
        {
            found.push(name.to_owned());
        }
        open.extend(node.children.iter().rev());
    }
    found
}
