import SwiftUI

/// After a document is read: the AI's questions about items it couldn't place, and routine
/// names it didn't recognize. Continue applies the answers and opens the plan in the editor.
struct ImportQuestionsView: View {
    @Binding var review: ImportReview
    let routineNames: [String]
    let onContinue: () -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            Form { Group {
                if !review.questions.isEmpty {
                    Section {
                        ForEach($review.questions) { $question in
                            QuestionRow(question: $question)
                        }
                    } header: {
                        Text("Where Should These Go?")
                    } footer: {
                        Text("These didn't clearly fit the warm-up, workout, or cool-down. Turn on Remember and the AI will place them this way next time.")
                    }
                }

                if !review.unknownRoutines.isEmpty {
                    Section {
                        ForEach($review.unknownRoutines) { $routine in
                            VStack(alignment: .leading, spacing: 8) {
                                Picker(selection: $routine.linkTo) {
                                    Text("Keep as Written").tag(String?.none)
                                    ForEach(routineNames, id: \.self) { name in
                                        Text(name).tag(Optional(name))
                                    }
                                } label: {
                                    Text(routine.name).fontWeight(.semibold)
                                }
                                if routine.linkTo != nil {
                                    Toggle("Remember \(routine.name) means this", isOn: $routine.remember)
                                        .font(.subheadline)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    } header: {
                        Text("Routines Not in Your Library")
                    } footer: {
                        Text(routineNames.isEmpty
                            ? "Import your warm-up booklet from the Library, and plans can link to its warm-ups."
                            : "Link each to a saved routine, so athletes see its drills.")
                    }
                }
            }
            .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle("A Few Questions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel, action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Continue", action: onContinue)
                }
            }
        }
    }
}

private struct QuestionRow: View {
    @Binding var question: ImportReview.Question

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !question.dayName.isEmpty {
                Text(question.dayName).capsLabel()
            }
            Text(question.item)
                .font(.body.weight(.medium))
            Picker("Put It In", selection: $question.choice) {
                ForEach(ImportReview.Choice.allCases) { choice in
                    Text(choice == .newSection ? "New Section: \(question.suggestedTitle)" : choice.title).tag(choice)
                }
            }
            Toggle("Remember for Next Time", isOn: $question.remember)
                .font(.subheadline)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Reading guide

/// The coach's notes on how their sheets work, read by the AI before every import.
struct ImportGuideEditor: View {
    let guide: ImportGuide
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        Form { Group {
            // Editing waits for the saved guide, so Save can't replace it with what's typed here.
            if !guide.isLoaded {
                Section {
                    ProgressView("Loading your reading guide…")
                }
            } else if guide.loadFailed {
                Section {
                    Text("Couldn't load your team's reading guide. Check your connection.")
                    Button("Try Again", systemImage: "arrow.clockwise") {
                        Task {
                            await guide.load()
                            text = guide.text
                        }
                    }
                }
            } else {
            Section {
                TextField(ImportGuide.example, text: $text, axis: .vertical)
                    .lineLimit(8...)
            } footer: {
                Text("Write it like you'd explain your sheet to a new assistant: how it's laid out, your shorthand, and where things go. The AI reads this before every document. Answers you mark Remember are added here.")
            }
            }
            if let errorMessage {
                Section {
                    Text(errorMessage).foregroundStyle(.red)
                }
            }
        }
        .listRowBackground(Theme.card)
        }
        .themedList()
        .navigationTitle("Reading Guide")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    isSaving = true
                    Task {
                        do {
                            try await guide.save(text)
                            dismiss()
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                        isSaving = false
                    }
                }
                .disabled(isSaving || !guide.isLoaded || guide.loadFailed || text == guide.text)
            }
        }
        .onAppear { text = guide.text }
        .onChange(of: guide.isLoaded) { _, isLoaded in
            if isLoaded { text = guide.text }
        }
    }
}

#Preview("Questions") {
    @Previewable @State var review: ImportReview = {
        var review = ImportReview()
        review.questions = [
            .init(dayIndex: 1, dayName: "Tuesday", item: "Hurdle walkovers x 3 each leg", suggestedTitle: "Hurdle Mobility", suggestedKind: .mobility),
            .init(dayIndex: 3, dayName: "Thursday", item: "Film review 3:15", suggestedTitle: "Film Review", suggestedKind: .lifestyle),
        ]
        review.unknownRoutines = [.init(name: "WU-B", linkTo: "Warm Up Series B")]
        return review
    }()
    ImportQuestionsView(review: $review, routineNames: ["Warm Up Series A", "Warm Up Series B", "CD Series C"], onContinue: {}, onCancel: {})
}
