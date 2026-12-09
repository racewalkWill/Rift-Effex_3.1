//
//  PGLJogWheel.swift
//  RiftEffects
//
//  Created by Will on 12/9/26.
//  Copyright © 2026 Will Loew-Blosser. All rights reserved.
//

import UIKit

/// The pause jog wheel - a horizontal thumb wheel across the top of the image while
/// the animation is paused.
/// Touch anywhere on the wheel and drag right to step the animation forward, left to step
/// it backward. The distance from the touch down point sets the rate - a small drag steps
/// every 0.5 seconds, about 45% of the wheel width is the normal running speed.
/// The ridges keep rolling while the finger is held off center.
/// Releasing springs the wheel back to the center notch - the animation holds (paused).
/// The backward half is dimmed and does not move when canStepBackward answers false
/// (Ken Burns, Sequenced Filters or video in the stack).
@MainActor
class PGLJogWheel: UIControl {

    /// -1.0 (full backward) ... 0 (paused) ... 1.0 (full forward)
    private(set) var rate: Double = 0.0

    /// asked at the start of each drag - false limits the wheel to the forward half
    var canStepBackward: () -> Bool = { true }

    /// single step for VoiceOver increment/decrement - the wheel can not be held turned
    var singleStep: ((PGLStepDirection) -> Void)?

    static let wheelHeight: CGFloat = 44.0
    static let minWidth: CGFloat = 220.0
    static let maxWidth: CGFloat = 560.0
    /// fraction of the wheel width dragged from the touch down point for the full rate
    static let fullRateFraction: CGFloat = 0.45
    /// slow steps up to this rate tick a haptic - faster is a continuous roll
    static let maxTickStepsPerSecond = 8.0

    private let glassView = UIVisualEffectView(effect: UIGlassEffect())
    private let ridgeView = PGLJogWheelRidgeView()
    private let notchView = UIView()
    private let speedBar = UIView()
    private let backwardImage = UIImageView(image: UIImage(systemName: "backward.fill"))
    private let forwardImage = UIImageView(image: UIImage(systemName: "forward.fill"))

    private var backwardEnabled = true
    private var lastRateWasPaused = true
    private var displayLink: CADisplayLink?
    private var lastLinkTime: CFTimeInterval = 0.0
    private var lastJogStepCount = 0
    /// spring back to center - the ridge phase eases to the nearest ridge on the notch
    private var settlePhaseTarget: CGFloat?

    private let selectionFeedback = UISelectionFeedbackGenerator()
    private let stepFeedback = UIImpactFeedbackGenerator(style: .light)

    override init(frame: CGRect) {
        super.init(frame: frame)
        setUpViews()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUpViews()
    }

    private func setUpViews() {
        backgroundColor = .clear

        glassView.isUserInteractionEnabled = false
        glassView.clipsToBounds = true
        addSubview(glassView)

        ridgeView.isUserInteractionEnabled = false
        ridgeView.backgroundColor = .clear
        ridgeView.isOpaque = false
        addSubview(ridgeView)

        speedBar.isUserInteractionEnabled = false
        speedBar.layer.cornerRadius = 1.5
        addSubview(speedBar)

        notchView.isUserInteractionEnabled = false
        notchView.layer.cornerRadius = 1.0
        addSubview(notchView)

        let symbolConfiguration = UIImage.SymbolConfiguration(pointSize: 11.0, weight: .semibold)
        for anImage in [backwardImage, forwardImage] {
            anImage.preferredSymbolConfiguration = symbolConfiguration
            anImage.isUserInteractionEnabled = false
            anImage.contentMode = .center
            addSubview(anImage)
        }

        let wheelPan = UIPanGestureRecognizer(target: self, action: #selector(wheelPanAction(_:)))
        addGestureRecognizer(wheelPan)

        isAccessibilityElement = true
        accessibilityTraits = .adjustable
        accessibilityLabel = NSLocalizedString("Animation step", comment: "Pause jog wheel - steps the paused animation forward or backward")
        accessibilityHint = NSLocalizedString("Swipe up or down to step the animation forward or backward", comment: "Pause jog wheel VoiceOver hint")
        updateAccessibilityValue()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (wheel: PGLJogWheel, _) in
            wheel.updateColors()
        }
        updateColors()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glassView.frame = bounds
        glassView.layer.cornerRadius = bounds.height / 2

        // the end symbols sit inside the capsule ends, the ridges between them
        let symbolWidth: CGFloat = 30.0
        backwardImage.frame = CGRect(x: 4.0, y: 0, width: symbolWidth, height: bounds.height)
        forwardImage.frame = CGRect(x: bounds.maxX - symbolWidth - 4.0, y: 0, width: symbolWidth, height: bounds.height)
        ridgeView.frame = bounds.insetBy(dx: symbolWidth + 4.0, dy: 7.0)

        notchView.bounds = CGRect(x: 0, y: 0, width: 2.0, height: bounds.height - 6.0)
        notchView.center = CGPoint(x: bounds.midX, y: bounds.midY)
        layoutSpeedBar()
    }

