import MemoKit
import SwiftUI

/// The time of an edit today, and the date of an earlier one, where the user is.
struct MemoTime: View {
    let moment: String
    /// Shows the date and the time, whatever the day.
    var isWhole = false

    var body: some View {
        Text(verbatim: isWhole ? Moment.whole(moment) : Moment.brief(moment, today: Day.today))
            .text(.xxs, .regular, .mono)
            .monospacedDigit()
            .foregroundStyle(.mutedInk)
            .fixedSize()
            .help(Moment.whole(moment))
    }
}

/// How far the checklists of a memo are, and how many files it has.
struct DigestCounts: View {
    let digest: PageDigest
    var hasFiles = true

    var body: some View {
        HStack(spacing: 8) {
            if digest.taskCount > 0 { count(.listChecks, "\(digest.doneCount)/\(digest.taskCount)") }
            if hasFiles, digest.fileCount > 0 { count(.paperclip, "\(digest.fileCount)") }
        }
    }

    private func count(_ icon: IconName, _ text: String) -> some View {
        HStack(spacing: 4) {
            Icon(icon, size: 12)
            Text(verbatim: text).text(.xxs, .regular, .mono).monospacedDigit()
        }
        .foregroundStyle(.mutedInk)
        .fixedSize()
    }
}
