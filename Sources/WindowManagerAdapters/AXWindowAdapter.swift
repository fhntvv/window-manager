import AppKit
import ApplicationServices
import WindowManagerDomain

public final class AXWindowAdapter: WindowAccessPort, @unchecked Sendable {
    private let lock = NSLock()
    private var windowElements: [Int: AXUIElement] = [:]
    private var nextID: Int = 1
    private var lastUse: [Int: Int] = [:]
    private var useCounter: Int = 0
    private let screenInfo: any ScreenInfoPort & Sendable

    public init(screenInfo: any ScreenInfoPort & Sendable) {
        self.screenInfo = screenInfo
    }

    public func getFocusedWindow() -> WindowInfo? {
        // Use NSWorkspace as source of truth for foreground app — it works even
        // when Chrome's AX tree is lazy-uninitialized and the systemwide AX
        // query returns kAXErrorNoValue.
        guard let frontApp = NSWorkspace.shared.frontmostApplication else {
            Log.windowOps.error("getFocusedWindow failed: NSWorkspace has no frontmost application")
            return nil
        }
        let pid = frontApp.processIdentifier
        let bundle = frontApp.bundleIdentifier ?? "?"
        let name = frontApp.localizedName ?? "?"
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.5)

        var focusedWindow: CFTypeRef?
        let firstAXError = AXUIElementCopyAttributeValue(
            appElement,
            kAXFocusedWindowAttribute as CFString,
            &focusedWindow
        )
        var result = firstAXError

        var wake: FocusedWindowLogRecord.Wake?
        if firstAXError != .success {
            // Chrome / Chromium-based apps lazy-initialize their AX tree.
            // Set both wake-up flags and give Chromium time to populate.
            let manualAXWrite = AXUIElementSetAttributeValue(
                appElement,
                "AXManualAccessibility" as CFString,
                kCFBooleanTrue
            )
            let euiWrite = AXUIElementSetAttributeValue(
                appElement,
                "AXEnhancedUserInterface" as CFString,
                kCFBooleanTrue
            )
            usleep(100_000)
            result = AXUIElementCopyAttributeValue(
                appElement,
                kAXFocusedWindowAttribute as CFString,
                &focusedWindow
            )
            wake = .init(manualAXWrite: manualAXWrite, euiWrite: euiWrite, retryAXError: result)
        }

        func log(_ outcome: FocusedWindowLogRecord.Outcome) {
            emit(FocusedWindowLogRecord(
                pid: pid,
                bundle: bundle,
                name: name,
                firstAXError: firstAXError,
                wake: wake,
                outcome: outcome
            ))
        }

        guard result == .success else {
            log(.readFailed(callerTrusted: AXIsProcessTrusted()))
            return nil
        }
        guard let focusedWindow else {
            log(.missingFocusedWindow(callerTrusted: AXIsProcessTrusted()))
            return nil
        }

