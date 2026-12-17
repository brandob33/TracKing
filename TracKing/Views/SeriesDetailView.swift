import SwiftUI
import SwiftData

/// Shows the drills in a named series from the coach's library, e.g. "Warm Up Series A".
/// A line that names another routine, like "Dyn Flex A x10" in a combo warm-up, opens to show
/// that routine's drills.
struct SeriesDetailView: View {
    let name: String

    @Query private var matches: [RoutineSeries]
    @Query private var allRoutines: [RoutineSeries]

    init(name: String) {
        self.name = name
        _matches = Query(filter: #Predicate<RoutineSeries> { $0.name == name })
    }

    var body: some View {
        Group {
            if let series = matches.first {
                List { Group {
                    Section {
                        ForEach(Array(series.drills.enumerated()), id: \.offset) { index, drill in
                            if let reference = RoutineReference.resolve(drill, in: allRoutines, excluding: series) {
                                ReferencedRoutineRow(number: index + 1, reference: reference)
                            } else {
                                DrillRow(number: index + 1, text: drill)
                            }
                        }
                    } header: {
                        Label("Drills", systemImage: series.kind.systemImage)
                    } footer: {
                        if series.drills.contains(where: { RoutineReference.resolve($0, in: allRoutines, excluding: series) != nil }) {
                            Text("Tap a routine to see its drills.")
                        }
                    }

                    if !series.notes.isEmpty {
                        Section("Coach's Notes") {
                            Text(series.notes)
                        }
                    }
                }
                .listRowBackground(Theme.card)
                }
                .themedList()
            } else {
                ContentUnavailableView(
                    "Series Not Found",
                    systemImage: "list.bullet.rectangle",
                    description: Text("Your coach hasn't added the drills for \(name) yet.")
                )
            }
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct DrillRow: View {
    let number: Int
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.tint)
                .monospacedDigit()
            Text(text)
        }
    }
}

/// A line that names another routine: its name and amount, opening to that routine's drills.
private struct ReferencedRoutineRow: View {
    let number: Int
    let reference: RoutineReference

    var body: some View {
        DisclosureGroup {
            ForEach(Array(reference.routine.drills.enumerated()), id: \.offset) { index, drill in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(index + 1).")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Text(drill)
                        .font(.subheadline)
                }
            }
            if !reference.routine.notes.isEmpty {
                Text(reference.routine.notes)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("\(number)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tint)
                    .monospacedDigit()
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(reference.routine.name)
                            .fontWeight(.semibold)
                        if !reference.amount.isEmpty {
                            Text(reference.amount)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(reference.routine.drills.count == 1 ? "1 drill" : "\(reference.routine.drills.count) drills")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityHint("Shows the drills in \(reference.routine.name)")
    }
}

#Preview {
    let container = SampleData.previewContainer
    let context = container.mainContext
    context.insert(RoutineSeries(name: "Jog Mob A", kind: .mobility, drills: ["10 Prisoner Squat", "Buildup 50m", "Skip Arm Circles 50m", "Weave Run 50m"]))
    context.insert(RoutineSeries(name: "Dyn Flex A", kind: .mobility, drills: ["Plows", "Iron Cross", "Scorpions", "Fire Hydrants"]))
    context.insert(RoutineSeries(name: "Fence Drill B", kind: .drills, drills: ["Side Leg Lifts (Out)", "Side Leg Lifts (In)", "Leg Lift Back"]))
    context.insert(RoutineSeries(name: "WU Combo Series A", kind: .warmUp, drills: ["Jog Mob A", "Dyn Flex A x10", "Fence Drill B x10", "Spr Drill A"]))
    return NavigationStack {
        SeriesDetailView(name: "WU Combo Series A")
    }
    .modelContainer(container)
}
