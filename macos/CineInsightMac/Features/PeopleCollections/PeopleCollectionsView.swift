import SwiftUI

enum PeopleCollectionsTab: String, CaseIterable, Identifiable {
    case people = "人物"
    case collections = "合集"
    var id: String { rawValue }
}

struct PeopleCollectionsView: View {
    @Environment(AppState.self) private var appState

    @State private var tab: PeopleCollectionsTab = .people
    @State private var searchText: String = ""
    @State private var people: [PersonItem] = []
    @State private var collections: [CollectionItem] = []
    @State private var selectedPersonDetail: PersonDetailResponse?
    @State private var selectedCollectionDetail: CollectionDetailResponse?
    @State private var isLoading = false

    // Create & inline edit state
    @State private var showCreateSheet = false
    @State private var createName = ""
    @State private var createSecondary = ""

    @State private var isEditingInline = false
    @State private var editPrimary = ""
    @State private var editSecondary = ""

    var body: some View {
        ZStack {
            CinemaTheme.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    ForEach(PeopleCollectionsTab.allCases) { item in
                        Button {
                            tab = item
                        } label: {
                            Text(item.rawValue)
                                .font(.system(size: 12.5, weight: tab == item ? .semibold : .medium))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .cinemaPill(active: tab == item)
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()

                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12))
                            .foregroundStyle(CinemaTheme.inkMuted)
                        TextField(tab == .people ? "筛选人物…" : "筛选合集…", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                    }
                    .padding(.horizontal, 11)
                    .frame(width: 200, height: 30)
                    .background(CinemaTheme.surfaceElevated)
                    .clipShape(Capsule())

                    Button {
                        createName = ""
                        createSecondary = ""
                        showCreateSheet = true
                    } label: {
                        Label(tab == .people ? "新建人物" : "新建合集", systemImage: "plus")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 13)
                            .frame(height: 30)
                            .cinemaPill(active: true)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 32)
                .padding(.vertical, 12)

                Divider().overlay(CinemaTheme.hairline)

                HSplitView {
                    leftListPane
                        .frame(minWidth: 260, idealWidth: 300, maxWidth: 360)

                    rightDetailPane
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .task { await loadList() }
        .onChange(of: tab) { _, _ in
            isEditingInline = false
            Task { await loadList() }
        }
        .onChange(of: searchText) { _, _ in
            Task { await loadList() }
        }
        .onChange(of: appState.libraryRefreshToken) { _, _ in
            Task { await loadList() }
        }
        .sheet(isPresented: $showCreateSheet) {
            createEntitySheet
        }
    }

    // MARK: - Left Master List

    private var leftListPane: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                if tab == .people {
                    if people.isEmpty && !isLoading {
                        Text("暂无人物")
                            .font(.system(size: 13))
                            .foregroundStyle(CinemaTheme.inkMuted)
                            .padding(.top, 40)
                    } else {
                        ForEach(people) { person in
                            let selected = selectedPersonDetail?.person.id == person.id
                            Button {
                                Task { await selectPerson(person.id) }
                            } label: {
                                HStack(spacing: 10) {
                                    RemoteAsyncImage(path: person.avatarThumbPath, contentMode: .fill) {
                                        ZStack {
                                            CinemaTheme.surfaceHighlight
                                            Image(systemName: "person.fill")
                                                .font(.system(size: 14))
                                                .foregroundStyle(CinemaTheme.inkMuted)
                                        }
                                    }
                                    .frame(width: 38, height: 38)
                                    .clipShape(Circle())

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(person.displayName)
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(CinemaTheme.inkPrimary)
                                            .lineLimit(1)
                                        HStack(spacing: 6) {
                                            if !person.originalName.isEmpty {
                                                Text(person.originalName).lineLimit(1)
                                            }
                                            Text("\(person.videoCount) 视频")
                                        }
                                        .font(CinemaTheme.caption(11))
                                        .foregroundStyle(CinemaTheme.inkSecondary)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(selected ? CinemaTheme.surfaceElevated : .clear)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(selected ? CinemaTheme.amberBorder : .clear, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else {
                    if collections.isEmpty && !isLoading {
                        Text("暂无合集")
                            .font(.system(size: 13))
                            .foregroundStyle(CinemaTheme.inkMuted)
                            .padding(.top, 40)
                    } else {
                        ForEach(collections) { col in
                            let selected = selectedCollectionDetail?.collection.id == col.id
                            Button {
                                Task { await selectCollection(col.id) }
                            } label: {
                                HStack(spacing: 10) {
                                    RemoteAsyncImage(path: col.coverThumbPath, contentMode: .fill) {
                                        ZStack {
                                            CinemaTheme.surfaceHighlight
                                            Image(systemName: "rectangle.stack.fill")
                                                .font(.system(size: 14))
                                                .foregroundStyle(CinemaTheme.amber.opacity(0.7))
                                        }
                                    }
                                    .frame(width: 48, height: 34)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(col.name)
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(CinemaTheme.inkPrimary)
                                            .lineLimit(1)
                                        Text("\(col.videoCount) 部影片")
                                            .font(CinemaTheme.caption(11))
                                            .foregroundStyle(CinemaTheme.inkSecondary)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(selected ? CinemaTheme.surfaceElevated : .clear)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(selected ? CinemaTheme.amberBorder : .clear, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(12)
        }
        .background(CinemaTheme.sidebar)
    }

    // MARK: - Right Detail + Inline Edit

    @ViewBuilder
    private var rightDetailPane: some View {
        if tab == .people, let detail = selectedPersonDetail {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    personHeaderCard(detail.person)

                    if detail.videos.isEmpty {
                        CinemaEmptyState(
                            icon: "film",
                            title: "该人物下暂无关联视频",
                            message: "可在影片详情中关联人物。"
                        )
                    } else {
                        CinemaSectionHeader(title: "相关影片", subtitle: "\(detail.videos.count) 部")
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 270), spacing: 16)], spacing: 18) {
                            ForEach(detail.videos) { video in
                                VideoPosterCard(
                                    video: video,
                                    landscape: true,
                                    onOpenDetail: { appState.openVideoDetail(videoID: video.id) }
                                )
                            }
                        }
                    }
                }
                .padding(24)
            }
        } else if tab == .collections, let detail = selectedCollectionDetail {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    collectionHeaderCard(detail.collection)

                    if detail.videos.isEmpty {
                        CinemaEmptyState(
                            icon: "rectangle.stack",
                            title: "该合集尚无影片",
                            message: "可在影片详情中添加影片至此合集。"
                        )
                    } else {
                        CinemaSectionHeader(title: "合集影片", subtitle: "\(detail.videos.count) 部")
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 270), spacing: 16)], spacing: 18) {
                            ForEach(detail.videos) { video in
                                VideoPosterCard(
                                    video: video,
                                    landscape: true,
                                    onOpenDetail: { appState.openVideoDetail(videoID: video.id) }
                                )
                            }
                        }
                    }
                }
                .padding(24)
            }
        } else {
            CinemaEmptyState(
                icon: tab == .people ? "person.2" : "rectangle.stack",
                title: tab == .people ? "选择一位人物" : "选择一个合集",
                message: "在左侧列表中浏览，或点击右上角「+」新建并随时内联编辑。"
            )
        }
    }

    private func personHeaderCard(_ person: PersonItem) -> some View {
        HStack(alignment: .top, spacing: 18) {
            RemoteAsyncImage(path: person.avatarThumbPath, contentMode: .fill) {
                ZStack {
                    CinemaTheme.surfaceHighlight
                    Image(systemName: "person.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(CinemaTheme.inkMuted)
                }
            }
            .frame(width: 78, height: 78)
            .clipShape(Circle())
            .overlay(Circle().stroke(CinemaTheme.hairlineBright, lineWidth: 1))

            VStack(alignment: .leading, spacing: 8) {
                if isEditingInline {
                    TextField("显示名称", text: $editPrimary)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 320)
                    TextField("原名 / 别名（可选）", text: $editSecondary)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 320)
                    HStack(spacing: 8) {
                        Button("保存") { Task { await saveInlinePerson(person.id) } }
                            .buttonStyle(.borderedProminent)
                            .tint(CinemaTheme.amber)
                        Button("取消") { isEditingInline = false }
                    }
                } else {
                    HStack(spacing: 10) {
                        Text(person.displayName)
                            .font(CinemaTheme.heroTitle(24))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                        Button {
                            editPrimary = person.displayName
                            editSecondary = person.originalName
                            isEditingInline = true
                        } label: {
                            Label("编辑", systemImage: "pencil")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(CinemaTheme.amberBright)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(CinemaTheme.amber.opacity(0.14))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    if !person.originalName.isEmpty {
                        Text(person.originalName)
                            .font(.system(size: 13))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                    Text("\(person.videoCount) 部影片 · \(person.imageCount) 张照片")
                        .font(CinemaTheme.caption(12))
                        .foregroundStyle(CinemaTheme.inkMuted)
                }
            }
            Spacer()
        }
        .padding(20)
        .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
    }

    private func collectionHeaderCard(_ col: CollectionItem) -> some View {
        HStack(alignment: .top, spacing: 18) {
            RemoteAsyncImage(path: col.coverThumbPath, contentMode: .fill) {
                ZStack {
                    CinemaTheme.surfaceHighlight
                    Image(systemName: "rectangle.stack.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(CinemaTheme.amber.opacity(0.75))
                }
            }
            .frame(width: 120, height: 78)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 8) {
                if isEditingInline {
                    TextField("合集名称", text: $editPrimary)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 360)
                    TextField("合集描述（可选）", text: $editSecondary)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 440)
                    HStack(spacing: 8) {
                        Button("保存") { Task { await saveInlineCollection(col.id) } }
                            .buttonStyle(.borderedProminent)
                            .tint(CinemaTheme.amber)
                        Button("取消") { isEditingInline = false }
                    }
                } else {
                    HStack(spacing: 10) {
                        Text(col.name)
                            .font(CinemaTheme.heroTitle(24))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                        Button {
                            editPrimary = col.name
                            editSecondary = col.description
                            isEditingInline = true
                        } label: {
                            Label("编辑", systemImage: "pencil")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(CinemaTheme.amberBright)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(CinemaTheme.amber.opacity(0.14))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    if !col.description.isEmpty {
                        Text(col.description)
                            .font(.system(size: 13))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                    Text("\(col.videoCount) 部影片")
                        .font(CinemaTheme.caption(12))
                        .foregroundStyle(CinemaTheme.inkMuted)
                }
            }
            Spacer()
        }
        .padding(20)
        .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
    }

    private var createEntitySheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tab == .people ? "新建人物" : "新建合集")
                .font(CinemaTheme.sectionTitle(18))
            TextField(tab == .people ? "人物显示名称" : "合集名称", text: $createName)
                .textFieldStyle(.roundedBorder)
            TextField(tab == .people ? "原名 / 别名（可选）" : "合集简介（可选）", text: $createSecondary)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("取消") { showCreateSheet = false }
                Button("创建") { Task { await submitCreate() } }
                    .buttonStyle(.borderedProminent)
                    .tint(CinemaTheme.amber)
                    .disabled(createName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 400)
        .background(CinemaTheme.surface)
    }

    // MARK: - API

    private func loadList() async {
        isLoading = true
        defer { isLoading = false }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if tab == .people {
            people = (try? await appState.api.fetchPeople(query: q, sort: "count")) ?? []
            if let currentID = selectedPersonDetail?.person.id, people.contains(where: { $0.id == currentID }) {
                await selectPerson(currentID)
            } else if let first = people.first {
                await selectPerson(first.id)
            } else {
                selectedPersonDetail = nil
            }
        } else {
            collections = (try? await appState.api.fetchCollections(query: q)) ?? []
            if let currentID = selectedCollectionDetail?.collection.id, collections.contains(where: { $0.id == currentID }) {
                await selectCollection(currentID)
            } else if let first = collections.first {
                await selectCollection(first.id)
            } else {
                selectedCollectionDetail = nil
            }
        }
    }

    private func selectPerson(_ id: Int) async {
        isEditingInline = false
        selectedPersonDetail = try? await appState.api.fetchPersonDetail(id: id)
    }

    private func selectCollection(_ id: Int) async {
        isEditingInline = false
        selectedCollectionDetail = try? await appState.api.fetchCollectionDetail(id: id)
    }

    private func submitCreate() async {
        let primary = createName.trimmingCharacters(in: .whitespacesAndNewlines)
        let secondary = createSecondary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !primary.isEmpty else { return }
        showCreateSheet = false
        do {
            if tab == .people {
                let created = try await appState.api.createPerson(displayName: primary, originalName: secondary)
                await loadList()
                await selectPerson(created.id)
                appState.showToast("已新建人物「\(created.displayName)」")
            } else {
                let created = try await appState.api.createCollection(name: primary, description: secondary)
                await loadList()
                await selectCollection(created.id)
                appState.showToast("已新建合集「\(created.name)」")
            }
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func saveInlinePerson(_ id: Int) async {
        let primary = editPrimary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !primary.isEmpty else { return }
        do {
            let updated = try await appState.api.updatePerson(id: id, displayName: primary, originalName: editSecondary.trimmingCharacters(in: .whitespacesAndNewlines))
            selectedPersonDetail?.person = updated
            isEditingInline = false
            await loadList()
            appState.showToast("人物资料已更新")
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func saveInlineCollection(_ id: Int) async {
        let primary = editPrimary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !primary.isEmpty else { return }
        do {
            let updated = try await appState.api.updateCollection(id: id, name: primary, description: editSecondary.trimmingCharacters(in: .whitespacesAndNewlines))
            selectedCollectionDetail?.collection = updated
            isEditingInline = false
            await loadList()
            appState.showToast("合集资料已更新")
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }
}
