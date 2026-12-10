//
//  PGLSequencedFilters.swift
//  RiftEffects
//
//  Created by Will on 10/1/22.
//  Copyright © 2022 Will Loew-Blosser. All rights reserved.
//

import Foundation
import CoreImage
import simd
import UIKit
import os
import Combine

enum OffScreen {
    case input
    case target
}

let kCIinputSingleFilterDisplayTime = "inputSingleFilterDisplayTime"
let kCIinputDissolveTime = "inputDissolveTime"

class PGLSequencedFilters: PGLSourceFilter {

    private var dissolve: PGLSequenceDissolve!
    var sequenceStack: PGLSequenceStack!
    var dissolveDT: Double = (1/60) 
//    { didSet {
//            // should be 2 sec dissolve
//        Logger(subsystem: LogSubsystem, category: LogCategory).info("\( String(describing: self) + " dissolveDT set to \(dissolveDT)" )")
//    }}

    var pauseForFramesCount = 180 { didSet {
            // initial 3 secs * 60 fps
        Logger(subsystem: LogSubsystem, category: LogCategory).info("\( String(describing: self) + " pauseForFramesCount set to \(self.pauseForFramesCount)" )")
    }}
    var publishers = [any Cancellable]()
    var cancellable: (any Cancellable)?


    required init?(filter: String, position: PGLFilterCategoryIndex) {
        super.init(filter: filter, position: position)
        let myImageAttribute = getInputImageAttribute()!
        let myBackgroundAttribute = attribute(nameKey: kCIInputBackgroundImageKey) as? PGLFilterAttributeImage
        let myMaskAttribute = attribute(nameKey: kCIInputMaskImageKey ) as? PGLFilterAttributeImage
        sequenceStack = PGLSequenceStack(imageAtt: myImageAttribute, backgroundAtt: myBackgroundAttribute, maskAtt: myMaskAttribute)
        setDissolveWrapper(onStack: sequenceStack)

        let myCenter =  NotificationCenter.default

        cancellable = myCenter.publisher(for:  PGLStartSequenceDissolve)
            .sink() { [weak self]
            myUpdate in
            guard let self = self else { return } // a released object sometimes receives the notification
                          // the guard is based upon the apple sample app 'Conference-Diffable'

            Logger(subsystem: LogSubsystem, category: LogNavigation).info( "PGLSequencedFilters  notificationBlock PGLStartSequenceDissolve")
            if let userDataDict = myUpdate.userInfo {
                if let theDissolveStack = userDataDict["dissolveStack"] as? PGLSequenceStack {
                    if theDissolveStack === sequenceStack {
                        startDissolveNow()
                            // a holding sequence starts the dissolve to the added filter
                    }
                }
            }
        }
        publishers.append(cancellable!)
    }

    override func releaseVars() {
        // optional chaining - releaseVars may be called again after dissolve and sequenceStack are nil
        dissolve?.releaseVars()
        dissolve = nil
        sequenceStack?.releaseVars()
        sequenceStack = nil
        super.releaseVars()
    }

    fileprivate func setDissolveWrapper(onStack: PGLSequenceStack) {

       
        let wrapperDesc = PGLFilterDescriptor("CIDissolveTransition", PGLSequenceDissolve.self)!
        let wrapperFilter = wrapperDesc.pglSourceFilter() as! PGLSequenceDissolve

        wrapperFilter.sequenceFilter = self
        wrapperFilter.sequenceStack = onStack
        dissolve = wrapperFilter
        
        self.hasAnimation = false  //  current filter is NOT animating. The wrapper is

    }

    override func addChildSequenceStack(appStack: PGLAppStack) {
        // not sure how the appStack needs to
        // handle this childStack..
        // needs to reimplement the childStack navigation
        // to actually point to the sequenceStack in the sequenceFilter.

        // first add a ImageParm
        if let theChildParm = attribute(nameKey: "inputSequence") {
            if let theSequenceStackParm = theChildParm as? PGLFilterAttrSequenceStack {
                theSequenceStackParm.sequenceChild = self.sequenceStack
            }
            _ =  appStack.addChildSequenceStackTo(aSequence: sequenceStack, parm: theChildParm)
        }
    }

