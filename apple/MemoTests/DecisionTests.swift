#if os(iOS)
    import MemoKit
    import SwiftUI
    import Testing

    @testable import Memo

    /// Answers the questions that the system asks for the app.
    @MainActor @Suite(.serialized) final class DecisionTests {
        private let window: UIWindow
        private let asked = Asked()

        @Observable final class Asked {
            var isAsking = true
            var isBusy = false
            var answers: [String] = []
        }

        /// A dialog reads by itself what it waits for.
        private struct Question: View {
            let asked: Asked

            var body: some View {
                ConfirmDialog(title: "완전히 지우기", description: "되돌릴 수 없습니다.", confirmLabel: "지우기", isBusy: asked.isBusy) { asked.answers.append("지우기") }
            }
        }

        private struct Screen: View {
            let asked: Asked

            var body: some View {
                @Bindable var asked = asked
                FloatingHost {
                    Color.clear.dialog(isPresented: $asked.isAsking) { Question(asked: asked) }
                }
                .environment(\.words, Words(.ko))
            }
        }

        init() throws {
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            window = UIWindow(windowScene: scene)
            window.rootViewController = UIHostingController(rootView: Screen(asked: asked))
        }

        private func findAlert(within tries: Int = 200) async throws -> UIAlertController? {
            for _ in 0..<tries {
                if let alert = window.rootViewController?.presentedViewController as? UIAlertController, !alert.isBeingPresented, !alert.isBeingDismissed { return alert }
                try await Task.sleep(for: .milliseconds(10))
            }
            return nil
        }

        /// Does what a press on a button of the alert does.
        private func press(_ title: String, in alert: UIAlertController) async throws {
            let action = try #require(alert.actions.first { $0.title == title })
            let handler = try #require(action.value(forKey: "handler"))
            unsafeBitCast(handler as AnyObject, to: (@convention(block) (UIAlertAction) -> Void).self)(action)
            await withCheckedContinuation { done in alert.dismiss(animated: false) { done.resume() } }
            try await Task.sleep(for: .milliseconds(200))
        }

        @Test func theAnswerRunsOnceAndTheQuestionIsGone() async throws {
            window.isHidden = false
            let alert = try #require(try await findAlert())
            #expect(alert.title == "완전히 지우기")
            #expect(alert.message == "되돌릴 수 없습니다.")
            #expect(alert.actions.map(\.title) == ["지우기", "취소"])
            #expect(alert.actions.map(\.style) == [.destructive, .cancel])
            try await press("지우기", in: alert)
            #expect(asked.answers == ["지우기"])
            #expect(!asked.isAsking)
            #expect(window.rootViewController?.presentedViewController == nil)
        }

        @Test func nothingHappensWithoutAnAnswer() async throws {
            window.isHidden = false
            try await press("취소", in: try #require(try await findAlert()))
            #expect(asked.answers.isEmpty)
            #expect(!asked.isAsking)
        }

        @Test func itIsAskedOnlyWhenEverythingIsKnown() async throws {
            asked.isBusy = true
            window.isHidden = false
            #expect(try await findAlert(within: 50) == nil)
            asked.isBusy = false
            try await press("지우기", in: try #require(try await findAlert()))
            #expect(asked.answers == ["지우기"])
        }
    }
#endif
