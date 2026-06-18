import SwiftUI

struct ScanPanel: View {
    @ObservedObject var vm: AgentViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("BLE Devices").font(.headline)
                Spacer()
                if vm.isScanning {
                    ProgressView().scaleEffect(0.8)
                    Button("Stop") { vm.stopLocalScan() }
                } else {
                    Button("Scan") { vm.startLocalScan() }
                }
            }
            if vm.scanResults.isEmpty {
                Text(vm.isScanning ? "Scanning…" : "Tap Scan to discover devices")
                    .font(.caption).foregroundColor(.secondary)
            } else {
                ForEach(vm.scanResults) { d in
                    Button { vm.connectDevice(d) } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(d.name)
                                Text(d.address).font(.system(.caption2, design: .monospaced))
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Text("\(d.rssi) dBm").font(.caption).foregroundColor(rssiColor(d.rssi))
                        }
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
            }
        }
    }

    private func rssiColor(_ rssi: Int) -> Color {
        if rssi >= -60 { return .green }
        if rssi >= -75 { return .orange }
        return .red
    }
}
