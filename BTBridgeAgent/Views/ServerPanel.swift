import SwiftUI

struct ServerPanel: View {
    @ObservedObject var vm: AgentViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Desktop Server").font(.headline)
            HStack {
                TextField("Broker IP", text: Binding(get: { vm.serverHost }, set: { vm.updateHost($0) }))
                    .textFieldStyle(.roundedBorder)
                    .disabled(vm.serverConnected)
                if !vm.ipHistory.isEmpty {
                    Menu {
                        ForEach(vm.ipHistory, id: \.self) { ip in
                            Button(ip) { vm.updateHostFromHistory(ip) }
                        }
                    } label: { Image(systemName: "clock.arrow.circlepath") }
                    .disabled(vm.serverConnected)
                }
            }
            HStack {
                TextField("Port", text: Binding(get: { vm.serverPort }, set: { vm.updatePort($0) }))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 90)
                    .keyboardType(.numberPad)
                    .disabled(vm.serverConnected)
                Spacer()
                if vm.serverConnected {
                    Button("Disconnect") { vm.disconnectServer() }
                } else {
                    Button("Connect") { vm.connectServer() }.buttonStyle(.borderedProminent)
                }
            }
        }
    }
}
