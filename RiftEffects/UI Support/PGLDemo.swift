//
//  PGLDemo.swift
//  Surreality
//
//  Created by Will on 1/23/21.
//  Copyright © 2021 Will Loew-Blosser. All rights reserved.
//

import Foundation
import Photos
import PhotosUI
import UIKit
import os

@MainActor
class PGLDemo {
        // create random groups of image/filters
        // pull images from 'Favorites' album
        // supports PGLStackController Random button
        // supports Test classes

    static var GuideMode: Bool = false {
        didSet {
            PGLGuide.resetAll()
        }
    }
    static let NoRandomChildStackPercentage = 90  // integer 0 to 100
                                                  // percentage to control how often a child stack is added in the Random function
                                                  // 100 means child stack is never added
        /// user images for random construction - chosen each app session
        /// by PGLDemo.ensureRandomImages(..) from picked photos or Favorites.
        /// nil until chosen. Not persisted across launches.
        /// PGLRandomFilterMaker also sets it from the Parms 'Library' pick
    static var RandomImageList: PGLImageList?

    static let MinListSize = 3
    static let MaxListSize = 10
    let NumOfFilters = 5

    static var FavoritesAlbumList: PGLAlbumSource?
    var appStack: PGLAppStack!
    let saveOutputToPhotoLib = false
    static var CurrentDemoGroup = 0
    static var Category1Index = 0


    static let TransistionFilters =  PGLFilterCategory("CICategoryTransition")!.filterDescriptors
    static let StylizeFilters =  PGLFilterCategory("CICategoryStylize")!.filterDescriptors
    static let DistortFilters = PGLFilterCategory("CICategoryDistortionEffect")!.filterDescriptors
    static let GeometryFilters = PGLFilterCategory("CICategoryGeometryAdjustment")!.filterDescriptors
    static let GradientFilters = PGLFilterCategory("CICategoryGradient")!.filterDescriptors
    static let SharpenFilters = PGLFilterCategory("CICategorySharpen")!.filterDescriptors
    static let BlurFilters = PGLFilterCategory("CICategoryBlur")!.filterDescriptors
    static let CompositeFilters = PGLFilterCategory("CICategoryCompositeOperation")!.filterDescriptors
    static let HalfToneFilters = PGLFilterCategory("CICategoryHalftoneEffect")!.filterDescriptors
    static let ColorAdjFilters = PGLFilterCategory("CICategoryColorAdjustment")!.filterDescriptors
    static var ColorEffectFilters = PGLFilterCategory("CICategoryColorEffect")!.filterDescriptors
    static let TileFilters = PGLFilterCategory("CICategoryTileEffect")!.filterDescriptors
    static let GeneratorFilters = PGLFilterCategory("CICategoryGenerator")!.filterDescriptors


    static let SingleFilterGroups = [BlurFilters,ColorAdjFilters, ColorEffectFilters,StylizeFilters, DistortFilters, GeometryFilters,SharpenFilters, HalfToneFilters , TileFilters ]
        // ,GeneratorFilters, GradientFilters TileFilters
    static let GeneratorGroups = [GeneratorFilters, GradientFilters]
    static let CompositeGroups = [CompositeFilters, TransistionFilters]

    var setInputToPrior = false
    var iPhoneCompact = true

    static func toggleGuideMode() {
        PGLDemo.GuideMode = !PGLDemo.GuideMode
    }

        // MARK: Demo
    func addFiltersTo(stack: PGLFilterStack, filterCount: Int? = nil) {
            // put filterCount (default NumOfFilters) random filters on the stack
            // filters from random groups in singleFilterGroups
            // An existing black output (video frame not ready, images not loaded)
            // can not be judged - filters are then added without the check
        let measureOutput = measureFilterOutput && (stackOutputIsVisible(stack) ?? true)

        for _ in 0..<(filterCount ?? NumOfFilters) {
            addCheckedFilter(stack: stack, measureOutput: measureOutput) {
                let groupIndex = Int.random(in: 0 ..< PGLDemo.SingleFilterGroups.count)
                let aGroup = PGLDemo.SingleFilterGroups[groupIndex]
                let aFilterIndex = Int.random(in: 0 ..< aGroup.count)
                return aGroup[aFilterIndex].pglSourceFilter()
            }
        }
    }

