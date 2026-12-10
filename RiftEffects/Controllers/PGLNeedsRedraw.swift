//
//  PGLNeedsRedraw.swift
//  RiftEffects
//
//  Created by Will on 1/15/23.
//  Copyright © 2023 Will Loew-Blosser. All rights reserved.
//

import Foundation
import Combine
import os

let PGLRedrawParmControllerOpenNotification = NSNotification.Name(rawValue: "PGLRedrawParmControllerOpenNotification")
let PGLRedrawFilterChange = NSNotification.Name(rawValue: "PGLRedrawFilterChange")
/// a filter's PGLParmMapping changed - the point parms now map to other view positions
let PGLParmMappingChange = NSNotification.Name(rawValue: "PGLParmMappingChange")
let PGLTransitionExists = NSNotification.Name(rawValue: "PGLTransitionExists")
let PGLVaryTimerRunning = NSNotification.Name(rawValue: "PGLVaryTimerRunning")
let PGLResetNeedsRedraw = NSNotification.Name(rawValue: "PGLResetNeedsRedraw")
/// Trash 'Remove Images' - animation state is .none until an image input is added
let PGLClearAnimationState = NSNotification.Name(rawValue: "PGLClearAnimationState")
/// an image parm has new image input - ends the PGLClearAnimationState .none
let PGLImageInputAdded = NSNotification.Name(rawValue: "PGLImageInputAdded")
let PGLPauseAnimation = NSNotification.Name(rawValue: "PGLPauseAnimation")
let PGLAnimationStateChanged = NSNotification.Name(rawValue: "PGLAnimationStateChanged")
let PGLImageViewWillAppear = NSNotification.Name(rawValue: "PGLImageViewWillAppear")


enum PGLAnimationState {
    case none
    case running
    case paused
}

/// direction of one animation step - the filter addFilterStepTime() and
/// attribute addAnimationStepTime(direction:) move forward, backward or hold
enum PGLStepDirection: Int {
    case backward = -1
    case hold = 0
    case forward = 1
}

/// Answers the direction of the animation steps.
/// Running - every evaluation steps forward (the behavior before the pause jog dial).
/// Paused - nothing steps; a parm edit still redraws the image at the held animation position.
/// Jog - the pause jog dial is turned; steps forward or backward at the dial rate.
/// A jog step only happens inside a Renderer frame (beginFrame ... endFrame) so other
/// evaluations of the stack (thumbnails, black output checks) do not move the animation.
@MainActor
final class PGLAnimationClock {
    static let shared = PGLAnimationClock()

    enum Mode: Equatable {
        case running
        case paused
        /// rate -1.0...1.0 from the jog dial, zero is paused
        case jog(rate: Double)
    }

    var mode = Mode.running {
        didSet {
            if case .jog = mode {
                if case .jog = oldValue { return }
                // a new turn of the dial - the first step is on the next frame
                stepAccumulator = 1.0
                lastFrameTime = 0.0
                return
            }
            stepAccumulator = 0.0
            jogFrameDirection = .hold
            pendingSingleStep = nil
        }
    }

    /// slowest jog rate is one step every 0.5 seconds
    static let minStepsPerSecond = 2.0
    /// fastest jog rate is the normal running speed - one step per 60 fps frame
    static let maxStepsPerSecond = 60.0
    /// dial positions closer to center than this are paused
    static let jogDeadZone = 0.06

    private var jogFrameDirection = PGLStepDirection.hold
    /// one step while paused - the jog dial VoiceOver increment/decrement
    private var pendingSingleStep: PGLStepDirection?
    /// true while the Renderer draws a frame - value changes from the render itself
    /// (animation steps, image updates, parm mapping) do not ask for another frame
    var isRenderingFrame = false
    /// counts the jog steps - the jog wheel ticks a haptic on each slow step
    private(set) var jogStepCount = 0
    private var stepAccumulator = 0.0
    private var lastFrameTime: CFTimeInterval = 0.0

    /// the direction for any addFilterStepTime() now
    var stepDirection: PGLStepDirection {
        switch mode {
            case .running:
                return .forward
            case .paused, .jog:
                return jogFrameDirection
                    // .hold except in a frame with a jog or single step
        }
    }

    var isRunning: Bool {
        return mode == .running
    }

