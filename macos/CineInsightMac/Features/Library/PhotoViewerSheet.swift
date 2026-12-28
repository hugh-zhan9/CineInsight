import SwiftUI

struct PhotoViewerSheet: View {
    let images: [ImageCard]
    let initialIndex: Int
    var onMutated: () -> Void

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var photoItems: [ImageCard] = []
    @State private var currentIndex: Int = 0
    @State private var isFavorite: Bool = false
    @State private var reloadNonce: Int = 0
    @State private var showTrashConfirm = false

    @State private var losslessBusyAction: String? = nil
    @State private var repairableCorruptPhoto: ImageCard? = nil
    @State private var trashUnsupportedRetry: (photo: ImageCard, action: String)? = nil

    private var activeList: [ImageCard] {
        photoItems.isEmpty ? images : photoItems
    }

    private var currentPhoto: ImageCard? {
        activeList.indices.contains(currentIndex) ? activeList[currentIndex] : nil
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
                            Text("\(currentIndex + 1) / \(activeList.count) · \(photo.width)×\(photo.height) · \(photo.formattedSize)")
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

                            losslessToolbarControls(for: photo)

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
                            .disabled(currentIndex >= activeList.count - 1)
                            .opacity(currentIndex >= activeList.count - 1 ? 0.25 : 1)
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
            photoItems = images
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
        .confirmationDialog(
            "检测到 JPEG 尾部存在多余损坏字节",
            isPresented: Binding(
                get: { repairableCorruptPhoto != nil },
                set: { if !$0 { repairableCorruptPhoto = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let photo = repairableCorruptPhoto {
                Button("清理尾字节并无损转 JXL") {
                    repairableCorruptPhoto = nil
                    runLosslessAction(photo, action: "repair_to_jxl", allowPermanentDelete: false)
                }
            }
            Button("取消", role: .cancel) {
                repairableCorruptPhoto = nil
            }
        } message: {
            Text("系统可先无损剥离多余损坏尾字节，并通过 djxl 逐字节校验后转为 JXL。")
        }
        .confirmationDialog(
            "当前磁盘不支持系统废纸篓，是否校验通过后直接替换原文件？",
            isPresented: Binding(
                get: { trashUnsupportedRetry != nil },
                set: { if !$0 { trashUnsupportedRetry = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let retry = trashUnsupportedRetry {
                Button("校验通过后直接替换", role: .destructive) {
                    trashUnsupportedRetry = nil
                    runLosslessAction(retry.photo, action: retry.action, allowPermanentDelete: true)
                }
            }
            Button("取消", role: .cancel) {
                trashUnsupportedRetry = nil
            }
        }
    }

    @ViewBuilder
    private func losslessToolbarControls(for photo: ImageCard) -> some View {
        let fmt = photo.effectiveFormat
        let isBusy = (losslessBusyAction != nil)

        if fmt == "jpg" || fmt == "jpeg" {
            HStack(spacing: 6) {
                Button {
                    runLosslessAction(photo, action: "to_jxl", allowPermanentDelete: false)
                } label: {
                    HStack(spacing: 5) {
                        if losslessBusyAction == "to_jxl" || losslessBusyAction == "repair_to_jxl" {
                            ProgressView().controlSize(.small).scaleEffect(0.72)
                        } else {
                            Image(systemName: "arrow.down.right.and.arrow.up.left")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        Text("无损转 JXL")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .padding(.horizontal, 11)
                    .frame(height: 28)
                    .background(CinemaTheme.surfaceElevated)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(CinemaTheme.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(isBusy)

                Menu {
                    Button {
                        runLosslessAction(photo, action: "optimize_copy", allowPermanentDelete: false)
                    } label: {
                        Label("另存无损压缩副本", systemImage: "doc.on.doc")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .frame(width: 28, height: 28)
                        .background(CinemaTheme.surfaceElevated)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(CinemaTheme.hairline, lineWidth: 1))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(isBusy)
                .help("更多无损操作")
            }
        } else if fmt == "jxl" {
            Button {
                runLosslessAction(photo, action: "restore_jpeg", allowPermanentDelete: false)
            } label: {
                HStack(spacing: 5) {
                    if losslessBusyAction == "restore_jpeg" {
                        ProgressView().controlSize(.small).scaleEffect(0.72)
                    } else {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    Text("还原原图 JPG")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(CinemaTheme.inkPrimary)
                .padding(.horizontal, 11)
                .frame(height: 28)
                .background(CinemaTheme.surfaceElevated)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(CinemaTheme.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(isBusy)
        } else if fmt == "png" {
            Button {
                runLosslessAction(photo, action: "optimize_copy", allowPermanentDelete: false)
            } label: {
                HStack(spacing: 5) {
                    if losslessBusyAction == "optimize_copy" {
                        ProgressView().controlSize(.small).scaleEffect(0.72)
                    } else {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    Text("无损瘦身副本")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(CinemaTheme.inkPrimary)
                .padding(.horizontal, 11)
                .frame(height: 28)
                .background(CinemaTheme.surfaceElevated)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(CinemaTheme.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(isBusy)
        }
    }

    private func step(_ delta: Int) {
        let next = currentIndex + delta
        if activeList.indices.contains(next) {
            currentIndex = next
        }
    }

    private func toggleFavorite(_ photo: ImageCard) {
        let next = !isFavorite
        isFavorite = next
        if photoItems.indices.contains(currentIndex) {
            photoItems[currentIndex].isFavorite = next
        }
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

    private func runLosslessAction(_ photo: ImageCard, action: String, allowPermanentDelete: Bool) {
        losslessBusyAction = action
        Task {
            defer { losslessBusyAction = nil }
            do {
                let res = try await appState.api.singleImageLossless(
                    imageID: photo.id,
                    action: action,
                    allowPermanentDelete: allowPermanentDelete
                )

                if res.corruptJPEGRepairable && action == "to_jxl" {
                    repairableCorruptPhoto = photo
                    return
                }

                if let updated = res.image, action != "optimize_copy" {
                    if let idx = photoItems.firstIndex(where: { $0.id == photo.id }) {
                        photoItems[idx] = updated
                    } else if photoItems.indices.contains(currentIndex) {
                        photoItems[currentIndex] = updated
                    }
                    isFavorite = updated.isFavorite
                }

                await appState.api.imageCache.clear()
                reloadNonce += 1
                onMutated()
                appState.libraryRefreshToken += 1

                let toastText = formatLosslessToast(res, action: action)
                appState.showToast(toastText)
            } catch let apiErr as APIError {
                if case .httpStatus(_, let code, _) = apiErr,
                   code.contains("trash_unsupported") && !allowPermanentDelete {
                    trashUnsupportedRetry = (photo, action)
                    return
                }
                appState.showToast(apiErr.localizedDescription, isError: true)
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func formatLosslessToast(_ res: SingleImageLosslessResponse, action: String) -> String {
        let trimmed = res.message.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }

        if action == "optimize_copy" {
            if res.notSmaller || res.skipped || res.bytesSaved <= 0 {
                return "已达最优无损体积"
            }
            let saved = MediaFormatting.fileSizeString(bytes: res.bytesSaved)
            return res.savedName.isEmpty
                ? "已另存无损副本（节省 \(saved)）"
                : "已另存 \(res.savedName)（节省 \(saved)）"
        }
        if action == "restore_jpeg" {
            return "已无损还原为原图 JPG"
        }
        if res.bytesSaved > 0 {
            return "已无损转为 JXL（节省 \(MediaFormatting.fileSizeString(bytes: res.bytesSaved))）"
        }
        return "无损处理已完成"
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
