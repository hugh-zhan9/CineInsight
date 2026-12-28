import UIKit

/// Manages programmatic real interface orientation changes (e.g. CinemaPlayerView landscape toggle)
/// while keeping the rest of the app free to use standard `.allButUpsideDown` orientations.
@MainActor
final class OrientationController {
    static let shared = OrientationController()

    private(set) var supportedOrientations: UIInterfaceOrientationMask = .allButUpsideDown
    private(set) var isForcedLandscape: Bool = false

    private init() {}

    var currentInterfaceIsLandscape: Bool? {
        activeWindowScene?.interfaceOrientation.isLandscape
    }

    func togglePlayerOrientation(fallbackIsLandscape: Bool) {
        let isLandscape = currentInterfaceIsLandscape ?? fallbackIsLandscape
        if isLandscape {
            switchToPortrait()
        } else {
            switchToLandscape()
        }
    }

    func switchToLandscape() {
        supportedOrientations = .landscape
        isForcedLandscape = true
        notifySupportedOrientationsChanged()
        requestGeometryUpdate(orientations: .landscapeRight)
    }

    func switchToPortrait() {
        supportedOrientations = .portrait
        isForcedLandscape = false
        notifySupportedOrientationsChanged()
        requestGeometryUpdate(orientations: .portrait)
    }

    func restoreDefaultOnPlayerExit() {
        let shouldReturnToPortrait = isForcedLandscape
        supportedOrientations = .allButUpsideDown
        isForcedLandscape = false
        notifySupportedOrientationsChanged()
        if shouldReturnToPortrait {
            requestGeometryUpdate(orientations: .portrait)
        }
    }

    private func notifySupportedOrientationsChanged() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                var vc = window.rootViewController
                while let current = vc {
                    current.setNeedsUpdateOfSupportedInterfaceOrientations()
                    vc = current.presentedViewController
                }
            }
        }
    }

    private func requestGeometryUpdate(orientations: UIInterfaceOrientationMask) {
        guard let windowScene = activeWindowScene else { return }
        let preferences = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: orientations)
        windowScene.requestGeometryUpdate(preferences) { _ in }
    }

    private var activeWindowScene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
    }
}