    /// appends a filter from makeFilter with image inputs and random parms.
    /// A filter that leaves the stack output black gets new random parms, then is
    /// replaced by another filter from makeFilter - up to MaxFilterTries.
    /// Only the new filter is removed so the stack keeps its last visible output.
    /// Answers the accepted filter, nil if every try was black
    @discardableResult
    func addCheckedFilter(stack: PGLFilterStack, measureOutput: Bool,
                          makeFilter: () -> PGLSourceFilter?) -> PGLSourceFilter? {
        for filterTry in 1...PGLDemo.MaxFilterTries {
            guard let thisFilter = makeFilter() else {
                continue
            }
            thisFilter.setDefaults()
            Logger(subsystem: LogSubsystem, category: LogCategory).notice("addFiltersTo \(thisFilter.localizedName()) \(String(describing: thisFilter.filterName))")
            stack.appendFilter(thisFilter)
                // will parmState to inputPriorState if there is prior input
            let pushedStackCount = appStack.pushedStacks.count
                // a child stack added by setImageInputs becomes the viewerStack
            setImageInputs(thisFilter)
            thisFilter.setRandomParms()

            if !measureOutput || hasVideoInput(thisFilter)
                || findVisibleOutput(filter: thisFilter, stack: stack) {
                Logger(subsystem: LogSubsystem, category: LogCategory).notice("addFiltersTo accepted \(String(describing: thisFilter.filterName), privacy: .public) on try \(filterTry, privacy: .public)")
                return thisFilter
            }
            Logger(subsystem: LogSubsystem, category: LogCategory).notice("addFiltersTo rejected black output \(String(describing: thisFilter.filterName), privacy: .public) on try \(filterTry, privacy: .public)")
            discardRandomFilter(thisFilter, stack: stack, pushedStackCount: pushedStackCount)
        }
        return nil
    }

    // MARK: Output check
        /// stack output luminance at or below this is a black screen
    static let BlackLuminanceThreshold: CGFloat = 0.02
        /// random filters tried for each filter slot of addFiltersTo(stack:)
    static let MaxFilterTries = 3
        /// random parm settings tried for each filter
    static let MaxParmTries = 3
        /// inputTime values tried for an animated filter - may be black at one end of the animation
    static let TimeInputTries: [Double] = [0.0, 0.5, 1.0]

        /// set by generateRandomStack when the random images are loaded.
        /// false skips the output check - unloaded images measure as black
    var measureFilterOutput = false

    /// true if the stack output is not black. nil if it can not be measured (no render context)
    func stackOutputIsVisible(_ stack: PGLFilterStack) -> Bool? {
        guard stack.stackHasFilter()
        else { return nil }  // empty stack has no output to judge
        guard let luminance = Renderer.displayLuminance(of: stack.stackOutputImage(false))
        else { return nil }
        return luminance > PGLDemo.BlackLuminanceThreshold
    }

    /// tries random parms, and for an animated filter several inputTime values,
    /// until the stack output is not black. A visible inputTime is kept.
    /// Answers false if every try is black
    fileprivate func findVisibleOutput(filter: PGLSourceFilter, stack: PGLFilterStack) -> Bool {
        let hasTimeInput = filter.localFilter.inputKeys.contains(kCIInputTimeKey)
        for parmTry in 1...PGLDemo.MaxParmTries {
            if parmTry > 1 {
                filter.setRandomParms()
            }
            if hasTimeInput {
                for aTime in PGLDemo.TimeInputTries {
                    filter.setNumberValue(newValue: NSNumber(value: aTime), keyName: kCIInputTimeKey)
                    if stackOutputIsVisible(stack) ?? true {
                        return true
                    }
                }
            } else if stackOutputIsVisible(stack) ?? true {
                return true
            }
        }
        return false
    }

    /// a video input has no frame until playback starts - its output can not be judged
    fileprivate func hasVideoInput(_ filter: PGLSourceFilter) -> Bool {
        for anImageKey in filter.imageInputAttributeKeys {
            guard let imageAssets = filter.attribute(nameKey: anImageKey)?.inputCollection?.imageAssets
            else { continue }
            if imageAssets.contains(where: { $0.isVideo() }) {
                return true
            }
        }
        return false
    }

    /// removes a rejected random filter. It was never shown or saved, so it is kept out of
    /// the stack removedFilters. Any child stack it added is closed and the viewerStack
    /// moves back up to the stack
    fileprivate func discardRandomFilter(_ filter: PGLSourceFilter, stack: PGLFilterStack, pushedStackCount: Int) {
        let extraPushedStacks = appStack.pushedStacks.count - pushedStackCount
        if extraPushedStacks > 0 {
            appStack.popToParentStack(upTo: -extraPushedStacks)
        }
        filter.removeImagesTo(collectImagesList: PGLImageList())
            // posts the transition removes and stops child stack animations
        _ = stack.removeLastFilter()
        stack.removedFilters.removeAll { $0 === filter }
    }

