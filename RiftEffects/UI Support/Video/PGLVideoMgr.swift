//
//  PGLVideoMgr.swift
//  RiftEffects
//
//  Created by Will on 2/22/24.
//  Copyright © 2024 Will Loew-Blosser. All rights reserved.
//

import Foundation
import UIKit

///  coordinate PGLAssetVideoPlayer and play control buttons in mulitple PGLImageControllers
///   a playButton starts/stopss all videos.
@MainActor
class PGLVideoMgr {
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

    func addVideoAsset(newVideo: PGLAssetVideoPlayer) {
        let (isNewSetMember, _ ) = videoAssets.insert(newVideo)
        if isNewSetMember {newVideo.videoMgr = self }
        if isAnimationHeld {
            newVideo.holdForAnimationPause()
        }

    }

    func stopForLoad() {
        // if videos are running stop until new video
        // adds the video btn and user clicks play
        // then all players will be in sync of same state
        // assumes new video is not yet in the
        // videoAssets
        // caller removed.. does not affect the common start stop for a 2nd video
        // see AppStack.setUpVideoPlayer caller
        for aVideoAsset  in videoAssets {
            if let thePlayer = aVideoAsset.videoPlayer {
                thePlayer.pause()
                thePlayer.isMuted = true
            }
        }
//        setStartStop(newState: .Pause)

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

    /// a jog wheel step - every video moves 1/60 second together
    func jogStep(_ direction: PGLStepDirection, fast: Bool) {
        for aVideoAsset in videoAssets {
            aVideoAsset.jogStep(direction, fast: fast)
        }
    }

    /// false if a video can not show earlier frames - the jog wheel backward half is disabled
    func canStepBackward() -> Bool {
        return videoAssets.allSatisfy { $0.canStepBackward() }
    }

    func removeVideoAsset(oldVideo: PGLAssetVideoPlayer) {
        videoAssets.remove(oldVideo)
        oldVideo.videoMgr = nil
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
