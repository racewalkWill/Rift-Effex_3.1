//
//  PGLFilterStack.swift
//  PictureGlance
//
//  Created by Will on 3/18/17.
//  Copyright © 2017 Will. All rights reserved.
//

import Foundation
import CoreImage
import UIKit
import Photos
import PhotosUI
import os

// let defaultFilterName = "DistortionDemo"
// let defaultFilterName = "CIDepthOfField"
//let defaultFilterName = "CISourceInCompositing"
// let defaultFilterName = "CILinearGradient"
//let defaultFilterName = "CIAdditionCompositing"
//let defaultFilterName = "CIDissolveTransition"
 let defaultFilterName = kPImages


//let defaultFilterPosition = PGLFilterCategoryIndex(category: 6, filter: 0, catCodeName: "CICategoryCompositeOperations", filtCodeName: defaultFilterName)
//let defaultFilterPosition = PGLFilterCategoryIndex(category: 10, filter: 4, catCodeName: "CICategoryTransition", filtCodeName: defaultFilterName)



@MainActor
class PGLFilterStack: Equatable, Hashable  {



    // when the filter is changed - keep the old one until the new filter is applied
    // remove the apply logic.. do not keep the old one until applied.. one less button
    // March 9, 2021 Modified assumption that there is always at least one filter
    //  now stack may have no filters. isEmpty
    
    let defaultFilterPosition = PGLFilterCategoryIndex(category: 11, filter: 3, catCodeName: "CICategoryTransition", filtCodeName: defaultFilterName)
    let  kFilterSettingsKey = "FilterSettings"
    let  kFilterOrderKey = "FilterOrder"

    var activeFilters = [PGLSourceFilter]()  // make private?
        // should be unowned? a stack will always have a filter list
   
    var activeFilterIndex = 0
    /// the parm reference of the last filter rendered by #imageUpdate - an image parm fed by
    /// this stack (child stack) maps its points onto where this stack's image is drawn
    var outputReferenceRect: CGRect?
    var saveSessionUUID: UUID?

    var stackName:String = ""  // Date().description(with: Locale.current)
    weak var parentAttribute: PGLFilterAttribute?

//    var parentStack: PGLFilterStack?
    lazy var imageCIContext: CIContext = { () -> CIContext in
        guard let theRenderContext = Renderer.ciContext
        else {return CIContext() }
        return theRenderContext
    }()


//    var frameValueDeltas = PGLFilterChange()
    var storedStack: CDFilterStack?
        // was weak var managedObject write/read to Core Data
    var thumbnail: Data? //  for Core Data store

    var stackType = ""
    var exportAlbumName: String?
    var exportAlbumIdentifier: String?

    var stackMode = FilterChangeMode.add
        // StackController will change this to .replace if swipe cell command "Change" runs
    var removedFilters = [PGLSourceFilter]()

    var mapTargetSize: CGSize?


@IBInspectable  var useOldImageFeedback = false
@IBInspectable  var doPrintCropClamp = false
    // set to true to use the old image input
    // in the debugger add expression self.doPrintCropClamp = true
    // need to add a break to open the debugger

        //MARK: Hashable Equatable
    nonisolated static func == (lhs: PGLFilterStack, rhs: PGLFilterStack) -> Bool {
        return lhs === rhs
    }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(self))
    }

    // MARK: Init default
    init(){

//        setStartupDefault()

    }
    // let defaultImageName = "shoreline"
    // let defaultImageName = "GridImage"

    func setStartupDefault() {

        let startImageList = PGLImageList(localAssetIDs: [String](), albumIds: [String]()  )
        let startingFilter = (PGLFilterDescriptor(defaultFilterName, PGLTransitionFilter.self))!


        setDefault(initialList: startImageList   , filterDescriptor: startingFilter ) // with nil parms uses defaults in setDefault declaration

    }

   



    func setDefault(initialList: PGLImageList,
                    filterDescriptor: PGLFilterDescriptor ) {

        if let filter = filterDescriptor.pglSourceFilter() {
            let inputAttribute = filter.getInputImageAttribute()
            inputAttribute?.setImageCollectionInput(cycleStack: initialList)

            filter.uiPosition = defaultFilterPosition
//            filter.setCIContext(detectorContext: imageCIContext)  // imageCIContext is set by the MetalController viewDidLoad
            appendFilter(filter)
//            NSLog("PGLFilterStack #setDefault image color space = \(String(describing: initialImage.colorSpace))")
        } else
        {
            Logger(subsystem: LogSubsystem, category: LogCategory).error("PGLFilterStack FAILED setDefault")
        }
        setFiltersStackPosition()

    }

    func loadStartup(userStartupImageList: PGLImageList) {
        // this is the initial startup
        // called from the didSet block of PGLSplitViewController.startupImageList
        // PGLSplitViewController #requestStartupImage creates the imageList
        if let startingFilter = demoCreateFilter(ciFilterString: defaultFilterName) {
            append(startingFilter)
            let imageAttribute = startingFilter.getInputImageAttribute()
            guard let myAppDelegate =  UIApplication.shared.delegate as? AppDelegate
                else { Logger(subsystem: LogSubsystem, category: LogCategory).fault("PGLSplitViewController viewDidLoad fatalError(AppDelegate not loaded")
                fatalError("PGLSplitViewController could not access the AppDelegate")
            }

            myAppDelegate.appStack.targetAttribute = imageAttribute
            imageAttribute?.setImageCollectionInput(cycleStack:userStartupImageList)
//            postStackChange()

            postCurrentFilterChange() // makes DoNotDraw = false..
        }
    }

