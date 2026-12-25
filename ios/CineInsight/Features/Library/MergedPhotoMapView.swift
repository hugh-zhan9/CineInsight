import MapKit
import SwiftUI

/// Merged-mode Photo Map displaying clusters from all active Macs on one map;
/// tapping a cluster queries its owning Mac's session.
struct MergedPhotoMapView: View {
    @Environment(MacFleet.self) private var fleet
    @Environment(AppRouter.self) private var router

    private struct OwnedCluster: Identifiable, Hashable {
        let macID: String
        let cluster: PhotoMapCluster

        var id: String { "\(macID)::\(cluster.id)" }
    }

    private struct PhotoViewerPresentation: Identifiable {
        let id = UUID()
        let macID: String
        let images: [ImageCard]
        let initialIndex: Int
    }

    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var clusters: [OwnedCluster] = []
    @State private var totalGeotagged: Int = 0
    @State private var favoritesOnly: Bool = false
    @State private var isLoading: Bool = false
    @State private var lastRegion: MKCoordinateRegion?

    @State private var mapGeneration: UInt64 = 0
    @State private var mapTask: Task<Void, Never>?

    @State private var activeCluster: OwnedCluster?
    @State private var clusterPhotos: [ImageCard] = []
    @State private var isLoadingCluster: Bool = false
    @State private var clusterGeneration: UInt64 = 0
    @State private var clusterTask: Task<Void, Never>?
    @State private var viewerPresentation: PhotoViewerPresentation?

