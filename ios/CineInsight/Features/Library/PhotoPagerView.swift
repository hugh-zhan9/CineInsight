import SwiftUI
import UIKit

struct PhotoPagerItem: Equatable {
    let id: Int
    let path: String
    let rotationDegrees: Int
}

struct PhotoPagerView: UIViewRepresentable {
    let items: [PhotoPagerItem]
    let currentIndex: Int
    let jumpToken: Int
    let animateNextJump: Bool
    let api: APIClient
    let isDismissGestureEnabled: Bool
    let onIndexChanged: (Int) -> Void
    let onSingleTap: () -> Void
    let onZoomStateChanged: (Bool) -> Void
    let onDismissDragChanged: (CGFloat, Bool) -> Void
    let onDismissTriggered: () -> Void

    func makeUIView(context: Context) -> PhotoPagerContainerView {
        PhotoPagerContainerView(configuration: self)
    }

    func updateUIView(_ view: PhotoPagerContainerView, context: Context) {
        view.update(self)
    }
}

final class PhotoPagerContainerView: UIView, UICollectionViewDataSource, UICollectionViewDelegate, UIGestureRecognizerDelegate {
    private let flowLayout: UICollectionViewFlowLayout
    private let collectionView: UICollectionView
    private let dismissPan = UIPanGestureRecognizer()
    private var configuration: PhotoPagerView
    private var displayedItems: [PhotoPagerItem]
    private var settledIndex: Int
    private var lastHandledJumpToken: Int
    private var lastBoundsSize: CGSize = .zero
    private var pendingUpdate: (items: [PhotoPagerItem], targetIndex: Int, jumpToken: Int, animateJump: Bool)?

    private var pageWidth: CGFloat { collectionView.bounds.width }
    private var isInteracting: Bool {
        collectionView.isTracking || collectionView.isDragging || collectionView.isDecelerating
    }
    private var currentCell: PhotoPageCell? {
        collectionView.cellForItem(at: IndexPath(item: settledIndex, section: 0)) as? PhotoPageCell
    }
    private var isCurrentPageZoomed: Bool { currentCell?.isZoomed ?? false }

    init(configuration: PhotoPagerView) {
        self.configuration = configuration
        displayedItems = configuration.items
        settledIndex = max(0, min(configuration.currentIndex, configuration.items.count - 1))
        lastHandledJumpToken = configuration.jumpToken

        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        layout.sectionInset = .zero
        flowLayout = layout
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: .zero)

        backgroundColor = .black
        collectionView.backgroundColor = .black
        collectionView.isPagingEnabled = true
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.showsVerticalScrollIndicator = false
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.alwaysBounceHorizontal = false
        collectionView.bounces = true
        collectionView.decelerationRate = .normal
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(PhotoPageCell.self, forCellWithReuseIdentifier: PhotoPageCell.reuseIdentifier)
        addSubview(collectionView)

        dismissPan.addTarget(self, action: #selector(handleDismissPan(_:)))
        dismissPan.delegate = self
        dismissPan.maximumNumberOfTouches = 1
        addGestureRecognizer(dismissPan)
        collectionView.panGestureRecognizer.require(toFail: dismissPan)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != lastBoundsSize, bounds.width > 0, bounds.height > 0 else { return }
        lastBoundsSize = bounds.size
        UIView.performWithoutAnimation {
            flowLayout.itemSize = bounds.size
            flowLayout.invalidateLayout()
            collectionView.frame = bounds
            collectionView.layoutIfNeeded()
            collectionView.setContentOffset(CGPoint(x: CGFloat(settledIndex) * pageWidth, y: 0), animated: false)
        }
    }

    func update(_ configuration: PhotoPagerView) {
        self.configuration = configuration
        let items = configuration.items
        let jumpToken = configuration.jumpToken

        guard items != displayedItems || jumpToken != lastHandledJumpToken else {
            pendingUpdate = nil
            return
        }
        if isInteracting {
            pendingUpdate = (items, configuration.currentIndex, jumpToken, configuration.animateNextJump)
        } else {
            pendingUpdate = nil
            applyUpdate(items, targetIndex: configuration.currentIndex, jumpToken: jumpToken,
                        animateJump: configuration.animateNextJump)
        }
    }

