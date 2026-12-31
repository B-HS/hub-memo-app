import MemoKit
import SwiftUI

/// What the user still has to do in all databases, in the place of the list. It is worked out from what this device has.
struct TasksPane: View {
    let selectedId: String?
    @DatabaseTools private var tools
    @Texts private var texts
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    var body: some View {
        let tasks = store.pages.tasks(in: store.sources, userId: store.userId)
        MemoPane(title: words("tasks")) {
            if width == .phone { BarIconButton(words("backToFolders"), .chevronLeft, line: .trailing) { navigator.goUp(to: .home) } }
        } trail: {
        } end: {
        } status: {
            PaneStatus(text: words("countItem", ["count": .count(tasks.count)]))
        } actions: {
        } content: {
            if store.status == .loading {
                RowSkeleton().frame(maxHeight: .infinity, alignment: .top)
            } else if tasks.isEmpty {
                EmptyBox(words("tasksEmptyTitle"), description: words("tasksEmptyDescription"), icon: .listTodo).frame(maxHeight: .infinity, alignment: .top)
            } else {
                ThinScroll {
                    LazyVStack(spacing: 0) {
                        ForEach(tasks.grouped(today: Day.today), id: \.period) { period, found in
                            SectionBar(words("taskPeriod.\(period.rawValue)"), count: found.count)
                            ForEach(found) { row($0, in: period) }
                        }
                    }
                }
            }
        }
    }

    private func row(_ task: MemoTask, in period: TaskPeriod) -> some View {
        let name = words.name(of: task.page)
        let isSelected = task.id == selectedId
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Checkbox(label: words("taskFinish", ["name": .text(name)]), isOn: false) { _ in finish(task) }.frame(width: 44).disabled(task.status.doneValue == nil)
                Button { navigator.open(.page(PagePlace(pageId: task.id, view: .tasks))) } label: {
                    Hovering { isHovered in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: name).text(.xs, .medium).foregroundStyle(task.page.title.isEmpty ? Tone.mutedInk : .ink).lineLimit(1)
                                Text(verbatim: texts.name(of: task.source)).text(.xxs).foregroundStyle(.mutedInk).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            if let day = task.day {
                                Text(verbatim: words.shortDay(day)).text(.xxs).monospacedDigit().foregroundStyle(period == .overdue ? Tone.destructive : .mutedInk).fixedSize()
                            }
                        }
                        .padding(.trailing, 14)
                        .frame(maxHeight: .infinity)
                        .background(isHovered && !isSelected ? Tone.muted.faded(0.4) : .clear)
                        .contentShape(.rect)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            .frame(height: BarHeight.row - 1)
            .background(isSelected ? Tone.ink.faded(0.08) : .card)
            Hairline()
        }
    }

    private func finish(_ task: MemoTask) {
        let former = task.page.value(of: task.status)
        tools.changeCell(task.page, task.status, task.status.doneValue)
        tools.toasts.offer(words("taskDone", ["name": .text(words.name(of: task.page))]), words("undo")) { tools.changeCell(store.pages[task.id] ?? task.page, task.status, former) }
    }
}

extension Words {
    /// A day as its month and its number.
    func shortDay(_ day: String) -> String {
        Day.noon(day).formatted(.dateTime.month(.abbreviated).day().locale(language.locale))
    }
}
