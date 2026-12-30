use std::path::PathBuf;

use clap::{Args, Parser, Subcommand, ValueEnum};
use uuid::Uuid;

/// b-hub 의 메모를 셸에서 읽고 고칩니다. 쓰는 법과 예는 `memo guide` 에 있습니다.
#[derive(Debug, Parser)]
#[command(name = "memo", version, arg_required_else_help = true)]
pub struct Arguments {
    #[command(subcommand)]
    pub command: Command,
    /// API 의 답과 같은 모양의 JSON 으로 냅니다
    #[arg(long, global = true)]
    pub json: bool,
    /// 바꾸지 않고 무엇이 바뀌는지만 보입니다
    #[arg(long, global = true)]
    pub dry_run: bool,
    /// 요청의 이름(UUID). 끊긴 뒤 같은 이름으로 다시 하면 두 번 하지 않습니다
    #[arg(long, global = true, value_name = "UUID")]
    pub id: Option<Uuid>,
}

#[derive(Debug, Subcommand)]
pub enum Command {
    /// 낱말로 메모를 찾습니다
    Search(Search),
    /// 질문에 맞는 글의 조각과 출처를 찾습니다. AI 를 부르지 않습니다
    Passages(Passages),
    /// 폴더 안의 것이나 한 가지 모음의 메모를 봅니다
    List(List),
    /// 폴더와 데이터베이스를 나무로 봅니다
    Tree,
    /// 최근에 고친 메모를 봅니다
    Recent(Paging),
    /// 태그와 쓰는 메모의 수를 봅니다
    Tags,

    /// 메모를 마크다운으로 읽습니다
    Read(Read),
    /// 메모의 블록을 id 와 함께 봅니다
    Blocks(Page),
    /// 편집 이력을 보거나 옛 버전으로 되돌립니다
    #[command(args_conflicts_with_subcommands = true)]
    History(History),
    /// 이 메모를 가리키는 곳을 봅니다
    Backlinks(Page),
    /// 첨부를 봅니다. 메모를 정하지 않으면 모두 봅니다
    Files(Files),

    /// 메모를 만듭니다
    Create(Create),
    /// 메모에 덧붙입니다
    Append(Append),
    /// 메모의 글을 찾아 바꿉니다
    Replace(Replace),
    /// 메모의 글을 통째로 바꿉니다. 같은 곳은 그대로 둡니다
    Write(Write),
    /// 할 일을 체크합니다
    Check(Check),
    /// 메모를 다른 폴더로 옮깁니다
    Move(Move),
    /// 제목을 바꿉니다
    Rename(Rename),
    /// 메모에 태그를 답니다
    Tag(Tag),
    /// 파일을 올립니다. 그림은 메모에 바로 넣을 수 있습니다
    Upload(Upload),

    /// 데이터베이스의 행을 보고 고칩니다
    #[command(subcommand)]
    Db(Database),

    /// 휴지통에 넣습니다
    Trash(Page),
    /// 휴지통에서 되돌립니다
    Restore(Page),

    /// 메모에서 찾은 글로 AI 가 답합니다
    Ask(Ask),
    /// 바뀌는 것을 JSON 한 줄씩 냅니다
    Watch(Watch),

    /// 토큰을 표준 입력으로 받아 운영체제의 보관함에 넣습니다
    Login,
    /// 보관함의 토큰을 지웁니다
    Logout,
    /// 어느 hub 에 무엇으로 붙는지 확인합니다
    Whoami,
    /// 쓰는 법을 마크다운으로 냅니다
    Guide(Guide),
}

#[derive(Debug, Args)]
pub struct Paging {
    /// 몇 개까지 (100 까지)
    #[arg(long, default_value_t = 20, value_parser = clap::value_parser!(u32).range(1..=100))]
    pub limit: u32,
    /// 앞의 답의 nextCursor
    #[arg(long)]
    pub cursor: Option<String>,
}

