import SwiftUI

struct EventLogView: View {
    @ObservedObject var vm: AgentViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Event Log").font(.headline)
                Spacer()
                Button("Clear") { vm.clearLog() }.font(.caption)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(vm.log.enumerated()), id: \.offset) { i, line in
                            Text(line).font(.system(.caption2, design: .monospaced))
                                .foregroundColor(color(for: line)).id(i)
                        }
                    }
                }
                .frame(height: 200)
                .onChange(of: vm.log.count) { _ in
                    if let last = vm.log.indices.last { proxy.scrollTo(last, anchor: .bottom) }
                }
            }
        }
    }

    private func color(for line: String) -> Color {
        if line.contains("ERROR") || line.contains("error") { return .red }
        if line.contains("Unknown") { return .orange }
        return .primary
    }
}
