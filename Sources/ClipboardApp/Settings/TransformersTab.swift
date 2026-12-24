import ClipboardCore
import SwiftUI

struct TransformersTab: View {
    @ObservedObject var model: AppModel
    @State private var selected: UUID?

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                List(selection: $selected) {
                    ForEach($model.config.transformers) { $item in
                        Toggle(item.label.isEmpty ? "Untitled" : item.label, isOn: $item.enabled).tag(item.id)
                    }
                    .onMove { model.config.transformers.move(fromOffsets: $0, toOffset: $1) }
                }
                Divider()
                HStack {
                    Button("Add", systemImage: "plus", action: add)
                    Button("Remove", systemImage: "minus", action: remove).disabled(selected == nil)
                    Spacer()
                }
                .labelStyle(.iconOnly)
                .padding(8)
            }
            .frame(minWidth: 180, idealWidth: 200, maxWidth: 280)

            Form {
                if let index = model.config.transformers.firstIndex(where: { $0.id == selected }) {
                    TransformerEditor(
                        transformer: $model.config.transformers[index], searchPath: model.config.scriptPath)
                        .id(selected)
                } else {
                    Section {
                        Text("""
                            Scripts get the content on stdin and print the new content to stdout. \
                            Enabled scripts run from top to bottom, each receiving the previous result. \
                            Drag to change the order.
                            """)
                        .foregroundStyle(.secondary)
                    }
                }
                Section("All scripts") {
                    TextField("PATH", text: $model.config.scriptPath)
                }
                if !model.failures.isEmpty {
                    Section("Recent errors") {
                        ForEach(model.failures) { failure in
                            VStack(alignment: .leading) {
                                Text("\(failure.date.formatted(date: .omitted, time: .standard))  \(failure.label): \(failure.reason)")
                                if !failure.stderr.isEmpty {
                                    Text(failure.stderr).font(.caption.monospaced()).foregroundStyle(.secondary)
                                }
                            }
                            .textSelection(.enabled)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .fitsWindow()
            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { model.hasUnseenFailure = false }
    }

    private func add() {
        let new = Transformer(label: "New script")
        model.config.transformers.append(new)
        selected = new.id
    }

    private func remove() {
        let id = selected
        selected = nil
        model.config.transformers.removeAll { $0.id == id }
    }
}

private struct TransformerEditor: View {
    @Binding var transformer: Transformer
    let searchPath: String
    @State private var include = ""
    @State private var exclude = ""
    @State private var sample = "Sample text"
    @State private var result: String?
    @State private var failed = false

    var body: some View {
        Section("Script") {
            TextField("Label", text: $transformer.label)
            HStack {
                TextField("Path", text: $transformer.path)
                Button("Choose…", action: choose)
            }
            Picker("Run", selection: $transformer.phase) {
                Text("When pasting").tag(TransformPhase.paste)
                Text("When copying, before saving").tag(TransformPhase.copy)
            }
            TextField("Timeout in seconds", value: $transformer.timeout, format: .number)
                .onChange(of: transformer.timeout) { _, value in
                    let valid = SettingsFile.validTimeout(value)
                    if valid != value { transformer.timeout = valid }
                }
        }
        Section("Types") {
            TextField("Only for", text: $include, prompt: Text("all types"))
                .onChange(of: include) { transformer.include = MimeRule.parse(include) }
            TextField("Except", text: $exclude, prompt: Text("none"))
                .onChange(of: exclude) { transformer.exclude = MimeRule.parse(exclude) }
            Text("""
                Separate with commas, e.g. text/*, image/png. “Except” wins. Saved types: text/plain, \
                text/x-color (a picked colour), image/png, image/jpeg, image/webp, image/avif, image/bmp.
                """)
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear {
            include = transformer.include.joined(separator: ", ")
            exclude = transformer.exclude.joined(separator: ", ")
        }
        Section("Test") {
            TextField("Input", text: $sample, axis: .vertical).lineLimit(1...4)
            Button("Run Test", action: test)
            if let result {
                Text(result).font(.body.monospaced()).textSelection(.enabled)
                    .foregroundStyle(failed ? .red : .primary)
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        if panel.runModal() == .OK, let path = panel.url?.path {
            // Written with "~" for the home folder, the form the settings file uses too.
            transformer.path = SettingsFile.abbreviate(path, home: NSHomeDirectory())
        }
    }

    /// Runs the script even when it is switched off or its rules exclude text.
    private func test() {
        var single = transformer
        single.enabled = true
        single.include = []
        single.exclude = []
        let pipeline = TransformPipeline(transformers: [single], searchPath: searchPath)
        let input = ClipContent(text: sample)
        Task {
            let outcome = await Task.detached {
                Result { try pipeline.run(input, phase: single.phase, sourceApp: nil) }
            }.value
            switch outcome {
            case .success(let content):
                failed = false
                result = content.text ?? "\(content.mime), \(content.data.count) bytes"
            case .failure(let error):
                failed = true
                result = error.localizedDescription
            }
        }
    }
}
