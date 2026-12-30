mod api;
mod args;
mod ask;
mod database;
mod failure;
mod files;
mod find;
mod output;
mod read;
mod text;
mod token;
mod watch;
mod write;

use std::{
    io::{IsTerminal, Read as _, Write as _, stderr, stdin},
    process::ExitCode,
};

use clap::{Parser, error::ErrorKind};
use serde_json::json;

use crate::{
    api::Hub,
    args::{Arguments, Command},
    failure::{Failure, Result},
    output::{Answer, print},
    token::Origin,
};

const GUIDE: &str = include_str!("guide.md");
const SKILL_HEAD: &str = "---
name: memo
description: b-hub 메모를 memo 명령으로 찾고, 읽고, 고칩니다. 사용자의 메모, 노트, 할 일, 메모 앱의 데이터베이스를 묻거나 고쳐 달라고 할 때 쓰세요.
---

";

fn main() -> ExitCode {
    let arguments = match Arguments::try_parse() {
        Ok(arguments) => arguments,
        Err(error) => return explain(&error),
    };
    match run(&arguments) {
        Ok(()) => ExitCode::SUCCESS,
        Err(failure) => {
            report(&failure, arguments.json);
            ExitCode::from(failure.exit as u8)
        }
    }
}

/// Help is an answer, everything else a mistake. Programs that want JSON get it for mistakes as well.
fn explain(error: &clap::Error) -> ExitCode {
    let is_help = matches!(error.kind(), ErrorKind::DisplayHelp | ErrorKind::DisplayVersion);
    if !is_help && std::env::args().any(|argument| argument == "--json") {
        report(&Failure::usage(error.to_string().trim()), true);
        return ExitCode::from(failure::Exit::Usage as u8);
    }
    let _ = error.print();
    ExitCode::from(if is_help { 0 } else { failure::Exit::Usage as u8 })
}

fn report(failure: &Failure, is_json: bool) {
    let text = if is_json {
        failure.describe().to_string()
    } else {
        failure.to_string()
    };
    let _ = writeln!(stderr(), "{text}");
}

fn run(arguments: &Arguments) -> Result<()> {
    let connect = || Hub::connect(arguments.dry_run, arguments.id);
    let answer = match &arguments.command {
        Command::Guide(guide) => {
            let head = if guide.skill { SKILL_HEAD } else { "" };
            let text = format!("{head}{GUIDE}");
            Answer::new(json!({ "content": text }), text)
        }
        Command::Login => login()?,
        Command::Logout => logout()?,
        Command::Whoami => whoami(&connect()?)?,
        Command::Search(search) => find::search(&connect()?, search)?,
        Command::Passages(passages) => find::passages(&connect()?, passages)?,
        Command::List(list) => find::list(&connect()?, list)?,
        Command::Tree => find::tree(&connect()?)?,
        Command::Recent(paging) => find::recent(&connect()?, paging)?,
        Command::Tags => find::tags(&connect()?)?,
        Command::Read(read) => read::read(&connect()?, read)?,
        Command::Blocks(page) => read::blocks(&connect()?, page)?,
        Command::History(history) => read::history(&connect()?, history)?,
        Command::Backlinks(page) => read::backlinks(&connect()?, page)?,
        Command::Files(files) => read::files(&connect()?, files)?,
        Command::Create(create) => write::create(&connect()?, create)?,
        Command::Append(append) => write::append(&connect()?, append)?,
        Command::Replace(replace) => write::replace(&connect()?, replace)?,
        Command::Write(write) => write::write(&connect()?, write)?,
        Command::Check(check) => write::check(&connect()?, check)?,
        Command::Move(relocation) => write::relocate(&connect()?, relocation)?,
        Command::Rename(rename) => write::rename(&connect()?, rename)?,
        Command::Tag(tag) => write::tag(&connect()?, tag)?,
        Command::Trash(page) => write::trash(&connect()?, page)?,
        Command::Restore(page) => write::restore(&connect()?, page)?,
        Command::Upload(upload) => files::upload(&connect()?, upload)?,
        Command::Db(database) => database::run(&connect()?, database)?,
        Command::Ask(ask) => ask::ask(&connect()?, ask)?,
        Command::Watch(watch) => return watch::watch(&connect()?, watch),
    };
    print(&answer, arguments.json)
}

/// Takes the token from the standard input, because arguments stay in the history of the shell and in the list of processes.
fn login() -> Result<Answer> {
    if stdin().is_terminal() {
        let _ = writeln!(stderr(), "API 토큰을 붙여 넣고 Enter 를 누른 뒤 Ctrl+D 를 누르세요");
    }
    let mut text = String::new();
    stdin()
        .read_to_string(&mut text)
        .map_err(|error| Failure::usage(format!("표준 입력을 읽을 수 없습니다: {error}")))?;
    let address = api::address()?;
    let token = token::check(&text)?;
    // A token that does not work is not worth keeping.
    let hub = Hub::with_token(address.clone(), token.clone(), Origin::Keychain, false, None)?;
    let answer = whoami(&hub)?;
    token::keep(&address, &token)?;
    Ok(answer.note("토큰을 보관함에 넣었습니다"))
}

fn logout() -> Result<Answer> {
    let was_there = token::forget(&api::address()?)?;
    let words = if was_there {
        "보관함의 토큰을 지웠습니다"
    } else {
        "보관함에 토큰이 없습니다"
    };
    Ok(Answer::new(json!({ "isRemoved": was_there }), words)
        .note("토큰은 아직 쓸 수 있습니다. 못 쓰게 하려면 gumyo.net 의 설정에서 폐기하세요"))
}

fn whoami(hub: &Hub) -> Result<Answer> {
    let overview = hub.get("/bootstrap", &[])?;
    let counts = &overview["counts"];
    let data = json!({ "address": hub.address(), "tokenFrom": hub.origin.name(), "spaceId": overview["spaceId"], "counts": counts });
    let origin = match hub.origin {
        Origin::Environment => "MEMO_TOKEN",
        Origin::Keychain => "보관함",
    };
    let text = format!(
        "{}\n토큰: {origin}\n메모 {}개, 휴지통 {}개",
        hub.address(),
        counts["pages"],
        counts["trash"]
    );
    Ok(Answer::new(data, text))
}