    func setDemoImageInputs(imageParm: PGLFilterAttribute) {
            // creates an imageList for the targetAttribute
            //use up to PGLDemo.MaxListSize images if a transition filter
            // otherwise just one image
            // see also PGLSourceFilter.setDemoImageInputs()


                // use images from the global PGLDemo.RandomImageList
            if imageParm.inputParmType() == ParmInputState.missingImageInput {
                guard let randomImages = PGLDemo.RandomImageList
                else {
                        // callers run PGLDemo.ensureRandomImages first
                    Logger(subsystem: LogSubsystem, category: LogCategory).error("PGLDemo #setDemoImageInputs RandomImageList not chosen")
                    return
                }
                let newbieList = randomImages.clone(toParm: imageParm)

                newbieList.randomPrune(imageParm: imageParm)
                    // the PGLAssets are shared with PGLDemo.RandomImageList - a released
                    // stack (PGLAppStack #releaseTopStack) clears their images, so reload
                let emptyAssets = newbieList.imageAssets.filter { $0.imageNotAvailable() }
                if !emptyAssets.isEmpty {
                    Logger(subsystem: LogSubsystem, category: LogCategory).debug ("setDemoImageInputs reloading \(emptyAssets.count, privacy: .public) released assets")
                    _ = newbieList.runCacheLoad(emptyAssets)
                }
                if newbieList.isEmpty() {
                    Logger(subsystem: LogSubsystem, category: LogCategory).error("PGLDemo #setInputTo no images in list")
                }
                imageParm.setImageCollectionInput(cycleStack: newbieList)
            }
    }

