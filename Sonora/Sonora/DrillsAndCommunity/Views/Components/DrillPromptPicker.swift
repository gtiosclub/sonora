//
//  DrillPromptPicker.swift
//  Sonora
//
//  Sheet for choosing what a focus drill is about: the session's own prompt, a
//  suggested one for the mode, or the user's own.
//

import SwiftUI

struct DrillPromptPicker: View {
    let mode: Session.Mode
    /// The prompt of the session the drill came from, offered first. nil = none saved.
    let sessionPrompt: String?
    /// The prompt currently chosen, shown with a checkmark.
    let selection: String?
    let onPick: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var custom = ""
    @FocusState private var customFocused: Bool

    private var suggestions: [String] {
        mode.focusDrillPrompts.filter { $0 != sessionPrompt }
    }

    var body: some View {
        NavigationStack {
            List {
                if let sessionPrompt {
                    Section("From your \(mode.title.lowercased())") {
                        row(sessionPrompt)
                    }
                }

                Section("Write your own") {
                    HStack {
                        TextField(placeholder, text: $custom, axis: .vertical)
                            .lineLimit(1...3)
                            .focused($customFocused)
                            .submitLabel(.done)
                            .onSubmit(useCustom)
                        Button("Use", action: useCustom)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(HomeColor.purple)
                            .disabled(trimmedCustom.isEmpty)
                    }
                }

                Section("Suggested") {
                    ForEach(suggestions, id: \.self) { row($0) }
                }
            }
            .navigationTitle("Choose a prompt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .tint(HomeColor.purple)
        }
        .presentationDetents([.medium, .large])
    }

    private var placeholder: String {
        switch mode {
        case .interview: "Type an interview question"
        case .debate: "Type a debate topic"
        case .speech: "Type a presentation topic"
        }
    }

    private var trimmedCustom: String {
        custom.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func useCustom() {
        guard !trimmedCustom.isEmpty else { return }
        pick(trimmedCustom)
    }

    private func pick(_ prompt: String) {
        onPick(prompt)
        dismiss()
    }

    private func row(_ prompt: String) -> some View {
        Button {
            pick(prompt)
        } label: {
            HStack(alignment: .firstTextBaseline) {
                Text(prompt)
                    .foregroundStyle(HomeColor.text)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if prompt == selection {
                    Image(systemName: "checkmark")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(HomeColor.purple)
                }
            }
        }
        .accessibilityAddTraits(prompt == selection ? .isSelected : [])
    }
}

#Preview {
    DrillPromptPicker(mode: .interview, sessionPrompt: "Tell me about a time you led a team.",
                      selection: "Tell me about a time you led a team.") { _ in }
}
