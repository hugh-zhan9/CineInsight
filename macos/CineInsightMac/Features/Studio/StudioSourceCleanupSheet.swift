import SwiftUI

/// Modal sheet for「清理原片…」on completed / partial `trim_intro`, `merge`, and `hd_replace` projects.
struct StudioSourceCleanupSheet: View {
    let projectID: Int
    let projectTitle: String
    let api: APIClient
    let onDidTrashAny: () -> Void
    let onDismiss: () -> Void

    @State private var cleanupState = StudioSourceCleanupState(items: [])
    @State private var isLoading: Bool = true
    @State private var loadError: String?
    @State private var progressText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("清理原片")
                    .font(CinemaTheme.sectionTitle(18))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                Spacer()
                if !projectTitle.isEmpty {
                    Text(projectTitle)
                        .font(CinemaTheme.caption(12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .lineLimit(1)
                }
            }

            if isLoading {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("正在读取原片列表…")
                        .font(.system(size: 12.5))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 200)
            } else if let loadError {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 24))
                        .foregroundStyle(CinemaTheme.crimson)
                    Text(loadError)
                        .font(.system(size: 12.5))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .multilineTextAlignment(.center)
                    StudioPillButton(title: "重试") {
                        Task { await loadData() }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 200)
            } else if cleanupState.items.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: cleanupState.succeededCount > 0 ? "checkmark.circle.fill" : "film")
                        .font(.system(size: 24))
                        .foregroundStyle(cleanupState.succeededCount > 0 ? CinemaTheme.emerald : CinemaTheme.inkSecondary)
                    Text(cleanupState.succeededCount > 0
                         ? "已将 \(cleanupState.succeededCount) 个原片移到废纸篓"
                         : "没有可清理的已完成原片")
                        .font(.system(size: 13))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                }
                .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                if cleanupState.succeededCount > 0 || cleanupState.failedCount > 0 {
                    resultSummaryBanner
                }

                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(cleanupState.items) { item in
                            sourceRow(item)
                        }
                    }
                }
                .frame(maxHeight: 280)

                if let progressText {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(progressText)
                            .font(CinemaTheme.metadata(12))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                }

                Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])

                // Mandatory safety review gate
                Button {
                    cleanupState.hasReviewedOutputs.toggle()
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: cleanupState.hasReviewedOutputs ? "checkmark.square.fill" : "square")
                            .font(.system(size: 15))
                            .foregroundStyle(cleanupState.hasReviewedOutputs ? CinemaTheme.coralBright : CinemaTheme.inkSecondary)
                        Text("成品我看过了，没有问题")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(cleanupState.isSubmitting)
            }

            HStack(spacing: 10) {
                Spacer()
                StudioPillButton(
                    title: cleanupState.items.isEmpty ? "完成" : "取消",
                    isDisabled: cleanupState.isSubmitting,
                    keyboardShortcut: .cancelAction
                ) {
                    onDismiss()
                }

                if !cleanupState.items.isEmpty {
                    let count = cleanupState.selectedAvailableItems.count
                    StudioPillButton(
                        title: cleanupState.isSubmitting
                            ? "移到废纸篓中…"
                            : (count > 0 ? "移到废纸篓（\(count)）" : "移到废纸篓"),
                        destructive: true,
                        isDisabled: !cleanupState.canSubmit
                    ) {
                        Task { await executeTrashSelected() }
                    }
                }
            }
        }
        .padding(24)
        .frame(width: 520)
        .background(CinemaTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusLG, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CinemaTheme.radiusLG, style: .continuous)
                .stroke(CinemaTheme.hairlineBright, lineWidth: 1)
        )
        .task(id: projectID) {
            await loadData()
        }
    }

    private var resultSummaryBanner: some View {
        let hasFailures = cleanupState.failedCount > 0
        let summary: String = {
            if cleanupState.succeededCount > 0 && hasFailures {
                return "已将 \(cleanupState.succeededCount) 个原片移到废纸篓，\(cleanupState.failedCount) 个失败留在下方"
            } else if cleanupState.succeededCount > 0 {
                return "已将 \(cleanupState.succeededCount) 个原片移到废纸篓"
            } else {
                return "\(cleanupState.failedCount) 个原片移到废纸篓失败，请查看下方原因"
            }
        }()

        return HStack(spacing: 8) {
            Image(systemName: hasFailures ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(hasFailures ? CinemaTheme.crimson : CinemaTheme.emerald)
            Text(summary)
                .font(.system(size: 12.5))
                .foregroundStyle(CinemaTheme.inkPrimary)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(hasFailures ? CinemaTheme.crimson.opacity(0.10) : CinemaTheme.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
    }

    private func sourceRow(_ item: StudioSourceCleanupItem) -> some View {
        Button {
            cleanupState.toggleSelection(videoID: item.videoID)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 10) {
                    Image(systemName: item.isSelected && item.isAvailable ? "checkmark.square.fill" : "square")
                        .font(.system(size: 14))
                        .foregroundStyle(
                            !item.isAvailable
                                ? CinemaTheme.inkMuted
                                : (item.isSelected ? CinemaTheme.coralBright : CinemaTheme.inkSecondary)
                        )

                    Text(item.name)
                        .font(CinemaTheme.cardTitle(13))
                        .foregroundStyle(item.isAvailable ? CinemaTheme.inkPrimary : CinemaTheme.inkSecondary)
                        .lineLimit(1)

                    if let role = item.roleLabel {
                        Text(role)
                            .font(CinemaTheme.caption(11.5))
                            .foregroundStyle(CinemaTheme.coralBright)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 1.5)
                            .background(CinemaTheme.coral.opacity(0.14))
                            .clipShape(Capsule())
                    }

                    Spacer(minLength: 8)

                    if item.sizeBytes > 0 {
                        Text(MediaFormatting.fileSizeString(bytes: item.sizeBytes))
                            .font(CinemaTheme.metadata(12))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }

                    Text(item.availabilityText)
                        .font(CinemaTheme.caption(11.5))
                        .foregroundStyle(item.isAvailable ? CinemaTheme.inkSecondary : CinemaTheme.crimson)
                }

                if let err = item.failureMessage, !err.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(CinemaTheme.crimson)
                        Text(err)
                            .font(CinemaTheme.caption(11.5))
                            .foregroundStyle(CinemaTheme.crimson)
                            .lineLimit(2)
                    }
                    .padding(.leading, 24)
                }
            }
            .padding(10)
            .background(item.failureMessage != nil ? CinemaTheme.crimson.opacity(0.08) : CinemaTheme.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous)
                    .stroke(item.failureMessage != nil ? CinemaTheme.crimson.opacity(0.35) : CinemaTheme.hairline, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!item.isAvailable || cleanupState.isSubmitting)
        .opacity(item.isAvailable ? 1.0 : 0.65)
    }

    private func loadData() async {
        isLoading = true
        loadError = nil
        do {
            async let projectTask = api.fetchVideoEditProject(id: projectID)
            async let sourcesTask = api.fetchVideoEditSources(projectID: projectID)
            let (project, sources) = try await (projectTask, sourcesTask)
            cleanupState = StudioSourceCleanupLogic.buildState(project: project, sources: sources)
        } catch is CancellationError {
            return
        } catch {
            loadError = error.localizedDescription
        }
        isLoading = false
    }

    private func executeTrashSelected() async {
        let targets = cleanupState.selectedAvailableItems
        guard cleanupState.canSubmit, !targets.isEmpty else { return }
        cleanupState.isSubmitting = true
        var trashedAny = false
        // Cache output existence checks per output_video_id (e.g. merge shares one output across all clips).
        var outputCheckCache: [Int: Result<Void, Error>] = [:]

        for (index, item) in targets.enumerated() {
            progressText = "正在核对并清理（\(index + 1)/\(targets.count)）：\(item.name)"

            guard let outputID = item.outputVideoID, outputID > 0 else {
                cleanupState.applyTrashResult(
                    videoID: item.videoID,
                    errorMessage: StudioSourceCleanupLogic.missingOutputMessage
                )
                continue
            }

            let outputStatus: Result<Void, Error>
            if let cached = outputCheckCache[outputID] {
                outputStatus = cached
            } else {
                do {
                    _ = try await api.fetchVideoDetail(id: outputID)
                    outputStatus = .success(())
                } catch {
                    outputStatus = .failure(error)
                }
                outputCheckCache[outputID] = outputStatus
            }

            if case .failure(let checkErr) = outputStatus {
                let isNotFound: Bool = {
                    guard let apiErr = checkErr as? APIError else { return false }
                    return apiErr.httpStatusCode == 404 || apiErr.errorCode == VideoEditErrorCode.videoNotFound
                }()
                let msg = isNotFound
                    ? StudioSourceCleanupLogic.missingOutputMessage
                    : "无法确认成品状态，未清理：\(checkErr.localizedDescription)"
                cleanupState.applyTrashResult(videoID: item.videoID, errorMessage: msg)
                continue
            }

            do {
                try await api.trashVideo(
                    id: item.videoID,
                    deleteFile: true,
                    sourceVersion: item.sourceVersion
                )
                cleanupState.applyTrashResult(videoID: item.videoID, errorMessage: nil)
                trashedAny = true
            } catch {
                cleanupState.applyTrashResult(videoID: item.videoID, errorMessage: error.localizedDescription)
            }
        }

        progressText = nil
        cleanupState.isSubmitting = false
        if trashedAny {
            onDidTrashAny()
        }
    }
}
