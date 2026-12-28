import SwiftUI

struct PhotoViewerSheet: View {
    let images: [ImageCard]
    let initialIndex: Int
    var onMutated: () -> Void

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var currentIndex: Int = 0
    @State private var isFavorite: Bool = false
    @State private var reloadNonce: Int = 0
    @State private var showTrashConfirm = false

    private var currentPhoto: ImageCard? {
        images.indices.contains(currentIndex) ? images[currentIndex] : nil
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let photo = currentPhoto {
                VStack(spacing: 0) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(photo.name)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                            Text("\(currentIndex + 1) / \(images.count) · \(photo.width)×\(photo.height) · \(photo.formattedSize)")
                                .font(CinemaTheme.caption(11.5))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        }

                        Spacer()

                        HStack(spacing: 10) {
                            Button {
                                toggleFavorite(photo)
                            } label: {
                                Image(systemName: isFavorite ? "heart.fill" : "heart")
                                    .foregroundStyle(isFavorite ? CinemaTheme.crimson : CinemaTheme.inkPrimary)
                                    .frame(width: 30, height: 30)
                            }
                            .buttonStyle(.plain)

                            Button {
                                rotate(photo)
                            } label: {
                                Image(systemName: "rotate.right")
                                    .foregroundStyle(CinemaTheme.inkPrimary)
                                    .frame(width: 30, height: 30)
                            }
                            .buttonStyle(.plain)
                            .help("顺时针无损旋转 90°")

                            Button {
                                showTrashConfirm = true
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(CinemaTheme.crimson)
                                    .frame(width: 30, height: 30)
                            }
                            .buttonStyle(.plain)

                            Button("关闭") { dismiss() }
                                .keyboardShortcut(.cancelAction)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(CinemaTheme.surface.opacity(0.92))

                    ZStack {
                        RemoteAsyncImage(
                            path: photo.mediaPath,
                            queryItems: reloadNonce > 0 ? [URLQueryItem(name: "r", value: String(reloadNonce))] : [],
                            contentMode: .fit
                        ) {
                            ProgressView().tint(CinemaTheme.amber)
                        }
                        .padding(16)

                        HStack {
                            Button {
                                step(-1)
                            } label: {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundStyle(CinemaTheme.inkPrimary)
                                    .frame(width: 40, height: 40)
                                    .background(Color.black.opacity(0.55))
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .disabled(currentIndex == 0)
                            .opacity(currentIndex == 0 ? 0.25 : 1)
                            .keyboardShortcut(.leftArrow, modifiers: [])

                            Spacer()

                            Button {
                                step(1)
                            } label: {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundStyle(CinemaTheme.inkPrimary)
                                    .frame(width: 40, height: 40)
                                    .background(Color.black.opacity(0.55))
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .disabled(currentIndex >= images.count - 1)
                            .opacity(currentIndex >= images.count - 1 ? 0.25 : 1)
                            .keyboardShortcut(.rightArrow, modifiers: [])
                        }
                        .padding(.horizontal, 18)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(minWidth: 820, minHeight: 600)
        .onAppear {
            currentIndex = min(max(0, initialIndex), max(0, images.count - 1))
            isFavorite = currentPhoto?.isFavorite ?? false
        }
        .onChange(of: currentIndex) { _, _ in
            isFavorite = currentPhoto?.isFavorite ?? false
        }
        .confirmationDialog("将照片移入废纸篓？", isPresented: $showTrashConfirm, titleVisibility: .visible) {
            if let photo = currentPhoto {
                Button("仅移除片库记录") { trash(photo, deleteFile: false) }
                Button("移入系统废纸篓", role: .destructive) { trash(photo, deleteFile: true) }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func step(_ delta: Int) {
        let next = currentIndex + delta
        if images.indices.contains(next) {
            currentIndex = next
        }
    }

    private func toggleFavorite(_ photo: ImageCard) {
        let next = !isFavorite
        isFavorite = next
        Task {
            try? await appState.api.patchImage(id: photo.id, favorite: next)
            onMutated()
        }
    }

    private func rotate(_ photo: ImageCard) {
        Task {
            do {
                try await appState.api.rotateImage(id: photo.id, degrees: 90)
                await appState.api.imageCache.clear()
                reloadNonce += 1
                onMutated()
                appState.showToast("已无损旋转 90°")
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func trash(_ photo: ImageCard, deleteFile: Bool) {
        Task {
            do {
                try await appState.api.trashImage(id: photo.id, deleteFile: deleteFile)
                onMutated()
                dismiss()
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }
}
