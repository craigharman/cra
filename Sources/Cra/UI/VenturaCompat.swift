import AppKit
import QuartzCore
import SwiftUI

/// Once-a-frame callbacks: a CADisplayLink on macOS 14 and later, a 60 Hz timer on Ventura,
/// which has no CADisplayLink. Callers read the same three members from either.
@objc protocol FrameTicker: NSObjectProtocol {
    var timestamp: CFTimeInterval { get }
    var targetTimestamp: CFTimeInterval { get }
    func invalidate()
}

@available(macOS 14.0, *)
extension CADisplayLink: FrameTicker {}

/// Ventura's stand-in for CADisplayLink. Like a display link it keeps its target until
/// invalidated; the frame it reports is the moment it fired, the next one 1/60 s later.
private final class TimerTicker: NSObject, FrameTicker {
    private static let interval = 1.0 / 60
    private var timer: Timer?
    private(set) var timestamp = CACurrentMediaTime()
    var targetTimestamp: CFTimeInterval { timestamp + Self.interval }

    init(target: AnyObject, selector: Selector) {
        super.init()
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [unowned self] _ in
            timestamp = CACurrentMediaTime()
            _ = target.perform?(selector, with: self)
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func invalidate() {
        timer?.invalidate()
        timer = nil
    }
}

extension NSView {
    /// Calls `selector` on `target` (with the ticker) every frame of this view's display, in
    /// the common run loop modes, until the ticker is invalidated.
    func startFrameTicker(target: AnyObject, selector: Selector) -> any FrameTicker {
        if #available(macOS 14.0, *) {
            let link = displayLink(target: target, selector: selector)
            link.add(to: .main, forMode: .common)
            return link
        }
        return TimerTicker(target: target, selector: selector)
    }
}

extension View {
    /// `.scrollIndicatorsFlash(onAppear:)` on macOS 14 and later; Ventura doesn't flash them.
    @ViewBuilder func scrollIndicatorsFlashIfAvailable(onAppear: Bool) -> some View {
        if #available(macOS 14.0, *) {
            scrollIndicatorsFlash(onAppear: onAppear)
        } else {
            self
        }
    }
}

extension NSWindow {
    /// NSView.startFrameTicker for the display this window is on.
    func startFrameTicker(target: AnyObject, selector: Selector) -> any FrameTicker {
        if #available(macOS 14.0, *) {
            let link = displayLink(target: target, selector: selector)
            link.add(to: .main, forMode: .common)
            return link
        }
        return TimerTicker(target: target, selector: selector)
    }
}

extension CASpringAnimation {
    /// `init(perceptualDuration:bounce:)` on macOS 14 and later. On Ventura, the same spring
    /// from mass 1, stiffness (2π/duration)² and damping 4π(1 − bounce)/duration (bounce ≥ 0).
    static func perceptual(duration: Double, bounce: Double) -> CASpringAnimation {
        if #available(macOS 14.0, *) {
            return CASpringAnimation(perceptualDuration: duration, bounce: bounce)
        }
        let spring = CASpringAnimation()
        spring.mass = 1
        spring.stiffness = pow(2 * .pi / duration, 2)
        spring.damping = 4 * .pi * (1 - bounce) / duration
        return spring
    }
}

extension View {
    /// `.buttonBorderShape(.roundedRectangle(radius:))` on macOS 14 and later; Ventura has only
    /// the system's own corner radius.
    @ViewBuilder func roundedButtonBorder(radius: CGFloat) -> some View {
        if #available(macOS 14.0, *) {
            buttonBorderShape(.roundedRectangle(radius: radius))
        } else {
            buttonBorderShape(.roundedRectangle)
        }
    }
}

extension View {
    /// `.presentationBackground(_:)` on macOS 13.3 and later; before that the popover keeps the
    /// system's own background.
    @ViewBuilder func presentationBackgroundIfAvailable(_ style: some ShapeStyle) -> some View {
        if #available(macOS 13.3, *) {
            presentationBackground(style)
        } else {
            self
        }
    }
}

extension NSRunningApplication {
    /// Brings the app forward. macOS 14 and later hand activation over cooperatively
    /// (`yieldActivation(to:)` first, then `activate(from:options:)`); Ventura activates it outright.
    func bringForward(yielding: Bool = false) {
        if #available(macOS 14.0, *) {
            if yielding { NSApp.yieldActivation(to: self) }
            activate(from: .current, options: [])
        } else {
            activate(options: [])
        }
    }
}

extension View {
    /// ↓ and ↑ while this field has the keyboard call `move(1)` and `move(-1)` instead of moving its text cursor.
    /// `.onKeyPress` on macOS 14 and later; Ventura has none, so a key-down monitor while `focused`.
    @ViewBuilder func onVerticalArrows(focused: Bool, _ move: @escaping (Int) -> Void) -> some View {
        if #available(macOS 14.0, *) {
            onKeyPress(.downArrow) { move(1); return .handled }
                .onKeyPress(.upArrow) { move(-1); return .handled }
        } else {
            background(VerticalArrowMonitor(active: focused, move: move))
        }
    }
}

/// Ventura's stand-in for `.onKeyPress(.downArrow/.upArrow)`: takes those keys in this view's window while active.
private struct VerticalArrowMonitor: NSViewRepresentable {
    let active: Bool
    let move: (Int) -> Void

    func makeNSView(context: Context) -> NSView { NSView(frame: .zero) }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.move = move
        context.coordinator.set(active: active, in: view)
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) { coordinator.set(active: false, in: view) }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor final class Coordinator {
        var move: (Int) -> Void = { _ in }
        private var monitor: Any?

        func set(active: Bool, in view: NSView) {
            if !active, let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard active, monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak view] event in
                guard let self, let window = view?.window, event.window === window,
                      event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return event }
                switch event.keyCode {
                case 125: self.move(1); return nil   // ↓
                case 126: self.move(-1); return nil  // ↑
                default: return event
                }
            }
        }
    }
}
