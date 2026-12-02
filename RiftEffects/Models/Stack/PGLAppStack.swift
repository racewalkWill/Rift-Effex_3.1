//
//  PGLAppStack.swift
//  Glance
//
//  Created by Will on 12/8/18.
//  Copyright © 2018 Will Loew-Blosser. All rights reserved.
//

import Foundation
import os
import UIKit
import CoreData
import Combine


let  PGLStackChange = NSNotification.Name(rawValue: "PGLStackChange")
let  PGLStackNameChange = NSNotification.Name(rawValue: "PGLStackNameChange")

let PGLSelectActiveStackRow = NSNotification.Name(rawValue: "PGLSelectActiveStackRow")
 // 2021/02/02 PGLSelectActiveStackRow may not be used.. remove?

//let  PGLOptimizeStack = NSNotification.Name(rawValue: "PGLOptimizeStack")
let PGLRunLuminanceMeasureFlag = NSNotification.Name(rawValue: "PGLRunLuminanceMeasureFlag")

let PGLUndoManagerLevels = 8

enum StackDisplayMode: String {
     case All
     case Single
    var localizedTitle: String {
        switch self {
        case .All: return NSLocalizedString("All", comment: "Show all filters mode button")
        case .Single: return NSLocalizedString("Single", comment: "Show single filter mode button")
        }
    }
}
@MainActor
class PGLAppStack {

    ///  final image output  stack
    var outputStack: PGLFilterStack

    /// selected stack in the UI - may be a child or the top stack
    var viewerStack = PGLFilterStack()

    var pushedStacks = [PGLFilterStack]()
  
//    var initialImagePick: PGLImageList
//    var pixelBuffer: TestPixelBuffer?




    lazy var appRenderer: Renderer = Renderer(globalAppStack: self)

    lazy var videoMgr: PGLVideoMgr = PGLVideoMgr()

    var flatCellFilters = [PGLFilterIndent]()
    var stackSectionArray = [PGLStackSection]()

        // flat array of filters in the stack trees

        /// display just the current filter if true
    var showFilterImage = false
    var publishers = [any Cancellable]()
    var cancellable: (any Cancellable)?
    var appStackUndoManager = UndoManager()
    var runTimeSeconds: Int = 0  // length of PGLCaptureOutput saved video
    var limitedAccessLoadNoticePending = false
        // one load notice for all the image parms of a stack load - see postLimitedAccessLoadNotice()
    /// missing photos counted for the pending postMissingPhotosLoadNotice - 0 when none is pending
    var missingPhotosLoadNoticeCount = 0

    lazy var dataProvider: PGLStackProvider = {
        let appDelegate = UIApplication.shared.delegate as? AppDelegate

        let provider = PGLStackProvider(with: appDelegate!.dataWrapper.persistentContainer )
        // set the provider with a background context

         provider.setBackgroundContext()
            // use background becuase this is for the imageController, filter, parms controllers
            // no fetchedResultsController: this provider only reads and writes the current
            // stack. An app lifetime controller over every CDFilterStack row would retain
            // all of them (and their realized graphs) for the life of the process.
        
        return provider
    }()

    var photoMgr: PGLCachedImageMgr = PGLCachedImageMgr()

   

    // controls displaying the current intermediate viewer data stack image or the final output

