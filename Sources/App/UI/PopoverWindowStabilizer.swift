import AppKit
import SwiftUI

/// Keeps a `MenuBarExtra(.window)` hosting window anchored by its top edge and horizontal center
/// while its content dynamically resizes, preventing the popover from jumping vertically or drifting.
struct PopoverWindowStabilizer: NSViewRepresentable {
    func makeNSView(context: Context) -> StabilizerView {
        StabilizerView()
    }

    func updateNSView(_ nsView: StabilizerView, context: Context) {
        nsView.attachToCurrentWindowIfNeeded()
    }

    final class StabilizerView: NSView {
        private(set) static weak var activePopoverWindow: NSWindow?

        private weak var observedWindow: NSWindow?
        private var observers: [NSObjectProtocol] = []
        private var pinnedMaxY: CGFloat?
        private var pinnedMidX: CGFloat?
        private var isAdjusting = false

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            isHidden = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            detachObservers()
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            attachToCurrentWindowIfNeeded()
        }

        func attachToCurrentWindowIfNeeded() {
            guard window !== observedWindow else {
                if let window = observedWindow, window.isKeyWindow, pinnedMaxY == nil || pinnedMidX == nil {
                    captureAnchor(from: window)
                }
                return
            }

            detachObservers()
            observedWindow = window
            Self.activePopoverWindow = window

            guard let window else { return }

            let center = NotificationCenter.default
            observers = [
                center.addObserver(
                    forName: NSWindow.didBecomeKeyNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    self?.captureAnchor(from: window)
                },
                center.addObserver(
                    forName: NSWindow.didResizeNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    self?.enforceAnchor(for: window)
                },
                center.addObserver(
                    forName: NSWindow.didMoveNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    self?.enforceAnchor(for: window)
                },
                center.addObserver(
                    forName: NSWindow.didResignKeyNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    self?.resetAnchor()
                },
                center.addObserver(
                    forName: NSWindow.willCloseNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    self?.resetAnchor()
                },
            ]

            if window.isKeyWindow && window.isVisible {
                captureAnchor(from: window)
            }
        }

        private func detachObservers() {
            let center = NotificationCenter.default
            for observer in observers {
                center.removeObserver(observer)
            }
            observers.removeAll()
            resetAnchor()
        }

        private func captureAnchor(from window: NSWindow) {
            let frame = window.frame
            pinnedMaxY = frame.maxY
            pinnedMidX = frame.midX
        }

        private func resetAnchor() {
            pinnedMaxY = nil
            pinnedMidX = nil
        }

        private func enforceAnchor(for window: NSWindow) {
            guard !isAdjusting,
                  window.isVisible,
                  let pinnedMaxY,
                  let pinnedMidX else {
                return
            }

            let frame = window.frame
            guard abs(frame.maxY - pinnedMaxY) > 0.5 || abs(frame.midX - pinnedMidX) > 0.5 else {
                return
            }

            var originX = pinnedMidX - frame.width / 2
            var originY = pinnedMaxY - frame.height

            if let visibleFrame = window.screen?.visibleFrame {
                let minX = visibleFrame.minX
                let maxX = visibleFrame.maxX - frame.width
                if maxX >= minX {
                    originX = min(max(originX, minX), maxX)
                }
                let minY = visibleFrame.minY
                let maxY = visibleFrame.maxY - frame.height
                if maxY >= minY {
                    originY = min(max(originY, minY), maxY)
                }
            }

            guard abs(originX - frame.origin.x) > 0.5 || abs(originY - frame.origin.y) > 0.5 else {
                return
            }

            isAdjusting = true
            defer { isAdjusting = false }

            let corrected = NSRect(origin: NSPoint(x: originX, y: originY), size: frame.size)
            window.setFrame(corrected, display: true, animate: false)
        }
    }
}