    static func fetchFavoritesList() ->  PGLAlbumSource? {

        if PGLDemo.FavoritesAlbumList == nil {
            let userFavorites = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumFavorites , options: nil)


            if let theFavoriteAlbum = userFavorites.firstObject {
                let fetchResultAssets = PHAsset.fetchAssets(in: theFavoriteAlbum , options: nil)
                let theInfo =  PGLAlbumSource( theFavoriteAlbum,fetchResultAssets)
                    //                                          init(_ assetAlbum: PHAssetCollection, _ result: PHFetchResult<PHAsset>? ))
                    // init(_ assetAlbum: PHAssetCollection, _ result: PHFetchResult<PHAsset>? )
                PGLDemo.FavoritesAlbumList = theInfo
            }
        }
        return PGLDemo.FavoritesAlbumList

    }

    /// count of Favorites album assets visible to the app (limited access may hide some)
    static func favoritesCount() -> Int {
        return PGLDemo.fetchFavoritesList()?.fetchCount() ?? 0
    }

    static func getRandomImagesFromFavorites() -> PGLImageList {

        guard let favoriteAssets = PGLDemo.fetchFavoritesList()?.assets(), !favoriteAssets.isEmpty
        else {
                // may be limited access to photo lib
            return PGLImageList()
        }

            // shuffle so each image is picked at most once
            // takes all favorites if there are fewer than MaxListSize
        let selectedAssets = favoriteAssets.shuffled().prefix(PGLDemo.MaxListSize)
        let randomAssetIDs = selectedAssets.map(\.localIdentifier)

        let newImageList = PGLImageList(localAssetIDs: randomAssetIDs, albumIds: [String]() )

        return newImageList
    }

    /// answers a new list of the RandomImageList assets in random order.
    /// The PGLAssets are shared with RandomImageList - released images are reloaded
    static func randomImageListCopy() -> PGLImageList {
        let sourceAssets = PGLDemo.RandomImageList?.imageAssets ?? [PGLAsset]()
        let newImageList = PGLImageList(localPGLAssets: sourceAssets.shuffled())
        let emptyAssets = newImageList.imageAssets.filter { $0.imageNotAvailable() }
        if !emptyAssets.isEmpty {
            _ = newImageList.runCacheLoad(emptyAssets)
        }
        return newImageList
    }

    func mightAddChildStack(attribute: PGLFilterAttribute) -> Bool {
            // use childStack infrequently..
            // need a guard to usually return false without change
            // if childStack added then return true
            // random 1 in 10 chance to addChildStack..
        let skipAddChild = Int.random(in: 1...100) < PGLDemo.NoRandomChildStackPercentage
        if skipAddChild { return false }

        Logger(subsystem: LogSubsystem, category: LogCategory).debug("adding ChildStack at \(String(describing: attribute.attributeName))")
        guard let imageAttribute = attribute as? PGLFilterAttributeImage
        else { return false }
        appStack.addChildStackTo(parm: imageAttribute)
        let childStack = appStack.viewerStack // the new childStack

        addFiltersTo(stack: childStack)
        if !childStack.stackHasFilter() {
                // every child filter was rejected as black - use images instead
            childStack.childStackResetParent()
            childStack.parentAttribute = nil
            appStack.popToParentStack()
            return false
        }
        return true
    }

    fileprivate func setImageInputs(_ targetFilter: PGLSourceFilter) {
        let imageAttributesNames = targetFilter.imageInputAttributeKeys

        for anImageAttributeName in imageAttributesNames {
            guard let thisAttribute = targetFilter.attribute(nameKey: anImageAttributeName) else { continue }
            if thisAttribute.inputParmType() == ParmInputState.missingImageInput {

                let newChildAdded = mightAddChildStack(attribute: thisAttribute)
                if !newChildAdded {
                    setDemoImageInputs(imageParm: thisAttribute) // the six images from favorites

                }
            } else {
                Logger(subsystem: LogSubsystem, category: LogCategory).error("PGLDemo #setInputTo skip setting imageInputs in \(targetFilter.filterName)")
                Logger(subsystem: LogSubsystem, category: LogCategory).error("PGLDemo skip \(anImageAttributeName) inputParmType = \(String(describing: thisAttribute.inputParmType()))")
            }
        }
    }

        // MARK: Random
    func generateRandomStack( thisAppStack: PGLAppStack    ) async {

            // filter output is checked for black as the stack is built -
            // the photos must be loaded first or every output measures black
        measureFilterOutput = await PGLDemo.awaitRandomImagesReady()

        templateDemoSetup( currentAppStack: thisAppStack)

        if PGLDemo.CurrentDemoGroup >= PGLDemo.CompositeGroups.count {
                // keeps moving forward each time random button is clicked
                // clears back to zero if app restarts
            PGLDemo.CurrentDemoGroup = 0
        }

        let group1 = PGLDemo.CompositeGroups[PGLDemo.CurrentDemoGroup]
        let targetStack = appStack.viewerStack // appStack.outputFilterStack()
        let measureOutput = measureFilterOutput && (stackOutputIsVisible(targetStack) ?? true)

            // the first filter is a composite or transition filter - its images are the
            // stack input. Category1Index steps through the group on each click.
            // Category1Index is shared by the groups so it wraps to the group size
        let firstRandomFilter = addCheckedFilter(stack: targetStack, measureOutput: measureOutput) {
            let firstFilterIndex = PGLDemo.Category1Index % group1.count
            PGLDemo.Category1Index = (firstFilterIndex + 1) % group1.count
            return group1[firstFilterIndex].pglSourceFilter()
        }
        PGLDemo.CurrentDemoGroup += 1

        addFiltersTo(stack: targetStack, filterCount: NumOfFilters - 1)

        targetStack.stackName = "Random Filters"
            //was  firstRandomFilter.filterName + "+ various filters"
        targetStack.stackType = targetStack.stackName
        if saveOutputToPhotoLib {
            targetStack.exportAlbumName = "Random" }
        else { targetStack.exportAlbumName = nil }

            // set the stack with the title, type, exportAlbum for save
        Logger(subsystem: LogSubsystem, category: LogCategory).notice("PGLDemo multipleInputTransitionFilters \(targetStack.stackName) first filter \(String(describing: firstRandomFilter?.filterName), privacy: .public)")

        templateDemoCompletion(startingDemoFilter: firstRandomFilter)
            // posts PGLHideParmControlsOnFilterChange - PGLImageController shows the new results
    }

        // MARK: Setup

    func templateDemoSetup( currentAppStack: PGLAppStack) {
        appStack = currentAppStack
        if appStack.showFilterImage {
                // turn off the single filter view
            appStack.toggleShowFilterImage() }
        setInputToPrior = appStack.viewerStack.stackHasFilter()
    }

    func templateDemoCompletion( startingDemoFilter: PGLSourceFilter? ) {

        appStack.viewerStack.activeFilterIndex = 0
        if setInputToPrior {
            startingDemoFilter?.setInputImageParmState(newState: ParmInputState.inputPriorFilter)
        }

        let updateFilterNotification = Notification(name:PGLHideParmControlsOnFilterChange)
        NotificationCenter.default.post(name: updateFilterNotification.name, object: nil, userInfo: ["sender" : self as AnyObject])
            // triggers PGLImageController to set view.isHidden to false
            // show the new results !


        let notificationRedrawFilter = Notification(name: PGLRedrawFilterChange)
        NotificationCenter.default.post(name: notificationRedrawFilter.name, object: nil, userInfo: ["filterHasChanged" : true as AnyObject])
            // trigger several frames of redraw

    }



    fileprivate func addDemoFilterWithImages(_ filter0: PGLSourceFilter?, _ targetStack: PGLFilterStack, _ appStack: PGLAppStack ) {

        if filter0 == nil {
            return
        }
        targetStack.appendFilter(filter0!)
        
        guard let imageKeys = filter0?.imageInputAttributeKeys else { return }

        for anImageParm in imageKeys {
            let thisImageAttribute = filter0?.attribute(nameKey: anImageParm)
            appStack.targetAttribute = thisImageAttribute
            if thisImageAttribute?.inputParmType() == ParmInputState.missingImageInput {
                setDemoImageInputs(imageParm: thisImageAttribute!)
            }
        }


    }

    func createSequenceFilter() -> PGLSequencedFilters {
        let theDescriptor = PGLFilterDescriptor(kPSequencedFilter, PGLSequencedFilters.self)

        guard let seqFilter = theDescriptor?.pglSourceFilter() as? PGLSequencedFilters
        else {   fatalError("Did not create SequencedFilters" ) }
        return seqFilter
    }

        //MARK: Templates

    func blendTemplate(appStack: PGLAppStack) {
            // set better parm values

        let filterNames = ["CIDissolveTransition","CIBumpDistortion", "CIBlendWithMask", "CIRadialGradient", "CIDissolveTransition" ]
        templateDemoSetup( currentAppStack: appStack)

        let targetStack = appStack.viewerStack
        if let imageFilter = targetStack.demoCreateFilter(ciFilterString: filterNames[0]) {
            imageFilter.setDefaults()

            let bumpFilter = targetStack.demoCreateFilter(ciFilterString: filterNames[1])
            let blendMaskFilter = targetStack.demoCreateFilter(ciFilterString: filterNames[2])
            let gradientFilter = targetStack.demoCreateFilter(ciFilterString: filterNames[3])
            let dissolveFilter = targetStack.demoCreateFilter(ciFilterString: filterNames[4])

            addDemoFilterWithImages(blendMaskFilter,  targetStack, appStack)

            // create child stack of images and bump
            // add to background image
            guard let backgroundImageAttribute = blendMaskFilter?.attribute(nameKey: kCIInputBackgroundImageKey)
            else { return }
        appStack.addChildStackTo(parm: backgroundImageAttribute)
        let childStack = appStack.viewerStack // the new childStack


        addDemoFilterWithImages(imageFilter,  childStack, appStack)


        addDemoFilterWithImages(bumpFilter, childStack, appStack)

            // add radial gradient as mask

        guard let maskImageTarget = blendMaskFilter?.attribute(nameKey: kCIInputMaskImageKey) as? PGLFilterAttributeImage
        else { return  }
        appStack.addChildStackTo(parm: maskImageTarget)
        let maskChildStack = appStack.viewerStack // the new childStac
        addDemoFilterWithImages(gradientFilter, maskChildStack, appStack)

        if let blendInputImage = blendMaskFilter?.attribute(nameKey: kCIInputImageKey) as? PGLFilterAttributeImage {
            appStack.addChildStackTo(parm: blendInputImage)
            let blendChildStack = appStack.viewerStack
            // set source images for the dissolve
            setDemoImageInputs(imageParm: (dissolveFilter?.attribute(nameKey: kCIInputImageKey))!)
            addDemoFilterWithImages(dissolveFilter,  blendChildStack, appStack)
        }

            // set up blend demo parms
            // values from LogParmValues = true and review of the log on iPad
            //            CIBumpDistortion setVectorValue(newValue:keyName:)( [1110 848] , inputCenter )
            //            CIBumpDistortion setNumberValue(newValue:keyName:)( 473.0233 , inputRadius )
            //            CIBumpDistortion setNumberValue(newValue:keyName:)( 0.9302326 , inputScale )
            //            CIRadialGradient setVectorValue(newValue:keyName:)( [1149 892] , inputCenter )
            //            CIRadialGradient setNumberValue(newValue:keyName:)( 483.7209 , inputRadius0 )
            //            CIRadialGradient setNumberValue(newValue:keyName:)( 223.2558 , inputRadius1 )
            // values for iPhone 14 Pro
            //            CIBumpDistortion setVectorValue(newValue:keyName:)( [780 570] , inputCenter )
            //            CIRadialGradient setVectorValue(newValue:keyName:)( [995 667] , inputCenter )
            let  bumpInputCenter = if iPhoneCompact {CIVector(x: 780, y: 570)} else {CIVector(x: 995, y: 667)}
            let   radialInputCenter =  if iPhoneCompact {CIVector(x: 995, y: 667)} else {CIVector(x: 1149, y: 892)}

            bumpFilter?.setVectorValue(newValue: bumpInputCenter, keyName: "inputCenter")
            bumpFilter?.setNumberValue(newValue: 473.0233, keyName: "inputRadius")
            bumpFilter?.setNumberValue(newValue: 0.9302326, keyName: "inputScale")
            gradientFilter?.setVectorValue(newValue: radialInputCenter, keyName: "inputCenter")
            gradientFilter?.setNumberValue(newValue: 483.7209, keyName: "inputRadius0")
            gradientFilter?.setNumberValue(newValue: 223.2558, keyName: "inputRadius1")

        for aMultipleInputFilter in ([imageFilter, dissolveFilter]) {
            aMultipleInputFilter?.setTimerDt(lengthSeconds: 3.0)
            _ = aMultipleInputFilter?.notifyTransitionsExist()
        }

        templateDemoCompletion( startingDemoFilter: imageFilter)
    }
}

    func edgeTemplate(appStack: PGLAppStack ) {
        // this template needs to start with empty stack
        // remove any filters in the stack
        appStack.viewerStack.removeAllFilters()

        let filterNames = [ "CIEdges", "CIEdgeWork", "CIGaborGradients", "CICannyEdgeDetector"  ]

        templateDemoSetup( currentAppStack: appStack)


        let targetStack = appStack.viewerStack
        let edgeSequence = createSequenceFilter()
        edgeSequence.addChildSequenceStack(appStack: appStack)
        addDemoFilterWithImages(edgeSequence,  targetStack, appStack)

        
        for filterName in filterNames {
            if let anEdgeFilter = targetStack.demoCreateFilter(ciFilterString: filterName)
            {
                edgeSequence.filterSequence()?.appendFilter(anEdgeFilter)
            }

        }
        templateDemoCompletion( startingDemoFilter: edgeSequence)
//        targetStack.postTransitionFilterAdd() // makes the redraws run
//        targetStack.postCurrentFilterChange() // makes DoNotDraw =

    }

    func toneTemplate(appStack: PGLAppStack ) {
        let filterNames = ["CIDissolveTransition","CIToneCurve" ]
        templateDemoSetup( currentAppStack: appStack)
        let targetStack = appStack.viewerStack
        if let imageFilter = targetStack.demoCreateFilter(ciFilterString: filterNames[0]) {
            imageFilter.setDefaults()
            addDemoFilterWithImages(imageFilter,  targetStack, appStack)
            let toneFilter = targetStack.demoCreateFilter(ciFilterString: filterNames[1])


            addDemoFilterWithImages(toneFilter, targetStack, appStack)
            imageFilter.setTimerDt(lengthSeconds: 3.0)
            _ = imageFilter.notifyTransitionsExist()

                // iPhone tone curve points - to observe set LogParmValues = true
                //            CIToneCurve setVectorValue(newValue:keyName:)( [0.489 0.179] , inputPoint1 )
                //            CIToneCurve setVectorValue(newValue:keyName:)( [0.46 0.488] , inputPoint2 )
                //            CIToneCurve setVectorValue(newValue:keyName:)( [1.023 0.512] , inputPoint3 )
            toneFilter?.setVectorValue(newValue: CIVector(x: 0.489, y: 0.179), keyName: "inputPoint1")
            toneFilter?.setVectorValue(newValue: CIVector(x: 0.46, y: 0.488), keyName: "inputPoint2")
            toneFilter?.setVectorValue(newValue: CIVector(x: 1.023, y: 0.512), keyName: "inputPoint3")
            templateDemoCompletion( startingDemoFilter: imageFilter)

        }
    }

    func kaleidoscopeTemplate(appStack: PGLAppStack )  {
        let filterNames = ["CIDissolveTransition", "CIColorBurnBlendMode","CIGaussianBlur", "CIKaleidoscope" ]
        templateDemoSetup( currentAppStack: appStack)
        let targetStack = appStack.viewerStack
        if let imageFilter = targetStack.demoCreateFilter(ciFilterString: filterNames[0]) {
            imageFilter.setDefaults()
            addDemoFilterWithImages(imageFilter,  targetStack, appStack)
            let colorBurnFilter = targetStack.demoCreateFilter(ciFilterString: filterNames[1])


            addDemoFilterWithImages(colorBurnFilter, targetStack, appStack)
            imageFilter.setTimerDt(lengthSeconds: 3.0)
            _ = imageFilter.notifyTransitionsExist()

            let kaleidoscopeFilter = targetStack.demoCreateFilter(ciFilterString: filterNames[3])

            
            addDemoFilterWithImages(kaleidoscopeFilter, targetStack, appStack)

            // add child stack to color burn with the gaussian blur and another kaleidoscope

            guard let colorBurnBackgroundAttribute = colorBurnFilter?.attribute(nameKey: kCIInputBackgroundImageKey) else { return  }
            appStack.addChildStackTo(parm: colorBurnBackgroundAttribute )
            let childStack = appStack.viewerStack

            let kaleidoscopeFilter2 = childStack.demoCreateFilter(ciFilterString: filterNames[3])
            addDemoFilterWithImages(kaleidoscopeFilter2,  childStack, appStack)


            let gaussianBlurFilter = childStack.demoCreateFilter(ciFilterString: filterNames[2])
            addDemoFilterWithImages(gaussianBlurFilter,  childStack, appStack)

            let kaleidoscope1Center1 = if iPhoneCompact {CIVector(x: 627 , y: 517)} else {CIVector(x: 882, y: 782)}
//            let kaleidoscope1Center2 = if iPhoneCompact {CIVector(x: 595, y: 432)} else {CIVector(x: 932, y: 623)}

            kaleidoscopeFilter?.setVectorValue(newValue: kaleidoscope1Center1, keyName: kCIInputCenterKey)
            kaleidoscopeFilter2?.setVectorValue(newValue: kaleidoscope1Center1, keyName: kCIInputCenterKey)

            kaleidoscopeFilter?.setNumberValue(newValue: 5, keyName: "inputCount")
            kaleidoscopeFilter2?.setNumberValue(newValue: 11, keyName: "inputCount")

            kaleidoscopeFilter?.setNumberValue(newValue: 0.1461, keyName: "inputAngle")
            kaleidoscopeFilter2?.setNumberValue(newValue: 0.8036, keyName: "inputAngle")

            templateDemoCompletion( startingDemoFilter: imageFilter)
        }

    }

}

    // MARK: Random image choice
    /// The user chooses the random input images once per app session -
    /// 3 to 10 picked photos (videos allowed) or up to 10 shuffled Favorites
