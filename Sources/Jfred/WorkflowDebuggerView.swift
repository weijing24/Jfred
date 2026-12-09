import AppKit
import SwiftUI
import JfredCore

struct WorkflowDebuggerView: View {
    var model: AppModel
    var workflowID: UUID

    @State private var filter = ""
    @State private var expanded: Set<Int> = []

    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    private var workflow: Workflow? {
        model.workflows.first { $0.id == workflowID }
    }

    private var rows: [(Int, WorkflowDebugEntry)] {
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.workflowDebugEntries.enumerated().compactMap { index, entry in
            guard query.isEmpty || matches(entry, query) else { return nil }
            return (index, entry)
        }
    }

    var body: some View {
        if model.debuggerVisible {
            panel
        } else {
            Button {
                model.debuggerVisible = true
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "ladybug").font(.system(size: 11))
                    Image(systemName: "play.fill").font(.system(size: 8))
                    Text("Debugger Stopped").font(.system(size: 10.5))
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(WorkflowChrome.rail)
                .overlay(alignment: .top) { Rectangle().fill(WorkflowChrome.hairline).frame(height: 1) }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var panel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "ladybug")
                    .font(.system(size: 11))
                    .foregroundStyle(WorkflowChrome.secondary)
                Text("Debugger")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(WorkflowChrome.primary)
                TextField("Test query", text: model.bind(\.debugQuery))
                    .textFieldStyle(.plain)
                    .font(.system(size: 10.5))
                    .padding(.horizontal, 5)
                    .frame(width: 130, height: 20)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.white))
                TextField("Filter log", text: $filter)
                    .textFieldStyle(.plain)
                    .font(.system(size: 10.5))
                    .padding(.horizontal, 5)
                    .frame(width: 120, height: 20)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.white))
                Button("Run") { model.runWorkflowDebug(workflowID) }
                Button("Step") { model.stepWorkflowDebug(workflowID) }
                Button(breakpointTitle) { toggleBreakpoints() }
                    .disabled(breakpointIndexes.isEmpty)
                Spacer(minLength: 4)
                Button("Copy Log") { copyLog() }
                Button("Clear") {
                    expanded = []
                    model.clearWorkflowDebugger()
                }
                Button("Close") { model.debuggerVisible = false }
            }
            .buttonStyle(.plain)
            .font(.system(size: 10.5))
            .foregroundStyle(WorkflowChrome.primary)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(WorkflowChrome.rail)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if rows.isEmpty {
                        Text(model.workflowDebugEntries.isEmpty ? "No debug output yet. Run the workflow or step a Debug object." : "No rows match the filter.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(rows, id: \.0) { index, entry in
                        row(index, entry)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
            .frame(height: 168)
            .background(WorkflowChrome.well)
        }
        .overlay(alignment: .top) { Rectangle().fill(WorkflowChrome.hairline).frame(height: 1) }
    }

    private func row(_ index: Int, _ entry: WorkflowDebugEntry) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(Self.stamp.string(from: entry.timestamp))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(WorkflowChrome.secondary)
                Text(entry.objectTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(WorkflowChrome.primary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if !entry.query.isEmpty {
                    Text(entry.query)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(WorkflowChrome.secondary)
                        .lineLimit(1)
                }
            }
            Text(entry.message.isEmpty ? entry.formatted : entry.message)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(WorkflowChrome.primary.opacity(0.9))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            DisclosureGroup(isExpanded: expandedBinding(index)) {
                if entry.variables.isEmpty {
                    Text("No variables in this snapshot.")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(entry.variables.keys.sorted(), id: \.self) { key in
                        Text("\(key): \(entry.variables[key] ?? "")")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(WorkflowChrome.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
            } label: {
                Text("Variables (\(entry.variables.count))")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(WorkflowChrome.secondary)
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.72)))
    }

    private func expandedBinding(_ index: Int) -> Binding<Bool> {
        Binding(
            get: { expanded.contains(index) },
            set: { on in
                if on { expanded.insert(index) } else { expanded.remove(index) }
            }
        )
    }

    private func matches(_ entry: WorkflowDebugEntry, _ query: String) -> Bool {
        if entry.objectTitle.localizedCaseInsensitiveContains(query) { return true }
        if entry.message.localizedCaseInsensitiveContains(query) { return true }
        if entry.query.localizedCaseInsensitiveContains(query) { return true }
        if entry.formatted.localizedCaseInsensitiveContains(query) { return true }
        return entry.variables.contains { key, value in
            key.localizedCaseInsensitiveContains(query) || value.localizedCaseInsensitiveContains(query)
        }
    }

    private var breakpointIndexes: [Int] {
        guard let workflow else { return [] }
        let ids = model.selectedWorkflowObjectIDs
        return workflow.objects.enumerated().compactMap { index, object in
            ids.contains(object.id) ? index : nil
        }
    }

    private var breakpointTitle: String {
        let indexes = breakpointIndexes
        let armed = indexes.contains { model.debugBreakpoints.contains($0) }
        return armed ? "Clear Breakpoint" : "Breakpoint"
    }

    private func toggleBreakpoints() {
        let indexes = breakpointIndexes
        guard !indexes.isEmpty else { return }
        let turnOn = indexes.contains { !model.debugBreakpoints.contains($0) }
        for index in indexes {
            model.setBreakpoint(index, turnOn)
        }
    }

    private func copyLog() {
        let lines = rows.map { _, entry in
            "\(Self.stamp.string(from: entry.timestamp))\t\(entry.objectTitle)\t\(entry.formatted)"
        }
        let text = lines.isEmpty ? model.workflowDebugLogs.joined(separator: "\n") : lines.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