    /// a jog rate fast enough that video seeks use a small tolerance to keep up
    var isFastJog: Bool {
        if case .jog(let rate) = mode {
            return PGLAnimationClock.stepsPerSecond(rate: rate) > 20.0
        }
        return false
    }

    /// steps per second for a jog dial rate - exponential so small turns are slow
    /// 0.06 (just off center) is about 2 steps a second, 1.0 is the normal 60 a second
    static func stepsPerSecond(rate: Double) -> Double {
        let magnitude = min(abs(rate), 1.0)
        if magnitude < jogDeadZone { return 0.0 }
        let fraction = (magnitude - jogDeadZone) / (1.0 - jogDeadZone)
        return minStepsPerSecond * pow(maxStepsPerSecond / minStepsPerSecond, fraction)
    }

    /// Renderer calls at the start of draw(in:).
    /// Answers true if this frame moves the animation (running, or a jog step is due).
    func beginFrame(now: CFTimeInterval) -> Bool {
        let elapsed = lastFrameTime > 0 ? min(now - lastFrameTime, 0.25) : 0.0
            // a long gap (app in background, view hidden) is not a burst of jog steps
        lastFrameTime = now
        switch mode {
            case .running:
                return true
            case .paused:
                if let singleStep = pendingSingleStep {
                    pendingSingleStep = nil
                    jogFrameDirection = singleStep
                    return true
                }
                return false
            case .jog(let rate):
                let stepsPerSecond = PGLAnimationClock.stepsPerSecond(rate: rate)
                if stepsPerSecond <= 0.0 {
                    stepAccumulator = 0.0
                    jogFrameDirection = .hold
                    return false
                }
                stepAccumulator += stepsPerSecond * elapsed
                if stepAccumulator < 1.0 {
                    jogFrameDirection = .hold
                    return false
                }
                stepAccumulator = min(stepAccumulator - 1.0, 1.0)
                    // at most one step per frame - the fastest jog is the normal speed
                jogFrameDirection = rate < 0 ? .backward : .forward
                jogStepCount += 1
                return true
        }
    }

    /// paused - the next frame takes one step in direction
    func requestSingleStep(_ direction: PGLStepDirection) {
        guard mode == .paused, direction != .hold
            else { return }
        pendingSingleStep = direction
    }

    /// Renderer calls after the frame is drawn - evaluations outside a frame hold
    func endFrame() {
        jogFrameDirection = .hold
        isRenderingFrame = false
    }

    /// a filter value changed. When paused the Renderer does not draw -
    /// ask for one frame so the edit shows at the held animation position.
    /// Running draws every frame so nothing is needed.
    func valueChanged() {
        if isRunning || isRenderingFrame { return }
        NotificationCenter.default.post(name: PGLRedrawFilterChange, object: nil, userInfo: ["filterHasChanged" : true as AnyObject])
    }
}

@MainActor
class PGLRedraw {
    // answers true  redrawNow() if mtkView should draw
    //   prmControllerIsOpen || transitionFilterExists || varyTimerIsRunning || filterChanged
    // answers  true imageAnimationRunning() if transitionFilterExists || varyTimerIsRunning
    var parmControllerIsOpen = false
    var transitionFilterExists = false
    var varyTimerIsRunning = false
    var filterChanged = false
    var pauseAnimation = false {
        didSet {
            // the animation clock answers the step direction for the filters
            PGLAnimationClock.shared.mode = pauseAnimation ? .paused : .running
        }
    }
    var oldAnimationState = PGLAnimationState.none
    var appStackVideoMgr: PGLVideoMgr?
    var isFullScreen = false
    var videoSourceExists = false

    var viewWillAppear = false
    private var viewWillAppearCounter = 0

    /// true after Trash 'Remove Images' until an image input is added.
    /// Vary timers keep running and stay counted, but with no images the state is .none
    private var imagesRemoved = false

    private var transitionFilterCount = 0
    private var varyTimerCount = 0
    private var videoCount = 0

//    let myCenter =  NotificationCenter.default

