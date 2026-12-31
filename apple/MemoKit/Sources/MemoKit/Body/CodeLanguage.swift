/// The languages that code can be colored for, by the names that Markdown has for them.
public struct CodeLanguage: Identifiable, Hashable, Sendable {
    public let id: String
    public let label: String

    public static let mermaid = "mermaid"
    /// Formulas, one in each line, which are drawn.
    public static let graph = "graph"

    public static let all: [CodeLanguage] = [
        ("bash", "Bash"), ("c", "C"), ("cpp", "C++"), ("csharp", "C#"), ("css", "CSS"), ("dart", "Dart"), ("diff", "Diff"), ("dockerfile", "Dockerfile"),
        ("go", "Go"), ("graph", "Graph"), ("graphql", "GraphQL"), ("xml", "HTML, XML"), ("java", "Java"), ("javascript", "JavaScript"), ("json", "JSON"),
        ("kotlin", "Kotlin"), ("lua", "Lua"), ("makefile", "Makefile"), ("markdown", "Markdown"), ("mermaid", "Mermaid"), ("nginx", "Nginx"),
        ("objectivec", "Objective-C"), ("perl", "Perl"), ("php", "PHP"), ("powershell", "PowerShell"), ("python", "Python"), ("r", "R"), ("ruby", "Ruby"),
        ("rust", "Rust"), ("scss", "SCSS"), ("sql", "SQL"), ("swift", "Swift"), ("ini", "TOML, INI"), ("typescript", "TypeScript"), ("wasm", "WebAssembly"),
        ("yaml", "YAML"),
    ].map { CodeLanguage(id: $0, label: $1) }

    private static let aliases = [
        "sh": "bash", "shell": "bash", "zsh": "bash", "console": "bash", "c++": "cpp", "cs": "csharp", "c#": "csharp", "docker": "dockerfile",
        "golang": "go", "gql": "graphql", "html": "xml", "svg": "xml", "js": "javascript", "jsx": "javascript", "mjs": "javascript", "jsonc": "json",
        "kt": "kotlin", "make": "makefile", "md": "markdown", "objc": "objectivec", "ps1": "powershell", "py": "python", "rb": "ruby", "rs": "rust",
        "toml": "ini", "ts": "typescript", "tsx": "typescript", "yml": "yaml",
    ]

    /// `nil` for plain text, and for a language that the app has no colors for.
    public static func find(_ name: String?) -> CodeLanguage? {
        guard let name = name?.lowercased() else { return nil }
        return all.first { $0.id == name } ?? aliases[name].flatMap { id in all.first { $0.id == id } }
    }
}

/// What a word of a code is, for its color.
public enum CodeWord: Hashable, Sendable { case comment, keyword, string, number, name, removed }

/// Tells what the words of a code are. It knows how comments, texts and numbers look in each language, and which words belong to the language.
public enum CodeColors {
    /// Coloring a longer one would hold up the typing.
    private static let maxLength = 20_000

    private struct Grammar {
        var lineComments: [String] = []
        var blockComment: (start: String, end: String)?
        var quotes = "\"'"
        /// Quotes whose text goes on in the next line.
        var longQuotes = ""
        var keywords: Set<String> = []
        var isCaseless = false
    }

    private static func words(_ text: String) -> Set<String> { Set(text.split(separator: " ").map(String.init)) }

    private static let cWords = "break case continue default do else enum extern for goto if inline return sizeof static struct switch typedef union volatile while const auto register true false NULL"
    private static let typeWords = "void int char float double long short bool boolean unsigned signed byte string"
    private static let scriptWords =
        "async await break case catch class const continue debugger default delete do else export extends finally for from function get if import in instanceof let new of return set static super switch this throw try typeof var void while with yield true false null undefined"

