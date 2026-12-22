import SwiftUI
import UIKit

@MainActor
struct DiagnosticsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var logText = "正在读取诊断日志…"
    @State private var copied = false

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(version) (\(build))"
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("版本 \(appVersion)")
                        .font(.subheadline.weight(.medium))
                    Text("Bundle ID \(Bundle.main.bundleIdentifier ?? "com.example.bilimusic")")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                    Text("日志已自动脱敏，不包含 Cookie、签名参数或完整 URL。")
                        .font(.caption2)
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                ScrollView {
                    Text(logText)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(Theme.textPrimary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .background(Theme.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                HStack(spacing: 12) {
                    Button {
                        UIPasteboard.general.string = logText
                        copied = true
                    } label: {
                        Label(copied ? "已复制" : "复制日志", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .accessibilityIdentifier("diagnosticsCopy")

                    Button(role: .destructive) {
                        DiagnosticsLog.shared.clear()
                        logText = DiagnosticsLog.shared.recentText()
                        copied = false
                    } label: {
                        Label("清空日志", systemImage: "trash")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("diagnosticsClear")
                }
            }
            .padding(16)
            .background(Theme.groupedBackground.ignoresSafeArea())
            .navigationTitle("诊断信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") {
                        dismiss()
                    }
                }
            }
        }
        .task {
            logText = DiagnosticsLog.shared.recentText()
        }
    }
}
