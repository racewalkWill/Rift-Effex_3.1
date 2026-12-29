//
//  PGLKenBurnsFilter.swift
//  RiftEffects
//
//  Created by Will on 2/15/26.
//  Copyright © 2026 Will Loew-Blosser. All rights reserved.
//

import Foundation
import CoreImage
import simd
import UIKit
import os

/// Ken Burns style disssolve with slow pan, zoom on each image
class PGLKenBurnsFilter: PGLTransitionFilter {
        // use two MaximiumScaleTransformFilters input to Dissolve
        // inputImageList feeds each altenatively
        // alternate between with preset vary on pan, zoom
        // only increment imageList when offscreen

    /// the images are the zoomed pan outputs, not the list photos - no fixed stage
    override var usesTransitionStage: Bool {
        return false
    }

    override class func displayName() -> String? {
        return NSLocalizedString("Ken Burns Dissolve", comment: "Ken Burns Dissolve filter display name")
    }

        //    var dissolveFilter: PGLTransitionFilter
        // dissolve is the output filter
    var panImageFilter: PGLPanZoomFilter // kCIInputImageKey
    var panTargetFilter: PGLPanZoomFilter //kCIInputTargetImageKey

    /// frames each image shows - the effect length from the time parm
    var effectFrames: Int = 0
    let framesPerSecond: Double = 60.0
    /// frames of the dissolve at the start of each cycle
    let dissolveFrames = 60

    // MARK: Shot timeline
    // Ken Burns runs on one frame number, kbFrame, that steps forward or backward.
    // Cycle k of effectFrames frames starts with a dissolveFrames dissolve (k >= 1) -
    // odd cycles dissolve input -> target, even cycles target -> input.
    // When a dissolve ends the hidden pan zoom loads the next shot.
    // Shot s shows in panImageFilter (even s) or panTargetFilter (odd s).

    /// one image visit - the random pan and zoom are made the first time the shot is
    /// reached going forward and kept so the pause jog wheel steps back through them
    struct KenBurnsShot {
        let imagePosition: Int
        let startScale: Double
        let scaleDeltaPerFrame: Double
        let centerStart: CGPoint
        let centerEnd: CGPoint
        let panFrames: Int
    }

    /// shots kept behind the newest - stepping back goes at most this many images
    static let maxShotHistory = 10

    var kbFrame = 0
    var shots = [Int: KenBurnsShot]()
    var newestShotIndex = -1
    /// the shot whose image each pan zoom shows - nil until its image is set
    var panImageShotShown: Int?
    var panTargetShotShown: Int?



    required init?(filter: String, position: PGLFilterCategoryIndex) {
            //        let dissolveDescriptor = PGLFilterDescriptor("CIDissolveTransition" , PGLTransitionFilter.self)!
            // "CIDissolveTransition" : [  PGLTransitionFilter.self  ],
            // add to the CIFilterToPGLFilter.Map

        let panImageDescriptor = PGLFilterDescriptor("CIMaximumScaleTransform", PGLPanZoomFilter.self)!

        let panBackgroundDescriptor = PGLFilterDescriptor("CIMaximumScaleTransform", PGLPanZoomFilter.self)!
            // on UI select of a linear attribute then 2 subcells of 2 values

            //        dissolveFilter = dissolveDescriptor.pglSourceFilter() as! PGLTransitionFilter
        panImageFilter = panImageDescriptor.pglSourceFilter() as! PGLPanZoomFilter
        panTargetFilter =  panBackgroundDescriptor.pglSourceFilter() as! PGLPanZoomFilter

        panImageFilter.setDefaults()
        panTargetFilter.setDefaults()
            // let framesPerSec: Float = 60.0 // later read actual framerate from UI
        effectFrames = Int(60.0 * 10) // 10 seconds per image

        super.init(filter: filter, position: position)
    }

    override class func localizedDescription(filterName: String) -> String {
            // custom subclasses should override
        return NSLocalizedString("Ken Burns Style dissolve", comment: "Ken Burns Dissolve custom filter description")
    }

