use similar::{ChangeTag, TextDiff};

use crate::failure::{Exit, Failure, Result};

const CONTEXT_LINES: usize = 2;

struct Heading<'a> {
    line: usize,
    level: usize,
    title: &'a str,
}

/// Finds the headings of a text in Markdown, but not what looks like one in a block of code.
fn headings(markdown: &str) -> Vec<Heading<'_>> {
    let mut fence: Option<&str> = None;
    let mut found = Vec::new();
    for (line, text) in markdown.lines().enumerate() {
        let trimmed = text.trim_start();
        let marks = trimmed.len() - trimmed.trim_start_matches(['`', '~']).len();
        if marks >= 3 {
            match fence {
                Some(open) if trimmed.starts_with(open) && trimmed.trim_end().len() == marks => fence = None,
                Some(_) => {}
                None => fence = Some(&trimmed[..marks]),
            }
            continue;
        }
        let level = text.len() - text.trim_start_matches('#').len();
        if fence.is_none() && (1..=6).contains(&level) && text[level..].starts_with(' ') {
            found.push(Heading {
                line,
                level,
                title: text[level..].trim(),
            });
        }
    }
    found
}

/// Only the headings, each on a line of its own.
pub fn outline(markdown: &str) -> String {
    let lines = headings(markdown).into_iter();
    let lines: Vec<_> = lines
        .map(|heading| format!("{} {}", "#".repeat(heading.level), heading.title))
        .collect();
    lines.join("\n")
}

/// The part of a text that belongs to a heading, with everything below it.
pub fn section(markdown: &str, title: &str) -> Result<String> {
    let headings = headings(markdown);
    let title = title.trim_start_matches('#').trim();
    let mut fitting = headings.iter().enumerate().filter(|(_, heading)| heading.title == title);
    let (index, first) = fitting.next().ok_or_else(|| {
        Failure::missing(format!("'{title}' 이라는 제목이 없습니다")).next("`memo read <id> --outline` 으로 제목을 확인하세요")
    })?;
    if fitting.next().is_some() {
        return Err(
            Failure::new(Exit::Usage, "HEADING_AMBIGUOUS", format!("'{title}' 이라는 제목이 여럿입니다"))
                .next("`memo read <id>` 로 모두 읽으세요"),
        );
    }
    let end = headings[index + 1..]
        .iter()
        .find(|heading| heading.level <= first.level)
        .map(|heading| heading.line);
    let lines = markdown.lines().skip(first.line);
    let lines: Vec<_> = match end {
        Some(end) => lines.take(end - first.line).collect(),
        None => lines.collect(),
    };
    Ok(format!("{}\n", lines.join("\n").trim_end()))
}

/// Puts another text where this one is.
pub fn replace(markdown: &str, find: &str, with: &str, all: bool) -> Result<String> {
    if find.is_empty() {
        return Err(Failure::usage("찾을 글이 비어 있습니다"));
    }
    match markdown.matches(find).count() {
        0 => Err(Failure::refused(
            404,
            &serde_json::json!({ "error": { "code": "MEMO_TEXT_NOT_FOUND", "message": "찾는 글이 없습니다" } }),
        )),
        1 => Ok(markdown.replacen(find, with, 1)),
        _ if all => Ok(markdown.replace(find, with)),
        count => Err(Failure::refused(
            409,
            &serde_json::json!({ "error": { "code": "MEMO_TEXT_AMBIGUOUS", "message": format!("찾는 글이 {count}곳에 있습니다") } }),
        )),
    }
}

/// What is different, with a sign before each line. Empty when nothing is.
pub fn diff(before: &str, after: &str) -> String {
    let diff = TextDiff::from_lines(before.trim_end(), after.trim_end());
    let mut shown = String::new();
    for (index, group) in diff.grouped_ops(CONTEXT_LINES).iter().enumerate() {
        if index > 0 {
            shown.push_str("...\n");
        }
        for change in group.iter().flat_map(|operation| diff.iter_changes(operation)) {
            let sign = match change.tag() {
                ChangeTag::Delete => '-',
                ChangeTag::Insert => '+',
                ChangeTag::Equal => ' ',
            };
            shown.push(sign);
            shown.push(' ');
            shown += change.value().trim_end_matches('\n');
            shown.push('\n');
        }
    }
    shown
}

#[cfg(test)]
mod tests {
    use super::*;

    const TEXT: &str = "머리말\n\n# 여행\n\n짐\n\n## 준비물\n\n- 여권\n\n```\n# 제목 아님\n```\n\n## 숙소\n\n호텔\n\n# 끝\n";

    #[test]
    fn lists_the_headings_outside_of_code() {
        assert_eq!(outline(TEXT), "# 여행\n## 준비물\n## 숙소\n# 끝");
        assert_eq!(outline("#태그\n#### 넷\n"), "#### 넷");
    }

    #[test]
    fn cuts_out_a_section_with_what_is_below_it() {
        assert_eq!(section(TEXT, "준비물").unwrap(), "## 준비물\n\n- 여권\n\n```\n# 제목 아님\n```\n");
        assert!(section(TEXT, "# 여행").unwrap().ends_with("호텔\n"));
        assert_eq!(section(TEXT, "끝").unwrap(), "# 끝\n");
        assert_eq!(section(TEXT, "없음").unwrap_err().exit, Exit::Missing);
        assert_eq!(section("# 가\n# 가\n", "가").unwrap_err().exit, Exit::Usage);
    }

    #[test]
    fn replaces_only_what_is_meant() {
        assert_eq!(replace("우유, 빵", "우유", "두유", false).unwrap(), "두유, 빵");
        assert_eq!(replace("a a", "a", "b", true).unwrap(), "b b");
        assert_eq!(replace("a a", "a", "b", false).unwrap_err().code, "MEMO_TEXT_AMBIGUOUS");
        assert_eq!(replace("a", "c", "b", false).unwrap_err().exit, Exit::Missing);
        assert_eq!(replace("a", "", "b", true).unwrap_err().exit, Exit::Usage);
    }

    #[test]
    fn shows_what_is_different() {
        assert_eq!(diff("가\n나\n", "가\n다\n"), "  가\n- 나\n+ 다\n");
        assert_eq!(diff("가\n", "가"), "");
    }
}
