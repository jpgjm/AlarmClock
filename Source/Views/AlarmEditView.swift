//
//  AlarmEditView.swift
//  AlarmClock
//
//  Edits one alarm:
//    - time (wheel or dial)
//    - repeat kind (weekly or once on a date), weekdays or date
//    - label
//    - sound (default / one sound / random from a folder and imported sounds)
//    - snooze
//

import SwiftUI

struct AlarmEditView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AlarmAppState.self) private var appState

    let isNew: Bool
    @State private var draft: AlarmItem

    @State private var scheduleKind: ScheduleKind
    @State private var weekdays: Set<Int>
    @State private var oneShotDate: Date
    @State private var timeOfDay: Date
    @State private var showSoundPicker = false
    @State private var showRandomPicker = false
    @State private var showDeleteConfirm = false

    /// Time picker style, saved for the whole app. The wheel is the default.
    @AppStorage("TimePickerStyleOption") private var pickerStyleRaw: String = TimePickerStyleOption.wheel.rawValue

    private var timePickerStyle: TimePickerStyleOption {
        TimePickerStyleOption(rawValue: pickerStyleRaw) ?? .wheel
    }

    enum TimePickerStyleOption: String, CaseIterable, Identifiable {
        /// The standard iOS wheel.
        case wheel
        /// A Material-style clock dial (ClockDialPicker).
        case dial

        var id: String { rawValue }

        var label: String {
            switch self {
            case .wheel: return "Wheel"
            case .dial:  return "Dial"
            }
        }

        var systemImage: String {
            switch self {
            case .wheel: return "cylinder.split.1x2"
            case .dial:  return "clock"
            }
        }
    }

    private enum ScheduleKind: String, CaseIterable, Identifiable {
        case weekly = "Weekly"
        case oneShot = "Once"
        var id: String { rawValue }
    }

    init(item: AlarmItem, isNew: Bool) {
        self.isNew = isNew
        _draft = State(initialValue: item)

        switch item.schedule {
        case .weekly(let days):
            _scheduleKind = State(initialValue: .weekly)
            _weekdays = State(initialValue: days)
            _oneShotDate = State(initialValue: Date())
        case .oneShotAt(let date):
            _scheduleKind = State(initialValue: .oneShot)
            _weekdays = State(initialValue: [])
            _oneShotDate = State(initialValue: date)
        }

        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = item.hour
        comps.minute = item.minute
        _timeOfDay = State(initialValue: Calendar.current.date(from: comps) ?? Date())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Picker style", selection: $pickerStyleRaw) {
                        ForEach(TimePickerStyleOption.allCases) { style in
                            Label(style.label, systemImage: style.systemImage)
                                .tag(style.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)

                    switch timePickerStyle {
                    case .wheel:
                        DatePicker("Time", selection: $timeOfDay, displayedComponents: [.hourAndMinute])
                            .datePickerStyle(.wheel)
                            .labelsHidden()
                            .frame(maxWidth: .infinity)
                    case .dial:
                        ClockDialPicker(hour: hourBinding, minute: minuteBinding)
                    }
                }

                Section("Repeat") {
                    Picker("Repeat", selection: $scheduleKind) {
                        ForEach(ScheduleKind.allCases) { k in
                            Text(k.rawValue).tag(k)
                        }
                    }
                    .pickerStyle(.segmented)

                    if scheduleKind == .weekly {
                        weekdayChips
                    } else {
                        DatePicker("Date", selection: $oneShotDate, in: Date()..., displayedComponents: [.date])
                        Button("Day after tomorrow") {
                            oneShotDate = Calendar.current.date(byAdding: .day, value: 2, to: Date()) ?? Date()
                        }
                        .font(.footnote)
                    }
                }

                Section("Label") {
                    TextField("For example: Business trip", text: $draft.label)
                }

                Section("Sound") {
                    Picker("Sound", selection: $draft.soundSourceMode) {
                        Text("Default").tag(SoundSourceMode.defaultSound)
                        Text("One sound").tag(SoundSourceMode.fixed)
                        Text("Random").tag(SoundSourceMode.random)
                    }
                    .pickerStyle(.segmented)

                    switch draft.soundSourceMode {
                    case .defaultSound:
                        Text("Plays the system alarm sound.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                    case .fixed:
                        Button {
                            showSoundPicker = true
                        } label: {
                            HStack {
                                Image(systemName: "bell.badge")
                                Text(fixedSoundDisplayName)
                                    .lineLimit(1)
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                            }
                        }
                        Text("Plays one imported sound every time.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                    case .random:
                        Button {
                            showRandomPicker = true
                        } label: {
                            HStack {
                                Image(systemName: "shuffle")
                                Text(randomSummary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                            }
                        }
                        Text("Plays one sound drawn at random from a folder you pick and from imported sounds. Each time you open the app, the next sound is drawn again; recently played sounds are skipped.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Snooze") {
                    Toggle("Snooze", isOn: $draft.snoozeEnabled)
                    if draft.snoozeEnabled {
                        Stepper(value: $draft.snoozeMinutes, in: 1...30) {
                            Text("Ring again after \(draft.snoozeMinutes) min")
                        }
                    }
                    Text("Adds a Snooze button to the alarm. It rings again after the set minutes without opening the app or turning on the screen. A random alarm draws a new sound for each snooze.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if !isNew {
                    Section {
                        Button(role: .destructive) {
                            showDeleteConfirm = true
                        } label: {
                            HStack {
                                Spacer()
                                Label("Delete alarm", systemImage: "trash")
                                Spacer()
                            }
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "New alarm" : "Edit alarm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(scheduleKind == .weekly && weekdays.isEmpty)
                }
            }
            .sheet(isPresented: $showSoundPicker) {
                SoundPickerView(selection: $draft.customSoundName)
            }
            .sheet(isPresented: $showRandomPicker) {
                RandomSourcePickerView(
                    useFolder: $draft.randomSourceUseFolder,
                    folderBookmark: $draft.folderBookmark,
                    folderName: $draft.folderName,
                    libraryFileNames: $draft.randomSourceLibraryFileNames
                )
            }
            .confirmationDialog("Delete this alarm?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    appState.delete(draft.id)
                    dismiss()
                }
                Button("Cancel", role: .cancel) { }
            }
        }
    }

    // MARK: - Time bindings
    //
    // timeOfDay is the single source of truth. ClockDialPicker's hour and minute are derived
    // from it, so switching between wheel and dial keeps the selected time.

    private var hourBinding: Binding<Int> {
        Binding(
            get: { Calendar.current.component(.hour, from: timeOfDay) },
            set: { newHour in
                timeOfDay = Self.applying(hour: newHour, minute: nil, to: timeOfDay)
            }
        )
    }

    private var minuteBinding: Binding<Int> {
        Binding(
            get: { Calendar.current.component(.minute, from: timeOfDay) },
            set: { newMinute in
                timeOfDay = Self.applying(hour: nil, minute: newMinute, to: timeOfDay)
            }
        )
    }

    /// The same date with only the hour and / or minute changed.
    private static func applying(hour: Int?, minute: Int?, to date: Date) -> Date {
        let cal = Calendar.current
        var comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        if let hour { comps.hour = hour }
        if let minute { comps.minute = minute }
        return cal.date(from: comps) ?? date
    }

    /// Name shown for .fixed (the selected sound, or a prompt).
    private var fixedSoundDisplayName: String {
        guard let fname = draft.customSoundName, !fname.isEmpty else {
            return "Choose a sound"
        }
        return SoundLibraryService.shared.entry(byFileName: fname)?.displayName ?? fname
    }

    /// Summary shown for .random.
    private var randomSummary: String {
        let text = RandomSourceSummary.text(for: draft)
        return text.isEmpty ? "Choose what to draw from" : text
    }

    /// Weekday capsules ("Mon" … "Sun"). The grid wraps to a second row when seven do not fit.
    @ViewBuilder
    private var weekdayChips: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 56), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(1...7, id: \.self) { w in
                let selected = weekdays.contains(w)
                Text(AlarmItem.weekdayShortNames[w - 1])
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .background(selected ? Color.accentColor : Color(.tertiarySystemFill))
                    .foregroundStyle(selected ? .white : .primary)
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .onTapGesture {
                        if selected {
                            weekdays.remove(w)
                        } else {
                            weekdays.insert(w)
                        }
                    }
            }
        }
    }

    private func save() {
        let cal = Calendar.current
        let h = cal.component(.hour, from: timeOfDay)
        let m = cal.component(.minute, from: timeOfDay)
        draft.hour = h
        draft.minute = m

        switch scheduleKind {
        case .weekly:
            draft.schedule = .weekly(days: weekdays)
        case .oneShot:
            var comps = cal.dateComponents([.year, .month, .day], from: oneShotDate)
            comps.hour = h
            comps.minute = m
            draft.schedule = .oneShotAt(date: cal.date(from: comps) ?? oneShotDate)
        }
        draft.enabled = true

        appState.addOrUpdate(draft)
        dismiss()
    }
}