    //MARK: CoreData Read
    override func setUpStack(onParentImageParm: PGLFilterAttributeImage) -> PGLFilterStack {
        //MARK: needs review
        // super class answers the PGLFilterStack
        // sequencedFilters need a special stack PGLSequenceStack
        // connect the ciFilter into the sequenceStack
        // similar to PGLAppStack UI setup in addChildSequenceStackTo(parm: PGLFilterAttribute)
        
        /// var sequenceStack is setup in the init
        return sequenceStack
    }

    override func hasImageParmMissingInput() -> Bool {
        // only one of the image inputs is required for sequencedFilters
        // do not test the optional background or mask image for inputs
        return sequenceStack.isEmptyStack()
//   
    }

    override  func outputImageBasic() -> CIImage? {
        // assign input to the child sequence stack
        // return the outpput of the child sequence stack

        // instead of returning empty on errors.. return the output same as
        // images??

        // restructure
        // when not dissolving then output only one filter
        // during the dissolve then output both..
        // inputs have been copied in the #setSequenceFilterInputs
        // do not need to reset them for each frame.

        if sequenceStack.isEmptyStack() {
            return CIImage.empty()
        }
        if sequenceStack.isSingleFilterStack() {
            sequenceStack.setSequenceFilterInputs()
            addFilterStepTime()
                // advances the target filter

            return dissolve.singleFilterOutput()
        }
        addFilterStepTime()
       let dissolvedImage =  dissolve.dissolveOutput()
        return dissolvedImage

    }

    /// the reference passed to the next filter in the parent stack - the showing child
    /// filter, or the sequence dissolve blending the two child filters by time
    override func parmReferenceRect() -> CGRect? {
        if sequenceStack.isEmptyStack() {
            return nil
        }
        if sequenceStack.isSingleFilterStack() {
            return sequenceStack.inputFilter?.outputReferenceRect()
        }
        return dissolve?.parmReferenceRect()
    }

    func incrementImageLists() {
        // send increment to the image parm lists
        for anImageParm in imageParms() ?? [PGLFilterAttributeImage]() {
            _ = anImageParm.inputCollection?.increment()
        }
    }
    func filterSequence() -> PGLSequenceStack? {
        
        return sequenceStack
    }

    // MARK: Sequence timeline
    // The sequence runs on one frame number, seqFrame, that steps forward or backward.
    // Each cycle holds the shown filter pauseForFramesCount frames then dissolves for
    // dissolveFrames(). A filter change ends each cycle - even changes hide the dissolve
    // .input, odd changes the .target. Going forward a change is
    // PGLSequenceStack #increment(hidden:); going backward restores the snapshot taken
    // before it.

    /// the stack state before one filter change - restored stepping backward
    struct SequenceStepSnapshot {
        let activeFilterIndex: Int
        let offScreenFilter: OffScreen
        let inputFilter: PGLSourceFilter?
        let targetFilter: PGLSourceFilter?
        /// image list positions before the change stepped them on
        let listPositions: [(list: PGLImageList, position: Int)]
        /// images of the filter that the change moved on screen
        let changedFilterImages: [(filter: PGLSourceFilter, keyName: String, image: CIImage?)]
        /// the sequence filters when the snapshot was taken - an edit makes it invalid
        let filterIdentities: [ObjectIdentifier]
    }

    /// filter changes kept - stepping backward goes at most this many filters back
    static let maxSequenceHistory = 10

    var seqFrame = 0
    var sequenceHistory = [SequenceStepSnapshot]()

    func dissolveFrames() -> Int {
        let dissolveStep = abs(dissolveDT)
        guard dissolveStep > 0 else { return 1 }
        return max(1, Int((1.0 / dissolveStep).rounded()))
    }

    func cycleFrames() -> Int {
        return max(pauseForFramesCount, 0) + dissolveFrames()
    }

    /// filter changes up to frame - one at the end of each cycle
    func filterChangeCount(atFrame frame: Int) -> Int {
        return frame / cycleFrames()
    }

    /// dissolve time 0 shows the input filter, 1 the target filter
    func dissolveTime(atFrame frame: Int) -> Double {
        let cycle = frame / cycleFrames()
        let cycleFrame = frame % cycleFrames()
        let holdFrames = max(pauseForFramesCount, 0)
        if cycleFrame < holdFrames {
            return cycle.isMultiple(of: 2) ? 0.0 : 1.0
        }
        let progress = Double(cycleFrame - holdFrames) / Double(dissolveFrames())
        return cycle.isMultiple(of: 2) ? progress : 1.0 - progress
    }

