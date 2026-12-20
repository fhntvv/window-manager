import CoreGraphics
import Foundation

enum DockWindowLocator {

    static func frame() -> CGRect? {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        let dockLevel = Int(CGWindowLevelForKey(.dockWindow))
        let frames = windows.compactMap { window -> CGRect? in
            guard window[kCGWindowOwnerName as String] as? String == "Dock",
                  window[kCGWindowLayer as String] as? Int == dockLevel,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary
            else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
        return frames.count == 1 ? frames[0] : nil
    }
}
