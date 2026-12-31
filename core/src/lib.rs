//! The text of a memo, for apps that draw it themselves. The hub and the web keep it as a document of Yjs, which this reads as lines.

mod body;
mod compare;
mod edit;
mod line;
mod markdown;
mod node;
mod rewrite;
mod summary;

pub use body::{
    Body, BodyChange, BodyContainer, BodyError, BodyLine, BodyMark, BodyPoint, BodyRun, BodySplice, body_schema_version, body_state_vector,
    merge_body_updates, read_markdown,
};
pub use compare::{AuthorSearch, AuthoredBody, BodyComparison, compare_bodies};

uniffi::setup_scaffolding!();
