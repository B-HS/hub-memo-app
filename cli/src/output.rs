use std::io::{ErrorKind, Write as _, stderr, stdout};

use serde_json::Value;

use crate::{
    api::Outcome,
    failure::{Exit, Failure, Result},
};

/// What a command has to say.
pub struct Answer {
    /// For programs. It looks like the answer of the API.
    pub data: Value,
    /// For people.
    pub text: String,
    /// What else people should know. It does not mix with the text.
    pub notes: Vec<String>,
}

impl Answer {
    pub fn new(data: Value, text: impl Into<String>) -> Self {
        Self {
            data,
            text: text.into(),
            notes: Vec::new(),
        }
    }

    pub fn note(mut self, note: impl Into<String>) -> Self {
        self.notes.push(note.into());
        self
    }

    /// Words what has become of a change. Nobody needs the words when it has not happened.
    pub fn of(outcome: Outcome, words: impl FnOnce(&Value) -> String) -> Self {
        match outcome {
            Outcome::Done(data) => {
                let text = words(&data);
                Self::new(data, text)
            }
            Outcome::Trial(data, text) => Self::new(data, text),
        }
    }
}

pub fn print(answer: &Answer, is_json: bool) -> Result<()> {
    if is_json {
        return line(&answer.data.to_string());
    }
    for note in &answer.notes {
        let _ = writeln!(stderr(), "{note}");
    }
    let text = answer.text.trim_end_matches('\n');
    if text.is_empty() { Ok(()) } else { line(text) }
}

/// Writes a line to the standard output. When nobody reads it anymore, as after `head`, the program just ends.
pub fn line(text: &str) -> Result<()> {
    let mut output = stdout().lock();
    match writeln!(output, "{text}").and_then(|()| output.flush()) {
        Ok(()) => Ok(()),
        Err(error) if error.kind() == ErrorKind::BrokenPipe => std::process::exit(0),
        Err(error) => Err(Failure::new(Exit::Broken, "OUTPUT", error.to_string())),
    }
}

/// The text of a field, or nothing.
pub fn text<'a>(value: &'a Value, field: &str) -> &'a str {
    value[field].as_str().unwrap_or_default()
}

/// The things in a list, however it was wrapped.
pub fn items<'a>(value: &'a Value, field: &str) -> &'a [Value] {
    value[field].as_array().map_or(&[], Vec::as_slice)
}

/// Keeps several lines on one.
pub fn flat(text: &str) -> String {
    text.split_whitespace().collect::<Vec<_>>().join(" ")
}

pub fn title(page: &Value) -> String {
    let title = flat(text(page, "title"));
    if title.is_empty() { "제목 없음".to_owned() } else { title }
}

/// Tells how to go on with a list that has more.
pub fn with_more(answer: Answer) -> Answer {
    match answer.data["nextCursor"].as_str().map(str::to_owned) {
        Some(cursor) => answer.note(format!("더 있습니다: --cursor {cursor}")),
        None => answer,
    }
}