    /// the bar grows from the center notch toward the drag direction
    private func layoutSpeedBar() {
        let halfWidth = ridgeView.bounds.width / 2
        let barLength = CGFloat(abs(rate)) * halfWidth
        let barX = rate < 0 ? bounds.midX - barLength : bounds.midX
        speedBar.frame = CGRect(x: barX, y: bounds.maxY - 7.0, width: barLength, height: 3.0)
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        updateColors()
    }

    private func updateColors() {
        let dimColor = UIColor.tertiaryLabel
        forwardImage.tintColor = tintColor
        backwardImage.tintColor = backwardEnabled ? tintColor : dimColor
        speedBar.backgroundColor = tintColor
        notchView.backgroundColor = tintColor
        ridgeView.ridgeColor = .label
        ridgeView.dimsBackwardHalf = !backwardEnabled
    }

    /// refresh the backward half for the current stack
    func refreshBackwardEnabled() {
        let enabled = canStepBackward()
        if enabled != backwardEnabled {
            backwardEnabled = enabled
            updateColors()
        }
    }

    // MARK: Dragging

    @objc func wheelPanAction(_ sender: UIPanGestureRecognizer) {
        switch sender.state {
            case .began:
                refreshBackwardEnabled()
                settlePhaseTarget = nil
                selectionFeedback.prepare()
                stepFeedback.prepare()
                lastJogStepCount = PGLAnimationClock.shared.jogStepCount
                startDisplayLink()
                sendActions(for: .editingDidBegin)
                setRate(fromDrag: sender.translation(in: self).x)
            case .changed:
                setRate(fromDrag: sender.translation(in: self).x)
            case .ended, .cancelled, .failed:
                springToCenter()
            default:
                break
        }
    }

    private func setRate(fromDrag dragX: CGFloat) {
        let fullRateDrag = max(bounds.width * PGLJogWheel.fullRateFraction, 1.0)
        var newRate = Double(max(-1.0, min(1.0, dragX / fullRateDrag)))
        if !backwardEnabled {
            newRate = max(0.0, newRate)
        }
        rate = newRate
        layoutSpeedBar()
        let isPaused = abs(rate) < PGLAnimationClock.jogDeadZone
        if isPaused != lastRateWasPaused {
            // a tick leaving or returning to the center hold
            selectionFeedback.selectionChanged()
            lastRateWasPaused = isPaused
        }
        updateAccessibilityValue()
        sendActions(for: .valueChanged)
    }

    /// jog wheel - letting go returns to the center hold
    private func springToCenter() {
        rate = 0.0
        lastRateWasPaused = true
        updateAccessibilityValue()
        sendActions(for: .valueChanged)
        sendActions(for: .editingDidEnd)
        settlePhaseTarget = ridgeView.nearestRestPhase()
        UIView.animate(withDuration: 0.35, delay: 0.0, usingSpringWithDamping: 0.6,
                       initialSpringVelocity: 0.0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.layoutSpeedBar()
        }
    }

    // MARK: Rolling ridges

    private func startDisplayLink() {
        if displayLink != nil { return }
        lastLinkTime = 0.0
        let link = CADisplayLink(target: self, selector: #selector(displayLinkTick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stopDisplayLink()  // the link retains its target
        }
    }

    override var isHidden: Bool {
        didSet {
            if isHidden {
                stopDisplayLink()
                rate = 0.0
                settlePhaseTarget = nil
                layoutSpeedBar()
            }
        }
    }

