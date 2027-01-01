import MetalKit

/// WindowServer can hold every drawable during a Spaces transition. Keep one
/// request in flight and replace its pending frame on each display tick.
@MainActor
final class LivePortraitDisplay: NSObject {
    // Acquire and submit off the main thread. View access and encoding
    // stay on the main actor.
    private struct Surface: @unchecked Sendable {
        let layer: CAMetalLayer
    }

    private let drawableQueue = DispatchQueue(label: "LivePortrait.drawable", qos: .userInteractive)
    // nextDrawable can block until a previously encoded frame is presented.
    // Its wait must never hold up the commit that releases a surface.
    private let submissionQueue = DispatchQueue(label: "LivePortrait.submit", qos: .userInteractive)
    private var surfaceGeneration: UInt64 = 0
    private var lastPresentation: CFTimeInterval = 0
    private var missedPresentation = false
    private var catchUpUntil: CFTimeInterval = 0
    private var presentationsInFlight = 0

    var catchingUp: Bool { CACurrentMediaTime() < catchUpUntil }
    private var pending = false
    private var latest: ((CAMetalDrawable) -> MTLCommandBuffer?)?

    // SwiftUI scales the layer during a spring. Reallocating its drawables
    // at each intermediate pixel size invalidates frames awaiting presentation.
    var renderSize: CGFloat = 0
    private var shrinkAfter: CFTimeInterval = 0

    private func sizeSurface(_ view: MTKView, window: NSWindow) {
        let pixels = ceil(renderSize * window.backingScaleFactor)
        guard pixels > 0 else { return }
        let now = CACurrentMediaTime()
        let size = CGSize(width: pixels, height: pixels)
        if pixels >= view.drawableSize.width { shrinkAfter = now + 0.40 }
        if size != view.drawableSize && (pixels > view.drawableSize.width || now >= shrinkAfter) {
            view.drawableSize = size
            // MTKView can defer the layer update to its next layout. The
            // worker acquires directly from this layer during the current tick.
            if let layer = view.layer as? CAMetalLayer, layer.drawableSize != size {
                layer.drawableSize = size
            }
        }
    }

    private weak var observedView: MTKView?

