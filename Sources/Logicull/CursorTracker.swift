import AppKit

/// Reports cursor movement between `start()` and `stop()`, for mice that can't report movement
/// themselves while the thumb button is held (the first MX Master).
final class CursorTracker {
    var onMove: ((Int, Int) -> Void)?
    private var monitors: [Any] = []

    func start() {
        stop()
        // Deltas rather than positions, so swipes work when the cursor is already at a screen edge.
        let report: (NSEvent) -> Void = { [weak self] event in
            guard let e = event.cgEvent else { return }
            self?.onMove?(Int(e.getIntegerValueField(.mouseEventDeltaX)), Int(e.getIntegerValueField(.mouseEventDeltaY)))
        }
        // The global monitor doesn't see events sent to our own windows; the local one does.
        let global = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: report)
        let local = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { report($0); return $0 }
        monitors = [global, local].compactMap { $0 }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }
}