    init(){
        // if no saved stacks
        Logger(subsystem: LogSubsystem, category: LogNavigation).notice( "start PGLAppStack init()")

        outputStack = viewerStack
//        initialImagePick = PGLImageList.
//        pixelBuffer = TestPixelBuffer()
//        let myCenter =  NotificationCenter.default
//        cancellable = myCenter.publisher(for:  PGLRunLuminanceMeasureFlag)
//            .sink() { [weak self]
//                myUpdate in
//                guard let self = self else { return }
//                NSLog("PGLAppStack: received PGLRunLuminanceMeasureFlag")
//                //  call this at the end
//                if activeFilterIsLastRow() {
//                    // stop the lumninanceMeasurs
//                    self.endOptimizeStack()
//                }
//                else {
//                    // if the current filter has failed Luminance test - it's black
//                    // remove it
//                    let currentDisplayFilter = self.viewerStack.currentFilter
//                    let filterIsBlack = currentDisplayFilter().isAverageLuminanceNearZero
//                    if filterIsBlack
//                    { NSLog (" removing filter from stack because- filterIsBlack")
//
//                        DispatchQueue.main.async {
//                            let removeFilterIndex = self.viewerStack.activeFilterIndex
//                            _ = self.viewerStack.removeFilter(position: removeFilterIndex)
//                            NSLog (" removed filter from stack at index \(removeFilterIndex)")
//                            // this will also advance the activeFilterIndex to the next filter
//                            // the next filter luminance will thus be checked on the next drawBasicCenter(in..)
//                            // now add imageInputs to the next filter in case some are missing from the
//                            // removeFilter(position:) action
//                            if self.viewerStack.activeFilterIndex < 0 {
//                                // minus 1 index = empty stack
//                                return
//                            } else {
//                                self.viewerStack.currentFilter().setDemoImageInputs()
//                            }
//
//
//
//                        }
//                    } else {
//                            // if the current filter passes Lumanance test - it's not back
//                            // move to the next one
//                        DispatchQueue.main.async {
//                            self.moveActiveAhead()
//                        }
//                    }
//                }
//
//            }
//        publishers.append(cancellable!)

        appStackUndoManager.levelsOfUndo = PGLUndoManagerLevels


    }

    // MARK: REFACTOR ParmController
    // this section contains the logic from the PGLSelectParmController
    // to set values into the parm attribute.
    // REFACTOR vars moved from PGLSelectParmController
    var currentFilter: PGLSourceFilter?
    var targetAttribute: PGLFilterAttribute?
    // the imageController viewDidLoad or appear
    // should perform the highlight logic..

    var parmControls = [String : UIView]() // string index by attributeName
        // holds point and textfield input controls
    var parms =  [String : PGLFilterAttribute]() // string index by attributeName

    var isImageControllerOpen = false { // set to false when PGLAssetGridController or other controllers in the detail are open
       // MARK: appStackParmRefactor
       //  make sure this is set correctly in the iphone compact mode where imageController
        // is not visible
        didSet{
//            NSLog ("PGLAppStackl isImageControllerOpen = \(isImageControllerOpen)")
//            NSLog ("PGLAppStackl isImageControllerOpen oldValue = \(oldValue)")
        }
    }

    /// The currently visible image controller. The save is broadcast via
    /// NotificationCenter to every live PGLImageController, but only this one
    /// should perform it. Set in PGLImageController.viewDidAppear(); weak so a
    /// released/stale controller auto-nils rather than being saved to.
    weak var activeImageController: PGLImageController?

    /// answer true if demoStack created in the viewerStack
    func createDemoStack(view: UIView) {
        // check if stacks exist.. if not then
//        RenderTargetSize = view.bounds.size

        viewerStack.createDemoStack(appStack: self)


    }
    
    func setParms(newFilterParms: [PGLFilterAttribute]) {
            // MARK: appStackParmRefactor

        // Sender?
        // set parms with the attributeName as the dictionary key for the filterAttribute
        // what about clearing old  buttons  in updateParmControls?
        parms =  [String : PGLFilterAttribute]()
        for anAttribute in newFilterParms {
            parms[anAttribute.attributeName!] = anAttribute
        }
    }

    //MARK: Video

//    var videoState: VideoSourceState = .None

    func setupVideoPlayer(newVideo: PGLAssetVideoPlayer, controller: PGLImageController?) {
        guard let theImageController = controller
            else { return }

        videoMgr.stopForLoad()

        addVideoAsset(newVideo: newVideo)
            // maybe another video is already running or loaded

        addVideoBtn(toController: theImageController)

    }
    func addVideoBtn(toController: PGLImageController?) {
        guard let newImageController = toController
        else { return }
        videoMgr.addStartStopButton(imageController: newImageController)
    }

    func addVideoAsset(newVideo:PGLAssetVideoPlayer) {
        videoMgr.addVideoAsset(newVideo: newVideo)
    }

    func setVideoBtnIsHidden(hide: Bool) {

        // make all of them the same state of visible
        videoMgr.setVideoBtnIsHidden(hide: hide)

    }

//MARK: Remove images,filters

    func removeImagesFromStack() -> PGLImageList {
        let allImages = PGLImageList()
        _ = self.outputStack.removeAllImagesAndStopAnimations(collectImagesList: allImages)
//        resetNeedsRedraw()
            // with no images the animation state is .none - hides the play/pause button
            // 'Remove Filters' re-posts the transition count for its new default filter
        NotificationCenter.default.post(name: PGLClearAnimationState, object: nil)
        postStackChange()
        DoNotDraw = true  // will be reset on any filter change
        return allImages

    }