    private static let grammars: [String: Grammar] = {
        let slashes = (["//"], ("/*", "*/"))
        func c(_ words: String, quotes: String = "\"'", long: String = "") -> Grammar {
            Grammar(lineComments: slashes.0, blockComment: slashes.1, quotes: quotes, longQuotes: long, keywords: Self.words(words))
        }
        func hash(_ words: String, quotes: String = "\"'", isCaseless: Bool = false) -> Grammar {
            Grammar(lineComments: ["#"], quotes: quotes, keywords: Self.words(words), isCaseless: isCaseless)
        }
        return [
            "bash": hash("if then else elif fi for in do done while until case esac function return local export readonly declare set unset shift exit source alias echo cd eval exec trap true false"),
            "c": c("\(cWords) \(typeWords)"),
            "objectivec": c("\(cWords) \(typeWords) id self super nil YES NO import interface implementation end property nonatomic strong weak copy protocol selector"),
            "cpp": c("\(cWords) \(typeWords) class namespace template typename public private protected virtual override final new delete this throw try catch using nullptr constexpr noexcept operator friend explicit mutable static_cast dynamic_cast concept requires co_await co_return co_yield"),
            "csharp": c("\(cWords) \(typeWords) abstract as async await base catch class decimal delegate event explicit finally foreach get implicit in interface internal is lock namespace new null object operator out override params partial private protected public readonly record ref sealed set this throw try using var virtual when where yield"),
            "css": c("important media import keyframes supports font-face layer container root hover focus active before after not is where", quotes: "\"'"),
            "scss": c("important media import use include mixin function return if else each for while extend layer container root hover focus active not is where"),
            "dart": c("\(cWords) \(typeWords) abstract as assert async await catch class covariant deferred dynamic export extends extension external factory final finally get implements import in interface is late library mixin new null on operator part required rethrow set super sync this throw try var with yield"),
            "go": c("break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var true false nil iota \(typeWords) error int8 int16 int32 int64 uint uint8 uint16 uint32 uint64 rune any make new len cap append panic recover", long: "`"),
            "graphql": hash("query mutation subscription fragment on type interface union enum input scalar schema directive extend implements true false null"),
            "java": c("\(cWords) \(typeWords) abstract assert catch class extends final finally implements import instanceof interface native new null package private protected public record sealed strictfp super synchronized this throw throws transient try var yield"),
            "javascript": c(scriptWords, long: "`"),
            "typescript": c("\(scriptWords) \(typeWords) abstract any as declare enum implements infer interface is keyof module namespace never number object private protected public readonly satisfies symbol type unique unknown", long: "`"),
            "json": c("true false null"),
            "kotlin": c("as break by catch class companion const constructor continue data do else enum external false final finally for fun get if import in init inline inner interface internal is lateinit null object open operator out override package private protected public reified return sealed set super suspend tailrec this throw true try typealias val var vararg when where while"),
            "lua": Grammar(lineComments: ["--"], blockComment: ("--[[", "]]"), keywords: words("and break do else elseif end false for function goto if in local nil not or repeat return then true until while")),
            "makefile": hash("ifeq ifneq ifdef ifndef else endif include define endef export override", quotes: ""),
            "dockerfile": hash("FROM AS RUN CMD LABEL EXPOSE ENV ADD COPY ENTRYPOINT VOLUME USER WORKDIR ARG ONBUILD STOPSIGNAL HEALTHCHECK SHELL", isCaseless: true),
            "nginx": hash("server location listen server_name root index proxy_pass return rewrite if set include upstream http events worker_processes error_log access_log on off default_server ssl"),
            "perl": hash("my our local sub if elsif else unless while until for foreach last next redo return use no package require do eval and or not eq ne lt gt le ge cmp undef"),
            "php": Grammar(lineComments: ["//", "#"], blockComment: ("/*", "*/"), keywords: words("abstract and array as break callable case catch class clone const continue declare default do echo else elseif empty enddeclare endfor endforeach endif endswitch endwhile enum extends final finally fn for foreach function global goto if implements include include_once instanceof insteadof interface isset list match namespace new null or print private protected public readonly require require_once return static switch this throw trait true false try unset use var while xor yield")),
            "powershell": Grammar(lineComments: ["#"], blockComment: ("<#", "#>"), keywords: words("begin break catch class continue data do dynamicparam else elseif end enum exit filter finally for foreach from function if in param process return switch throw trap try until using while"), isCaseless: true),
            "python": hash("and as assert async await break case class continue def del elif else except finally for from global if import in is lambda match None nonlocal not or pass raise return self True False try type while with yield print len range"),
            "r": hash("if else repeat while function for in next break TRUE FALSE NULL Inf NaN NA library require return"),
            "ruby": hash("alias and begin break case class def defined do else elsif end ensure false for if in module next nil not or redo rescue retry return self super then true undef unless until when while yield require attr_accessor attr_reader puts"),
            "rust": c("as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait true type unsafe use where while bool char f32 f64 i8 i16 i32 i64 i128 isize str u8 u16 u32 u64 u128 usize String Vec Option Result Some None Ok Err Box", quotes: "\""),
            "sql": Grammar(lineComments: ["--"], blockComment: ("/*", "*/"), keywords: words("add all alter and as asc between by case check column constraint create cross database default delete desc distinct drop else end exists false foreign from full group having in index inner insert into is join key left like limit not null offset on or order outer primary references returning right select set table then true union unique update using values view when where with int integer bigint varchar text date datetime timestamp boolean json"), isCaseless: true),
            "swift": c("actor any as associatedtype async await break case catch class continue convenience default defer deinit do else enum extension fallthrough false fileprivate final for func get guard if import in indirect infix init inout internal is isolated lazy let mutating nil nonisolated open operator override private protocol public repeat required rethrows return self Self set some static struct subscript super switch throw throws true try typealias unowned var weak where while Int Double String Bool Array", quotes: "\""),
            "ini": Grammar(lineComments: ["#", ";"], longQuotes: "", keywords: words("true false on off yes no")),
            "wasm": Grammar(lineComments: [";;"], blockComment: ("(;", ";)"), quotes: "\"", keywords: words("module func param result local export import memory data table elem global mut type call block loop if then else end br br_if return drop i32 i64 f32 f64")),
            "yaml": hash("true false null yes no on off"),
        ]
    }()

