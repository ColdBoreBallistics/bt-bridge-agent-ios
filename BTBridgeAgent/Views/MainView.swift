import SwiftUI

struct MainView: View {
    @StateObject private var vm = AgentViewModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("BT Bridge").font(.title2).bold()
                StatusRow(vm: vm)
                if vm.bleDevice == nil {
                    ScanPanel(vm: vm)
                } else {
                    TemplateDisplayPanel(vm: vm)
                }
                if !vm.pendingQuestions.isEmpty {
                    QuestionStack(vm: vm)
                }
                ServerPanel(vm: vm)
                EventLogView(vm: vm)
            }
            .padding()
        }
    }
}
