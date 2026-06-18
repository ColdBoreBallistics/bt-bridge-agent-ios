import SwiftUI

struct TemplateDisplayPanel: View {
    @ObservedObject var vm: AgentViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Device Display").font(.headline)

            ForEach(vm.templateWarnings, id: \.self) { w in
                Text(w).font(.caption).padding(6)
                    .background(Color.yellow.opacity(0.3)).cornerRadius(6)
            }

            if vm.availableViews.count > 1 {
                HStack {
                    ForEach(vm.availableViews, id: \.self) { view in
                        Button(view) {
                            if let addr = vm.bleDevice { vm.selectView(addr, view) }
                        }
                        .font(.caption)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(view == vm.activeView ? Color.accentColor : Color.secondary.opacity(0.2))
                        .foregroundColor(view == vm.activeView ? .white : .primary)
                        .cornerRadius(12)
                    }
                }
            }

            if let frame = vm.renderedFrame {
                ForEach(frame.fields.filter { $0.display }, id: \.id) { f in
                    HStack {
                        Text(f.label)
                        Spacer()
                        Text(f.unit.isEmpty ? f.value : "\(f.value) \(f.unit)")
                            .font(.system(.body, design: .monospaced))
                    }
                }
                ForEach(frame.warnings, id: \.fieldId) { w in
                    Text("⚠︎ \(w.fieldId): \(w.message)").font(.caption2).foregroundColor(.orange)
                }
            } else {
                Text(vm.gattAnalyserMode ? "GATT Analyser — no template" : "Waiting for BLE data…")
                    .font(.caption).foregroundColor(.secondary)
            }
        }
    }
}