        //    func incrementImageLists() {
        //        // send increment to the image parm lists
        //        for anImageParm in imageParms() ?? [PGLFilterAttributeImage]() {
        //            _ = anImageParm.inputCollection?.increment()
        //        }
        //    }
    override  func outputImageBasic() -> CIImage? {
            // get input/output assigned with the panImage and panBackground
            // which is visible .. during dissolve both are visible
            // start using both for output

            // steps in the superClass implementation
        addFilterStepTime()  // if animation then move time forward
        updateImageVideoFrames()

        for anAttribute in attributes {
            anAttribute.updateFromInputStack()
        }
        if hasImageParmMissingInput() {
//            NSLog("\(#function): KenBurnsFilter parm missing input")
            return CIImage.empty()

        }
        if !shotImagesShown() {
            // a shot image was not loaded yet, or the stack was loaded without a pick
            applyTimeline()
        }

       guard let imagePan = panImageFilter.outputImageBasic()
        else {
           NSLog("\(#function): no imagePan")
           return CIImage.empty()}
        guard let backgroundPan = panTargetFilter.outputImageBasic()
        else {
            NSLog("\(#function): no imagePan")
            return CIImage.empty()
        }


            // put the panZoom images into the dissolv filter
        self.setImageValue(newValue: imagePan, keyName: kCIInputImageKey)
        self.setImageValue(newValue: backgroundPan, keyName:kCIInputTargetImageKey)

        let outputImage = localFilter.outputImage
        return outputImage

    }

    override func addFilterStepTime() {
            // called on every frame
            // the frame number moves forward, backward or holds (paused)
            // everything else - dissolve time, shot images, pan and zoom - is computed from it
        stepTimeline(PGLAnimationClock.shared.stepDirection)
    }

    /// the pause jog wheel step backward
    override func reverseFilterStepTime() {
        stepTimeline(.backward)
    }

    func stepTimeline(_ direction: PGLStepDirection) {
        if effectFrames == 0 {
                // no dissolve set
            return
        }
        switch direction {
            case .hold:
                return
            case .forward:
                kbFrame += 1
            case .backward:
                if kbFrame - 1 < minimumFrame() {
                    return  // the oldest kept shot - hold here
                }
                kbFrame -= 1
        }
        applyTimeline()
    }