    private func applyUpdate(_ items: [PhotoPagerItem], targetIndex: Int, jumpToken: Int, animateJump: Bool) {
        let clamped = max(0, min(targetIndex, items.count - 1))
        if items != displayedItems {
            if items.count > displayedItems.count && items.starts(with: displayedItems) {
                let addedIndexPaths = (displayedItems.count..<items.count).map { IndexPath(item: $0, section: 0) }
                collectionView.performBatchUpdates {
                    displayedItems = items
                    collectionView.insertItems(at: addedIndexPaths)
                }
            } else if items.map(\.id) == displayedItems.map(\.id) {
                let oldItems = displayedItems
                displayedItems = items
                for indexPath in collectionView.indexPathsForVisibleItems where items[indexPath.item] != oldItems[indexPath.item] {
                    if let cell = collectionView.cellForItem(at: indexPath) as? PhotoPageCell {
                        cell.configure(with: items[indexPath.item], api: configuration.api)
                    }
                }
            } else {
                displayedItems = items
                lastHandledJumpToken = jumpToken
                settledIndex = clamped
                UIView.performWithoutAnimation {
                    collectionView.reloadData()
                    collectionView.layoutIfNeeded()
                    collectionView.setContentOffset(CGPoint(x: CGFloat(clamped) * pageWidth, y: 0), animated: false)
                    collectionView.visibleCells.forEach { ($0 as? PhotoPageCell)?.resetZoom() }
                }
                updateZoomState()
                return
            }
        }

        if jumpToken != lastHandledJumpToken {
            if !animateJump {
                currentCell?.resetZoom()
            }
            lastHandledJumpToken = jumpToken
            settledIndex = clamped
            collectionView.setContentOffset(
                CGPoint(x: CGFloat(clamped) * pageWidth, y: 0),
                animated: animateJump && pageWidth > 0
            )
            resetInactiveZoom(keeping: clamped)
            updateZoomState()
        }
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        displayedItems.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: PhotoPageCell.reuseIdentifier, for: indexPath) as! PhotoPageCell
        cell.configure(with: displayedItems[indexPath.item], api: configuration.api)
        cell.onSingleTap = { [weak self] in self?.configuration.onSingleTap() }
        cell.onZoomStateChanged = { [weak self, weak cell] _ in
            guard let self, let cell, cell === self.currentCell else { return }
            self.updateZoomState()
        }
        return cell
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        handleScrollSettled()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            handleScrollSettled()
        }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        handleScrollSettled()
    }

    private func handleScrollSettled() {
        guard pageWidth > 0, !displayedItems.isEmpty else { return }
        let offset = collectionView.contentOffset.x
        let targetPage = max(0, min(Int(round(offset / pageWidth)), displayedItems.count - 1))
        let targetOffset = CGFloat(targetPage) * pageWidth
        if abs(offset - targetOffset) > 0.5 {
            collectionView.setContentOffset(CGPoint(x: targetOffset, y: 0), animated: true)
            return
        }

        resetInactiveZoom(keeping: targetPage)
        if targetPage != settledIndex {
            settledIndex = targetPage
            // A queued jump already changed the selection in SwiftUI.
            if (pendingUpdate?.jumpToken ?? lastHandledJumpToken) == lastHandledJumpToken {
                configuration.onIndexChanged(targetPage)
            }
        }
        if let pendingUpdate {
            self.pendingUpdate = nil
            applyUpdate(pendingUpdate.items, targetIndex: pendingUpdate.targetIndex,
                        jumpToken: pendingUpdate.jumpToken, animateJump: pendingUpdate.animateJump)
        }
        updateZoomState()
    }

    private func resetInactiveZoom(keeping index: Int) {
        for indexPath in collectionView.indexPathsForVisibleItems where indexPath.item != index {
            (collectionView.cellForItem(at: indexPath) as? PhotoPageCell)?.resetZoom()
        }
    }

    private func updateZoomState() {
        if dismissPan.state != .began && dismissPan.state != .changed {
            collectionView.isScrollEnabled = !isCurrentPageZoomed
        }
        // Reconfiguring a visible cell can reset zoom during updateUIView.
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.configuration.onZoomStateChanged(self.isCurrentPageZoomed)
        }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === dismissPan else { return super.gestureRecognizerShouldBegin(gestureRecognizer) }
        let referenceView = window ?? superview ?? self
        let velocity = dismissPan.velocity(in: referenceView)
        return configuration.isDismissGestureEnabled && !isCurrentPageZoomed
            && !collectionView.isDragging && !collectionView.isDecelerating
            && velocity.y > 0 && velocity.y > abs(velocity.x) * 1.4
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }

    @objc private func handleDismissPan(_ pan: UIPanGestureRecognizer) {
        let referenceView = window ?? superview ?? self
        let dragY = max(0, pan.translation(in: referenceView).y)
        switch pan.state {
        case .began:
            collectionView.isScrollEnabled = false
            configuration.onDismissDragChanged(dragY, true)
        case .changed:
            configuration.onDismissDragChanged(dragY, true)
        case .ended:
            if dragY > 105 || pan.velocity(in: referenceView).y > 900 {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                configuration.onDismissTriggered()
            } else {
                collectionView.isScrollEnabled = true
                configuration.onDismissDragChanged(0, false)
            }
        case .cancelled, .failed:
            collectionView.isScrollEnabled = true
            configuration.onDismissDragChanged(0, false)
        default:
            break
        }
    }
}

private final class PhotoPageCell: UICollectionViewCell, UIScrollViewDelegate {
    static let reuseIdentifier = "PhotoPageCell"

    var onSingleTap: (() -> Void)?
    var onZoomStateChanged: ((Bool) -> Void)?
    var isZoomed: Bool { scrollView.zoomScale > 1.02 }

