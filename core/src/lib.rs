//! The text of a memo, for apps that draw it themselves. The hub and the web keep it as a document of Yjs, which this reads as lines.

mod archive;
mod body;
mod compare;
mod edit;
mod files;
mod html;
mod line;
mod markdown;
mod node;
mod page;
mod rewrite;
mod summary;
mod transfer;

pub use archive::{ArchiveEntry, ArchiveError, ArchiveReader, ArchiveTime, ArchiveWriter, unpack_gzip};
pub use body::{
    Body, BodyChange, BodyContainer, BodyError, BodyLine, BodyMark, BodyPoint, BodyRun, BodySplice, body_schema_version, body_state_vector,
    merge_body_updates, read_html, read_markdown, write_html,
};
pub use compare::{AuthorSearch, AuthoredBody, BodyComparison, compare_bodies};
pub use files::{ExchangedFile, list_body_files, replace_body_files};
pub use page::{ReadPage, read_page};
pub use transfer::{LinkedFile, MarkdownPart, MarkdownPartKind, list_markdown_parts, place_linked_files, write_markdown_as_html};

uniffi::setup_scaffolding!();