        let windowElement = focusedWindow as! AXUIElement
        switch windowInfo(from: windowElement) {
        case let .success(info):
            log(.ok)
            return info
        case let .failure(failure):
            log(.windowUnreadable(failure, callerTrusted: AXIsProcessTrusted()))
            return nil
        }
    }

    public func getVisibleWindows() -> [WindowInfo] {
        var unclaimed = Array(OnScreenWindowList.normalWindows().enumerated())
        var pids: [pid_t] = []
        for entry in unclaimed where !pids.contains(entry.element.pid) {
            pids.append(entry.element.pid)
        }

        var found: [(order: Int, info: WindowInfo)] = []
        for pid in pids {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.5)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
                  let elements = value as? [AXUIElement]
            else { continue }

            for element in elements {
                var subrole: CFTypeRef?
                guard AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole) == .success,
                      subrole as? String == kAXStandardWindowSubrole as String,
                      !getBoolAttribute(element, kAXMinimizedAttribute as String),
                      case let .success(probe) = buildWindowInfo(from: element, existingID: 0)
                else { continue }

                let frame = CGRect(origin: probe.position, size: probe.size)
                guard let match = unclaimed.firstIndex(where: {
                    $0.element.pid == pid && Self.isSameFrame($0.element.bounds, frame)
                }) else { continue }
                let order = unclaimed.remove(at: match).offset

                let info = WindowInfo(
                    ref: WindowManagerDomain.WindowRef(id: storeElement(element)),
                    position: probe.position,
                    size: probe.size,
                    screenID: probe.screenID,
                    isFullscreen: probe.isFullscreen
                )
                found.append((order, info))
            }
        }

        Log.windowOps.notice("getVisibleWindows: \(found.count) windows across \(pids.count) apps")
        return found.sorted { $0.order < $1.order }.map(\.info)
    }

    private static func isSameFrame(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 1 && abs(a.minY - b.minY) <= 1
            && abs(a.width - b.width) <= 1 && abs(a.height - b.height) <= 1
    }

    public func setWindowFrame(_ window: WindowManagerDomain.WindowRef, position: CGPoint, size: CGSize) -> Bool {
        lock.lock()
        let element = windowElements[window.id]
        lock.unlock()

        guard let element else {
            Log.windowOps.error("setWindowFrame failed: no element for window ref \(window.id)")
            return false
        }

        let start = DispatchTime.now()

        var pid: pid_t = 0
        let pidStatus = AXUIElementGetPid(element, &pid)
        let appEl: AXUIElement? = (pidStatus == .success && pid > 0)
            ? AXUIElementCreateApplication(pid)
            : nil

        // Bound AX message timeouts so a wedged target can't tie up this queue
        // (or hold the EUI=true restore hostage) for the 6s default.
        AXUIElementSetMessagingTimeout(element, 0.5)
        if let appEl {
            AXUIElementSetMessagingTimeout(appEl, 0.5)
        }

        let wasZoomed = getBoolAttribute(element, "AXZoomed")
        if wasZoomed {
            _ = setBoolAttribute(element, "AXZoomed", false)
        }

        let euiRead = appEl.map { readBoolAttribute($0, "AXEnhancedUserInterface") }
        let wasEUI = euiRead?.value ?? false
        var euiOffAXError = AXError.success
        if wasEUI, let appEl {
            euiOffAXError = setBoolAttribute(appEl, "AXEnhancedUserInterface", false)
            // Chromium rebuilds part of its AX tree on EUI flip; give it a tick.
            usleep(2_000)
        }
        // If the app process dies between here and the restore, EUI stays false
        // for the dead process — acceptable.

        var attempts: [WindowFrameLogRecord.Attempt] = []
        var ok = false
        for attempt in 0..<3 {
            if attempt > 0 {
                usleep(50_000)
            }

            let r1 = writePosition(element, position)
            let r2 = writeSize(element, size)
            let r3 = writePosition(element, position)
            attempts.append(.init(position: r1, size: r2, positionAgain: r3))

            if r1 == .success && r2 == .success && r3 == .success {
                ok = true
                break
            }
        }

        var flip: WindowFrameLogRecord.Flip?
        if wasEUI, let appEl {
            let restoreAXError = setBoolAttribute(appEl, "AXEnhancedUserInterface", true)
            flip = .init(offAXError: euiOffAXError, restoreAXError: restoreAXError)
        }

        let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000
        emit(WindowFrameLogRecord(
            pid: pid,
            pidAXError: pidStatus,
            eui: euiRead.map { .init(readAXError: $0.error, flip: flip) },
            wasZoomed: wasZoomed,
            attempts: attempts,
            ok: ok,
            elapsedMs: elapsedMs
        ))
        return ok
    }

    private func writePosition(_ element: AXUIElement, _ position: CGPoint) -> AXError {
        var pos = position
        guard let value = AXValueCreate(.cgPoint, &pos) else { return .failure }
        return AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value)
    }

    private func writeSize(_ element: AXUIElement, _ size: CGSize) -> AXError {
        var sz = size
        guard let value = AXValueCreate(.cgSize, &sz) else { return .failure }
        return AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value)
    }

    private func setBoolAttribute(_ element: AXUIElement, _ attribute: String, _ value: Bool) -> AXError {
        let cfValue: CFBoolean = value ? kCFBooleanTrue : kCFBooleanFalse
        return AXUIElementSetAttributeValue(element, attribute as CFString, cfValue)
    }

    private func emit(_ record: FocusedWindowLogRecord) {
        emit(record.message, isFailure: record.isFailure)
    }

    private func emit(_ record: WindowFrameLogRecord) {
        emit(record.message, isFailure: record.isFailure)
    }

    private func emit(_ message: String, isFailure: Bool) {
        if isFailure {
            Log.windowOps.error(message)
        } else {
            Log.windowOps.notice(message)
        }
    }

    public func getWindowInfo(_ window: WindowManagerDomain.WindowRef) -> WindowInfo? {
        lock.lock()
        let element = windowElements[window.id]
        lock.unlock()

        guard let element else { return nil }
        return try? buildWindowInfo(from: element, existingID: window.id).get()
    }

    private func windowInfo(from element: AXUIElement) -> Result<WindowInfo, AttributeReadFailure> {
        let id = storeElement(element)
        return buildWindowInfo(from: element, existingID: id)
    }

    private func buildWindowInfo(from element: AXUIElement, existingID: Int) -> Result<WindowInfo, AttributeReadFailure> {
        getPointAttribute(element, kAXPositionAttribute).flatMap { position in
            getSizeAttribute(element, kAXSizeAttribute).map { size in
                let isFullscreen = getBoolAttribute(element, "AXFullScreen")
                let screenID = screenInfo.screenContaining(point: position)?.id ?? 0

                return WindowInfo(
                    ref: WindowManagerDomain.WindowRef(id: existingID),
                    position: position,
                    size: size,
                    screenID: screenID,
                    isFullscreen: isFullscreen
                )
            }
        }
    }

    private func storeElement(_ element: AXUIElement) -> Int {
        lock.lock()
        defer { lock.unlock() }
        useCounter += 1
        if let known = windowElements.first(where: { CFEqual($0.value, element) }) {
            lastUse[known.key] = useCounter
            return known.key
        }
        let id = nextID
        nextID += 1
        windowElements[id] = element
        lastUse[id] = useCounter
        if windowElements.count > 256 {
            let keep = Set(lastUse.sorted { $0.value > $1.value }.prefix(128).map(\.key))
            windowElements = windowElements.filter { keep.contains($0.key) }
            lastUse = lastUse.filter { keep.contains($0.key) }
        }
        return id
    }

    private func getPointAttribute(_ element: AXUIElement, _ attribute: String) -> Result<CGPoint, AttributeReadFailure> {
        copyAXValue(element, attribute).flatMap { axValue in
            var point = CGPoint.zero
            guard AXValueGetValue(axValue, .cgPoint, &point) else { return .failure(.decodeFailed(attribute: attribute)) }
            return .success(point)
        }
    }

    private func getSizeAttribute(_ element: AXUIElement, _ attribute: String) -> Result<CGSize, AttributeReadFailure> {
        copyAXValue(element, attribute).flatMap { axValue in
            var size = CGSize.zero
            guard AXValueGetValue(axValue, .cgSize, &size) else { return .failure(.decodeFailed(attribute: attribute)) }
            return .success(size)
        }
    }

    private func copyAXValue(_ element: AXUIElement, _ attribute: String) -> Result<AXValue, AttributeReadFailure> {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard error == .success else { return .failure(.readFailed(attribute: attribute, error: error)) }
        guard let axValue = value else { return .failure(.missingValue(attribute: attribute)) }
        return .success(axValue as! AXValue)
    }

    private func getBoolAttribute(_ element: AXUIElement, _ attribute: String) -> Bool {
        readBoolAttribute(element, attribute).value
    }

    private func readBoolAttribute(_ element: AXUIElement, _ attribute: String) -> (value: Bool, error: AXError) {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard error == .success else {
            return (false, error)
        }
        return ((value as? Bool) ?? false, error)
    }

}