//    deinit {
//        Logger(subsystem: LogSubsystem, category: LogMemoryRelease).info("\( String(describing: self) + " - deinit" )")
//    }

    func releaseVars() {
        for aFilter in activeFilters {
            aFilter.releaseVars()
        }
    }

    /// Release the images cached by every asset this stack loaded.
    ///
    /// Each PGLAsset holds a RenderTargetSize CIImage plus a PGLCenterScaler built from
    /// it, so a large stack holds one full size image per input image. releaseVars()
    /// cannot do this - it also runs when an image list is merely replaced, where the
    /// new list can share assets with the old one. See PGLAsset #releaseCachedImages.
    ///
    /// Call before releaseVars(), which nils the inputCollection this walk needs.
    func releaseCachedImages() {
        var visitedStacks = Set<ObjectIdentifier>()
        releaseCachedImages(visited: &visitedStacks)
    }

    fileprivate func releaseCachedImages(visited: inout Set<ObjectIdentifier>) {
        guard visited.insert(ObjectIdentifier(self)).inserted
        else { return }  // child stacks are shared - do not walk one twice

        for aFilter in activeFilters + removedFilters {
            for anAttribute in aFilter.attributes {
                anAttribute.inputStack?.releaseCachedImages(visited: &visited)
                anAttribute.inputCollection?.inputStack?.releaseCachedImages(visited: &visited)

                for anAsset in anAttribute.inputCollection?.imageAssets ?? [PGLAsset]() {
                    anAsset.releaseCachedImages()
                }
            }
        }
    }

    // MARK: Step backward
    /// true if an animating filter of this stack or its child stacks can not step
    /// backward - the pause jog dial disables its backward half
    func blocksStepBackward() -> Bool {
        var visitedStacks = Set<ObjectIdentifier>()
        return blocksStepBackward(visited: &visitedStacks)
    }

    fileprivate func blocksStepBackward(visited: inout Set<ObjectIdentifier>) -> Bool {
        guard visited.insert(ObjectIdentifier(self)).inserted
        else { return false }  // child stacks are shared - do not walk one twice

        for aFilter in activeFilters {
            if aFilter.blocksStepBackward() {
                return true
            }
            for anAttribute in aFilter.attributes {
                if anAttribute.inputStack?.blocksStepBackward(visited: &visited) ?? false {
                    return true
                }
                if anAttribute.inputCollection?.inputStack?.blocksStepBackward(visited: &visited) ?? false {
                    return true
                }
            }
        }
        return false
    }

    // MARK: Filter access/move
    func hasAnimationFilter() -> Bool {
      return  activeFilters.contains { (aFilter: PGLSourceFilter) -> Bool in
            aFilter.hasAnimation
        }
    }

    /// callers must verify that isEmpty() returns false
    ///  an empty stack can not answer a filter
    func filterAt(tabIndex: Int) -> PGLSourceFilter {
            /// check tabIndex is in range of zero based activeFilters array
            /// callers always pass in the activeFilterIndex as the value of tabIndex
        if( ( tabIndex >= 0 ) && (tabIndex < activeFilters.count) )
            // activeFilterIndex = - 1 means empty stack first filter was removed
            { return activeFilters[tabIndex] }
        if let firstFilter = activeFilters.first {
            // out of range tabIndex - answer the first filter
            return firstFilter
        }
            // empty stack with a stale activeFilterIndex - answer a detached
            // placeholder instead of crashing on activeFilters[0]
        Logger(subsystem: LogSubsystem, category: LogCategory).fault("PGLFilterStack #filterAt(tabIndex:) called on empty stack - answering placeholder filter")
        return PGLFilterStack.emptyPlaceholderFilter
    }

        /// fallback answered by filterAt(tabIndex:) on an empty stack. Not in any stack.
        /// CIColorControls is a built-in CIFilter so the creation does not fail
    static let emptyPlaceholderFilter: PGLSourceFilter = PGLSourceFilter(filter: "CIColorControls")!
    func moveActiveAhead() {
        //advance activeFilterIndex
        if isEmptyStack()
            { return }
        // empty stack.. do nothing

        activeFilterIndex = min(activeFilterIndex + 1, activeFilters.count - 1) // zero based array
        // don't advance past the last one
        postFilterChangeRedraw()
    }

    func moveActiveBack() {
        //advance activeFilterIndex
        if isEmptyStack() {
            return
        }
        // empty stack.. do nothing

        activeFilterIndex = max(activeFilterIndex - 1, 0)
        // don't advance past the last one
        postFilterChangeRedraw()
    }

//    func stackNextFilter() {
//        if (activeFilterIndex == activeFilters.count - 1) {
//           addFilterAfter()
//
//        } else {
//            moveActiveAhead()
//        }
//    }

    func firstFilterIsActive() -> Bool {
        return activeFilterIndex == 0
    }

    func lastFilterIsActive() -> Bool {
        return activeFilterIndex == (activeFilters.count - 1)
    }

