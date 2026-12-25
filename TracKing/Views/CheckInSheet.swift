import SwiftUI
import SwiftData

/// The end-of-workout check-in: how the athlete feels, how sore they are, and an optional note
/// to the coach. Pops up once when they log their last rep, and opens from the session's
/// toolbar any time after, e.g. on a lifting day with nothing to time.
struct CheckInSheet: View {
    let workout: Workout
    let athleteID: String

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var checkIns: [WorkoutCheckIn]

    @State private var feel: Int?
    @State private var soreness: Int?
    @State private var note = ""

    private var existing: WorkoutCheckIn? {
        checkIns.first { $0.workoutID == workout.syncID && $0.athleteID == athleteID }
    }

    var body: some View {
        if workout.isGone {
            RemovedView()
        } else {
            liveBody
        }
    }

    @ViewBuilder
    private var liveBody: some View {
        NavigationStack {
            Form { Group {
                Section {
                    ScorePicker(value: $feel, low: "Awful", high: "Great")
                } header: {
                    Text("How do you feel?")
                }

                Section {
                    ScorePicker(value: $soreness, low: "Not sore", high: "Very sore")
                } header: {
                    Text("How sore are you?")
                }

                Section {
                    TextField("Optional", text: $note, axis: .vertical)
                        .lineLimit(2...6)
                } header: {
                    Text("Note to Coach")
                } footer: {
                    Text("Your coach sees your scores and note with your times.")
                }
            }
            .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle(workout.title.isEmpty ? "Check In" : workout.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(existing == nil ? "Skip" : "Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save()
                        dismiss()
                    }
                    .disabled(feel == nil || soreness == nil)
                }
            }
            .onAppear {
                if let existing {
                    feel = existing.feel
                    soreness = existing.soreness
                    note = existing.note
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard let feel, let soreness else { return }
        let trimmed = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(900))
        if let existing {
            existing.feel = feel
            existing.soreness = soreness
            existing.note = trimmed
            existing.updatedAt = .now
        } else {
            modelContext.insert(WorkoutCheckIn(
                workoutID: workout.syncID,
                day: workout.date,
                athleteID: athleteID,
                feel: feel,
                soreness: soreness,
                note: trimmed
            ))
        }
        try? modelContext.save()
    }
}

/// A row of 1–10 buttons with words for each end.
private struct ScorePicker: View {
    @Binding var value: Int?
    let low: String
    let high: String

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(WorkoutCheckIn.scores, id: \.self) { score in
                    let isSelected = value == score
                    Button {
                        value = score
                    } label: {
                        Text("\(score)")
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                            .background(isSelected ? Theme.blue : Theme.quietFill, in: .rect(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(score)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            HStack {
                Text(low)
                Spacer()
                Text(high)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

/// A check-in's scores and note, for History and the coach's results.
struct CheckInSummary: View {
    let checkIn: WorkoutCheckIn

    var body: some View {
        if !checkIn.isGone { liveBody }
    }

    @ViewBuilder
    private var liveBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 16) {
                Label("Feel \(checkIn.feel)/10", systemImage: "face.smiling")
                Label("Soreness \(checkIn.soreness)/10", systemImage: "bandage")
            }
            .font(.subheadline.weight(.semibold))
            .monospacedDigit()
            if !checkIn.note.isEmpty {
                Text(checkIn.note)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