    /// The words that get a color, as ranges of UTF-16 units.
    public static func read(_ code: String, _ language: String?) -> [(range: Range<Int>, word: CodeWord)] {
        guard let id = CodeLanguage.find(language)?.id, code.utf16.count <= maxLength else { return [] }
        let units = Array(code.utf16)
        switch id {
        case "diff": return readLines(units) { $0 == 43 ? .string : $0 == 45 ? .removed : $0 == 64 ? .comment : nil }
        case "markdown": return readLines(units) { $0 == 35 ? .keyword : $0 == 62 ? .comment : nil }
        case "xml": return readMarkup(units)
        default: return grammars[id].map { read(units, $0) } ?? []
        }
    }

    private static func readLines(_ units: [UInt16], _ kind: (UInt16) -> CodeWord?) -> [(range: Range<Int>, word: CodeWord)] {
        var (found, start): ([(range: Range<Int>, word: CodeWord)], Int) = ([], 0)
        for line in units.split(separator: 10, omittingEmptySubsequences: false) {
            if let first = line.first, let word = kind(first) { found.append((start..<(start + line.count), word)) }
            start += line.count + 1
        }
        return found
    }

    private static func isLetter(_ unit: UInt16) -> Bool { unit >= 65 && unit <= 90 || unit >= 97 && unit <= 122 || unit == 95 || unit == 36 || unit > 127 }
    private static func isDigit(_ unit: UInt16) -> Bool { unit >= 48 && unit <= 57 }