#[derive(Debug, Args)]
pub struct Scope {
    /// 이 폴더 아래에서만. 여러 번 쓸 수 있습니다
    #[arg(long, value_name = "ID", value_parser = page_id)]
    pub folder: Vec<Uuid>,
    /// 이 태그가 있는 것만. 여러 번 쓰면 하나라도 있는 것
    #[arg(long, value_name = "NAME")]
    pub tag: Vec<String>,
}

#[derive(Debug, Args)]
pub struct Search {
    /// 찾을 낱말. 여럿이면 모두 있어야 합니다
    #[arg(required = true)]
    pub words: Vec<String>,
    #[command(flatten)]
    pub scope: Scope,
    #[command(flatten)]
    pub paging: Paging,
}

#[derive(Debug, Args)]
pub struct Passages {
    pub question: String,
    #[command(flatten)]
    pub scope: Scope,
    /// 몇 조각까지 (50 까지)
    #[arg(long, default_value_t = 12, value_parser = clap::value_parser!(u32).range(1..=50))]
    pub limit: u32,
}

#[derive(Clone, Copy, Debug, ValueEnum)]
pub enum View {
    All,
    Favorite,
    /// 최근에 연 것
    Recent,
    Archived,
    Shared,
    Trash,
}

#[derive(Debug, Args)]
pub struct List {
    /// 이 폴더 바로 아래의 것
    #[arg(long, value_name = "ID", value_parser = page_id, conflicts_with = "view")]
    pub folder: Option<Uuid>,
    #[arg(long, value_enum, default_value_t = View::All)]
    pub view: View,
    #[command(flatten)]
    pub paging: Paging,
}

#[derive(Debug, Args)]
pub struct Page {
    /// 메모의 id 나 주소
    #[arg(value_name = "ID", value_parser = page_id)]
    pub page: Uuid,
}

#[derive(Debug, Args)]
pub struct Read {
    /// 메모의 id 나 주소
    #[arg(value_name = "ID", value_parser = page_id)]
    pub page: Uuid,
    /// 제목만
    #[arg(long, conflicts_with = "section")]
    pub outline: bool,
    /// 이 제목에 딸린 것만
    #[arg(long, value_name = "HEADING")]
    pub section: Option<String>,
    /// 옛 버전의 글. id 는 `memo history` 에 있습니다
    #[arg(long, value_name = "ID")]
    pub version: Option<Uuid>,
}

#[derive(Debug, Args)]
pub struct History {
    #[command(subcommand)]
    pub action: Option<HistoryAction>,
    /// 메모의 id 나 주소
    #[arg(value_name = "ID", value_parser = page_id, required = true)]
    pub page: Option<Uuid>,
    #[command(flatten)]
    pub paging: Paging,
}

#[derive(Debug, Subcommand)]
pub enum HistoryAction {
    /// 그때의 글로 되돌립니다. 지금의 글은 새 버전으로 남습니다
    Restore {
        /// 메모의 id 나 주소
        #[arg(value_name = "ID", value_parser = page_id)]
        page: Uuid,
        version: Uuid,
        /// 이 블록만
        #[arg(long)]
        block: Option<String>,
    },
}

#[derive(Debug, Args)]
pub struct Files {
    /// 메모의 id 나 주소
    #[arg(value_name = "ID", value_parser = page_id)]
    pub page: Option<Uuid>,
    #[command(flatten)]
    pub paging: Paging,
}

/// Where a text comes from. Without any of these it is the standard input.
#[derive(Debug, Args)]
#[group(multiple = false)]
pub struct Text {
    /// 글을 인자로 줍니다
    #[arg(long)]
    pub text: Option<String>,
    /// 글을 파일에서 읽습니다. `-` 는 표준 입력입니다
    #[arg(long, value_name = "PATH")]
    pub file: Option<PathBuf>,
}

#[derive(Debug, Args)]
pub struct Create {
    pub title: String,
    /// 넣을 폴더. 없으면 기본 폴더입니다
    #[arg(long, value_name = "ID", value_parser = page_id)]
    pub folder: Option<Uuid>,
    /// 본문은 --text 나 --file 로 줍니다. 없으면 빈 메모입니다
    #[command(flatten)]
    pub body: Text,
}

