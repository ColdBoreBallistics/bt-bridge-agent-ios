import SwiftUI

struct StatusRow: View {
    @ObservedObject var vm: AgentViewModel

    var body: some View {
        HStack(spacing: 12) {
            chip("Server", on: vm.serverConnected)
            chip(vm.bleDevice.map { "BLE: \(String($0.suffix(8)))" } ?? "BLE: idle",
                 on: vm.bleDevice != nil)
            Spacer()
            if vm.bleDevice != nil {
                Button("Disconnect BLE") { vm.disconnectBle() }
                    .foregroundColor(.red)
            }
        }
    }

    private func chip(_ label: String, on: Bool) -> some View {
        HStack(spacing: 6) {
            Circle().fill(on ? Color.green : Color.gray).frame(width: 8, height: 8)
            Text(label).font(.caption)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Color.secondary.opacity(0.15)).cornerRadius(8)
    }
}
