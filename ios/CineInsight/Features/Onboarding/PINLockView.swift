import SwiftUI

/// Obsidian Dark Cinema PIN unlock overlay shown when `api.pinRequired == true`.
struct PINLockView: View {
    var showsCloseButton: Bool = false
    var onUnlocked: (() -> Void)? = nil

    @Environment(APIClient.self) private var api
    @Environment(SSEService.self) private var sse: SSEService?
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var pinText: String = ""
    @State private var showPlainPIN: Bool = false
    @State private var isSubmitting: Bool = false
    @State private var errorMessage: String?
    @FocusState private var isPINFocused: Bool

    var body: some View {
        ZStack {
            CinemaTheme.canvas.opacity(0.96)
                .background(.ultraThinMaterial)
                .ignoresSafeArea()

            RadialGradient(
                colors: [CinemaTheme.amber.opacity(0.14), .clear],
                center: .top,
                startRadius: 20,
                endRadius: 360
            )
            .ignoresSafeArea()

            VStack(spacing: 24) {
                if showsCloseButton {
                    HStack {
                        Spacer()
                        Button("关闭") {
                            dismiss()
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(CinemaTheme.amber)
                    }
                    .padding(.top, 12)
                }

                Spacer()

                VStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(CinemaTheme.amber.opacity(0.12))
                            .frame(width: 72, height: 72)
                            .overlay(
                                Circle()
                                    .stroke(CinemaTheme.amber.opacity(0.35), lineWidth: 1)
                            )
                        Image(systemName: "lock.fill")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(CinemaTheme.amberGradient)
                    }

                    Text("输入访问 PIN 码")
                        .font(CinemaTheme.heroTitle(26))
                        .foregroundStyle(CinemaTheme.inkPrimary)

                    let serverName = api.pairing.serverName
                    if !serverName.isEmpty {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(CinemaTheme.amber)
                                .frame(width: 6, height: 6)
                            Text(serverName)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(CinemaTheme.surfaceElevated)
                        .clipShape(Capsule())
                    }
                }

                VStack(spacing: 14) {
                    HStack(spacing: 10) {
                        Group {
                            if showPlainPIN {
                                TextField("输入 PIN 码", text: $pinText)
                            } else {
                                SecureField("输入 PIN 码", text: $pinText)
                            }
                        }
                        .font(.system(size: 18, weight: .semibold, design: .monospaced))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .keyboardType(.asciiCapable)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($isPINFocused)
                        .submitLabel(.go)
                        .onSubmit {
                            submitPIN()
                        }

                        Button {
                            showPlainPIN.toggle()
                        } label: {
                            Image(systemName: showPlainPIN ? "eye.slash.fill" : "eye.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .background(CinemaTheme.surfaceElevated)
                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                            .stroke(
                                errorMessage != nil ? CinemaTheme.crimson.opacity(0.6) : CinemaTheme.hairlineBright,
                                lineWidth: 1
                            )
                    )

                    if let errorMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .foregroundStyle(CinemaTheme.crimson)
                            Text(errorMessage)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(CinemaTheme.crimson)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer()
                        }
                        .padding(.horizontal, 4)
                    }

                    Button {
                        submitPIN()
                    } label: {
                        HStack(spacing: 8) {
                            if isSubmitting {
                                ProgressView()
                                    .tint(CinemaTheme.canvas)
                            } else {
                                Image(systemName: "lock.open.fill")
                                Text("解锁片库")
                                    .fontWeight(.bold)
                            }
                        }
                        .font(.system(size: 15.5))
                        .foregroundStyle(CinemaTheme.canvas)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(CinemaTheme.amberGradient)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(pinText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSubmitting)
                }
                .padding(20)
                .cinemaCard(cornerRadius: CinemaTheme.radiusLG)

                Button {
                    router.showMacSwitcherSheet = true
                } label: {
                    Label("切换或重新配对", systemImage: "arrow.left.arrow.right")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.plain)

                Spacer()
            }
            .padding(.horizontal, 24)
        }
        .onAppear {
            isPINFocused = true
        }
    }

    private func submitPIN() {
        let trimmed = pinText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSubmitting else { return }
        errorMessage = nil
        isSubmitting = true

        Task { @MainActor in
            defer { isSubmitting = false }
            do {
                _ = try await api.authenticate(pin: trimmed)
                sse?.reconnect()
                pinText = ""
                router.libraryRefreshToken += 1
                router.showToast("已解锁片库")
                onUnlocked?()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