#[derive(Debug, Args)]
pub struct Append {
    /// 메모의 id 나 주소
    #[arg(value_name = "ID", value_parser = page_id)]
    pub page: Uuid,
    #[command(flatten)]
    pub body: Text,
    #[command(flatten)]
    pub place: Place,
}

#[derive(Debug, Args)]
#[group(multiple = false)]
pub struct Place {
    /// 이 제목에 딸린 것의 끝에
    #[arg(long, value_name = "HEADING")]
    pub heading: Option<String>,
    /// 이 블록 뒤에
    #[arg(long, value_name = "BLOCK")]
    pub after: Option<String>,
    /// 맨 앞에
    #[arg(long)]
    pub start: bool,
}

#[derive(Debug, Args)]
pub struct Replace {
    /// 메모의 id 나 주소
    #[arg(value_name = "ID", value_parser = page_id)]
    pub page: Uuid,
    /// 찾을 글. 마크다운에 꼭 하나 있어야 합니다
    #[arg(long)]
    pub find: String,
    #[arg(long)]
    pub with: String,
    /// 여러 곳을 모두
    #[arg(long)]
    pub all: bool,
    /// 읽었을 때의 revision
    #[arg(long)]
    pub revision: u32,
}

#[derive(Debug, Args)]
pub struct Write {
    /// 메모의 id 나 주소
    #[arg(value_name = "ID", value_parser = page_id)]
    pub page: Uuid,
    #[command(flatten)]
    pub body: Text,
    /// 읽었을 때의 revision
    #[arg(long)]
    pub revision: u32,
}

#[derive(Debug, Args)]
pub struct Check {
    /// 메모의 id 나 주소
    #[arg(value_name = "ID", value_parser = page_id)]
    pub page: Uuid,
    /// 할 일의 글이나 블록의 id
    pub task: String,
    /// 체크를 풉니다
    #[arg(long)]
    pub off: bool,
}

#[derive(Debug, Args)]
pub struct Move {
    /// 메모의 id 나 주소
    #[arg(value_name = "ID", value_parser = page_id)]
    pub page: Uuid,
    /// 옮길 폴더나 메모
    #[arg(long, value_name = "ID", value_parser = page_id, required_unless_present = "top")]
    pub to: Option<Uuid>,
    /// 맨 위로
    #[arg(long, conflicts_with = "to")]
    pub top: bool,
}

#[derive(Debug, Args)]
pub struct Rename {
    /// 메모의 id 나 주소
    #[arg(value_name = "ID", value_parser = page_id)]
    pub page: Uuid,
    pub title: String,
}

#[derive(Debug, Args)]
pub struct Tag {
    /// 메모의 id 나 주소
    #[arg(value_name = "ID", value_parser = page_id)]
    pub page: Uuid,
    /// 태그의 이름. `일/회의` 처럼 나눌 수 있습니다
    #[arg(required = true)]
    pub names: Vec<String>,
}

#[derive(Debug, Args)]
pub struct Upload {
    pub path: PathBuf,
    /// 이 메모의 끝에 넣습니다. 그림만 됩니다
    #[arg(long, value_name = "ID", value_parser = page_id)]
    pub page: Option<Uuid>,
    /// 그림의 설명
    #[arg(long, requires = "page")]
    pub caption: Option<String>,
}

#[derive(Debug, Subcommand)]
pub enum Database {
    /// 속성, 선택지, 보기를 봅니다
    Show(DatabasePage),
    /// 조건에 맞는 행을 봅니다
    Query(Query),
    /// 행을 더합니다
    Add(Add),
    /// 행의 값을 고칩니다
    Set(Set),
}

#[derive(Debug, Args)]
pub struct DatabasePage {
    /// 데이터베이스의 id 나 주소
    #[arg(value_name = "ID", value_parser = page_id)]
    pub page: Uuid,
    /// 소스가 여럿일 때 그 이름이나 id
    #[arg(long)]
    pub source: Option<String>,
}