    func observeVisibility(of view: MTKView) {
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        surfaceGeneration &+= 1
        lastPresentation = 0
        catchUpUntil = 0
        presentationsInFlight = 0
        latest = nil
        missedPresentation = false
        observedView = view
        if let window = view.window {
            sizeSurface(view, window: window)
            center.addObserver(self, selector: #selector(visibilityChanged(_:)),
                               name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
    }

    @objc private func visibilityChanged(_ note: Notification) {
        guard let view = observedView, let window = view.window, note.object as? NSWindow === window else { return }
        // A surface requested before the transition can arrive after it.
        // Discard the old pose and immediately sample the current one on reveal.
        surfaceGeneration &+= 1
        lastPresentation = 0
        catchUpUntil = 0
        presentationsInFlight = 0
        latest = nil
        missedPresentation = false
        if window.occlusionState.contains(.visible), !view.isPaused {
            view.delegate?.draw(in: view)
        }
    }

    func request(for view: LivePortraitMTKView, draw: @escaping (CAMetalDrawable) -> MTLCommandBuffer?) {
        // Hidden Spaces may retain every drawable. Keep tracking on the view
        // clock, but never request or present a surface for an occluded window.
        guard let window = view.window, window.occlusionState.contains(.visible),
              let layer = view.layer as? CAMetalLayer else { return }
        latest = draw
        guard !pending else { return }
        // Apply the target only at acquisition boundaries. Changing the layer
        // while nextDrawable is in flight would discard that entire tick.
        sizeSurface(view, window: window)
        guard view.drawableSize.width > 0, view.drawableSize.height > 0 else { return }
        let refresh = window.screen?.maximumFramesPerSecond ?? 0
        let compact = view.drawableSize.width <= 192 && refresh >= 120
        let alignToRefresh = refresh == 120
        // Full-size rendering needs a spare drawable while the compositor
        // retains the previous two during a transition.
        let generation = surfaceGeneration
        let count = compact ? 2 : 3
        if layer.maximumDrawableCount != count { layer.maximumDrawableCount = count }
        let now = CACurrentMediaTime()
        let age = now - lastPresentation
        let period = 1.0 / 120
        // Switching the foreground app doesn't invalidate the display clock.
        // Only bypass pacing when presentation feedback is missing or stale.
        // At 40 or 30 fps a single late frame can leave us using the
        // previous timestamp for a full pose interval plus one refresh.
        // Its phase is still valid. Don't submit the next pose early.
        let poseInterval = 1.0 / Double(max(1, view.preferredFramesPerSecond))
        let recovering = missedPresentation || catchingUp || lastPresentation == 0 || age > poseInterval + period
        // Leave a drawable free during recovery and keep advancing the pose.
        // A presentation callback can submit the latest pose as soon as there
        // is room, without waiting for the next view tick.
        guard !alignToRefresh || compact || !recovering || presentationsInFlight < 2 else { return }
        pending = true
        // Prepare immediately, so a slow nextDrawable or main-queue hop
        // consumes the wait budget instead of shifting submission later.
        let remaining = period - age.truncatingRemainder(dividingBy: period)
        // At 40 fps a late presentation by two refreshes turns a 25 ms
        // interval into 41.7 ms. Submit those larger frames as soon as
        // encoding finishes. Keep normal pacing during full-rate motion.
        // Full-size draws showed fewer GPU stalls when submitted slightly
        // closer to refresh, with the same presentation cadence.
        let lead: CFTimeInterval = compact ? 0.000950 : 0.00175
        let wait = min(0.0027, max(0, remaining - lead))
        let pace = compact || view.preferredFramesPerSecond >= 60
        let deadline = alignToRefresh && pace && !recovering ? now + wait : 0
        let acquire = DispatchWorkItem { [weak self, weak view, weak window, surface = Surface(layer: layer)] in
            let drawable = surface.layer.nextDrawable()
            DispatchQueue.main.async {
                guard let self else { return }
                self.pending = false
                let frame = self.latest
                self.latest = nil
                guard let view, let window, view.window === window, view.layer === surface.layer,
                      window.occlusionState.contains(.visible), let drawable,
                      drawable.texture.width == Int(view.drawableSize.width),
                      drawable.texture.height == Int(view.drawableSize.height) else { return }

                let encodedAt = CACurrentMediaTime()
                guard let command = frame?(drawable) else { return }
                if alignToRefresh {
                    // A drawable or its feedback can outlive a Space. Only
                    // use timestamps for the window generation we drew.
                    let drawnGeneration = self.surfaceGeneration
                    let previousPresentation = self.lastPresentation
                    self.presentationsInFlight += 1
                    drawable.addPresentedHandler { [weak self, weak view, weak window] surface in
                        let time = surface.presentedTime
                        DispatchQueue.main.async {
                            guard let self, self.surfaceGeneration == drawnGeneration,
                                  let window, view?.window === window,
                                  window.occlusionState.contains(.visible) else { return }
                            self.presentationsInFlight -= 1
                            defer {
                                if let view, !self.pending, let frame = self.latest {
                                    self.request(for: view, draw: frame)
                                }
                            }
                            // A discarded drawable has no presentation time. Do not
                            // base the next request on a frame the user never saw.
                            if time == 0 {
                                if previousPresentation == self.lastPresentation { self.missedPresentation = true }
                                return
                            }
                            guard time > self.lastPresentation else { return }
                            // Several queued refreshes means the next pose needs
                            // to reach the compositor as soon as it is ready.
                            if time - encodedAt > 4 * period {
                                self.catchUpUntil = max(self.catchUpUntil, time + 0.25)
                            }
                            self.missedPresentation = false
                            self.lastPresentation = time
                        }
                    }
                }
                self.submit(command, at: generation == self.surfaceGeneration ? deadline : 0)
            }
        }
        if compact && !alignToRefresh {
            schedule(acquire, on: drawableQueue, after: 0.0017)
        } else {
            drawableQueue.async(execute: acquire)
        }
    }

    private func submit(_ command: MTLCommandBuffer, at deadline: CFTimeInterval) {
        let delay = deadline - CACurrentMediaTime()
        guard delay > 0 else {
            command.commit()
            return
        }
        // Preserve order if the next frame arrives before the timer fires.
        command.enqueue()
        schedule(DispatchWorkItem { command.commit() }, on: submissionQueue, after: delay)
    }

    private func schedule(_ work: DispatchWorkItem, on queue: DispatchQueue, after delay: CFTimeInterval) {
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.schedule(deadline: .now() + delay)
        timer.setEventHandler {
            timer.cancel()
            work.perform()
        }
        timer.resume()
    }
}
