import MemoKit
import SwiftUI

/// Finds one of the articles that the user has bookmarked in trend, and hands over what a text needs to quote it.
struct ArticlePicker: View {
    let onPick: (JSON) -> Void
    @State private var articles: [TrendArticle] = []
    @State private var cursor: String?
    @State private var isLoading = false
    @State private var hasLoaded = false
    @State private var hasFailed = false
    @State private var isPicking = false
    @State private var text = ""
    @Environment(MemoSession.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        let found = found
        DialogFrame(words("articlePicker.title"), description: words("articlePicker.description")) {
            PickerSearch(label: words("articlePicker.search"), text: $text)
            ThinScroll {
                LazyVStack(spacing: 0) {
                    ForEach(found) { article in
                        PickedRow(title: article.shownTitle, detail: detail(of: article), icon: .bookmark) { pick(article) }.disabled(isPicking)
                        Hairline()
                    }
                    if hasFailed {
                        EmptyBox(words(articles.isEmpty ? "articlePicker.loadFailed" : "articlePicker.moreFailed"), description: words("articlePicker.loadHint")) {
                            BoxButton(words("articlePicker.retry"), icon: .rotateCw, look: .outline, size: .sm) { Task { await load() } }
                        }
                    } else if !hasLoaded || cursor != nil {
                        RowSkeleton(count: articles.isEmpty ? 4 : 1).task(id: articles.count) { await load() }
                    } else if found.isEmpty {
                        Text(verbatim: words(articles.isEmpty ? "articlePicker.empty" : "articlePicker.none")).text(.xs, lineHeight: 18).foregroundStyle(.mutedInk)
                            .multilineTextAlignment(.center).padding(.horizontal, 16).padding(.vertical, 24)
                    } else {
                        Text(verbatim: words("articlePicker.end")).text(.xxs).foregroundStyle(.mutedInk).padding(.vertical, 12)
                    }
                }
            }
            .frame(height: 320)
        }
    }

    private var found: [TrendArticle] {
        let words = text.trimmingCharacters(in: .whitespaces).lowercased()
        return words.isEmpty ? articles : articles.filter { "\($0.shownTitle) \($0.source)".lowercased().contains(words) }
    }

    private func detail(of article: TrendArticle) -> String {
        [article.source, article.publishedAt.flatMap(Moment.read)?.formatted(.dateTime.year().month().day().locale(words.language.locale)) ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func load() async {
        guard !isLoading, !hasLoaded || cursor != nil else { return }
        (isLoading, hasFailed) = (true, false)
        defer { isLoading = false }
        do {
            let page = try await session.hub.readTrendBookmarks(after: cursor)
            articles += page.articles
            cursor = page.nextCursor
            hasLoaded = true
        } catch is CancellationError {
        } catch {
            hasFailed = true
        }
    }

    private func pick(_ article: TrendArticle) {
        isPicking = true
        Task {
            defer { isPicking = false }
            do {
                let quote = try await session.hub.quoteArticle(article.id)
                dismiss()
                onPick(quote)
            } catch {
                toasts.show(Toast(text: words("articlePicker.failed"), kind: .error))
            }
        }
    }
}