    private static func read(_ units: [UInt16], _ grammar: Grammar) -> [(range: Range<Int>, word: CodeWord)] {
        var found: [(range: Range<Int>, word: CodeWord)] = []
        let lineComments = grammar.lineComments.map { Array($0.utf16) }
        let block = grammar.blockComment.map { (start: Array($0.start.utf16), end: Array($0.end.utf16)) }
        let (quotes, longQuotes) = (Set(grammar.quotes.utf16), Set(grammar.longQuotes.utf16))
        func matches(_ sign: [UInt16], at index: Int) -> Bool { index + sign.count <= units.count && Array(units[index..<(index + sign.count)]) == sign }
        func lineEnd(from index: Int) -> Int { units[index...].firstIndex(of: 10) ?? units.count }

        var index = 0
        while index < units.count {
            let unit = units[index]
            if let block, matches(block.start, at: index) {
                var end = index + block.start.count
                while end < units.count, !matches(block.end, at: end) { end += 1 }
                end = min(units.count, end + block.end.count)
                found.append((index..<end, .comment))
                index = end
            } else if lineComments.contains(where: { matches($0, at: index) }), unit != 35 || index == 0 || units[index - 1] <= 32 {
                let end = lineEnd(from: index)
                found.append((index..<end, .comment))
                index = end
            } else if quotes.contains(unit) || longQuotes.contains(unit) {
                var end = index + 1
                while end < units.count, units[end] != unit, units[end] != 10 || longQuotes.contains(unit) { end += units[end] == 92 ? 2 : 1 }
                end = min(units.count, end + 1)
                found.append((index..<end, .string))
                index = end
            } else if isDigit(unit) {
                var end = index + 1
                while end < units.count, isDigit(units[end]) || isLetter(units[end]) || units[end] == 46 { end += 1 }
                found.append((index..<end, .number))
                index = end
            } else if isLetter(unit) {
                var end = index + 1
                while end < units.count, isLetter(units[end]) || isDigit(units[end]) || units[end] == 45 && grammar.keywords.contains("font-face") { end += 1 }
                let word = String(decoding: units[index..<end], as: UTF16.self)
                let isKnown = grammar.keywords.contains(word) || grammar.isCaseless && (grammar.keywords.contains(word.lowercased()) || grammar.keywords.contains(word.uppercased()))
                if isKnown {
                    found.append((index..<end, .keyword))
                } else if end < units.count, units[end] == 40 || units[end] == 58 && !grammar.lineComments.contains("//") {
                    found.append((index..<end, .name))
                }
                index = end
            } else {
                index += 1
            }
        }
        return found
    }

    private static func readMarkup(_ units: [UInt16]) -> [(range: Range<Int>, word: CodeWord)] {
        var (found, index): ([(range: Range<Int>, word: CodeWord)], Int) = ([], 0)
        let (start, end) = (Array("<!--".utf16), Array("-->".utf16))
        while index < units.count {
            guard units[index] == 60 else {
                index += 1
                continue
            }
            if index + 4 <= units.count, Array(units[index..<(index + 4)]) == start {
                var last = index + 4
                while last + 3 <= units.count, Array(units[last..<(last + 3)]) != end { last += 1 }
                last = min(units.count, last + 3)
                found.append((index..<last, .comment))
                index = last
                continue
            }
            index += 1
            if index < units.count, units[index] == 47 { index += 1 }
            var isName = true
            while index < units.count, units[index] != 62 {
                if units[index] == 34 || units[index] == 39 {
                    let close = units[(index + 1)...].firstIndex(of: units[index]) ?? units.count - 1
                    found.append((index..<(close + 1), .string))
                    index = close + 1
                } else if isLetter(units[index]) {
                    var last = index
                    while last < units.count, isLetter(units[last]) || isDigit(units[last]) || units[last] == 45 || units[last] == 58 { last += 1 }
                    found.append((index..<last, isName ? .keyword : .name))
                    (index, isName) = (last, false)
                } else {
                    index += 1
                }
            }
        }
        return found
    }
}