// MARK: Edit Paste

        /// create a BlendWithMask filter
        /// filter input  WITHOUT  an imageList
    func pasteCIImage(_ pasteImage: CIImage) {
        if isEmptyStack() {
            return
        }
        if currentFilter().canPasteImage() {
            // replace the current pasted image attribute
            if let pasteFilterAttribute = currentFilter().attribute(nameKey: kUIImagePasteFilter) {
                currentFilter().setImageValue(newValue: pasteImage, keyName:   kUIImagePasteFilter )
                pasteFilterAttribute.setImageParmState(newState: .inputPhoto)
                postFilterChangeRedraw()
//                postStackChange()
                return
            }
        }
        guard let filterDescriptor =  PGLFilterDescriptor("CIMaximumScaleTransform", PGLPasteUIImageFilter.self  )
        else {
            return }

        guard let pasteMaskFilter = filterDescriptor.pglSourceFilter()
        else {
            return }

        pasteMaskFilter.setImageValue(newValue: pasteImage, keyName:   kUIImagePasteFilter )

        let inputAttribute = pasteMaskFilter.attribute(nameKey: kUIImagePasteFilter)
        inputAttribute?.setImageParmState(newState: .inputPhoto)

        appendFilter(pasteMaskFilter)
        postStackChange()

    }
    // MARK: Add/Remove filters

    func isEmptyStack() -> Bool {
        return activeFilters.isEmpty
    }

    func isSingleFilterStack() -> Bool {
        return activeFilters.count == 1
    }

    func stackFilterName(_ forFilter: PGLSourceFilter, index: Int?) -> (String) {

        let answer =  forFilter.filterName ?? ""
//        NSLog("PGLFilterStack #stackFilterName = \(answer)")
        return answer
    }

    func indexOfFilter(_ aFilter: PGLSourceFilter) -> Int? {
        return activeFilters.firstIndex(where: { $0 === aFilter })
    }

    func append(_ newFilter: PGLSourceFilter) {
        // private - assumes inputs are set
        activeFilters.append(newFilter)
        activeFilterIndex = activeFilters.count - 1 // zero based index
        newFilter.stackPosition = activeFilterIndex
        postFilterChangeRedraw()
    }

    func appendFilter(_ newFilter: PGLSourceFilter) {
        // called from the UI - connect the output to input
//        NSLog("PGLFilterStack -> appendFilter = \(newFilter.filterName)")
        if !activeFilters.isEmpty {
            let currentFilter = activeFilters[activeFilterIndex]
            let priorOutput = imageUpdate(nil, true) // inputImage: showCurrentFilterImage:

            newFilter.setInput(image: priorOutput ,source: stackFilterName(currentFilter, index: activeFilterIndex))

            if !currentFilter.hasImageParmMissingInput() {
                // issue - when current filter input is fixed then newFilter state should change too
                // see check in #imageUpdate empty to inputPriorFilter state
                newFilter.setInputImageParmState(newState: ParmInputState.inputPriorFilter) }

        } else {
            // first filter in the stack
            if let inputImageAttribute = newFilter.getInputImageAttribute() {
                if inputImageAttribute.inputStack == nil {
                    if inputImageAttribute.imageInputIsEmpty() {
                        newFilter.setInputImageParmState(newState: ParmInputState.missingImageInput)
                    }
                } else {
                    newFilter.setInputImageParmState(newState: ParmInputState.inputChildStack)
                }
            }


        }
        newFilter.setSourceFilter(sourceLocation: (source: self, at: activeFilterIndex), attributeKey: kCIInputImageKey)
        append(newFilter)
        // transistion filter counts updated when parms are changed
        
     

    }
   
    
    /// replace keeps the point links (centers and other Position points) when the new filter has
    /// a matching linkable parm of the same attributeName.
    /// A master point first passes its value to the new point so its targets do not jump;
    /// a target point snaps to its master when it joins.
    fileprivate func movePointLinks(_ oldFilter: PGLSourceFilter, _ newFilter: PGLSourceFilter) {
        for anOldAttribute in oldFilter.attributes {
            guard let oldPoint = anOldAttribute as? PGLFilterAttributeVector,
                  oldPoint.isLinked,
                  let pointName = oldPoint.attributeName,
                  let newPoint = newFilter.attribute(nameKey: pointName) as? PGLFilterAttributeVector,
                  newPoint.isLinkable()
            else { continue }
            if oldPoint.isLinkMaster, let masterValue = oldPoint.getVectorValue() {
                newPoint.set(CIVector(x: masterValue.x, y: masterValue.y))
                    // x,y only - a 3D new point keeps its own z
            }
            oldPoint.moveLinks(to: newPoint)
        }
    }

    fileprivate func moveInputsFrom(_ oldFilter: PGLSourceFilter, _ newFilter: PGLSourceFilter) {
        // strictly this should only be used when replacing a filter
        // keep as many inputs as possible.
        var reusedInputKeys = [String]()
       let otherKeys = newFilter.imageInputAttributeKeys
        
        for anImageKey in otherKeys{
            if oldFilter.imageInputAttributeKeys.contains(anImageKey) {
                guard let inputAttribute = oldFilter.attribute(nameKey: anImageKey)
                else { continue }
                guard let newAttribute = newFilter.attribute(nameKey: anImageKey)
                else { continue }

                if let oldValue = oldFilter.localFilter.value(forKey: anImageKey) as? CIImage
                    {newFilter.setImageValue(newValue: oldValue, keyName: anImageKey)

                newAttribute.inputCollection = inputAttribute.inputCollection
                newAttribute.setTargetAttributeOfUserAssetCollection()
                newAttribute.setImageParmState(newState: inputAttribute.parmInputState )
                    // the own state - inputParmType() of a linked target answers its master's state
                newAttribute.inputStack = inputAttribute.inputStack
                newAttribute.inputSource = inputAttribute.inputSource
                newAttribute.inputSourceDescription = inputAttribute.inputSourceDescription
                // this setting of inputCollection
                // does NOT setup clones
                // therefore it does not call
                // setImageCollectionInput

                inputAttribute.moveLinks(to: newAttribute)
                    // image links follow the input - before the old filter unlinkParms()

                reusedInputKeys.append(anImageKey)
                }
            }
            
         else
                 { newFilter.setImageValue(newValue: CIImage.empty(), keyName: anImageKey)
                    let newAttribute = newFilter.attribute(nameKey: anImageKey)
                    newAttribute?.setImageParmState(newState: ParmInputState.missingImageInput)
                    // a dissolve clones a list to the second input parm
                    }
            }
        // now release any imageLists that where not reused
        // if the new filter is not a transition filter then remove the transition count
        for anOldImageKey in oldFilter.imageInputAttributeKeys {
            if !newFilter.isTransitionCategoryFilter() {
                    // remove all the old transitions
                let oldAttribute = oldFilter.attribute(nameKey: anOldImageKey)
                oldAttribute?.removeTransitionCounts()
            } else {
                // check if this attribute should be removed from transition counts
                if !reusedInputKeys.contains(anOldImageKey) {
                    let oldAttribute = oldFilter.attribute(nameKey: anOldImageKey)
                    oldAttribute?.removeTransitionCounts()
                    }
                }
            }
            // now the case where new filter is transition and old one is not
            // check the state of the new one
//                branch for newFilter.isTransitionCategoryFilter()
            if newFilter.isTransitionCategoryFilter() {
                if !oldFilter.isTransitionCategoryFilter() {

                    if let myNewTransition = newFilter as? PGLTransitionFilter {
                        myNewTransition.addTransitionCounts()
                    }

                }
                else {
                    // for dissolves with the clone of the list to the second target parm
                    // trigger the copy

                    if let firstInput = newFilter.attribute(nameKey: kCIInputImageKey) {
                        guard let firstList = firstInput.inputCollection
                            else { return }
                        newFilter.setImageListClone(imageList: firstList, sourceKey: kCIInputImageKey)
                        // setImageListClone guards against overwriting an existing list
                    }
                }
            }

        }

  

        /// from the trash icon action choice
        /// remove all images in the stack keep filters & child stacks
        ///  answer all removed images in a new PGLImageList
    func removeAllImagesAndStopAnimations(collectImagesList: PGLImageList) -> PGLImageList {
        if isEmptyStack() {
            return collectImagesList
        }

        for thisFilter in activeFilters {
            thisFilter.removeImagesTo(collectImagesList: collectImagesList)
            }
        return collectImagesList
    }

    func performFilterPick(selectedFilter: PGLSourceFilter) {
        switch stackMode {
            case .add :
                appendFilter(selectedFilter)
                stackMode = .replace // for continued changes
            case .replace:
                replace(updatedFilter: selectedFilter)

        }

    }

    func undoAddFilter(oldFilter: PGLSourceFilter) {
        if let oldFilterIndex = indexOfFilter(oldFilter) {
            if oldFilterIndex >= 0 {
                    // removedFilters.append(oldFilter)
                _ = removeFilter(position: oldFilterIndex)
                // get the display updated
                postCurrentFilterChange()
                NSLog(#function + " undo removed filter at \(String(describing: oldFilterIndex))")
            }
        }
    }

    func replace(updatedFilter: PGLSourceFilter) {

        updatedFilter.setCIContext(detectorContext: imageCIContext)
        replaceFilter(at: activeFilterIndex, newFilter: updatedFilter)
    }
    
    func replaceFilter(at: Int, newFilter: PGLSourceFilter) {
        if isEmptyStack(){
            // nothing to replace - activeFilterIndex may be a stale -1
            // after removeAllFilters/removeLastFilter. append sets the index
            append(newFilter)   // append does postFilterChangeRedraw()
            return
        }
        if (at >= 0) && (at < activeFilters.count)  {
            // in range
            let oldFilter = activeFilters[at]
            moveInputsFrom(oldFilter, newFilter)
            movePointLinks(oldFilter, newFilter)
                // before unlinkParms() drops the links of the old filter
            if let oldOutputLink = oldFilter.outputLink, oldOutputLink.isLinkMaster,
               let newOutputLink = newFilter.outputLink {
                // the inputs that followed the old filter output follow the new filter output
                oldOutputLink.moveLinks(to: newOutputLink)
            }

            removedFilters.append(oldFilter)
            oldFilter.stackPosition = -1
                // filter relationship change will be updated at save time
            oldFilter.unlinkParms()

            activeFilters[at] = newFilter
            newFilter.stackPosition = at

            if oldFilter.hasAnimation {
                oldFilter.stopAllAnimation()
            }
        
        }
        postFilterChangeRedraw()


    }

    
    func removeLastFilter() -> PGLSourceFilter? {
        var removedFilter: PGLSourceFilter?
        if !activeFilters.isEmpty {
            if activeFilters.last != nil {

                removedFilter = activeFilters.removeLast()
                if removedFilter != nil {
                    removedFilters.append(removedFilter!)
                    removedFilter?.stackPosition = -1
                    removedFilter?.unlinkParms()
                }
                if let thisTransitionFilter = removedFilter as? PGLTransitionFilter {
                    thisTransitionFilter.removeTransitionCounts()
                }
                if removedFilter?.hasAnimation ?? false {
                    removedFilter?.stopAllAnimation()
                }
                activeFilterIndex = activeFilters.count - 1 // zero based index
                }
        }
        return removedFilter //may be nil
    }

     func removeDefaultFilter() -> PGLSourceFilter? {
            var removedFilter: PGLSourceFilter?
            if !activeFilters.isEmpty {
                    removedFilter = activeFilters.removeLast()
                    removedFilters.append(removedFilter!)
                    removedFilter!.stackPosition = -1
                    removedFilter!.unlinkParms()

                    activeFilterIndex = activeFilters.count - 1 // zero based index
            }
                return removedFilter //may be nil

        }

    func removeAllFilters() {
        removedFilters.append(contentsOf: activeFilters)
        for aFilter in activeFilters {
            if let thisTransitionFilter = aFilter as? PGLTransitionFilter {
                thisTransitionFilter.removeTransitionCounts()
            }
            if aFilter.hasAnimation {
                aFilter.stopAllAnimation()
            }
            aFilter.releaseVars()
        }
        activeFilters = [PGLSourceFilter]()
        activeFilterIndex = -1 // nothing
//        setStartupDefault() // need at least one filter
    }

    func isEmptyDefaultStack() -> Bool {
        // has single filter with no image inputs
        if (activeFilters.count > 1) {
            return false
        }
        return activeFilters[0].allImageParmsMissingInput()
        // was hasImageParmMissingInput()
    }

    func stackHasFilter() -> Bool {
        return !activeFilters.isEmpty
    }

    func childStackResetParent() {
        if isChildStack() {
            // update the parent state too
            if let parentImageAttribute = parentAttribute as? PGLFilterAttributeImage {
                parentImageAttribute.setImageParmState(newState: ParmInputState.missingImageInput)
                parentImageAttribute.inputStack = nil
                if let cdImage = parentImageAttribute.storedParmImage {
                    cdImage.inputStack = nil
                }
            }
        }
    }

    func isChildStack() -> Bool {
        return parentAttribute != nil
    }

    func removeFilter(position: Int) -> PGLSourceFilter?{
        // returns removedFilter

        var returnValue: PGLSourceFilter?

        switch activeFilterIndex {
            case -1  :
                // somehow empty stack is removing a filter
                removeAllFilters()
                childStackResetParent()

                returnValue = nil
            case _ where ( activeFilters.count == 1) :
                // removing only filter in the stack
                removeAllFilters()
                childStackResetParent()
                returnValue = nil
            case _ where (position >= activeFilters.count - 1) :
                // on last filter
                returnValue =  removeLastFilter()
                    // removeLastFilter will do postTransitionFilterRemove()
            default:
                // all other cases where stack has multiple filters, take out a mid point
                let oldFilter = activeFilters.remove(at: position)
                activeFilterIndex = position
                // now outputs of prior filter go to the new activeOne inputs
                let newFilter = activeFilters[activeFilterIndex]
                moveInputsFrom(oldFilter, newFilter)
                newFilter.stackPosition = position

                removedFilters.append(oldFilter)
                oldFilter.stackPosition = -1
                oldFilter.unlinkParms()

                if oldFilter.isTransitionCategoryFilter() {
                    if !oldFilter.allImageParmsMissingInput() {
                        // was .hasImageParmMissingInput() {
                        postTransitionFilterRemove()
                    }

                }
                if oldFilter.hasAnimation {
                    oldFilter.stopAllAnimation()
                }
                returnValue = oldFilter
        }
        setFiltersStackPosition()
        postFilterChangeRedraw()

            //        returnValue?.releaseVars()
                // do not release at this point - allow undo remove to carry the inputs forward
        
        return returnValue
    }

    func hasMultipleFilters()-> Bool {
        return activeFilters.count > 1
    }

    func queuePosition() -> Stack {
        if !hasMultipleFilters() {
            return Stack.begin
        }
        if (activeFilterIndex == 0) {
            return Stack.begin
        }
        if activeFilterIndex < activeFilters.count - 1 {
            return Stack.middle
        }
        if activeFilterIndex == activeFilters.count - 1 {
            return Stack.end
        }
        return Stack.end // default return
    }

    // MARK: Filter Updates
/// some parms based on center points need to change if the image sizng changes
///  does not change non position vector parms (such as color vectors)
//    func applyParmSizeChange(changeAffine: CGAffineTransform) {
//        for aFilter in activeFilters {
//            aFilter.applyParmSizeChange(changeAffine: changeAffine)
//        }
//    }

    // MARK: Output


    func outputImage() -> CIImage? {
        // this does not do the chaining of output to input used by stackOutputImage
        if activeFilterIndex >= 0, let lastFilter = activeFilters.last {
            return lastFilter.outputImage() }
        else {
            return CIImage.empty() }
    }

    func stackOutputImage(_ showCurrentFilterImage: Bool, viewSize: CGSize? = nil) -> CIImage {
        //assumes that inputImage has been set
        if activeFilterIndex < 0 {
            return CIImage.empty() }

        if useOldImageFeedback {
            // always false - only changes with inspectable var in the debugger
            if let startImage = activeFilters.first?.inputImage() {
                return imageUpdate(startImage, showCurrentFilterImage, thisWindowSize: viewSize)
                // passing startImage will trigger a new input for any detectors..
                // but this runs every frame !
            }
            else {
                return CIImage.empty() }
        } else {
            return imageUpdate(nil, showCurrentFilterImage, thisWindowSize: viewSize)  // uses current image already set in the filter
        }
    }


    func imageUpdate(_ inputImage: CIImage?, _ showCurrentFilterImage: Bool, thisWindowSize: CGSize? = nil) -> CIImage {
        // send the inputImage to the activeFilters

        var thisImage = inputImage
        var filter: PGLSourceFilter
        var imagePosition: Int
//       NSLog("PGLFilterStack #imageUpdate inputImage = \(String(describing: inputImage))")

        if isEmptyStack() { return CIImage.empty() }
        if showCurrentFilterImage {
            imagePosition = activeFilterIndex
        } else {
            imagePosition = activeFilters.count - 1 // zero based array
            }

        var chainReferenceRect: CGRect?
            // the prior filter's parm reference - a chained input's rect (see PGLParmMapping)
        for index in 0...imagePosition { // only show up to the current filter in the stack
//            NSLog("imageUpdate START thisImage.extent = \(thisImage?.extent)")
            if index >  activeFilters.count - 1 {
                continue // stack changed by up/down navigation so bail
            }
            filter = activeFilters[index]
            filter.stackSizedOutput = nil
                // a skipped filter serves no stale output to linked inputs
            if imageInputIsEmpty(atFilterIndex: index) {
                if renderOnImageUpdate(stackInputImage: thisImage) {
                    // sequenceStack always will answer false and provide update
                    // don't render from filter with no input.
                    continue
                }
            }
            let cropTo = thisWindowSize ?? RenderTargetSize
            if thisImage != nil {
                thisImage = croppedToRenderTarget(thisImage!, cropTo: cropTo)
                filter.setInput(image: thisImage, source: nil)
                filter.setImageReferenceRect(chainReferenceRect, forKey: kCIInputImageKey)
                    // the chained image's own extent is cropped or infinite - its reference
                    // is where the prior filter's image is drawn

                if filter.hasImageParmMissingInput() && thisImage != CIImage.empty() {
                    // only change the state if there is a real image
                    if let changedAttribute = filter.getInputImageAttribute() {
                        changedAttribute.setImageParmState(newState: ParmInputState.inputPriorFilter)
                    }
                }
            }


//            if let newOutputImage = clampCropForNegativeX(input: filter.outputImage()) {
                // commented out clampCropForNegativeX.. looks like old CIImage bug is fixed see N73.5.1 UI Test fix
            
            if let newOutputImage = filter.outputImage() {
                if newOutputImage.extent.isInfinite {
//                    NSLog("PGLFilterStack imageUpdate newOutputImage has input of infinite extent")
                }
                thisImage = filter.scaleOutput(ciOutput: newOutputImage, stackCropRect: CGRect(origin: CGPoint.zero, size: cropTo))
                    // most filters do not implement scaleOutput
                    // crop in the PGLRectangleFilter scales the crop to fill the extent
                filter.stackSizedOutput = croppedToRenderTarget(thisImage!, cropTo: cropTo)
                chainReferenceRect = filter.outputReferenceRect()
                    // the same image the next filter receives - read by image inputs linked to the filter output

            } else {
               thisImage = inputImage
                // for next loop of activeFilters
//                NSLog("PGLAppStack #outputFilterStack() no output image at \(index) from filter = \(filter.filterName)")
                }
            }

        outputReferenceRect = chainReferenceRect
        return thisImage ?? CIImage.empty()
      
    }

    /// crop an image that does not fit the render target - the sizing of a filter input in #imageUpdate
    func croppedToRenderTarget(_ image: CIImage, cropTo: CGSize) -> CIImage {
        let targetRect = CGRect(origin: CGPoint.zero, size: cropTo)
        if targetRect.contains(image.extent) {
            return image
        }
        // issue CIColorDodgeBlendMode -> CIZoomBlur -> CIToneCurve
        // -> CIColorInvert -> CIHexagonalPixellate -> CICircleSplashDistortion)
        // crop an infinite extent, and also a finite extent larger than the
        // render target. CIZoomBlur grows a 1178x1668 input to a finite
        // 10220x14471 extent; a whole-image filter next (CIColorThresholdOtsu
        // histogram) then renders all 148 MP every frame - GBs of memory.
//      NSLog("PGLFilterStack imageUpdate thisImage extent exceeds the render target")
        return image.cropped(to: targetRect)
    }

    func clampCropForNegativeX(input: CIImage?) -> CIImage? {

        return input

        /*
        guard let actualInput = input else {
            return input
        }
        if actualInput.extent.isInfinite {
            // clampCrop not needed here.. insetRect goes to zero in this case
            return input}

        return input?.translateNegativeXY()

         var returnImage: CIImage!
        if ( actualInput.extent.minX  < 0) {
            // has a negative value in origin x
            // negative causes frame to offset with black border to show the origin
            // from https://developer.apple.com/videos/play/wwdc2018/503
            // crop then clamp

           let offset = abs(actualInput.extent.minX )

            let insetRect = actualInput.extent.inset(by: UIEdgeInsets(top: offset, left: offset, bottom: offset, right: offset))

            let clampedImage = actualInput.clampedToExtent() // makes infinite
             returnImage = clampedImage.cropped(to: insetRect)

        } else {
             returnImage =  actualInput
        }

        if doPrintCropClamp {
            Logger(subsystem: LogSubsystem, category: LogCategory).info("PGLFilterStack newOutputImage clamped and cropped to  \(returnImage)")

        }
        if returnImage.extent.isInfinite {
            Logger(subsystem: LogSubsystem, category: LogCategory).info("PGLFilterStack error clampCrop() returning infinite extent \(returnImage)")

        }
        return returnImage
         */
    }



    func basicFilterOutput() -> CIImage {
        //bypass all the input changes and chaining
        if isEmptyStack() {
            return CIImage.empty()
        }
        return  currentFilter().outputImage() ??
            CIImage.empty()
    }

    func postFilterChangeRedraw() {
        let updateNotification = Notification(name:PGLRedrawFilterChange)
        NotificationCenter.default.post(name: updateNotification.name, object: nil, userInfo: ["filterHasChanged" : true as AnyObject])
    }

    func postStackChange() {

        // trigger the stackController tableView to refresh
        let stackNotification = Notification(name:PGLStackChange)
        NotificationCenter.default.post(stackNotification)

    }


    func postTransitionFilterAdd() {
        let updateNotification = Notification(name:PGLTransitionExists)
        NotificationCenter.default.post(name: updateNotification.name, object: nil, userInfo: ["transitionFilterAdd" : +1 ])
    }

    func postTransitionFilterRemove() {
        let updateNotification = Notification(name:PGLTransitionExists)
        NotificationCenter.default.post(name: updateNotification.name, object: nil, userInfo: ["transitionFilterAdd" : -1 ])
    }

   

    func postCurrentFilterChange() {
        // triggers DoNotDraw to false
        let updateFilterNotification = Notification(name: PGLHideParmControlsOnFilterChange)
        NotificationCenter.default.post(name: updateFilterNotification.name, object: nil, userInfo: ["sender" : self as AnyObject])
    }


    func imageInputIsEmpty(atFilterIndex: Int) -> Bool {
        // empty implementation
        // the sequence stack filters get input from the
        // parent SequencedFilters
        let thisfilter = activeFilters[atFilterIndex]
        return thisfilter.hasImageParmMissingInput()
    }

    func renderOnImageUpdate (stackInputImage:CIImage?) -> Bool{
        // default implementation
        // sequence stack always answers true
        return stackInputImage == nil

    }

    func stackImageInputsExist() -> Bool {
            // answer false if all the filters with image inputs are empty
        // answer true if at least one active filter has an image input
        // answer true if the filters don't need image inputs

        return activeFilters.contains { !$0.allImageParmsMissingInput() }
    }

    // MARK: flattened Filters

    func addChildFilters(_ level: Int, into: inout Array<PGLFilterIndent>) {
    // make sure to travers the appStack in the same order
    // adds/deletes of filters require the whole flatten array to regenerate.
        var indexCounter = 0
        let nextLevel = level + 1
        for aFilter in activeFilters {
//            into.append(PGLFilterIndent(level, aFilter))
            aFilter.addChildFilters(nextLevel, into: &into)
            into.append(PGLFilterIndent(level, aFilter, inStack: self,index: indexCounter))


            indexCounter += 1
        }
        postFilterChangeRedraw()

    }

    // MARK: center link parms

    /// every linkable parm of this stack and its child stacks - center points and image inputs.
    /// Side effect free - unlike addChildFilters it does not post a redraw.
    func linkableParms() -> [PGLFilterAttribute] {
        var visitedStacks = Set<ObjectIdentifier>()
        var answer = [PGLFilterAttribute]()
        linkableParms(into: &answer, visited: &visitedStacks)
        return answer
    }

    fileprivate func linkableParms(into answer: inout [PGLFilterAttribute], visited: inout Set<ObjectIdentifier>) {
        guard visited.insert(ObjectIdentifier(self)).inserted
        else { return }
        for aFilter in activeFilters {
            for anAttribute in aFilter.attributes {
                anAttribute.inputStack?.linkableParms(into: &answer, visited: &visited)
                if anAttribute.isLinkable() {
                    answer.append(anAttribute)
                }
            }
            if let anOutputLink = aFilter.outputLink, anOutputLink.isLinkable() {
                answer.append(anOutputLink)
            }
        }
    }

    /// the stack and filter index of each step from this stack down to filter - nil if filter is
    /// not in this stack or its child stacks. The last step holds the filter itself.
    func filterPath(to filter: PGLSourceFilter) -> [(stack: PGLFilterStack, index: Int)]? {
        var visitedStacks = Set<ObjectIdentifier>()
        return filterPath(to: filter, visited: &visitedStacks)
    }

    fileprivate func filterPath(to filter: PGLSourceFilter, visited: inout Set<ObjectIdentifier>) -> [(stack: PGLFilterStack, index: Int)]? {
        guard visited.insert(ObjectIdentifier(self)).inserted
        else { return nil }
        for (index, aFilter) in activeFilters.enumerated() {
            if aFilter === filter {
                return [(stack: self, index: index)]
            }
            for anAttribute in aFilter.attributes {
                if let childPath = anAttribute.inputStack?.filterPath(to: filter, visited: &visited) {
                    // the child stack renders inside this filter
                    return [(stack: self, index: index)] + childPath
                }
            }
        }
        return nil
    }

    func stackRowCount() -> Int {
        // number of filters including the filters of child stacks
        var childRowCount = 0
        for aFilter in activeFilters {
            childRowCount += aFilter.stackRowCount()
        }
        return childRowCount
    }

    // MARK: Navigation / numbering


    /// callers must verify that stack is notEmpty before calling this method.
    /// an empty stack can not return a current filter
    func currentFilter() -> PGLSourceFilter {
//        NSLog("\( String(describing: self) + "-" + #function)" + " activeFilterIndex = \(activeFilterIndex)")
        
         return filterAt(tabIndex: activeFilterIndex)
    }


//    func priorFilter() -> PGLSourceFilter? {
//        // either move to prior in the stack or just the first if only 1
//
//        moveActiveBack() // this changes the filter by adding to the stack
//        //        filterUpdate(updatedFilter: currentFilter()!)
//        return filterAt(tabIndex: activeFilterIndex)
//    }

    func postFilterNameInTitleBar() {
           /// update the navigationItem title to the current filter name
        if isEmptyStack() { return }
       let newFilterName = currentFilter().displayTitle()
       let filterNameUpdateNotification = Notification(name:PGLCurrentSequenceFilterName,
                                                       object: nil,
                                                       userInfo: ["newFilterName" : newFilterName as Any ])
       NotificationCenter.default.post(filterNameUpdateNotification)
   }



    func filterNumber() -> Int {
        return  activeFilterIndex + 1
    }

    func setFiltersStackPosition() {
        // assign stackPostion value to each filter in the stack
        for index in 0..<activeFilters.count {
            activeFilters[index].stackPosition = index
        }
    }


    func filterName() -> String {
        if isEmptyStack() { return "" }
        if activeFilterIndex < 0 { return ""}
        if activeFilters.count == 0 {return "" }
        let theCurrentFilter = filterAt(tabIndex: activeFilterIndex)
        return theCurrentFilter.displayTitle()
    }

    func outputFilterName() -> String {
        if activeFilters.isEmpty {
            return ""
        }
        return activeFilters.last!.displayTitle()
    }

    func filterNumLabel(maxLen: Int?) -> String {
        // removed category name logic 2021-04-10
        let returnString = String( filterName())

        if let localMax = maxLen {
            return String(returnString.prefix(localMax) ) }
        else { return returnString }


    }
//
//    func nextStackName() -> String {
//        // this stack name + filterNumberLabel of the current filter
//        return "@->" + stackName + " filter: " + filterNumLabel(maxLen: 20)
//    }

    func parentParmName(aParm: PGLFilterAttribute) -> String {
        return aParm.parentParmFilterName()
    }




   
// MARK: Save Image


    func writeTestCDStacks(stackProvider: PGLStackProvider){
        // TEST method for saving... not called from the UI
        // called from saveStackImage
           // store starting from the top level
           // each stack will write in turn as it is referenced
           // do not need to iterate the collection
        // called by saveHEIFToPhotols
        let moContext = stackProvider.persistentContainer.viewContext
        // NOT background execution in the testing methods

       _ = self.writeCDStack(moContext: moContext)

       if moContext.hasChanges {
       do { try moContext.save()
        Logger(subsystem: LogSubsystem, category: LogCategory).info("PGLAppStack #writeCDStacks save called")
           } catch {
            Logger(subsystem: LogSubsystem, category: LogCategory).error("writeCDStacks error alert: \(error.localizedDescription)")
            DispatchQueue.main.async {
                // put back on the main UI loop for the user alert
                let alert = UIAlertController(title: "Data Store Error", message: "PGLFilterStack writeCDStacks() \(error.localizedDescription). Try again using the 'Save As' choice", preferredStyle: .alert)

                alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Default action"), style: .default, handler: { _ in

                }))
                Logger(subsystem: LogSubsystem, category: LogCategory).notice("writeCDStacks error calling alert on open viewController ")
                let myAppDelegate =  UIApplication.shared.delegate as! AppDelegate
                myAppDelegate.displayUser(alert: alert)

            }
           }
               }

       }



    func saveTestStackImage(stackProvider: PGLStackProvider)  {
        // TEST method for saving... not called from the UI

        DoNotDraw = true
           _ = self.saveTestToPhotosLibrary(stack: self, stackProvider: stackProvider)
        do { DoNotDraw = false } // executes at the end of this function

//        }
    }

    func saveTestToPhotosLibrary( stack: PGLFilterStack, stackProvider: PGLStackProvider )   -> Bool {
                      // check if the album exists..) {
               // save the output of this stack to the photos library
                               // Create a new album with the entered title.

               var assetCollection: PHAssetCollection?


              if let existingAlbumId = stack.exportAlbumIdentifier {
                   let fetchResult  = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [existingAlbumId], options: nil)
                   assetCollection = fetchResult.firstObject

              } else {
                   // check for existing albumName
               if let aAlbumExportName = stack.exportAlbumName {
                   // find it or or create it.
                   // leave assetCollection as nil to create

                 // fatalError( "PHAssetCollection needs to search for a matching album title #saveToPhotosLibrary")
                   // how to do this???
                  let albums = getAlbums()
                    let matching = filterAlbums(source: albums, titleString: aAlbumExportName)
                   if matching.count > 0 {
                       assetCollection = matching.last!.assetCollection
                   }


                   }
               }

               return self.saveTestHEIFToPhotosLibrary(exportCollection: assetCollection, stack: stack, dataProvider: stackProvider)


    }

    func saveTestHEIFToPhotosLibrary(exportCollection: PHAssetCollection?, stack: PGLFilterStack, dataProvider: PGLStackProvider ) -> Bool {
//        if let heifImageData = PGLOffScreenRender().getOffScreenHEIF(filterStack: stack) {
        if self.exportAlbumName == nil {
            // don't export to photo lib if no album name
            self.writeTestCDStacks(stackProvider: dataProvider)
            return true
        }
        guard let uiImageOutput = PGLOffScreenRender().captureUIImage(filterStack: stack)
        else {
            return false }

//        PHPhotoLibrary.shared().performChanges({
        if (try? PHPhotoLibrary.shared().performChangesAndWait({

            let creationRequest = PHAssetChangeRequest.creationRequestForAsset(from: uiImageOutput)
                //           heif from  creationRequest.addResource(with: .fullSizePhoto, data: heifImageData, options: nil)

            if exportCollection == nil {
                    // new collection
                let assetCollectionRequest = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: stack.exportAlbumName ?? "exportAlbum")

                assetCollectionRequest.addAssets([creationRequest.placeholderForCreatedAsset!] as NSArray)
                stack.exportAlbumIdentifier = assetCollectionRequest.placeholderForCreatedAssetCollection.localIdentifier

            } else {
                    // asset collection exists
                let addAssetRequest = PHAssetCollectionChangeRequest(for: exportCollection!)
                addAssetRequest?.addAssets([creationRequest.placeholderForCreatedAsset!] as NSArray)
            }

        })) != nil
          {  // savedOk = true
            self.writeTestCDStacks(stackProvider: dataProvider)
            return true }
        else { return false }

}



    // MARK: photos Output
      func filterAlbums(source: [PGLUUIDAssetCollection], titleString: String?) -> [PGLUUIDAssetCollection] {
             if titleString == nil { return source }
             else { return source.filter { $0.contains(titleString)} }
         }

      func getAlbums() -> [PGLUUIDAssetCollection] {
          // make this generic with types parm?
          var answer = [PGLUUIDAssetCollection]()
          let albums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular , options: nil)
          for index in 0 ..< (albums.count ) {
                  answer.append( PGLUUIDAssetCollection( albums.object(at: index))!)

          }