    override func addFilterStepTime() {
        // called on every frame
        // the frame number moves forward, backward or holds (paused)
        stepSequence(PGLAnimationClock.shared.stepDirection)
    }

    /// the pause jog wheel step backward
    override func reverseFilterStepTime() {
        stepSequence(.backward)
    }

    func stepSequence(_ direction: PGLStepDirection) {
        guard let theSequenceStack = filterSequence(), !theSequenceStack.isEmptyStack()
            // removed the (theSequenceStack.isSingleFilterStack() ||
            // the parms need to increment even for a single filter
            else { return }
        let changesBefore = filterChangeCount(atFrame: seqFrame)
        switch direction {
            case .hold:
                return
            case .forward:
                seqFrame += 1
                if filterChangeCount(atFrame: seqFrame) > changesBefore {
                    performFilterChange(changeIndex: changesBefore, on: theSequenceStack)
                }
            case .backward:
                if seqFrame == 0 {
                    return  // the start of the sequence - hold here
                }
                if filterChangeCount(atFrame: seqFrame - 1) < changesBefore {
                    // stepping back across a filter change - restore the state before it
                    guard undoFilterChange(on: theSequenceStack)
                        else { return }  // the oldest kept change or an edit - hold here
                }
                seqFrame -= 1
        }
        stepTime = dissolveTime(atFrame: seqFrame)
        dissolve.setDissolveTime(inputTime: simd_smoothstep(0, 1, stepTime))
    }

    /// forward filter change - snapshot then move the next filter into the hidden side
    func performFilterChange(changeIndex: Int, on theSequenceStack: PGLSequenceStack) {
        let hidden: OffScreen = changeIndex.isMultiple(of: 2) ? .input : .target
        sequenceHistory.append(snapshot(of: theSequenceStack))
        if sequenceHistory.count > PGLSequencedFilters.maxSequenceHistory {
            sequenceHistory.removeFirst()
        }
        theSequenceStack.increment(hidden: hidden)
            // see also  PGLSequenceStack#setInputToStack() for alternation of target/input
    }

    func snapshot(of theSequenceStack: PGLSequenceStack) -> SequenceStepSnapshot {
        let filters = theSequenceStack.activeFilters
        // the filter increment(hidden:) will move on screen
        let nextIndex = theSequenceStack.activeFilterIndex >= (filters.count - 1) ? 0 : theSequenceStack.activeFilterIndex + 1
        var listPositions = [(list: PGLImageList, position: Int)]()
        var changedFilterImages = [(filter: PGLSourceFilter, keyName: String, image: CIImage?)]()
        if nextIndex < filters.count {
            let changedFilter = filters[nextIndex]
            for anImageParm in changedFilter.imageParms() ?? [PGLFilterAttributeImage]() {
                guard let keyName = anImageParm.attributeName
                    else { continue }
                if let list = anImageParm.inputCollection {
                    listPositions.append((list: list, position: list.position))
                }
                changedFilterImages.append((filter: changedFilter, keyName: keyName,
                                            image: changedFilter.valueFor(keyName: keyName) as? CIImage))
            }
        }
        return SequenceStepSnapshot(activeFilterIndex: theSequenceStack.activeFilterIndex,
                                    offScreenFilter: theSequenceStack.offScreenFilter,
                                    inputFilter: theSequenceStack.inputFilter,
                                    targetFilter: theSequenceStack.targetFilter,
                                    listPositions: listPositions,
                                    changedFilterImages: changedFilterImages,
                                    filterIdentities: filters.map { ObjectIdentifier($0) })
    }

    /// backward across a filter change - answers false when there is no valid snapshot
    func undoFilterChange(on theSequenceStack: PGLSequenceStack) -> Bool {
        guard let priorState = sequenceHistory.last
            else { return false }
        if priorState.filterIdentities != theSequenceStack.activeFilters.map({ ObjectIdentifier($0) }) {
            // the sequence was edited - the snapshots point at other filters
            sequenceHistory.removeAll()
            return false
        }
        sequenceHistory.removeLast()
        theSequenceStack.activeFilterIndex = priorState.activeFilterIndex
        theSequenceStack.offScreenFilter = priorState.offScreenFilter
        theSequenceStack.inputFilter = priorState.inputFilter
        theSequenceStack.targetFilter = priorState.targetFilter
        for aListPosition in priorState.listPositions {
            aListPosition.list.position = aListPosition.position
        }
        for aFilterImage in priorState.changedFilterImages {
            if let priorImage = aFilterImage.image {
                aFilterImage.filter.setImageValue(newValue: priorImage, keyName: aFilterImage.keyName)
            }
        }
        theSequenceStack.postFilterNameInTitleBar()
        return true
    }