    var publishers = [any Cancellable]()
    var cancellable: (any Cancellable)?
    init(){
        // register for changes

        cancellable = NotificationCenter.default.publisher(for: PGLRedrawParmControllerOpenNotification)
            .sink() {   [weak self]
                myUpdate in
                if let userDataDict = myUpdate.userInfo {
                    if let parmOpenFlag = userDataDict["parmControllerIsOpen"]  as? Bool {
                        self?.parmController(isOpen: parmOpenFlag)
                    }
                }
            }

        publishers.append(cancellable!)


        cancellable = NotificationCenter.default.publisher(for: PGLRedrawFilterChange )
            .sink() {
            [weak self]
            myUpdate in
            if let userDataDict = myUpdate.userInfo {
                if let changeFlag = userDataDict["filterHasChanged"]  as? Bool {
                    self?.filter(changed: changeFlag)
                }
            }
        }
        publishers.append(cancellable!)

        cancellable = NotificationCenter.default.publisher(for: PGLTransitionExists)
            .sink() {
            [weak self]
            myUpdate in
            if let userDataDict = myUpdate.userInfo {
                if let changeCount = userDataDict["transitionFilterAdd"]   {
                    NSLog("PGLRedraw: transitionExists: \(changeCount) ")
                    self?.changeTransitionFilter(count: changeCount as! Int)
                }
            }
        }
        publishers.append(cancellable!)


        cancellable = NotificationCenter.default.publisher(for: PGLVideoSourceStateChanged)
            .sink() {
            [weak self]
            myUpdate in
            if let userDataDict = myUpdate.userInfo {
                if let changeCount = userDataDict["videoSourceStateChange"]   {
                    NSLog("PGLRedraw: videoSourceStateChange: \(changeCount) ")
                    self?.changeVideo(count: changeCount as! Int)
                }
            }
        }
        publishers.append(cancellable!)

        cancellable = NotificationCenter.default.publisher(for:  PGLVaryTimerRunning  )
            .sink() {
            [weak self]
            myUpdate in
            if let userDataDict = myUpdate.userInfo {
                if let changeCount = (userDataDict["varyTimerChange"]) as? Int  {
                    self?.changeVaryTimerCount(count: changeCount)
                }
            }
        }
        publishers.append(cancellable!)

        cancellable = NotificationCenter.default.publisher(for:  PGLPauseAnimation )
            .sink() {
            [weak self]
            myUpdate in
            self?.pauseAnimation = !(self?.pauseAnimation ?? true)
            self?.publishAnimationState()
                // defaults to !true  ie false
        }
        publishers.append(cancellable!)

        //PGLResetNeedsRedraw
        cancellable = NotificationCenter.default.publisher(for: PGLResetNeedsRedraw )
            .sink() {
            [weak self]
            myUpdate in
            self?.parmControllerIsOpen = false
            self?.filterChanged = false
            self?.clearAnimationCounts()
            self?.viewWillAppear = false
            self?.viewWillAppearCounter = 0
            self?.isFullScreen = false
            self?.publishAnimationState()
        }
        publishers.append(cancellable!)

        // Trash 'Remove Images' - the stack stays displayed so the parm controller
        // and full screen flags are kept
        cancellable = NotificationCenter.default.publisher(for: PGLClearAnimationState )
            .sink() {
            [weak self]
            myUpdate in
            self?.clearImageAnimationCounts()
            self?.publishAnimationState()
        }
        publishers.append(cancellable!)

        cancellable = NotificationCenter.default.publisher(for: PGLImageInputAdded )
            .sink() {
            [weak self]
            myUpdate in
            self?.imageInputAdded()
        }
        publishers.append(cancellable!)

        cancellable = NotificationCenter.default.publisher(for:  PGLImageViewWillAppear )
            .sink() {
            [weak self]
            myUpdate in
            self?.viewWillAppear = true
//          Logger(subsystem: LogSubsystem, category: LogNavigation).info("\( String(describing: self) + "-" + #function) PGLImageViewWillAppear: signaled")
//            NSLog("PGLRedraw: PGLImageViewWillAppear: signaled ")
        }
        publishers.append(cancellable!)


    } // end init
    
    func redrawNow() -> Bool {
        // answer true if any condition is true
        let needsRedraw = viewWillAppear || parmControllerIsOpen || transitionFilterExists || varyTimerIsRunning || filterChanged || videoExists() || isFullScreen
//        if needsRedraw {
//            NSLog ("redrawNow: true")
//        }
        return needsRedraw
    }