    var body: some View {
        ZStack(alignment: .top) {
            Map(position: $cameraPosition) {
                ForEach(clusters) { owned in
                    let coord = CLLocationCoordinate2D(
                        latitude: owned.cluster.latitude,
                        longitude: owned.cluster.longitude
                    )
                    Annotation(owned.cluster.label, coordinate: coord, anchor: .bottom) {
                        Button {
                            openCluster(owned)
                        } label: {
                            clusterPin(owned)
                        }
                        .buttonStyle(.plain)
                        .macSession(owned.macID)
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
            .preferredColorScheme(.dark)
            .onMapCameraChange(frequency: .onEnd) { context in
                lastRegion = context.region
                scheduleFetchClusters(region: context.region)
            }

            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "map.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(CinemaTheme.amber)
                    Text(totalGeotagged > 0 ? "\(totalGeotagged) 张带位置照片" : "照片足迹")
                        .font(CinemaTheme.metadata(12))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                    if isLoading {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(CinemaTheme.amber)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(CinemaTheme.hairlineBright, lineWidth: 1))

                Spacer()

                Button {
                    favoritesOnly.toggle()
                    scheduleFetchClusters(region: lastRegion)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: favoritesOnly ? "heart.fill" : "heart")
                            .font(.system(size: 11, weight: .semibold))
                        Text("仅收藏")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .cinemaPill(active: favoritesOnly)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
        }
        .task {
            scheduleFetchClusters(region: nil)
        }
        .onChange(of: router.libraryRefreshToken) { _, _ in
            if let activeCluster {
                clusterPhotos.removeAll { router.isImageDeleted($0.id, macID: activeCluster.macID) }
            }
            scheduleFetchClusters(region: lastRegion)
        }
        .onChange(of: fleet.mergedStatusIssues.map(\.macID)) { oldIDs, newIDs in
            if !Set(oldIDs).subtracting(newIDs).isEmpty {
                scheduleFetchClusters(region: lastRegion)
            }
        }
        .onChange(of: fleet.pairedMacs.map(\.macID)) { _, _ in
            scheduleFetchClusters(region: lastRegion)
        }
        .sheet(item: $activeCluster) { owned in
            clusterSheet(owned)
                .macSession(owned.macID)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .fullScreenCover(item: $viewerPresentation) { presentation in
            PhotoViewerSheet(images: presentation.images, initialIndex: presentation.initialIndex) { updated in
                clusterPhotos = updated
            }
            .macSession(presentation.macID)
        }
    }

    private func clusterPin(_ owned: OwnedCluster) -> some View {
        let cluster = owned.cluster
        return VStack(spacing: 2) {
            ZStack(alignment: .topTrailing) {
                let thumb = cluster.effectiveCoverThumbPath
                Group {
                    if thumb.isEmpty {
                        ZStack {
                            CinemaTheme.surfaceElevated
                            Image(systemName: "photo.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(CinemaTheme.amber)
                        }
                    } else {
                        PinnedAsyncImage(
                            path: router.versionedImagePath(thumb, imageID: cluster.coverImageID, macID: owned.macID),
                            contentMode: .fill
                        )
                    }
                }
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(CinemaTheme.amberGradient, lineWidth: 2)
                )
                .shadow(color: CinemaTheme.amber.opacity(0.45), radius: 10, y: 3)

                if cluster.count > 1 {
                    Text("\(cluster.count)")
                        .font(CinemaTheme.metadata(10))
                        .fontWeight(.bold)
                        .foregroundStyle(CinemaTheme.canvas)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(CinemaTheme.amberBright)
                        .clipShape(Capsule())
                        .offset(x: 6, y: -6)
                }
            }

            Image(systemName: "arrowtriangle.down.fill")
                .font(.system(size: 8))
                .foregroundStyle(CinemaTheme.amber)
                .offset(y: -2)
        }
    }

    private func clusterSheet(_ owned: OwnedCluster) -> some View {
        let cluster = owned.cluster
        return NavigationStack {
            Group {
                if isLoadingCluster && clusterPhotos.isEmpty {
                    VStack {
                        Spacer()
                        ProgressView("加载地点照片…")
                            .tint(CinemaTheme.amber)
                            .foregroundStyle(CinemaTheme.inkSecondary)
                        Spacer()
                    }
                } else if clusterPhotos.isEmpty {
                    CinemaEmptyState(
                        icon: "photo",
                        title: "暂无照片",
                        message: "该聚合点暂无匹配的图片记录。"
                    )
                } else {
                    ScrollView {
                        LazyVGrid(
                            columns: [
                                GridItem(.flexible(), spacing: 3),
                                GridItem(.flexible(), spacing: 3),
                                GridItem(.flexible(), spacing: 3)
                            ],
                            spacing: 3
                        ) {
                            ForEach(Array(clusterPhotos.enumerated()), id: \.element.id) { idx, img in
                                Button {
                                    viewerPresentation = PhotoViewerPresentation(
                                        macID: owned.macID,
                                        images: clusterPhotos,
                                        initialIndex: idx
                                    )
                                } label: {
                                    Color.clear
                                        .aspectRatio(1, contentMode: .fit)
                                        .overlay {
                                            PinnedAsyncImage(
                                                path: router.versionedImagePath(img.effectiveThumbPath, imageID: img.id, macID: owned.macID),
                                                contentMode: .fill
                                            )
                                            .rotationEffect(.degrees(Double(router.imageRotation(for: img.id, macID: owned.macID))))
                                        }
                                        .clipped()
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(3)
                    }
                }
            }
            .background(CinemaTheme.canvas.ignoresSafeArea())
            .navigationTitle(cluster.label.isEmpty ? "\(cluster.count) 张照片" : "\(cluster.label) · \(cluster.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    MacOriginBadge(macID: owned.macID)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") {
                        clusterTask?.cancel()
                        clusterTask = nil
                        activeCluster = nil
                    }
                    .foregroundStyle(CinemaTheme.amber)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Queries

    private func scheduleFetchClusters(region: MKCoordinateRegion?) {
        mapTask?.cancel()
        mapGeneration &+= 1
        let gen = mapGeneration
        let task = Task { @MainActor in
            await fetchClusters(region: region, generation: gen)
        }
        mapTask = task
    }

    private func fetchClusters(region: MKCoordinateRegion?, generation gen: UInt64) async {
        let sessions = fleet.queryableActiveSessions
        guard !sessions.isEmpty else {
            if mapGeneration == gen {
                clusters = []
                totalGeotagged = 0
                isLoading = false
            }
            return
        }

        isLoading = true
        defer {
            if mapGeneration == gen {
                isLoading = false
                mapTask = nil
            }
        }

        var req = PhotoMapQueryRequest(favorite: favoritesOnly ? true : nil)
        if let region {
            let halfLat = region.span.latitudeDelta / 2.0
            let halfLon = region.span.longitudeDelta / 2.0
            req.north = min(90, region.center.latitude + halfLat)
            req.south = max(-90, region.center.latitude - halfLat)
            req.east = min(180, region.center.longitude + halfLon)
            req.west = max(-180, region.center.longitude - halfLon)
            let zoom = max(1, min(18, Int((log2(360.0 / max(0.001, region.span.longitudeDelta))).rounded())))
            req.zoom = zoom
        }

        let queryReq = req
        let results: [(Int, String, PhotoMapResponse?)] = await withTaskGroup(of: (Int, String, PhotoMapResponse?).self) { group in
            for (idx, session) in sessions.enumerated() {
                let macID = session.macID
                let api = session.api
                group.addTask { @MainActor in
                    guard !Task.isCancelled else { return (idx, macID, nil) }
                    let res = try? await api.queryPhotoMap(queryReq)
                    return (idx, macID, res)
                }
            }
            var collected: [(Int, String, PhotoMapResponse?)] = []
            for await item in group {
                collected.append(item)
            }
            return collected.sorted { $0.0 < $1.0 }
        }

        guard mapGeneration == gen, !Task.isCancelled else { return }

        var mergedClusters: [OwnedCluster] = []
        var summedGeotagged = 0
        for (_, macID, res) in results {
            guard let res else { continue }
            summedGeotagged += res.totalGeotagged
            for cluster in res.clusters {
                mergedClusters.append(OwnedCluster(macID: macID, cluster: cluster))
            }
        }

        clusters = mergedClusters
        totalGeotagged = summedGeotagged
        if region == nil, let first = mergedClusters.first {
            cameraPosition = .region(
                MKCoordinateRegion(
                    center: CLLocationCoordinate2D(latitude: first.cluster.latitude, longitude: first.cluster.longitude),
                    span: MKCoordinateSpan(latitudeDelta: 12, longitudeDelta: 12)
                )
            )
        }
    }

    private func openCluster(_ owned: OwnedCluster) {
        clusterTask?.cancel()
        clusterGeneration &+= 1
        let gen = clusterGeneration
        activeCluster = owned
        clusterPhotos = []
        isLoadingCluster = true

        guard let session = fleet.session(for: owned.macID) else {
            isLoadingCluster = false
            router.showToast("该地点所属的 Mac 已移除", isError: true)
            return
        }

        var req = PhotoMapClusterRequest(clusterKey: owned.cluster.clusterKey, offset: 0, limit: 120)
        if let lastRegion {
            req.north = min(90, lastRegion.center.latitude + lastRegion.span.latitudeDelta / 2.0)
            req.south = max(-90, lastRegion.center.latitude - lastRegion.span.latitudeDelta / 2.0)
            req.east = min(180, lastRegion.center.longitude + lastRegion.span.longitudeDelta / 2.0)
            req.west = max(-180, lastRegion.center.longitude - lastRegion.span.longitudeDelta / 2.0)
        }

        let targetAPI = session.api
        let macID = owned.macID
        let task = Task { @MainActor in
            defer {
                if clusterGeneration == gen {
                    isLoadingCluster = false
                    clusterTask = nil
                }
            }
            do {
                let res = try await targetAPI.fetchPhotoMapCluster(req)
                guard clusterGeneration == gen, !Task.isCancelled else { return }
                clusterPhotos = res.items.filter { !router.isImageDeleted($0.id, macID: macID) }
            } catch is CancellationError {
                return
            } catch {
                guard clusterGeneration == gen, !Task.isCancelled else { return }
                router.showToast(error.localizedDescription, isError: true)
            }
        }
        clusterTask = task
    }
}
