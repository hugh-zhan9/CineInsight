import Metal
import QuartzCore
import UIKit

/// CAMetalLayer subclass hardened for MoltenVK + libmpv `gpu-next` on iOS.
/// - Guards against degenerate `drawableSize` (`<= 1`) during SwiftUI layout transitions.
/// - Ensures `wantsExtendedDynamicRangeContent` is always mutated safely on the main thread.
public final class MetalLayer: CAMetalLayer {
    public override init() {
        super.init()
        configureDefaults()
    }

    public override init(layer: Any) {
        super.init(layer: layer)
        configureDefaults()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureDefaults()
    }

    private func configureDefaults() {
        device = MTLCreateSystemDefaultDevice()
        pixelFormat = .bgra8Unorm
        framebufferOnly = true
        isOpaque = true
        contentsGravity = .resizeAspect
        contentsScale = UIScreen.main.scale
    }

    public override var drawableSize: CGSize {
        get { super.drawableSize }
        set {
            // MoltenVK/Vulkan swapchain creation fails if either dimension is <= 1 pixel.
            guard newValue.width > 1, newValue.height > 1 else {
                return
            }
            super.drawableSize = newValue
        }
    }

    public override var wantsExtendedDynamicRangeContent: Bool {
        get {
            super.wantsExtendedDynamicRangeContent
        }
        set {
            if Thread.isMainThread {
                super.wantsExtendedDynamicRangeContent = newValue
            } else {
                DispatchQueue.main.async { [weak self] in
                    self?.setWantsExtendedDynamicRangeOnMain(newValue)
                }
            }
        }
    }

    private func setWantsExtendedDynamicRangeOnMain(_ enabled: Bool) {
        super.wantsExtendedDynamicRangeContent = enabled
    }
}
