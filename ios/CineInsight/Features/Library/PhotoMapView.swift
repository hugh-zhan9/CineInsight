import MapKit
import SwiftUI

/// Native dark-styled MapKit view displaying glowing amber-gold clustered photo pins
/// queried lazily as the camera region settles.
struct PhotoMapView: View {
    @Environment(MacFleet.self) private var fleet
    @Environment(APIClient.self) private var api
    @Environment(AppRouter.self) private var router

    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var clusters: [PhotoMapCluster] = []
    @State private var totalGeotagged: Int = 0
    @State private var favoritesOnly: Bool = false
    @State private var isLoading: Bool = false
    @State private var lastRegion: MKCoordinateRegion?

    @State private var activeCluster: PhotoMapCluster?
    @State private var clusterPhotos: [ImageCard] = []
    @State private var isLoadingCluster: Bool = false
    @State private var viewerPresentation: PhotoViewerPresentation?

    private struct PhotoViewerPresentation: Identifiable {
        let id = UUID()
        let images: [ImageCard]
        let initialIndex: Int
    }

    var body: some View {
        if fleet.mode == .merged {
            MergedPhotoMapView()
        } else {
            singleModeBody
        }
    }

    private var singleModeBody: some View {
        ZStack(alignment: .top) {
            Map(position: $cameraPosition) {
                ForEach(clusters) { cluster in
                    let coord = CLLocationCoordinate2D(latitude: cluster.latitude, longitude: cluster.longitude)
                    Annotation(cluster.label, coordinate: coord, anchor: .bottom) {
                        Button {
                            openCluster(cluster)
                        } label: {
                            clusterPin(cluster)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
            .preferredColorScheme(.dark)
            .onMapCameraChange(frequency: .onEnd) { context in
                lastRegion = context.region
                Task {
                    await fetchClusters(region: context.region)
                }
            }

            // Floating HUD overlay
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
                    Task { await fetchClusters(region: lastRegion) }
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
            await fetchClusters(region: nil)
        }
        .onChange(of: router.libraryRefreshToken) { _, _ in
            clusterPhotos.removeAll { router.isImageDeleted($0.id) }
            Task { await fetchClusters(region: lastRegion) }
        }
        .sheet(item: $activeCluster) { cluster in
            clusterSheet(cluster)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .fullScreenCover(item: $viewerPresentation) { presentation in
            PhotoViewerSheet(images: presentation.images, initialIndex: presentation.initialIndex) { updated in
                clusterPhotos = updated
            }
            .macSession(api.macID)
        }
    }

    private func clusterPin(_ cluster: PhotoMapCluster) -> some View {
        VStack(spacing: 2) {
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
                            path: router.versionedImagePath(thumb, imageID: cluster.coverImageID),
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

    private func clusterSheet(_ cluster: PhotoMapCluster) -> some View {
        NavigationStack {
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
                                    viewerPresentation = PhotoViewerPresentation(images: clusterPhotos, initialIndex: idx)
                                } label: {
                                    Color.clear
                                        .aspectRatio(1, contentMode: .fit)
                                        .overlay {
                                            PinnedAsyncImage(
                                                path: router.versionedImagePath(img.effectiveThumbPath, imageID: img.id),
                                                contentMode: .fill
                                            )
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
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { activeCluster = nil }
                        .foregroundStyle(CinemaTheme.amber)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Queries

    private func fetchClusters(region: MKCoordinateRegion?) async {
        isLoading = true
        defer { isLoading = false }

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

        do {
            let res = try await api.queryPhotoMap(req)
            clusters = res.clusters
            totalGeotagged = res.totalGeotagged
            if region == nil, let first = res.clusters.first {
                cameraPosition = .region(
                    MKCoordinateRegion(
                        center: CLLocationCoordinate2D(latitude: first.latitude, longitude: first.longitude),
                        span: MKCoordinateSpan(latitudeDelta: 12, longitudeDelta: 12)
                    )
                )
            }
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func openCluster(_ cluster: PhotoMapCluster) {
        activeCluster = cluster
        clusterPhotos = []
        isLoadingCluster = true
        Task {
            defer { isLoadingCluster = false }
            var req = PhotoMapClusterRequest(clusterKey: cluster.clusterKey, offset: 0, limit: 120)
            if let lastRegion {
                req.north = min(90, lastRegion.center.latitude + lastRegion.span.latitudeDelta / 2.0)
                req.south = max(-90, lastRegion.center.latitude - lastRegion.span.latitudeDelta / 2.0)
                req.east = min(180, lastRegion.center.longitude + lastRegion.span.longitudeDelta / 2.0)
                req.west = max(-180, lastRegion.center.longitude - lastRegion.span.longitudeDelta / 2.0)
            }
            do {
                let res = try await api.fetchPhotoMapCluster(req)
                clusterPhotos = res.items
            } catch {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }
}
