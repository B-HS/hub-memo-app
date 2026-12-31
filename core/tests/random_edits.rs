use memo_core::{Body, BodyMark, BodyPoint, merge_body_updates};
use std::{collections::HashSet, fs};

const KINDS: [(&str, &str); 6] = [
    ("paragraph", "{}"),
    ("heading", r#"{"level":2}"#),
    ("codeBlock", r#"{"language":"rust"}"#),
    ("heading", r#"{"level":1}"#),
    ("paragraph", "{}"),
    ("heading", r#"{"level":3}"#),
];
const LISTS: [Option<&str>; 4] = [Some("bulletList"), Some("orderedList"), Some("taskList"), None];
const TEXTS: [&str; 5] = ["가", "한글 메모", "a", "🙂", "#태그 "];
const MARKS: [&str; 4] = ["bold", "italic", "code", "strike"];

struct Dice(u64);

impl Dice {
    fn roll(&mut self, sides: usize) -> usize {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        usize::try_from(self.0 % u64::try_from(sides.max(1)).unwrap()).unwrap()
    }
}

fn point(body: &Body, dice: &mut Dice) -> BodyPoint {
    let lines = body.lines();
    let line = &lines[dice.roll(lines.len())];
    let whole: Vec<u16> = line.runs.iter().flat_map(|run| run.text.encode_utf16()).collect();
    let mut at = dice.roll(whole.len() + 1);
    if whole.get(at).is_some_and(|unit| (0xDC00..0xE000).contains(unit)) {
        at -= 1;
    }
    BodyPoint {
        key: line.key.clone(),
        at: u32::try_from(at).unwrap(),
    }
}

fn in_order(body: &Body, one: BodyPoint, other: BodyPoint) -> (BodyPoint, BodyPoint) {
    let place = |point: &BodyPoint| (body.lines().iter().position(|line| line.key == point.key), point.at);
    if place(&one) <= place(&other) { (one, other) } else { (other, one) }
}

fn edit(body: &Body, dice: &mut Dice) -> Option<Vec<u8>> {
    let one = point(body, dice);
    let other = point(body, dice);
    let (from, to) = in_order(body, one, other);
    let change = match dice.roll(18) {
        0..=4 => body.replace(from, 0, TEXTS[dice.roll(TEXTS.len())].to_owned(), Vec::new()),
        5 | 6 => body.split(from),
        7 => body.join_back(from.key),
        8 => body.remove(from, to),
        9 => {
            let (kind, attributes) = KINDS[dice.roll(KINDS.len())];
            body.set_kind(from.key, to.key, kind.to_owned(), attributes.to_owned())
        }
        10 | 11 => body.set_list(from.key, to.key, LISTS[dice.roll(LISTS.len())].map(str::to_owned)),
        12 => body.indent(from.key),
        13 => body.outdent(from.key),
        14 => body.wrap(from.key, to.key, ["blockquote", "details"][dice.roll(2)].to_owned()),
        15 => body.set_mark(from, to, MARKS[dice.roll(MARKS.len())].to_owned(), Some("{}".to_owned())),
        16 => body.insert_text(
            from,
            "하나\n둘\n셋".to_owned(),
            vec![BodyMark {
                kind: "bold".to_owned(),
                attributes: "{}".to_owned(),
            }],
        ),
        _ => {
            if dice.roll(2) == 0 {
                body.undo()
            } else {
                body.redo()
            }
        }
    };
    change.update
}

#[test]
fn two_devices_end_up_with_the_same_whatever_they_do() {
    let target = std::env::var("MEMO_RANDOM_EDITS").ok();
    let sample = {
        use base64::Engine;
        base64::engine::general_purpose::STANDARD
            .decode(include_str!("contract/document.yjs.txt").trim())
            .unwrap()
    };
    for seed in 1..=30_u64 {
        let mut dice = Dice(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15));
        let start = if seed % 3 == 0 {
            sample.clone()
        } else {
            let first = Body::open(Vec::new()).unwrap();
            first.append_paragraph();
            first.encode()
        };
        let devices = [Body::open(vec![start.clone()]).unwrap(), Body::open(vec![start.clone()]).unwrap()];
        let mut kept = vec![start];
        for _ in 0..8 {
            let mut waiting = [Vec::new(), Vec::new()];
            for (device, updates) in devices.iter().zip(&mut waiting) {
                for _ in 0..4 {
                    updates.extend(edit(device, &mut dice));
                }
            }
            for (device, updates) in devices.iter().rev().zip(&waiting) {
                for update in updates {
                    device.apply(update.clone()).unwrap();
                }
            }
            kept.extend(waiting.into_iter().flatten());
            let lines = devices[0].lines();
            assert_eq!(lines, devices[1].lines(), "seed {seed}");
            let names: HashSet<_> = lines.iter().map(|line| &line.key).collect();
            assert_eq!(names.len(), lines.len(), "seed {seed}");
        }
        let whole = merge_body_updates(kept).unwrap();
        assert_eq!(Body::open(vec![whole.clone()]).unwrap().lines(), devices[0].lines(), "seed {seed}");
        if let Some(target) = &target {
            fs::write(format!("{target}/{seed}.yjs"), whole).unwrap();
        }
    }
}