//          NSLog("PGLImageCollectionMasterController #getAlbums count = \(answer.count)")
          return answer
      }

}



/// One saved photo no longer in the Photos library, as a row of the save sheet
struct PGLMissingPhotoRow: Identifiable, Equatable {
        /// unique per image list - a cloned list shares its missing photos' ids
    let id: String
    let missingPhotoId: PGLMissingPhoto.ID
    let filterName: String
    let parmName: String
        /// 1 based position in the saved image list
    let position: Int
}

extension PGLFilterStack {

    /// The missing photos of every image list in this stack and its child stacks,
    /// with the list that holds each one - for the save sheet rows and their removal.
    func missingPhotoRows() -> [(row: PGLMissingPhotoRow, imageList: PGLImageList)] {
        var answer = [(row: PGLMissingPhotoRow, imageList: PGLImageList)]()
        for aFilter in activeFilters {
            for anImageParm in aFilter.imageParms() ?? [PGLFilterAttributeImage]() {
                if let imageList = anImageParm.inputCollection {
                    let listKey = ObjectIdentifier(imageList).hashValue
                    for aMissing in imageList.missingPhotos {
                        let row = PGLMissingPhotoRow(id: "\(listKey)-\(aMissing.id.uuidString)",
                                                     missingPhotoId: aMissing.id,
                                                     filterName: aFilter.descriptorDisplayName ?? aFilter.filterName,
                                                     parmName: anImageParm.attributeDisplayName ?? anImageParm.attributeName ?? "",
                                                     position: aMissing.storedIndex + 1)
                        answer.append((row, imageList))
                    }
                }
                answer.append(contentsOf: anImageParm.inputStack?.missingPhotoRows() ?? [])
            }
        }
        return answer
    }

    /// true if any image input in this stack or its child stacks is a limited Photos
    /// access pick outside the 'Selected Photos'. These images are not stored with the stack.
    func hasLimitedAccessPickedImages() -> Bool {
        for aFilter in activeFilters {
            for anImageParm in aFilter.imageParms() ?? [PGLFilterAttributeImage]() {
                if anImageParm.inputCollection?.hasTransientAssets ?? false { return true }
                if anImageParm.inputStack?.hasLimitedAccessPickedImages() ?? false { return true }
            }
        }
        return false
    }
}