extension PGLDemo {

    enum RandomImageSourceChoice {
        case pickPhotos
        case favorites
    }

    /// picker delegate held while the picker is on screen
    private static var activePicker: PGLRandomImagePicker?

    /// true when RandomImageList holds enough images.
    /// Otherwise asks the user to pick photos or use Favorites.
    /// Answers false if the user cancels
    static func ensureRandomImages() async -> Bool {
        if let randomImages = RandomImageList,
           randomImages.maxAssetsOrImagesCount() >= MinListSize {
            return true
        }
        return await chooseRandomImages()
    }

    /// runs a random or demo build after the random images are chosen.
    /// Bridges the synchronous menu and swipe actions to the async choice
    static func withRandomImages(_ build: @escaping @MainActor () async -> Void) {
        Task { @MainActor in
            guard await ensureRandomImages() else { return }
            await build()
        }
    }

    /// waits until the RandomImageList photos have images so a random filter's output
    /// can be measured. Released assets (PGLAppStack #releaseTopStack) are reloaded if they
    /// are still empty after a short wait - an early reload would duplicate a request in flight.
    /// Videos are not waited for. Answers false on timeout
    static func awaitRandomImagesReady(timeout: Duration = .seconds(3)) async -> Bool {
        guard let randomImages = RandomImageList
        else { return false }
        let photoAssets = randomImages.imageAssets.filter { !$0.isVideo() }
        let clock = ContinuousClock()
        let reloadTime = clock.now + .milliseconds(500)
        let endTime = clock.now + timeout
        var reloadDone = false

        while photoAssets.contains(where: { $0.imageNotAvailable() }) {
            if clock.now >= endTime {
                Logger(subsystem: LogSubsystem, category: LogCategory).notice("PGLDemo #awaitRandomImagesReady timeout")
                return false
            }
            if !reloadDone && clock.now >= reloadTime {
                reloadDone = true
                let releasedAssets = photoAssets.filter { $0.needsImageRequest() }
                if !releasedAssets.isEmpty {
                    _ = PGLAsset.runCacheLoad(releasedAssets)
                }
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return true
    }

    /// asks the user for the random images and sets RandomImageList.
    /// Answers false if the user cancels
    @discardableResult
    static func chooseRandomImages() async -> Bool {
        var message = String(localized: "Random filters and demos use these images as inputs. Pick 3 to 10 photos or videos, or use up to 10 images from Favorites.", comment: "Random images alert message")
        while true {
            guard let choice = await askRandomImageSource(message: message)
            else { return false } // cancel

            switch choice {
                case .favorites:
                    RandomImageList = getRandomImagesFromFavorites()
                    return true

                case .pickPhotos:
                    let results = await pickRandomPhotos()
                    if results.isEmpty { return false } // picker cancelled
                    if results.count >= MinListSize {
                        let pickedAssets = PGLAsset.runCacheLoad(PGLAsset.pickedAssets(from: results))
                        RandomImageList = PGLImageList(localPGLAssets: pickedAssets)
                        return true
                    }
                    message = String(localized: "Pick at least 3 photos or videos.", comment: "Random images alert message when too few are picked")
                    // ask again
            }
        }
    }

    /// alert with Choose Photos, Use Favorites, Cancel.
    /// Use Favorites is disabled when Favorites has fewer than MinListSize images
    private static func askRandomImageSource(message: String) async -> RandomImageSourceChoice? {
        guard let presenter = frontViewController()
        else { return nil }
        let favoritesCount = min(favoritesCount(), MaxListSize)

        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: String(localized: "Random Images", comment: "Random images alert title"), message: message, preferredStyle: .alert)

            alert.addAction(UIAlertAction(title: String(localized: "Choose Photos…", comment: "Random images alert - opens the photo picker"), style: .default) { _ in
                continuation.resume(returning: .pickPhotos)
            })

            let favoritesAction = UIAlertAction(title: String(localized: "Use Favorites (\(favoritesCount))", comment: "Random images alert - uses images from the Favorites album. The number is how many are used"), style: .default) { _ in
                continuation.resume(returning: .favorites)
            }
            favoritesAction.isEnabled = favoritesCount >= MinListSize
            alert.addAction(favoritesAction)

            alert.addAction(UIAlertAction(title: String(localized: "Cancel", comment: "Cancel action"), style: .cancel) { _ in
                continuation.resume(returning: nil)
            })
            presenter.present(alert, animated: true)
        }
    }