    /// a filter was added - start the dissolve to it now if the sequence is holding
    func startDissolveNow() {
        sequenceHistory.removeAll()  // a sequence edit - no stepping back past it
        let cycle = seqFrame / cycleFrames()
        let cycleFrame = seqFrame % cycleFrames()
        if cycleFrame < pauseForFramesCount {
            seqFrame = cycle * cycleFrames() + pauseForFramesCount
        }
    }

    /// the display or dissolve time changed - keep the cycle and the place in it
    func rebaseTimeline(oldPauseFrames: Int, oldDissolveFrames: Int) {
        let oldCycleFrames = max(oldPauseFrames, 0) + max(oldDissolveFrames, 1)
        let cycle = seqFrame / oldCycleFrames
        let cycleFrame = seqFrame % oldCycleFrames
        var newCycleFrame: Int
        if cycleFrame < oldPauseFrames {
            newCycleFrame = min(cycleFrame, max(pauseForFramesCount - 1, 0))
        } else {
            let progress = Double(cycleFrame - oldPauseFrames) / Double(max(oldDissolveFrames, 1))
            newCycleFrame = max(pauseForFramesCount, 0) + Int(progress * Double(dissolveFrames()))
        }
        newCycleFrame = min(newCycleFrame, cycleFrames() - 1)
        seqFrame = cycle * cycleFrames() + newCycleFrame
    }

    /// child filters that can not step backward block the sequence
    override func blocksStepBackward() -> Bool {
        return filterSequence()?.blocksStepBackward() ?? false
    }

//MARK: set Fade Time, Display Time
    override func setTimerDt(lengthSeconds: Float) {
        let oldPauseFrames = pauseForFramesCount
        let oldDissolveFrames = dissolveFrames()
        // pass the timerDt to the real dissolve
        dissolveDT =  Double(lengthSeconds/60)
//        Logger(subsystem: LogSubsystem, category: LogCategory).info("PGLSequencedFilters setTimerDt \(self.dissolveDT) ")
        // dissolveDT is the time to add for each frame
        // bigger makes it go slower
        rebaseTimeline(oldPauseFrames: oldPauseFrames, oldDissolveFrames: oldDissolveFrames)
        setNumberValue(newValue: lengthSeconds as NSNumber, keyName: kCIinputDissolveTime)


    }

    override func setNumberValue(newValue: NSNumber, keyName: String) {
        if keyName == kCIinputSingleFilterDisplayTime  {
            let oldPauseFrames = pauseForFramesCount
            let oldDissolveFrames = dissolveFrames()
            pauseForFramesCount = Int(truncating: newValue)
            rebaseTimeline(oldPauseFrames: oldPauseFrames, oldDissolveFrames: oldDissolveFrames)
            Logger(subsystem: LogSubsystem, category: LogCategory).info("PGLSequencedFilters setNumberValue pauseForFramesCount = \(self.pauseForFramesCount) ")
            super.setNumberValue(newValue: newValue, keyName: keyName)
        }
    }
}

extension PGLSourceFilter {
    func getBackgroundImage() -> CIImage? {
        if let backgroundAttribute = attributes.first(where: { $0.isBackgroundImageInput() }){
            return backgroundAttribute.getCurrentImage()
            }
        else {
            return nil
            }
        }

    func getMaskImage() -> CIImage? {
        if let maskAttribute = attributes.first(where: { $0.isMaskImageInput() }) {
            return maskAttribute.getCurrentImage()
            }
        else {
            return nil
            }
        }
}

extension PGLFilterAttribute{
    func getCurrentImage() -> CIImage? {
        // current image from the inputCollection
        // or empty ciImage
        if inputCollection == nil {
           // get the input held by the filter
            // it is being set from the stack on each render loop
            return aSourceFilter?.inputImage() ?? nil
        }
        return inputCollection!.getCurrentImage()
    }




}
