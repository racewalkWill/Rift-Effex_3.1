//
//  PGLVideoMgr.swift
//  RiftEffects
//
//  Created by Will on 2/22/24.
//  Copyright © 2024 Will Loew-Blosser. All rights reserved.
//

import Foundation
import UIKit

///  coordinate PGLAssetVideoPlayer and play control buttons in mulitple PGLImageControllers.
///  A video plays while it is in the displayed image - see #updatePlayback(frameStart:).
///  The animation pause button holds all videos.
@MainActor
class PGLVideoMgr {
    /// a video not asked for by a Renderer frame for this long is off screen and pauses.
    /// Covers the frames between an image list increment and the next request
    static let visibleGracePeriod: CFTimeInterval = 0.5

    var videoAssets =  Set<PGLAssetVideoPlayer>()
    var startStopButtons =  [PGLImageController : UIButton]()
    var videoState: VideoSourceState = .None
    /// the animation is paused or jogging - the videos are held
    var isAnimationHeld = false
//        {
//            didSet {
//                NSLog("PGLVideoMgr videoState old \(oldValue) now \(videoState)")
//            }
//        }

    func resetVars() {
        for anAsset in videoAssets {
            removeVideoAsset(oldVideo: anAsset)
        }
        videoAssets =  Set<PGLAssetVideoPlayer>()
        for (aPGLImageController, aButton) in startStopButtons {
            aPGLImageController.removeVideoControl(aVideoButton: aButton)
        }
        startStopButtons =  [PGLImageController : UIButton]()

        if let appDelegate = UIApplication.shared.delegate as? AppDelegate {
            appDelegate.closeWaitingIndicator()
        }
    }

    func videoExists() -> Bool {
        return !videoAssets.isEmpty
    }

    /// a player is ready - count it for PGLRedraw (shows the pause/go button).
    /// It plays on the next #updatePlayback if a frame displays it
    func addVideoAsset(newVideo: PGLAssetVideoPlayer) {
        let (isNewSetMember, _ ) = videoAssets.insert(newVideo)
        if !isNewSetMember { return }
        newVideo.videoMgr = self
        newVideo.postVideoAdd()
        if isAnimationHeld {
            newVideo.holdForAnimationPause()
        }
    }

    /// Renderer calls after each drawn frame. Videos the frame asked for are visible;
    /// a video not asked for within visibleGracePeriod is not. While the animation is
    /// held no frame steps the image lists, so visibility only grows until it runs again.
    /// Visible videos play (continuing from the paused point), the others pause.
    func updatePlayback(frameStart: CFTimeInterval) {
        let now = CACurrentMediaTime()
        for aVideoAsset in videoAssets {
            if aVideoAsset.lastRequestedTime >= frameStart {
                aVideoAsset.isVisible = true
            } else if !isAnimationHeld
                        && (now - aVideoAsset.lastRequestedTime) > PGLVideoMgr.visibleGracePeriod {
                aVideoAsset.isVisible = false
            }
            aVideoAsset.setPlaying(aVideoAsset.isVisible && !isAnimationHeld)
        }
    }

    // MARK: Animation pause and jog

    /// the animation clock paused (held) or runs again - all videos follow
    func setAnimationHeld(_ held: Bool) {
        isAnimationHeld = held
        for aVideoAsset in videoAssets {
            if held {
                aVideoAsset.holdForAnimationPause()
            } else {
                aVideoAsset.resumeFromAnimationPause()
            }
        }
    }

    /// a jog wheel step - every displayed video moves 1/60 second together
    func jogStep(_ direction: PGLStepDirection, fast: Bool) {
        for aVideoAsset in videoAssets where aVideoAsset.isVisible {
            aVideoAsset.jogStep(direction, fast: fast)
        }
    }

    /// false if a displayed video can not show earlier frames - the jog wheel backward half is disabled
    func canStepBackward() -> Bool {
        return videoAssets.filter { $0.isVisible }.allSatisfy { $0.canStepBackward() }
    }

    func removeVideoAsset(oldVideo: PGLAssetVideoPlayer) {
        videoAssets.remove(oldVideo)
        oldVideo.videoMgr = nil
        oldVideo.setPlaying(false)
        oldVideo.isVisible = false
        oldVideo.postVideoRemove()
        //startStopButtons not removed here.. controller
        // may have multiple videoAssets

        if videoAssets.isEmpty {
            // remove all startStopButtons
            for (aController, button) in startStopButtons {

                aController.removeVideoControl(aVideoButton: button)
                videoState = .None
                aController.view.setNeedsDisplay()
                
            }
            startStopButtons =  [PGLImageController : UIButton]()
            videoState = .None
        }
    }

    func addStartStopButton(imageController: PGLImageController) {
//        videoState = .Ready
//        if startStopButtons[imageController] == nil {
//            let newButton = imageController.addVideoControls()
//            startStopButtons[imageController] = newButton
//        }

        setVideoBtnIsHidden(hide: hideBtnState())
    }

//    func setStartStop(newState: VideoSourceState) {
//        videoState = newState
//        setVideoBtnIsHidden(hide: hideBtnState())
//    }

    func hideBtnState() -> Bool {
        var newHideState: Bool!
        switch videoState {
            case .None:
                newHideState = true
            case .Pause:
                newHideState = false
            case .Ready:
                newHideState = false
            case .Running:
                newHideState = false  // toolbar button shows while running

                // newHideState = true
//            default:
//                newHideState = false
        }
        return newHideState
    }

    func setVideoBtnIsHidden(hide: Bool){
        if hide {
            NSLog(#function + ": hide true logic MISSING")
        } else {
            NSLog(#function + ": hide false logic MISSING")
        }
//        for (_, videoBtn ) in startStopButtons {
//            videoBtn.isHidden = hide
//            videoBtn.setNeedsDisplay()
////            imageController needs update event?
//        }
    }
}
