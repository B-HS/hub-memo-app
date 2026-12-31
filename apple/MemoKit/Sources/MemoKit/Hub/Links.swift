import Foundation

extension HubClient {
    /// What a page on the web says about itself, as a bookmark in a text has it. Without a connection it has only the address.
    public func readBookmark(_ address: String) async -> JSON {
        let found: JSON = (try? await send(.get, "/api/memo/link-preview", query: ["url": address])) ?? .null
        return ["url": .string(address), "title": found["title"], "description": found["description"]]
    }
}

/// An article that the user has bookmarked in trend.
public struct TrendArticle: Decodable, Sendable, Identifiable {
    public var id: Int
    public var title: String
    public var sourceValue: String?
    public var publishedAt: String?

    public var shownTitle: String { HTMLEntities.decode(title) }

    /// The name of the publisher.
    public var source: String {
        guard let sourceValue else { return "" }
        if sourceValue.hasPrefix("qiita:") || sourceValue.contains("qiita.com") { return "Qiita" }
        if sourceValue.hasPrefix("zenn:") || sourceValue.contains("zenn.dev") { return "Zenn" }
        var host = URL(string: sourceValue)?.host() ?? sourceValue
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return Self.publishers[host] ?? host
    }

    private static let publishers = [
        "rss.itmedia.co.jp": "ITmedia", "itmedia.co.jp": "ITmedia", "news.hada.io": "GeekNews", "aitimes.com": "AI타임스", "yozm.wishket.com": "요즘IT",
        "d2.naver.com": "Naver D2", "tech.kakao.com": "KakaoTech", "openai.com": "OpenAI", "raw.githubusercontent.com": "Anthropic",
        "huggingface.co": "HuggingFace", "deepmind.google": "DeepMind", "research.google": "Google Research", "simonwillison.net": "Simon Willison",
        "magazine.sebastianraschka.com": "Ahead of AI", "marktechpost.com": "MarkTechPost", "publickey1.jp": "Publickey", "b.hatena.ne.jp": "はてブ",
        "hyun-hub": "HYUN-HUB", "discuss.pytorch.kr": "PyTorch KR", "hugging-face-krew.github.io": "Hugging Face KREW",
        "itworld.co.kr": "ITWorld Korea", "blogs.nvidia.co.kr": "NVIDIA", "aws.amazon.com": "AWS", "tech-blog.abeja.asia": "ABEJA",
        "sakana.ai": "Sakana AI", "tech.algomatic.jp": "Algomatic", "ai.watch.impress.co.jp": "AI Watch", "developers.freee.co.jp": "freee",
        "techblog.lycorp.co.jp": "LINEヤフー", "engineers.ntt.com": "NTT docomo Business", "tech.layerx.co.jp": "LayerX", "techblog.zozo.com": "ZOZO",
        "hnrss.org": "Hacker News", "latent.space": "Latent Space", "thezvi.substack.com": "Zvi Mowshowitz", "langchain.com": "LangChain",
        "vllm.ai": "vLLM", "interconnects.ai": "Interconnects", "the-decoder.com": "The Decoder", "techcrunch.com": "TechCrunch",
        "arstechnica.com": "Ars Technica", "technologyreview.com": "MIT Technology Review", "blog.cloudflare.com": "Cloudflare",
        "github.blog": "GitHub", "metr.org": "METR", "bair.berkeley.edu": "BAIR", "mistral.ai": "Mistral AI", "pytorch.org": "PyTorch",
        "blog.google": "Google",
    ]
}

public struct TrendPage: Decodable, Sendable {
    public var articles: [TrendArticle]
    public var nextCursor: String?
}

extension HubClient {
    private struct Whole: Decodable, Sendable {
        var url: String
        var title: String
        var content: String?
    }

    public func readTrendBookmarks(after cursor: String?) async throws -> TrendPage {
        try await send(.get, "/api/trender/bookmarks", query: ["limit": "50", "cursor": cursor])
    }

    /// The article as a bookmark in a text has it, with the beginning of what it says.
    public func quoteArticle(_ id: Int) async throws -> JSON {
        let article: Whole = try await send(.get, "/api/trender/articles/\(id)")
        guard let url = URL(string: article.url), ["http", "https"].contains(url.scheme?.lowercased()), url.host()?.isEmpty == false else {
            throw HubError(code: "INVALID_RESPONSE", status: 0)
        }
        return ["url": .string(article.url), "title": .string(HTMLEntities.decode(article.title)), "description": .optional(article.content.flatMap(ArticleSummary.make))]
    }
}

extension HubClient {
    /// Puts blocks at the end of another memo. They keep their names, and with them what points to them.
    public func moveBlocks(_ names: [String], of pageId: String, to targetId: String) async throws {
        try await perform(
            .post, Self.pagePath(pageId, "blocks/move"),
            body: ["blockIds": .array(names.map(JSON.string)), "pageId": .string(targetId), "position": "end"])
    }
}
