import SwiftUI

struct ClaudeSheet: View {
    @ObservedObject var model: Model
    @State private var result: String?
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Let Claude use the camera").font(.system(size: 22, weight: .semibold))
            Toggle(isOn: Binding(get: { model.claudeOn }, set: { model.setClaude($0) })) {
                Text(model.claudeOn ? "Claude can use this app" : "Claude can't use this app").font(
                    .system(size: 14, weight: .medium))
            }.toggleStyle(.switch)
            text(
                "When on, Claude can take photos, change settings and see the pictures it asks for. Only programs you run on this Mac can reach the app. Turn it off here at any time."
            )

            VStack(alignment: .leading, spacing: 10) {
                Text("Set up once").font(.system(size: 14, weight: .semibold))
                HStack(spacing: 10) {
                    BigButton("Add to Claude", prominent: true) {
                        model.setClaude(true)
                        Task {
                            result =
                                await ClaudeSetup.install()
                                ? "Claude has opened. Choose Install there."
                                : "The Claude desktop app wasn't found. Use the Claude Code command instead."
                        }
                    }
                    BigButton(copied ? "Copied" : "Copy Claude Code command") {
                        model.setClaude(true); model.copy(ClaudeSetup.command); copied = true
                    }
                }
                if let result { text(result) }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Staying online").font(.system(size: 14, weight: .semibold))
                text(
                    "Claude needs the internet, and live view uses this Mac's Wi-Fi. Claude can still shoot over Bluetooth at any time. For live view it opens the camera, takes the photos, then goes back online to show you. To talk while live view stays open, connect this Mac by cable or to an iPhone over USB."
                )
            }
            HStack {
                Spacer(); BigButton("Done") { model.showClaudeSetup = false }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(26).frame(width: 500).background(Color.panel).foregroundStyle(.white).environment(\.colorScheme, .dark)
    }
    private func text(_ s: String) -> some View {
        Text(s).font(.system(size: 13)).foregroundStyle(Color.quiet).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
    }
}