    /// presents the photo picker for up to MaxListSize photos or videos.
    /// Answers the results in selection order - empty if cancelled
    private static func pickRandomPhotos() async -> [PHPickerResult] {
        guard let presenter = frontViewController()
        else { return [PHPickerResult]() }

        var configuration = PHPickerConfiguration(photoLibrary: .shared())
            // all asset types - images, Live Photos and videos
        configuration.selectionLimit = MaxListSize
        configuration.selection = .ordered
        configuration.preferredAssetRepresentationMode = .current
        if let currentIDs = RandomImageList?.assetIDs {
                // re-picking starts from the current choice
            configuration.preselectedAssetIdentifiers = Array(currentIDs.prefix(MaxListSize))
        }

        let results = await withCheckedContinuation { continuation in
            let pickerDelegate = PGLRandomImagePicker(continuation: continuation)
            activePicker = pickerDelegate
            let pickerController = PHPickerViewController(configuration: configuration)
            pickerController.delegate = pickerDelegate
            pickerController.presentationController?.delegate = pickerDelegate
            presenter.present(pickerController, animated: true)
        }
        activePicker = nil
        return results
    }

    private static func frontViewController() -> UIViewController? {
        (UIApplication.shared.delegate as? AppDelegate)?.frontViewController()
    }
}

/// PHPicker delegate for PGLDemo.pickRandomPhotos() - resumes the continuation once
@MainActor
final class PGLRandomImagePicker: NSObject, PHPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
    private var continuation: CheckedContinuation<[PHPickerResult], Never>?

    init(continuation: CheckedContinuation<[PHPickerResult], Never>) {
        self.continuation = continuation
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.delegate = nil
            // resume after the dismiss so the next alert can be presented
        picker.dismiss(animated: true) { [self] in
            finish(results)
        }
    }

    /// swipe down dismiss of the picker sheet
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        finish([PHPickerResult]())
    }

    private func finish(_ results: [PHPickerResult]) {
            // PHPickerResult is not Sendable - the continuation is awaited
            // on the main actor in PGLDemo.pickRandomPhotos() so no data race
        nonisolated(unsafe) let pickedResults = results
        continuation?.resume(returning: pickedResults)
        continuation = nil
    }
}
