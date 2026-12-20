import SwiftUI

struct ContentView: View {
    @Environment(AlarmStore.self) private var store
    @State private var editorAlarm: Alarm?
    @State private var isCreating = false

    var body: some View {
        ZStack {
            Theme.backgroundGradient.ignoresSafeArea()

            VStack(spacing: 0) {
                ClockHeaderView()
                    .padding(.top, 12)
                    .padding(.horizontal, 24)

                if store.authorizationStatus == .denied {
                    permissionBanner
                        .padding(.horizontal, 20)
                        .padding(.top, 16)
                }

                alarmList
                    .padding(.top, 20)
            }

            if store.ringingAlarm == nil {
                VStack {
                    Spacer()
                    addButton
                        .padding(.bottom, 28)
                }
            }

            if let ringing = store.ringingAlarm {
                RingingView(alarm: ringing)
                    .transition(.opacity)
                    .zIndex(2)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: store.ringingAlarm?.id)
        .sheet(isPresented: $isCreating) {
            AlarmEditorView(alarm: defaultNewAlarm()) { alarm in
                store.add(alarm)
            }
        }
        .sheet(item: $editorAlarm) { alarm in
            AlarmEditorView(alarm: alarm) { updated in
                store.update(updated)
            }
        }
    }

    private var alarmList: some View {
        Group {
            if store.alarms.isEmpty {
                emptyState
            } else {
                List {
                    ForEach(store.alarms.sorted(by: sortAlarms)) { alarm in
                        AlarmRowView(alarm: alarm) {
                            editorAlarm = alarm
                        }
                        .listRowInsets(EdgeInsets(top: 6, leading: 20, bottom: 6, trailing: 20))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                store.delete(alarm)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .padding(.bottom, 88)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "moon.stars.fill")
                .font(.system(size: 42))
                .foregroundStyle(Theme.accent)
            Text("还没有闹钟")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
            Text("点下方按钮，设一个明早的提醒。")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("还没有闹钟")
    }

    private var addButton: some View {
        Button {
            isCreating = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.headline.weight(.bold))
                Text("添加闹钟")
                    .font(.headline)
            }
            .foregroundStyle(Color.black.opacity(0.86))
            .padding(.horizontal, 26)
            .padding(.vertical, 16)
            .background(Theme.accent, in: Capsule())
            .shadow(color: Theme.accent.opacity(0.35), radius: 18, y: 8)
        }
        .accessibilityLabel("添加闹钟")
    }

    private var permissionBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "bell.slash.fill")
            Text("通知已关闭，闹钟仍可在应用内响起。")
                .font(.footnote)
            Spacer()
        }
        .foregroundStyle(Theme.textPrimary)
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func defaultNewAlarm() -> Alarm {
        let next = Calendar.current.date(byAdding: .minute, value: 1, to: Date()) ?? Date()
        return Alarm(
            hour: Calendar.current.component(.hour, from: next),
            minute: Calendar.current.component(.minute, from: next),
            label: "起床"
        )
    }

    private func sortAlarms(_ lhs: Alarm, _ rhs: Alarm) -> Bool {
        if lhs.hour != rhs.hour { return lhs.hour < rhs.hour }
        return lhs.minute < rhs.minute
    }
}
