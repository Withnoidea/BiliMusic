import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

@MainActor
enum QRCodeRenderer {
    static func makeImage(from text: String) -> UIImage? {
        guard !text.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

@MainActor
private struct QRCodeImage: View {
    let text: String
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
            } else {
                ProgressView()
            }
        }
        .frame(width: 220, height: 220)
        .padding(12)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .task(id: text) {
            image = QRCodeRenderer.makeImage(from: text)
        }
    }
}

@MainActor
struct QRLoginView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.dismiss) private var dismiss
    @State private var showLogoutConfirm = false

    var body: some View {
        let auth = appModel.auth
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if auth.isLoggedIn {
                        accountContent(auth)
                    } else {
                        loginContent(auth)
                    }
                    Text("登录凭据仅保存在本机钥匙串，只随 B 站 API 请求发送；不会发送给音频 CDN、网易云或 QQ 音乐。")
                        .font(.caption2)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                }
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.groupedBackground.ignoresSafeArea())
            .navigationTitle("B 站账号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") {
                        dismiss()
                    }
                    .accessibilityIdentifier("qrLoginClose")
                }
            }
        }
        .task {
            auth.beginLoginIfNeeded()
        }
        .onDisappear {
            auth.handleSheetDismissed()
        }
        .confirmationDialog("确定退出当前 B 站账号？", isPresented: $showLogoutConfirm, titleVisibility: .visible) {
            Button("退出登录", role: .destructive) {
                auth.logout()
                auth.startNewQRCode()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("退出后将清除本机钥匙串中的 B 站登录凭据。")
        }
    }

    @ViewBuilder
    private func accountContent(_ auth: AuthService) -> some View {
        VStack(spacing: 14) {
            RemoteCover(urlString: auth.avatarURL, size: 84, cornerRadius: 42)
            Text(auth.username.isEmpty ? "已登录 B 站" : auth.username)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
            if let uid = auth.uid, !uid.isEmpty {
                Text("UID \(uid)")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            }
            HStack(spacing: 12) {
                Button {
                    auth.logout()
                    auth.startNewQRCode()
                } label: {
                    Label("切换账号", systemImage: "arrow.triangle.2.circlepath")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("qrLoginSwitchAccount")

                Button(role: .destructive) {
                    showLogoutConfirm = true
                } label: {
                    Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("qrLoginLogout")
            }
            .padding(.top, 6)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    @ViewBuilder
    private func loginContent(_ auth: AuthService) -> some View {
        switch auth.state {
        case .idle, .loadingQR:
            VStack(spacing: 12) {
                ProgressView()
                Text("正在生成登录二维码…")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.vertical, 40)

        case .waiting, .scanned:
            VStack(spacing: 14) {
                if let qrURLString = auth.qrURLString {
                    QRCodeImage(text: qrURLString)
                        .accessibilityIdentifier("qrLoginCode")
                }
                Label(
                    auth.state == .scanned ? "已扫码，请在扫码设备上确认登录" : "请用另一台设备上的哔哩哔哩 App 扫码",
                    systemImage: auth.state == .scanned ? "checkmark.circle.fill" : "qrcode.viewfinder"
                )
                .font(.subheadline.weight(.medium))
                .foregroundStyle(auth.state == .scanned ? Theme.accentPink : Theme.textPrimary)
                .multilineTextAlignment(.center)
                Button("刷新二维码") {
                    auth.startNewQRCode()
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("qrLoginRefresh")
            }

        case .confirming:
            VStack(spacing: 12) {
                ProgressView()
                Text("已确认，正在完成登录…")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.vertical, 40)

        case .success:
            VStack(spacing: 12) {
                ProgressView()
                Text("登录成功")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.vertical, 40)

        case .expired:
            VStack(spacing: 12) {
                Image(systemName: "clock.badge.exclamationmark")
                    .font(.system(size: 40))
                    .foregroundStyle(Theme.textSecondary)
                Text("二维码已过期")
                    .font(.headline)
                Button("刷新二维码") {
                    auth.startNewQRCode()
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .accessibilityIdentifier("qrLoginRefresh")
            }
            .padding(.vertical, 30)

        case .failed(let message):
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 38))
                    .foregroundStyle(Theme.accentPink)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textPrimary)
                    .multilineTextAlignment(.center)
                Button("刷新二维码") {
                    auth.startNewQRCode()
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .accessibilityIdentifier("qrLoginRefresh")
            }
            .padding(.vertical, 30)

        case .confirmedRetry(let message):
            VStack(spacing: 12) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 40))
                    .foregroundStyle(Theme.accentPink)
                Text("手机已确认")
                    .font(.headline)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                Button("重试完成登录") {
                    auth.retryConfirmedLogin()
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .accessibilityIdentifier("qrLoginRetry")
                Button("重新扫码") {
                    auth.startNewQRCode()
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("qrLoginRefresh")
            }
            .padding(.vertical, 24)
        }
    }
}