#[derive(Debug, Args)]
pub struct Query {
    #[command(flatten)]
    pub database: DatabasePage,
    /// 이 보기의 조건과 순서로. 이름이나 id
    #[arg(long)]
    pub view: Option<String>,
    /// `이름=값` 이 맞는 행만. 여러 번 쓰면 모두 맞는 행
    #[arg(long = "where", value_name = "NAME=VALUE")]
    pub conditions: Vec<String>,
    /// API 의 조건을 JSON 으로
    #[arg(long, value_name = "JSON", conflicts_with = "conditions")]
    pub filter: Option<String>,
    /// 이 속성의 순서로. 거꾸로는 `이름:desc`
    #[arg(long, value_name = "NAME")]
    pub sort: Vec<String>,
    /// 이 낱말이 있는 행만
    #[arg(long)]
    pub text: Option<String>,
    #[command(flatten)]
    pub paging: Paging,
}

#[derive(Debug, Args)]
pub struct Add {
    #[command(flatten)]
    pub database: DatabasePage,
    pub title: String,
    /// `이름=값`. 값을 비우면 빈 값입니다. JSON 은 `이름:=값`
    #[arg(long = "set", value_name = "NAME=VALUE")]
    pub values: Vec<String>,
}

#[derive(Debug, Args)]
pub struct Set {
    /// 행의 id 나 주소
    #[arg(value_name = "ID", value_parser = page_id)]
    pub row: Uuid,
    /// `이름=값`. 값을 비우면 빈 값입니다. JSON 은 `이름:=값`
    #[arg(required = true, value_name = "NAME=VALUE")]
    pub values: Vec<String>,
}

#[derive(Debug, Args)]
pub struct Ask {
    pub question: String,
    #[command(flatten)]
    pub scope: Scope,
    /// 이 컴퓨터의 LLM 으로 답합니다. 주소는 `MEMO_LLM_URL` 에 있습니다
    #[arg(long, conflicts_with = "provider")]
    pub local: bool,
    /// hub 에 연결한 AI. 하나뿐이면 적지 않아도 됩니다
    #[arg(long)]
    pub provider: Option<String>,
    /// 모델. `--local` 이면 `MEMO_LLM_MODEL` 로도 정합니다
    #[arg(long)]
    pub model: Option<String>,
    /// 몇 조각을 보고 답할지
    #[arg(long, default_value_t = 12, value_parser = clap::value_parser!(u32).range(1..=50))]
    pub limit: u32,
}

#[derive(Debug, Args)]
pub struct Watch {
    /// 이 커서 뒤의 것부터. 없으면 지금부터
    #[arg(long)]
    pub cursor: Option<String>,
    /// 몇 초마다 물어볼지 (5 부터)
    #[arg(long, default_value_t = 15, value_parser = clap::value_parser!(u64).range(5..=3600))]
    pub interval: u64,
    /// 한 번만 보고 끝냅니다
    #[arg(long)]
    pub once: bool,
}

#[derive(Debug, Args)]
pub struct Guide {
    /// 에이전트에 넣을 SKILL.md 로 냅니다
    #[arg(long)]
    pub skill: bool,
}

/// Takes the address of a page as well, because that is what people copy.
fn page_id(text: &str) -> Result<Uuid, String> {
    let last = text
        .split(['?', '#'])
        .next()
        .unwrap_or_default()
        .trim_end_matches('/')
        .rsplit('/')
        .next();
    let id = last.and_then(|id| Uuid::parse_str(id).ok());
    id.ok_or_else(|| "메모의 id(UUID)나 주소가 아닙니다".to_owned())
}

#[cfg(test)]
mod tests {
    use clap::CommandFactory;

    use super::*;

    #[test]
    fn is_put_together_correctly() {
        Arguments::command().debug_assert();
    }

    #[test]
    fn takes_the_address_of_a_page() {
        let id = Uuid::new_v4();
        for text in [
            id.to_string(),
            format!("https://memo.gumyo.net/app/p/{id}"),
            format!("/app/p/{id}/?x=1#b"),
        ] {
            assert_eq!(page_id(&text), Ok(id), "{text}");
        }
        assert!(page_id("장보기").is_err());
    }
}