    func removeFiltersFromStack() {
        // pick up the images first
        let allImages = removeImagesFromStack()
        releaseTopStack()
        let newStack = PGLFilterStack()
        let startingFilter = (PGLFilterDescriptor(defaultFilterName, PGLTransitionFilter.self))!
        newStack.setDefault(initialList: allImages, filterDescriptor: startingFilter)
        resetOutputAppStack(newStack)
            // reset calls postStackChange()
        DoNotDraw = false

    }

    // MARK: Master Data Object Stacks
    func postStackChange() {
        
        let stackNotification = Notification(name:PGLStackChange)
        NotificationCenter.default.post(stackNotification)

        postFilterChangeRedraw()
    }

    func postSelectActiveStackRow() {
        let rowChange = Notification(name: PGLSelectActiveStackRow)
        NotificationCenter.default.post(rowChange)

    }

     func resetOutputAppStack(_ userPickedStack: PGLFilterStack) {
        viewerStack = userPickedStack
        outputStack = viewerStack // same as init
        pushedStacks = [PGLFilterStack]()
        postStackChange()
    }

    func resetToTopStack(newStackId: NSManagedObjectID) {
        // new stack loaded from the data store
        // replace current data
        // clear persistentContext of the old context - so that it reloads from data in saved state

        releaseTopStack()
        guard let newCDStack = loadCDStack(stackId: newStackId)
        else { return }

        let userPickedStack = PGLFilterStack.init()
        userPickedStack.on(cdStack: newCDStack)
        userPickedStack.resolveParmLinks()

        resetOutputAppStack(userPickedStack)
    }

    func loadCDStack(stackId: NSManagedObjectID ) -> CDFilterStack?
    {
        var cdStack: CDFilterStack!
        guard let currentBackgroundContext = dataProvider.providerManagedObjectContext
        else { return nil }
        do {  cdStack =  try currentBackgroundContext.existingObject(with: stackId) as? CDFilterStack

        } catch {
            Logger(subsystem: LogSubsystem, category: LogCategory).error("resetToTopStack error  \(error.localizedDescription)")
            DispatchQueue.main.async {
                // put back on the main UI loop for the user alert
                let alert = UIAlertController(title: "Data Error", message: "PGLFilterStack loadCDStack() \(error.localizedDescription). ", preferredStyle: .alert)

                alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Default action"), style: .default, handler: { _ in

                }))

