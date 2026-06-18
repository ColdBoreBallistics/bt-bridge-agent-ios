import SwiftUI

struct QuestionStack: View {
    @ObservedObject var vm: AgentViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Questions from Server").font(.headline)
            ForEach(vm.pendingQuestions) { q in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(q.question)
                        Spacer()
                        Button { vm.dismissQuestion(q.reqId) } label: { Image(systemName: "xmark") }
                    }
                    HStack {
                        Button("Yes") { vm.answerQuestion(q.reqId, true) }
                            .buttonStyle(.borderedProminent)
                        Button("No") { vm.answerQuestion(q.reqId, false) }
                            .buttonStyle(.bordered)
                    }
                }
                .padding()
                .background(Color.secondary.opacity(0.1)).cornerRadius(10)
            }
        }
    }
}
