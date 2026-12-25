import AppKit
import Combine
import KeyboardShortcuts
import LaunchAtLogin
import SwiftUI

struct SettingsView: View {
    @ObservedObject var prefs = Preferences.shared
    @ObservedObject var keys = APIKeyStore.shared
    @ObservedObject var store: CommandStore
    @State private var newKey = ""
    @State private var keySaveFailed = false
    @State private var editing: PromptCommand?
    @State private var isTrusted = Selection.isTrusted

    private let trustPoll = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section("Gemini") {
                if keys.hasKey {
                    LabeledContent("API Key") {
                        HStack {
                            Label("Saved in Keychain", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            Button("Remove") { keys.remove() }
                        }
                    }
                } else {
                    LabeledContent("API Key") {
                        HStack {
                            SecureField("", text: $newKey, prompt: Text("Paste your key"))
                                .textFieldStyle(.roundedBorder)
                                .labelsHidden()
                                .onSubmit(saveKey)
                            Button("Save", action: saveKey)
                                .disabled(newKey.isBlank)
                        }
                    }
                    if keySaveFailed {
                        Text("The keychain didn’t take the key. Unlock it and try again.")
                            .font(.callout)
                            .foregroundStyle(.red)
                    }
                    Link("Get a key from Google AI Studio", destination: URL(string: "https://aistudio.google.com/apikey")!)
                        .font(.callout)
                }
                TextField("Model", text: $prefs.model, prompt: Text(Preferences.defaultModel))
            }

            Section("Commands") {
                Toggle(isOn: $prefs.asksOnChord) {
                    HStack {
                        Text("Ask")
                        Spacer()
                        Text(ModifierChord.label).foregroundStyle(.secondary)
                    }
                }
                ForEach(store.commands) { command in
                    HStack {
                        Text(command.name.isEmpty ? "Untitled" : command.name)
                        Spacer()
                        KeyboardShortcuts.Recorder(for: command.shortcutName)
                        Button("Edit…") { editing = command }
                    }
                }
                HStack {
                    Spacer()
                    Button("Add Command") { editing = CommandStore.draft() }
                }
            }

            if !isTrusted {
                Section("Permission") {
                    LabeledContent("Accessibility") {
                        Button("Allow…") {
                            Selection.requestTrust()
                            Selection.openAccessibilitySettings()
                        }
                    }
                }
            }

            Section("Appearance") {
                Picker("Theme", selection: $prefs.theme) {
                    ForEach(ThemeMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("Opacity") {
                    HStack {
                        Image(systemName: "circle.dotted").foregroundStyle(.secondary)
                        Slider(value: $prefs.opacity, in: 0...1)
                        Image(systemName: "circle.fill").foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Text Size") {
                    HStack {
                        Slider(value: $prefs.textSize, in: Preferences.textSizeRange, step: 1)
                        Text("\(Int(prefs.textSize)) pt")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
            }

            Section {
                LaunchAtLogin.Toggle("Launch at login")
            }
        }
        .formStyle(.grouped)
        .frame(width: 500)
        // As tall as its content, up to what a display shows; past that the form scrolls.
        .frame(maxHeight: max(420, (NSScreen.main?.visibleFrame.height ?? 800) - 80))
        .fixedSize()
        .onReceive(trustPoll) { _ in isTrusted = Selection.isTrusted }
        .sheet(item: $editing) { command in
            CommandEditor(command: command, isNew: store.command(id: command.id) == nil, defaultModel: prefs.effectiveModel) { edited in
                store.save(edited)
            } onDelete: {
                KeyboardShortcuts.reset(command.shortcutName)
                store.remove(id: command.id)
            }
        }
    }

    private func saveKey() {
        keySaveFailed = !keys.set(newKey)
        if !keySaveFailed { newKey = "" }
    }
}

/// Name, prompt and model of one command.
private struct CommandEditor: View {
    @State var command: PromptCommand
    var isNew: Bool
    var defaultModel: String
    var onSave: (PromptCommand) -> Void
    var onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Name", text: $command.name)
                .textFieldStyle(.roundedBorder)
            VStack(alignment: .leading, spacing: 4) {
                Text("Prompt")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                TextEditor(text: $command.prompt)
                    .font(.system(size: 12.5))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .frame(height: 200)
            }
            TextField("Model", text: $command.model, prompt: Text(defaultModel))
                .textFieldStyle(.roundedBorder)
            HStack {
                if !isNew {
                    Button("Delete", role: .destructive) { confirmingDelete = true }
                        .confirmationDialog("Delete “\(command.name)”?", isPresented: $confirmingDelete) {
                            Button("Delete", role: .destructive) {
                                onDelete()
                                dismiss()
                            }
                        }
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    onSave(command)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(command.name.isBlank || command.prompt.isBlank)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}
