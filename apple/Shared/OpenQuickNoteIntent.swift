import AppIntents

/// Opens the app where the user writes a quick note. The control of the widgets knows it as well, and the system runs it in the app.
nonisolated struct OpenQuickNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "빠른 메모 쓰기"
    static let description = IntentDescription("메모 앱을 열고 바로 적습니다.")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        #if !EXTENSION
            AppLink.open(.quickNote)
        #endif
        return .result()
    }
}