    override func setTimerDt(lengthSeconds: Float) {

        let framesPerSec: Float = 60.0 // later read actual framerate from UI
        let oldCycle = cycleFrames()
        let cycle = kbFrame / oldCycle
        let cycleFrame = kbFrame % oldCycle
        effectFrames = Int(framesPerSec * lengthSeconds)
            // keep the same cycle and place in it - pan and zoom may shift a little
        kbFrame = cycle * cycleFrames() + min(cycleFrame, cycleFrames() - 1)
        applyTimeline()

        logParm(#function, lengthSeconds.debugDescription, self.localizedName())

    }

    // MARK: Timeline math

    /// frames of one image cycle - at least the dissolve
    func cycleFrames() -> Int {
        return max(effectFrames, dissolveFrames + 1)
    }

    /// image changes up to frame - at the end of each dissolve, frame k * cycle + dissolveFrames for k >= 1
    func imageChangeCount(atFrame frame: Int) -> Int {
        let cycle = cycleFrames()
        if frame < cycle + dissolveFrames {
            return 0
        }
        return (frame - dissolveFrames) / cycle
    }

    /// the frame shot shotIndex is loaded into its pan zoom - the end of the prior dissolve
    func loadFrame(shotIndex: Int) -> Int {
        if shotIndex < 2 {
            return 0
        }
        return (shotIndex - 1) * cycleFrames() + dissolveFrames
    }

    /// dissolve time 0 shows the input pan zoom, 1 the target
    func dissolveTime(atFrame frame: Int) -> Double {
        let cycle = frame / cycleFrames()
        if cycle == 0 {
            return 0.0
        }
        let cycleFrame = frame % cycleFrames()
        let progress = cycleFrame < dissolveFrames ? Double(cycleFrame) / Double(dissolveFrames) : 1.0
        return cycle.isMultiple(of: 2) ? 1.0 - progress : progress
    }

    /// the shots shown at frame - (panImageFilter shot, panTargetFilter shot)
    func shotIndexes(atFrame frame: Int) -> (image: Int, target: Int) {
        let newestLoaded = imageChangeCount(atFrame: frame) + 1
        if newestLoaded.isMultiple(of: 2) {
            return (image: newestLoaded, target: newestLoaded - 1)
        }
        return (image: newestLoaded - 1, target: newestLoaded)
    }

    /// the earliest frame whose two shots are still kept
    func minimumFrame() -> Int {
        guard let oldestShot = shots.keys.min(), oldestShot > 0
            else { return 0 }
        return loadFrame(shotIndex: oldestShot + 1)
    }

    // MARK: Shots

    /// the image list feeding shot shotIndex - even shots the input parm, odd the target
    func imageList(forShot shotIndex: Int) -> PGLImageList? {
        let inputList = attribute(nameKey: kCIInputImageKey)?.inputCollection
        if shotIndex.isMultiple(of: 2) {
            return inputList
        }
        return attribute(nameKey: kCIInputTargetImageKey)?.inputCollection ?? inputList
    }

    /// makes the shots up to shotIndex in order - new random shots only going forward
    func ensureShots(through shotIndex: Int) {
        while newestShotIndex < shotIndex {
            let newIndex = newestShotIndex + 1
            guard let newShot = makeShot(shotIndex: newIndex)
                else { return }  // no images yet
            shots[newIndex] = newShot
            newestShotIndex = newIndex
            // forget the shots more than maxShotHistory behind - they can not be shown again
            let oldestKept = newIndex - (PGLKenBurnsFilter.maxShotHistory + 1)
            for oldIndex in shots.keys where oldIndex < oldestKept {
                shots.removeValue(forKey: oldIndex)
            }
        }
    }

    /// the next image of the shot's list and a random pan and zoom
    func makeShot(shotIndex: Int) -> KenBurnsShot? {
        guard let list = imageList(forShot: shotIndex), !list.isEmpty()
            else { return nil }
        var position = list.position
        let priorShotOnList: KenBurnsShot?
        if shotIndex == 1 && imageList(forShot: 1) === imageList(forShot: 0) {
            // one list feeds both pan zooms - the target starts with the next image
            priorShotOnList = shots[0]
        } else {
            priorShotOnList = shots[shotIndex - 2]
        }
        if let priorShot = priorShotOnList {
            list.position = priorShot.imagePosition
            _ = list.increment()
            position = list.position
        }
        let motion = panImageFilter.randomShotMotion()
        return KenBurnsShot(imagePosition: position,
                            startScale: motion.startScale,
                            scaleDeltaPerFrame: motion.scaleDeltaPerFrame,
                            centerStart: motion.centerStart,
                            centerEnd: motion.centerEnd,
                            panFrames: motion.panFrames)
    }

    /// true when both pan zooms show the images of the shots for kbFrame
    func shotImagesShown() -> Bool {
        let showing = shotIndexes(atFrame: kbFrame)
        return panImageShotShown == showing.image && panTargetShotShown == showing.target
    }

    /// set the dissolve time and both pan zooms for kbFrame
    func applyTimeline() {
        let showing = shotIndexes(atFrame: kbFrame)
        ensureShots(through: max(showing.image, showing.target))
        panImageShotShown = apply(shotIndex: showing.image, to: panImageFilter, shown: panImageShotShown)
        panTargetShotShown = apply(shotIndex: showing.target, to: panTargetFilter, shown: panTargetShotShown)

        transitionFilterStepTime = dissolveTime(atFrame: kbFrame)
        let inputTime = simd_smoothstep(0, 1, transitionFilterStepTime)
        localFilter.setValue(inputTime, forKey: kCIInputTimeKey)
    }

    /// load the shot image if it is not shown yet, then its pan and zoom at kbFrame.
    /// Answers the shot now shown - the old one if the image is not loaded yet.
    func apply(shotIndex: Int, to panZoom: PGLPanZoomFilter, shown: Int?) -> Int? {
        guard let shot = shots[shotIndex]
            else { return shown }
        var nowShown = shown
        if shown != shotIndex, let list = imageList(forShot: shotIndex) {
            if let shotImage = image(of: shot, in: list) {
                panZoom.setImageValue(newValue: shotImage, keyName: kCIInputImageKey)
                panZoom.setInputImageParmState(newState: .inputPhoto)
                list.position = shot.imagePosition
                nowShown = shotIndex
            }  // else the image is loading - try again on the next frame
        }
        let shotFrame = kbFrame - loadFrame(shotIndex: shotIndex)
        panZoom.applyShotMotion(startScale: shot.startScale,
                                scaleDeltaPerFrame: shot.scaleDeltaPerFrame,
                                centerStart: shot.centerStart,
                                centerEnd: shot.centerEnd,
                                panFrames: shot.panFrames,
                                shotFrame: shotFrame)
        return nowShown
    }

    func image(of shot: KenBurnsShot, in list: PGLImageList) -> CIImage? {
        if list.hasImageStack() {
            return list.inputStack?.stackOutputImage(false)
        }
        let imageCount = list.maxAssetsOrImagesCount()
        if imageCount == 0 {
            return nil
        }
        return list.image(atIndex: shot.imagePosition % imageCount)
    }

    /// new images - start the timeline over with new shots
    func resetTimeline() {
        kbFrame = 0
        shots.removeAll()
        newestShotIndex = -1
        panImageShotShown = nil
        panTargetShotShown = nil
        applyTimeline()
    }

    override  func setUserPick(attribute: PGLFilterAttribute, imageList: PGLImageList) {
      // put the first images into the panZoom for initial display

      super.setUserPick(attribute: attribute, imageList: imageList)
      resetTimeline()
        // an image still loading is set by outputImageBasic on a later frame
    }

}