                let myAppDelegate =  UIApplication.shared.delegate as! AppDelegate
                myAppDelegate.displayUser(alert: alert)

            }
            return nil // on error
        }
        return cdStack
    }

    /// load stack from library and assign as child stack of the current imageParm
    func loadChildStack(childStackId: NSManagedObjectID, onParm: PGLFilterAttributeImage) {
        guard let newCDStack = loadCDStack(stackId: childStackId)
        else { return }
        let userPickedStack = PGLFilterStack.init()
        userPickedStack.on(cdStack: newCDStack)
        userPickedStack.resolveParmLinks()
            // only the links inside the picked stack - links of the current stack keep their unsaved state
        NSLog("PGLAppStack loadChildStack onParm \(onParm)")

        let isSequenceStackload = onParm.loadChildStackToSequenceStack(inAppStack: self, userPickLibraryStack: userPickedStack)
        if !isSequenceStackload {
            // not a sequenceStack context just load the basicChild
            addChildStackBasic(userPickedStack, onParm)
        }

    }

    func releaseTopStack() {
        rollbackStack()
             // removes unsaved changes from the NSManagedObjectContext
         // disconnect the cdStack from the old selected stack..
         //  release the old pglStack
 //        outputStack.storedStack = nil
         // 2022-07-23  the line to set to nil did not fix memory
        videoMgr.resetVars()

        // Release the PHCachingImageManager images. PGLAsset #runCacheLoad starts
        // caching every asset of every image list at RenderTargetSize with
        // .highQualityFormat / .exact, and nothing stopped it - the cache grew for the
        // life of the process, and it holds no heap instances the memory graph lists so
        // it does not show up in an instance count.
        // The all-assets form is the reliable one: #stopCaching(for:targetSize:) only
        // matches requests made at the same targetSize, and RenderTargetSize changes
        // with rotation and with the loaded stack's saved globalSize.
        Task { [photoMgr] in
            await photoMgr.stopCaching()
        }

        // Fault the Core Data rows this stack realized before the filters drop their
        // references to them - releaseCDGraph needs storedFilter, storedParmImage and
        // storedParmValue still set to find every realized row. Without it the rows
        // leak: they hold each other through their relationships, so ARC never
        // collects them once the pglStack is released.
        // The rollbackStack() above has discarded the unsaved changes that
        // releaseCDGraph requires to be gone.
        outputStack.releaseCDGraph()

        // Drop the per asset RenderTargetSize CIImages. Also before releaseVars(),
        // which nils the inputCollection this walk reaches the assets through.
        outputStack.releaseCachedImages()

        outputStack.releaseVars()
//        dataProvider.reset() 
            // too drastic - #reset invalidates every object retrieved through this
            // context, including any fetchedResultsController results. The
            // releaseCDGraph() above faults only the rows this stack realized, and a
            // fault stays valid and refires from the store on next access.
        resetNeedsRedraw()
        currentFilter = nil
        targetAttribute = nil
        parmControls = [String : UIView]() // string index by attributeName
                                           // holds point and textfield input
        parms =  [String : PGLFilterAttribute]()
        appStackUndoManager = UndoManager()
        appStackUndoManager.levelsOfUndo = PGLUndoManagerLevels

             // nil out refs so the memory is released
    }

    func resetNeedsRedraw() {
        let updateNotification = Notification(name:PGLResetNeedsRedraw)
        NotificationCenter.default.post(name: updateNotification.name, object: nil, userInfo: nil)
    }
    
    func removeDefaultEmptyFilter() {
        if outputStack.isEmptyDefaultStack() {
          _ = outputStack.removeDefaultFilter()
            }
    }

    func resetViewStack() {
        viewerStack = outputStack
        // when showing stacks the user can choose
        // any filter - parent or child.
        
    }

    func isActive(filterIndent: PGLFilterIndent) -> Bool {
        if viewerStack ===  filterIndent.stack {
            // on the right stack
            let currentActiveIndex = viewerStack.activeFilterIndex
            return currentActiveIndex == filterIndent.filterPosition

        } else {
            return false
        }
    }

    func moveTo(filterIndent: PGLFilterIndent) -> Bool {
        Logger(subsystem: LogSubsystem, category: LogCategory).info("PGLAppStack #moveTo(filterIndent: \(filterIndent.filterPosition)")
        /// check if move is needed - already on the correct filter?
//        if isActive(filterIndent: filterIndent) {
//            return false
//        }
        ///  move to the new filter
        // set old filter to non selected
        viewerStack = filterIndent.stack
        // now get new cell setup
        filterIndent.stack.imageCIContext = viewerStack.imageCIContext
            // set the context from the old viewStack
 
        viewerStack.activeFilterIndex = filterIndent.filterPosition
        // remove from pushedStacks???
        pushedStacks.removeAll(where: { $0 === viewerStack })
        postStackChange()
        return true


    }

        /// triggers a single frame redraw
        /// needs redraw  is reset to false by the Renderer after the frame is drawn
    func postFilterChangeRedraw() {
        // triggers a single frame redraw
        // it is reset to false by the Renderer after the frame is drawn
        let updateNotification = Notification(name: PGLHideParmControlsOnFilterChange)
                                                // was PGLRedrawFilterChange)
        NotificationCenter.default.post(name: updateNotification.name, object: nil, userInfo: ["filterHasChanged" : true as AnyObject])

        let notificationRedrawFilter = Notification(name: PGLRedrawFilterChange)
        NotificationCenter.default.post(name: notificationRedrawFilter.name, object: nil, userInfo: ["filterHasChanged" : true as AnyObject])
    }

    func addChildSequenceStackTo(aSequence: PGLSequenceStack, parm: PGLFilterAttribute) -> PGLSequenceStack {
        // same as addChildStackTo(parm: PGLFilterAttribute)
        // but with different stack class

        // see also for loading sequence from coredata
        // PGLFilterAttributeImage sets up the sequenceStack
        // in #readCDParmImage(..) with the #setUpStack(onParentImageParm:..)

        addChildStackBasic(aSequence, parm)
       // DOES NOT  pushChildStack(newStack)
            // pushChildStack make newStack as the current masterDataStack
        return aSequence
    }
    
    func addChildStackBasic(_ newStack: PGLFilterStack, _ parm: PGLFilterAttribute) {
            //        newStack.setStartupDefault() // Images null filter is starting filter
//        newStack.stackName = viewerStack.nextStackName()
        newStack.stackName = viewerStack.parentParmName(aParm: parm)

        newStack.stackType = "input"
                    NSLog("addChildStackBasic newStack.stackName = \(newStack.stackName) , parm \(parm)")
        newStack.parentAttribute = parm
            //        newStack.parentStack = viewerStack


        parm.inputStack = newStack
        parm.setImageParmState(newState: ParmInputState.inputChildStack)
            // Notice the didSet in inputStack: it hooks output of stack to input of the attribute
            //        resetCellFilters() // the flattened filter list needs update for the new stack
        if !newStack.isEmptyStack() {
                // a library child stack is new image input - ends the .none animation
                // state of Trash 'Remove Images'. An empty +Effex child stack posts when
                // its images are picked (setImageCollectionInput)
            NotificationCenter.default.post(name: PGLImageInputAdded, object: nil)
        }
        postStackChange() // causes imageController view.isHidden = true
            // hides the visual output.
    }

    func addChildStackTo(parm: PGLFilterAttribute) {
        // the parm takes the output of a set of filters in a filterStack
        // as the visual input
        let  newStack = PGLFilterStack()
       
        addChildStackBasic(newStack, parm) // causes resetCellFilters too
        pushChildStack(newStack)  // make newStack as the current masterDataStack
    }

    func pushChildStack(_ child: PGLFilterStack) {
        child.imageCIContext = viewerStack.imageCIContext

        pushedStacks.append(viewerStack)
        viewerStack = child
        postStackChange()
    }

    func popToParentStack() {
        if pushedStacks.count > 0 {
            viewerStack = pushedStacks.removeLast()
            postStackChange()
        }
    }
    func popToParentStack(upTo: Int) {
            // usually upTo is negative.. going back up the stack
        let counter = abs(upTo)
        if upTo == 0 { return }
            for _ in 1 ... counter {
                if pushedStacks.count > 0 {
                    viewerStack = pushedStacks.removeLast()
                }
            }
            postStackChange()
    }



    func hasParentStack() -> Bool {
//        NSLog("PGLAppStack #hasParentStack pushedStacks.count = \(pushedStacks.count)")
        return pushedStacks.count > 0
    }

    func getViewerStack() -> PGLFilterStack {
           // see also similar outputOrViewFilterStack()
            // the return value should not be stored by a caller
            // this value will change to other instances of PGLFilterStack
            // only send messages to the viewStack

           return viewerStack
       }

    func outputOrViewFilterStack() -> PGLFilterStack {
        // either the masterDataStack (the current one)
        // or the stack for the output image (another stack!)
        if showFilterImage {
            // looking at the current stack's filter output image
            return viewerStack
        }
        else { // show the final output
            return outputStack

        }
    }

    func setFilterChangeModeToAdd() {
        viewerStack.stackMode = FilterChangeMode.add
    }

    func setFilterChangeModeToReplace() {
        viewerStack.stackMode = FilterChangeMode.replace
    }

    // MARK: Child Stack push/pop

    func moveActiveAhead() {
        // called before the postSelectActiveStackRow
        guard let startingActiveRow = activeFilterCellRow()
            else { return }
            // viewerStackRow in cellFilters
        let endRow = flatRowCount() - 1 // zero based array
        if startingActiveRow  == endRow {
            return  // don't change now at the end of all the filters
        }
        let  nextRowCell = flatCellFilters[startingActiveRow + 1 ]

       _ = moveTo(filterIndent: nextRowCell)
        viewerStack.postFilterNameInTitleBar()
    }

    func currentActiveFilter() -> PGLSourceFilter? {
        if showFilterImage {
            if viewerStack.isEmptyStack() {
                return nil
            }
            return viewerStack.currentFilter()
        } else {
            if outputStack.isEmptyStack() {
                return nil
            }
            return outputStack.currentFilter()
        }
    }
    func moveActiveBack() {
        // called before the postSelectActiveStackRow

        guard let startingActiveRow = activeFilterCellRow()
            else { return }
//        let endRow = flatRowCount() - 1 // zero based array
        if startingActiveRow  == 0 {
            return  // don't change now at start
        }
        let  nextRowCell = flatCellFilters[startingActiveRow - 1 ]

      _ =  moveTo(filterIndent: nextRowCell)
        viewerStack.postFilterNameInTitleBar()
    }

    // MARK: flattened Filters
    // cache the flattenFilters.. reset on filter change.
    /// build the header tree for each indent level - an indent level  is  one or more childStacks
    func flattenFilters() -> [PGLFilterIndent] {
        // make sure to travers the appStack in the same order
        // adds/deletes of filters require the whole flatten array to regenerate.
        // update the stackController cells subTitles .. parent may change..

        var flatAnswer = [PGLFilterIndent]() // empty
        var level = 0
        var stackIndex = 0
        for aFilter in outputStack.activeFilters {
            level += 1
            aFilter.addChildFilters(level, into: &flatAnswer)
            level -= 1

            flatAnswer.append(PGLFilterIndent(level, aFilter, inStack: outputStack,index: stackIndex))
            stackIndex += 1
        }
        // reset the array of stack sections
        stackSectionArray = stackSectionsBasic(filterIndents: flatAnswer)
        return flatAnswer
    }

    // MARK: parm links

    /// parms of the whole app stack, including child stacks, that master may link to
    func linkCandidates(for master: PGLFilterAttribute) -> [PGLFilterAttribute] {
        return outputStack.linkableParms().filter {
            ($0 !== master) && master.canLink(to: $0) && isLinkInFrameOrder(master: master, target: $0)
        }
    }

    /// image inputs that the output of a filter may feed - the Link swipe of a stack filter row
    func outputLinkCandidates(for master: PGLFilterAttributeOutput) -> [PGLFilterAttribute] {
        guard master.canBeLinkMaster()
            else { return [PGLFilterAttribute]() }
        return linkCandidates(for: master)
    }

    /// parms that could drive target - for an image input, the image inputs with photos to share
    /// and the outputs of earlier filters
    func linkMasterCandidates(for target: PGLFilterAttribute) -> [PGLFilterAttribute] {
        return outputStack.linkableParms().filter {
            ($0 !== target) && !$0.isLinkTarget && $0.canBeLinkMaster() && $0.canLink(to: target)
                && isLinkInFrameOrder(master: $0, target: target)
        }
    }

    /// true if the master is rendered before the target in each frame.
    /// Only a filter output master has an order - the target filter, or a filter that holds the
    /// target in a child stack, must come after the source filter in the stack of the source.
    /// A link back up the stack would feed last frame's output into an earlier filter, and the
    /// CIImage recipe would grow on every frame.
    func isLinkInFrameOrder(master: PGLFilterAttribute, target: PGLFilterAttribute) -> Bool {
        guard let outputMaster = master as? PGLFilterAttributeOutput
            else { return true }
        guard let sourceFilter = outputMaster.aSourceFilter,
              let targetFilter = target.aSourceFilter,
              let sourcePath = outputStack.filterPath(to: sourceFilter),
              let sourceStep = sourcePath.last,
              let targetPath = outputStack.filterPath(to: targetFilter)
            else { return false }
        if sourcePath.contains(where: { $0.stack is PGLSequenceStack }) {
            // a sequence stack renders one of its filters at a time
            return false
        }
        return targetPath.contains { ($0.stack === sourceStep.stack) && ($0.index > sourceStep.index) }
    }

    /// unlink any link to a parm that is no longer in the app stack
    /// - a filter removed with its child stack, or a stale undo -
    /// and any filter output link that a filter move put out of frame order.
    func pruneParmLinks() {
        let activeParms = outputStack.linkableParms()
        let activeIds = Set(activeParms.map { ObjectIdentifier($0) })
        for aParm in activeParms {
            if let master = aParm.linkMaster, !activeIds.contains(ObjectIdentifier(master)) {
                master.unlink(target: aParm)
            }
            for aTarget in aParm.linkTargets where !activeIds.contains(ObjectIdentifier(aTarget)) {
                aParm.unlink(target: aTarget)
            }
            for aTarget in aParm.linkTargets where !isLinkInFrameOrder(master: aParm, target: aTarget) {
                aParm.unlink(target: aTarget)
            }
        }
    }

    func filterAt(indexPath: IndexPath) -> PGLFilterIndent {
        // each child stack adds one indent
        // 
        return flatCellFilters[indexPath.row]
    }

    func isIndexPathInRangeForFlattendFilters(indexPath: IndexPath) -> Bool {
        return indexPath.row < flatCellFilters.count
    }

    func moveFilter(fromSourceRow: IndexPath, destinationRow: IndexPath ) {

        // empty or just one element}
        // fromSourceRow and destinationRow are indexes to flattenFilter array

        let sourceIndentCell = filterAt(indexPath: fromSourceRow)
        let targetIndentCell = filterAt(indexPath:  destinationRow)

        let sourceStack = sourceIndentCell.stack
        let targetStack = targetIndentCell.stack

//        if targetStack !== sourceStack {
//                // may be different stacks
//                // could be a move from or to a child stack from a parent stack
//            // test for parent state
//            if targetStack.isChildStack(){
//                if targetIndentCell.filterPosition == 0 {
//                    // should insert into source stack
//                    targetStack = sourceStack
//                }
//            }
//        }

        // is the sourceFilter a transition that may change transition state with the move?
        // i.e. dissolve with priorFilterInput will lose an input if moved to first
        // capture initial state
        let oldSourceStackPosition = sourceIndentCell.filter.stackPosition
        let oldImageInput = sourceIndentCell.filter.getInputImageAttribute() // may be nil depending on filter type
        let isPriorFilterInput = (oldImageInput?.parmInputState == ParmInputState.inputPriorFilter) // nil answers false

        // so movw
        let sourceFilter = sourceStack.activeFilters.remove(at: sourceIndentCell.filterPosition)
        targetStack.activeFilters.insert(sourceFilter, at: targetIndentCell.filterPosition)

        // reset the imageInput chain
        // does first filter need inputs set? priorFilter is no longer valid
        // could have inputCollection or a childStack as working input
        if targetIndentCell.filterPosition == 0 {
            if let inputImageAttribute = targetStack.activeFilters[0].getInputImageAttribute(){
                    if inputImageAttribute.parmInputState == ParmInputState.inputPriorFilter {
                        inputImageAttribute.setImageParmState(newState: ParmInputState.missingImageInput)
                    }
                }
        }

        for index in 1 ..< targetStack.activeFilters.count {
            let priorFilter = targetStack.activeFilters[index - 1 ]
            let aFilter = targetStack.activeFilters[index]
            aFilter.setInput(image: priorFilter.outputImage(),source: targetStack.stackFilterName(priorFilter, index: index))

            aFilter.setInputImageParmState(newState: ParmInputState.inputPriorFilter)
            }

        targetStack.setFiltersStackPosition()
        if targetStack !== sourceStack {
            sourceStack.setFiltersStackPosition()
        }
        if (sourceFilter.stackPosition == 0) && (oldSourceStackPosition != 0) {
            // moved and may have lost an input as the first in the stack
            if sourceFilter.isTransitionCategoryFilter() {
                if isPriorFilterInput {
                   
                    oldImageInput?.postTransitionFilterRemove() // this attribute is removed
                    // check if other attributes have multiple
//                    if !notifyTransitionsExist() {
//                        postTransitionFilterRemove()
//                    }
                    }


            }

        }
        pruneParmLinks()
            // a filter output link may now point back up the stack
    }

    

    func activeFilterIsLastRow() -> Bool {
        guard let activeRow = activeFilterCellRow() else { return true }
        return activeRow == flatCellFilters.count - 1
    }

    func activeFilterCellRow() -> Int? {
        // answer the cellFilter index for the appStack viewerStack.activeIndex
        if viewerStack.isEmptyStack() {
            return nil }
        let viewerActiveIndex = viewerStack.activeFilterIndex
        if viewerActiveIndex >= flatCellFilters.count  { return nil }
            // in the case of a removeFilter(indexPath:) in the stack
            // then the activeFilterIndex may not be updated yet
        if viewerActiveIndex == -1 { return nil }

        return flatCellFilters.firstIndex(where: {$0.stack === viewerStack && $0.filterPosition == viewerActiveIndex}) ?? 0
    }

    func mapCellRowToStackIndex(index: IndexPath) -> Int {
        // a row click on the filterStack needs to be mapped to the
        // indexRow of the parent or child stack
        // the reverse of activeFilterCellRow
        var stackFilterIndent: PGLFilterIndent?
        if flatCellFilters.count > index.row - 1 {
             stackFilterIndent = flatCellFilters[index.row] }
        else { return 0 }
        return stackFilterIndent?.filterPosition ?? 0


    }

    func stackRowCount() -> Int {
        // number of filters including the filters of child stacks
       return outputStack.stackRowCount() // will traverse all filters and child stacks
    }

    func flatRowCount() -> Int {
        // rows including all the rows of childStacks
        return flatCellFilters.count
    }
    func resetCellFilters() {
        flatCellFilters = flattenFilters()
    }

    func filterIndent(atIndex: IndexPath) -> PGLFilterIndent? {
        let sectionFilterRow = atIndex.row
        let currentSections = stackSections()
        let sectionIndex = atIndex.section - 1

        // range validity checks
        if (sectionIndex <  0) || (sectionIndex >= currentSections.endIndex) {
            return nil
        }
        if sectionFilterRow >= currentSections[sectionIndex].filterIndents.endIndex {
            return nil }

        let aFilterIndent = currentSections[sectionIndex].filterIndents[sectionFilterRow]
        return aFilterIndent
    }
    
    func indexPathFor(filterIndent: PGLFilterIndent) -> IndexPath {
//        let section = filterIndent.level + 1

        let section = 1
            //assumes section 0 is the stack name/album
            // and section 1 is the filters that are indented for each child stack

        let row = flatCellFilters.firstIndex(of: filterIndent) ?? 0

        return IndexPath(row: row, section: section)

    }

    func isLastFilterOfSection(currentFilter: PGLFilterIndent) -> Bool {
//        guard let aFilterIndent = filterIndent(atIndex: atIndex)
//            else {  return false }
        let currentSections = stackSections()
        if currentSections.isEmpty {
            return false
        }

        let mySection = currentSections.first(where: { $0.stack() == currentFilter.stack })
        let sectionFilterCount = mySection?.sectionRowCount() ?? 1

        let isLastInSection =  (currentFilter.level > 0 ) && (currentFilter.filterPosition == (sectionFilterCount - 1))
        return isLastInSection
    }

    /// return true if this filter is either last filter of the top stack or
    /// in single filter mode this is the activeFilter image showing
    func isOutputFilter(_ aPGLFilter: PGLFilterIndent) -> Bool {
        if viewerStack.isEmptyStack() {
            return false
        }
        if showFilterImage {
            let thisIsTheOutput =  aPGLFilter.filter === viewerStack.currentFilter()
            return thisIsTheOutput }
        else {
            // only the last filter is the output filter
            guard let lastFilter = flatCellFilters.last else {
                return false
            }
            let thisIsTheFinalOutput =  (aPGLFilter.filter === lastFilter.filter)
            return thisIsTheFinalOutput

        }
    }

    //MARK: Stack sections

    func stackSectionsBasic(filterIndents: [PGLFilterIndent]) -> [PGLStackSection] {
        var answerSections = [PGLStackSection]()
        var sectionsDict: [PGLFilterStack: PGLStackSection] = [:]
        var thisSection: PGLStackSection?

        if filterIndents.isEmpty {
            return answerSections }

        for thisCellIndent in filterIndents {
            thisSection = sectionsDict[thisCellIndent.stack]
            if thisSection != nil
                {  thisSection!.append(thisCellIndent) }
            else
                { let newSection = PGLStackSection([thisCellIndent])
                answerSections.append(newSection)
                sectionsDict[thisCellIndent.stack] = newSection
            }
        }
        return answerSections.sorted(by: {$0.stackHeaderIndentLevel() >= $1.stackHeaderIndentLevel()})
    }

    func stackSections() -> [PGLStackSection] {
        return stackSectionArray
    }

    // MARK: Display state
    func resetDrawableSize() {
        for aCellIndent in flatCellFilters {
            aCellIndent.filter.resetDrawableSize()
        }
    }

    func toggleShowFilterImage() {
        // do not toggle if the stacks will not produce image output
        // it needs to have an image input set before it can toggle
        if !stackOutputExists() {
            return
        }

        showFilterImage = !showFilterImage
        // if the current filter is a child then update the
        // viewer stack too
        self.postFilterChangeRedraw() 
    }

    func stackOutputExists() -> Bool {
        return outputStack.stackImageInputsExist()
    }


    func animationState() -> PGLAnimationState {
        return appRenderer.animationState()
    }



}