    func toggleViewWillAppear() {
        // go twice, then reset
        if viewWillAppearCounter < 3 {
            viewWillAppearCounter += 1
//            NSLog("toggleViewWillAppear counter =  \(viewWillAppearCounter)")
//            Logger(subsystem: LogSubsystem, category: LogNavigation).info(("\( String(describing: self) + " viewWillAppear set to \(String(describing: self.viewWillAppearCounter))") "))

//            NSLog("toggleViewWillAppear: \(viewWillAppear)")
        } else {
            viewWillAppearCounter = 0
            viewWillAppear = false
            NSLog("toggleViewWillAppear: \(viewWillAppear)")
        }

    }

    func toggleFilterChanged() {
        filterChanged = !filterChanged // sets to false if was previously true
    }

    func videoExists() -> Bool {
        return appStackVideoMgr?.videoExists() ?? false
    }

    func shouldPauseAnimation() -> Bool {
       return pauseAnimation
    }

    /// a frame should draw while paused - a parm edit or a view appearing
    /// shows the image at the held animation position
    func pausedFrameNeeded() -> Bool {
        return filterChanged || viewWillAppear
    }


    func parmController(isOpen: Bool) {
        parmControllerIsOpen = isOpen
    }

    private func transitionFilter(exists: Bool) {
        transitionFilterExists = exists
    }

    private func videoCount(exists: Bool) {
        videoSourceExists = exists
    }

    private func varyTimer(isRunning: Bool) {
        varyTimerIsRunning = isRunning
    }

    func filter(changed: Bool) {

        filterChanged = changed
    }

    fileprivate func publishAnimationState() {

        let userInfo: [String: Any] = ["animationState": animationState()]
        NotificationCenter.default.post(name: PGLAnimationStateChanged, object: nil, userInfo: userInfo)
    }
    
    func changeTransitionFilter(count: Int) {
        // count parm is +1 or -1
        // pass neg -1 to decrement
        transitionFilterCount += count
        if transitionFilterCount < 0 { transitionFilterCount = 0 }
        NSLog("PGLRedraw: changeTransitionFilter: transitionFilterCount = \(transitionFilterCount) ")
        transitionFilter(exists: transitionFilterCount > 0 )
        if oldAnimationState != animationState() {
            publishAnimationState()
            oldAnimationState = animationState()
        }
    }

    func changeVideo(count: Int) {
        // count parm is +1 or -1
        // pass neg -1 to decrement
        videoCount += count
        if videoCount < 0 { videoCount = 0 }
        NSLog("PGLRedraw: videoCount = \(videoCount) ")
        videoCount(exists: videoCount > 0 )
        if oldAnimationState != animationState() {
            publishAnimationState()
            oldAnimationState = animationState()
        }
    }

    func changeVaryTimerCount(count: Int) {
            // count parm is +1 or -1
            // pass neg -1 to decrement
        varyTimerCount += count
        if varyTimerCount < 0 { varyTimerCount = 0 }
            // keep the count from going negative if a Vary off is posted after a reset
        varyTimer(isRunning: varyTimerCount > 0)
        if oldAnimationState != animationState() {
            publishAnimationState()
            oldAnimationState = animationState()
        }
    }

    /// zero every animation source so animationState() answers .none
    /// used by the PGLResetNeedsRedraw of a released stack
    func clearAnimationCounts() {
        clearImageAnimationCounts()
        varyTimerCount = 0
        varyTimerIsRunning = false
        imagesRemoved = false
    }

    /// Trash 'Remove Images' - zero the image driven transition & video counts.
    /// Vary timers keep running on the filters so their count is kept;
    /// imagesRemoved answers .none until imageInputAdded()
    /// leaves parmControllerIsOpen & isFullScreen alone - the stack is still displayed
    func clearImageAnimationCounts() {
        transitionFilterCount = 0
        transitionFilterExists = false
        videoCount = 0
        videoSourceExists = false
        pauseAnimation = false
        imagesRemoved = true
        oldAnimationState = PGLAnimationState.none
    }

    /// new image input after 'Remove Images' - a running Vary timer shows the button again
    func imageInputAdded() {
        if !imagesRemoved { return }
        imagesRemoved = false
        if oldAnimationState != animationState() {
            publishAnimationState()
            oldAnimationState = animationState()
        }
    }

    func animationState() -> PGLAnimationState {
        if imagesRemoved {
            return .none
        }
        if !transitionFilterExists && !varyTimerIsRunning && !videoSourceExists {

            return .none
        }
        if pauseAnimation {
            return .paused  }
        else  {
            return .running }

    }


}