    private let scrollView = UIScrollView()
    private let imageContainerView = UIView()
    private let imageView = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let messageLabel = UILabel()
    private var loadTask: Task<Void, Never>?
    private var rotationDegrees: Int = 0
    private var fittedBoundsSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .black
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 5
        scrollView.bouncesZoom = true
        scrollView.clipsToBounds = true
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.delegate = self
        scrollView.panGestureRecognizer.isEnabled = false
        imageView.contentMode = .scaleAspectFit
        contentView.addSubview(scrollView)
        scrollView.addSubview(imageContainerView)
        imageContainerView.addSubview(imageView)

        spinner.color = UIColor(CinemaTheme.amber)
        spinner.hidesWhenStopped = true
        messageLabel.font = .systemFont(ofSize: 12)
        messageLabel.textColor = UIColor(CinemaTheme.inkSecondary)
        let status = UIStackView(arrangedSubviews: [spinner, messageLabel])
        status.axis = .vertical
        status.alignment = .center
        status.spacing = 12
        status.isUserInteractionEnabled = false
        status.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(status)
        NSLayoutConstraint.activate([
            status.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            status.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)
        ])

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap))
        singleTap.require(toFail: doubleTap)
        scrollView.addGestureRecognizer(doubleTap)
        scrollView.addGestureRecognizer(singleTap)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scrollView.frame = contentView.bounds
        if scrollView.zoomScale == 1 && fittedBoundsSize != scrollView.bounds.size {
            fitImage()
        } else {
            centerZoomContent()
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadTask?.cancel()
        loadTask = nil
        onSingleTap = nil
        onZoomStateChanged = nil
        resetZoom()
        imageView.image = nil
        spinner.stopAnimating()
        messageLabel.text = nil
    }

    func configure(with item: PhotoPagerItem, api: APIClient) {
        loadTask?.cancel()
        loadTask = nil
        resetZoom()
        rotationDegrees = item.rotationDegrees
        if let image = api.imageCache.cachedImage(for: item.path) {
            display(image)
        } else {
            imageView.image = nil
            messageLabel.text = "加载高清原图…"
            spinner.startAnimating()
            loadTask = Task { [weak self] in
                let image = await api.imageCache.image(for: item.path, using: api)
                guard !Task.isCancelled, let self else { return }
                self.loadTask = nil
                if let image {
                    self.display(image)
                } else {
                    self.spinner.stopAnimating()
                    self.messageLabel.text = "图片加载失败"
                }
            }
        }
    }

    private func display(_ image: UIImage) {
        imageView.image = image
        spinner.stopAnimating()
        messageLabel.text = nil
        fitImage()
    }

    private func fitImage() {
        let size = scrollView.bounds.size
        guard let image = imageView.image, size.width > 0, size.height > 0 else { return }
        fittedBoundsSize = size
        let isQuarterTurn = rotationDegrees % 180 != 0
        let rotatedSize = isQuarterTurn ? CGSize(width: image.size.height, height: image.size.width) : image.size
        guard rotatedSize.width > 0, rotatedSize.height > 0 else { return }
        let scale = min(size.width / rotatedSize.width, size.height / rotatedSize.height)
        let fittedSize = CGSize(width: rotatedSize.width * scale, height: rotatedSize.height * scale)
        imageContainerView.bounds = CGRect(origin: .zero, size: fittedSize)
        imageView.transform = .identity
        imageView.bounds = CGRect(
            x: 0, y: 0,
            width: isQuarterTurn ? fittedSize.height : fittedSize.width,
            height: isQuarterTurn ? fittedSize.width : fittedSize.height
        )
        imageView.center = CGPoint(x: fittedSize.width / 2, y: fittedSize.height / 2)
        imageView.transform = CGAffineTransform(rotationAngle: CGFloat(rotationDegrees) * .pi / 180)
        scrollView.contentSize = fittedSize
        centerZoomContent()
    }

    private func centerZoomContent() {
        imageContainerView.center = CGPoint(
            x: max(scrollView.contentSize.width, scrollView.bounds.width) / 2,
            y: max(scrollView.contentSize.height, scrollView.bounds.height) / 2
        )
    }

    func resetZoom() {
        scrollView.setZoomScale(1, animated: false)
        scrollView.setContentOffset(.zero, animated: false)
        scrollView.panGestureRecognizer.isEnabled = false
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        imageView.image == nil ? nil : imageContainerView
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        if scrollView.zoomScale == 1 && fittedBoundsSize != scrollView.bounds.size {
            fitImage()
        }
        centerZoomContent()
        scrollView.panGestureRecognizer.isEnabled = isZoomed
        onZoomStateChanged?(isZoomed)
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        if scale < 1.05 && scale != 1 {
            scrollView.setZoomScale(1, animated: true)
        }
    }

    @objc private func handleSingleTap() {
        onSingleTap?()
    }

    @objc private func handleDoubleTap(_ tap: UITapGestureRecognizer) {
        guard imageView.image != nil else { return }
        if scrollView.zoomScale > 1.05 {
            scrollView.setZoomScale(1, animated: true)
        } else {
            let center = tap.location(in: imageContainerView)
            let width = scrollView.bounds.width / 2.5
            let height = scrollView.bounds.height / 2.5
            let rect = CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
            scrollView.zoom(to: rect, animated: true)
        }
    }
}
