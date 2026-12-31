import AppKit

@MainActor
public extension NSScreen {
    static func screenUnderMouse() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return screens.first { $0.frame.contains(mouseLocation) }
    }

    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    var displayTarget: DisplayTarget? {
        guard let displayID else { return nil }
        return DisplayTarget(
            displayID: displayID,
            frame: frame,
            scaleFactor: backingScaleFactor
        )
    }
}
