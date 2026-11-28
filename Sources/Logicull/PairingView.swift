import LogicullCore
import SwiftUI

final class PairingModel: ObservableObject {
    @Published var state = PairingState.idle
    var start: () -> Void = {}
    var cancel: () -> Void = {}

    func handle(_ event: PairingEvent) { state = state.next(event) }
}

struct PairingView: View {
    @ObservedObject var model: PairingModel
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Pair with USB Receiver").font(.title2.bold())

            VStack(alignment: .leading, spacing: 8) {
                step(1, "Turn the mouse over and press the Easy-Switch button to pick the channel you want to use with the receiver.")
                step(2, "Hold the button for about 3 seconds, until its light flashes quickly. This clears that channel.")
                step(3, "Switch the mouse off, then click Start Pairing. You can press Return instead.")
                step(4, "Switch the mouse back on, close to the receiver.")
            }

            statusRow.frame(minHeight: 24)

            HStack {
                Spacer()
                switch model.state {
                case .idle, .failed:
                    Button("Close") { close() }
                    Button("Start Pairing") { model.start() }.keyboardShortcut(.defaultAction)
                case .waiting:
                    Button("Cancel") { model.cancel() }
                case .paired:
                    Button("Done") { close() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(n).").bold().monospacedDigit()
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var statusRow: some View {
        switch model.state {
        case .idle:
            EmptyView()
        case .waiting:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Waiting for the mouse… (up to 60 seconds)")
            }
        case .paired:
            Label("Paired. Your button settings will apply in a moment.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
