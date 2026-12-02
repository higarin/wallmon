import AppKit

/// A borderless, click-through window that sits at the desktop (wallpaper) level of one display,
/// below the Finder's desktop icons, on every Space.
public final class DesktopWindow: NSWindow {
    /// The window level of the system wallpaper; desktop icons live 20 levels above it.
    public static let desktopLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))

    public init(frame: NSRect, background: NSColor) {
        super.init(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        level = Self.desktopLevel
        isOpaque = true
        backgroundColor = background
        hasShadow = false
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        isExcludedFromWindowsMenu = true
        hidesOnDeactivate = false
        canHide = false
        animationBehavior = .none
        // Windows are destroyed explicitly when their display goes away.
        isReleasedWhenClosed = false
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    // A borderless window would otherwise be pushed below the menu bar.
    public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