    @objc func displayLinkTick(_ link: CADisplayLink) {
        let elapsed = lastLinkTime > 0 ? min(link.timestamp - lastLinkTime, 0.1) : 0.0
        lastLinkTime = link.timestamp

        if let target = settlePhaseTarget {
            // released - ease the nearest ridge back onto the notch
            let remaining = target - ridgeView.phase
            if abs(remaining) < 0.001 {
                ridgeView.phase = target
                settlePhaseTarget = nil
                stopDisplayLink()
            } else {
                ridgeView.phase += remaining * min(1.0, CGFloat(elapsed) * 12.0)
            }
            return
        }

        let stepsPerSecond = PGLAnimationClock.stepsPerSecond(rate: rate)
        if stepsPerSecond > 0 {
            // roll at the step rate - half a ridge spacing per step, capped so fast
            // rates still read as rolling rather than a blur
            let ridgesPerSecond = min(stepsPerSecond * 0.5, 12.0)
            let direction: CGFloat = rate < 0 ? -1.0 : 1.0
            ridgeView.phase += direction * CGFloat(ridgesPerSecond * elapsed) * ridgeView.ridgeSpacing
        }

        let jogStepCount = PGLAnimationClock.shared.jogStepCount
        if jogStepCount != lastJogStepCount {
            lastJogStepCount = jogStepCount
            if stepsPerSecond > 0 && stepsPerSecond <= PGLJogWheel.maxTickStepsPerSecond {
                stepFeedback.impactOccurred(intensity: 0.6)
                    // a detent on each slow step
            }
        }
    }

    // MARK: Accessibility

    private func updateAccessibilityValue() {
        if abs(rate) < PGLAnimationClock.jogDeadZone {
            accessibilityValue = NSLocalizedString("Paused", comment: "Pause jog wheel value - animation holds")
        } else if rate < 0 {
            accessibilityValue = NSLocalizedString("Stepping backward", comment: "Pause jog wheel value - animation moves backward")
        } else {
            accessibilityValue = NSLocalizedString("Stepping forward", comment: "Pause jog wheel value - animation moves forward")
        }
    }

    override func accessibilityIncrement() {
        singleStep?(.forward)
    }

    override func accessibilityDecrement() {
        refreshBackwardEnabled()
        if backwardEnabled {
            singleStep?(.backward)
        }
    }
}

/// The ridges of the jog wheel drawn as a cylinder - ridges are evenly spaced around the
/// wheel, so they bunch up, thin and fade toward the ends.
@MainActor
class PGLJogWheelRidgeView: UIView {

    /// arc length between ridges in points measured at the wheel front
    let ridgeSpacing: CGFloat = 9.0

    /// roll position in points - moving it by ridgeSpacing moves every ridge to the next one
    var phase: CGFloat = 0.0 {
        didSet { setNeedsDisplay() }
    }

    var ridgeColor: UIColor = .label {
        didSet { setNeedsDisplay() }
    }

    /// the backward half is not available
    var dimsBackwardHalf = false {
        didSet { setNeedsDisplay() }
    }

    /// the phase that puts a ridge back on the center notch
    func nearestRestPhase() -> CGFloat {
        return (phase / ridgeSpacing).rounded() * ridgeSpacing
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(), bounds.width > 0
            else { return }
        let radius = bounds.width / 2
            // the visible face of the wheel spans -90°...90° of the cylinder
        let angleSpacing = ridgeSpacing / radius
        let phaseAngle = (phase / radius).truncatingRemainder(dividingBy: angleSpacing)
        let ridgeCount = Int((CGFloat.pi / 2) / angleSpacing) + 1
        let resolvedColor = ridgeColor.resolvedColor(with: traitCollection)

        for index in -ridgeCount ... ridgeCount {
            let angle = CGFloat(index) * angleSpacing + phaseAngle
            if abs(angle) >= CGFloat.pi / 2 { continue }
            let depth = cos(angle)  // 1 at the front, 0 at the ends
            let x = bounds.midX + radius * sin(angle)
            var alpha = 0.15 + 0.6 * depth
            if dimsBackwardHalf && x < bounds.midX {
                alpha *= 0.35
            }
            let lineHeight = bounds.height * (0.55 + 0.45 * depth)
            context.setStrokeColor(resolvedColor.withAlphaComponent(alpha).cgColor)
            context.setLineWidth(max(0.5, 1.5 * depth))
            context.move(to: CGPoint(x: x, y: bounds.midY - lineHeight / 2))
            context.addLine(to: CGPoint(x: x, y: bounds.midY + lineHeight / 2))
            context.strokePath()
        }
    }
}
