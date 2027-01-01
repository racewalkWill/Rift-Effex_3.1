//
//  PGL-CDFilterStack.swift
//  Glance
//
//  Created by Will on 11/30/18.
//  Copyright © 2018 Will. All rights reserved.
//

import Foundation
import CoreData
import UIKit
import CoreImage
import Photos
import PhotosUI
import os


struct PGLStackType {
   var name: String
}

let StackTypeKey = "StackTypes"
// key for the AppUserDefaults instance of UserDefaults

enum savePhotoError: Error {
    case nilReturn
    case otherSaveError
    case jpegError
    case heifError
}

enum PhotoLibSaveFormat: String {
    case JPEG = "JPEG"
    case HEIF = "HEIF"
}

extension NSManagedObjectContext {
    /// Returns the cached managed object as an object usable in this context.
    /// The write methods keep references to CD objects (storedStack, storedFilter,
    /// storedParmImage, storedParmValue) but providerManagedObjectContext is swapped
    /// between the viewContext and fresh background contexts as controllers appear.
    /// Setting a relationship between objects of two different contexts makes Core Data
    /// throw NSInvalidArgumentException and abort the app - nil checks cannot catch it.
    /// Returns nil when the cached object cannot be used in this context (its context
    /// was rolled back or reset, or it was never saved to the store) so callers fall
    /// into their existing create-new paths.
    func rehome<T: NSManagedObject>(_ cachedObject: T?) -> T? {
        guard let cachedObject else { return nil }
        guard let objectContext = cachedObject.managedObjectContext else {
            // rollback/reset unregistered the object - the cached reference is dead
            return nil
        }
        if objectContext === self { return cachedObject }
        if cachedObject.objectID.isTemporaryID {
            // unsaved insert from another context - cannot be fetched into this one
            return nil
        }
        return (try? existingObject(with: cachedObject.objectID)) as? T
    }
}

extension PGLFilterStack {


        func on(cdStack: CDFilterStack) {
            // change this to a convience init.. caller does not need to create PGLFilterStack first

            storedStack = cdStack
            stackName = cdStack.title ?? "untitled"
            stackType = cdStack.type ?? "unTyped"

            thumbnail = cdStack.thumbnail

            

           exportAlbumIdentifier = cdStack.exportAlbumIdentifier
            exportAlbumName = cdStack.exportAlbumName

            if  cdStack.globalSizeHeight > 0 && cdStack.globalSizeWidth > 0 {
                mapTargetSize = CGSize(width: cdStack.globalSizeWidth, height: cdStack.globalSizeHeight)
            }

            logLoadSizeDiagnostic(cdStack: cdStack)


            // read and load filters
            let sortDescription = NSSortDescriptor(key: "stackPosition", ascending: true)
            guard let storedFilters = cdStack.filters else
                { return }
            let sortedFilter = storedFilters.sortedArray(using: [sortDescription])
//            let sortedFilter = cdStack.filters!.sortedArray(using: [sortDescription])
            Logger(subsystem: LogSubsystem, category: LogCategory).debug("PGL-CDFilter PGLFilterStack init storedStack" )
            for aCDFilter in sortedFilter {
                // load stack to filter relationship

                if let myCDFilter = aCDFilter as? CDStoredFilter {
                    Logger(subsystem: LogSubsystem, category: LogCategory).debug("PGLFilterStack init storedStack on filter = \(String(describing: myCDFilter.ciFilterName))" )
//                    NSLog("PGLFilterStack filters on \(aCDFilter.stackPosition)")
                    guard let newSource = PGLSourceFilter.readPGLFilter(myCDFilter: myCDFilter, savedSize: mapTargetSize)
                    else { continue }
                    appendFilter(newSource)

                }
            }
            self.setFiltersStackPosition()
        }

    // MARK: parm links

    /// rebuild the parm links of this stack and its child stacks from the linkMaster
    /// relationships of the CDAttributeVector and CDParmImage rows. Call after on(cdStack:) completes.
    /// A link to a master outside of this stack graph is skipped - the next save nullifies it.
    func resolveParmLinks() {
        let linkParms = linkableParms()
        var parmForRow = [NSManagedObjectID: PGLFilterAttribute]()
        for aParm in linkParms {
            if let parmRow = aParm.linkRow() {
                parmForRow[parmRow.objectID] = aParm
            }
        }
        for aParm in linkParms {
            guard let masterRow = aParm.storedLinkMasterRow(),
                  let masterParm = parmForRow[masterRow.objectID]
            else { continue }
            masterParm.link(target: aParm, fromStore: true)
        }
    }

    /// write the in memory parm links to the linkMaster relationships.
    /// Call after writeCDStack(moContext:) so every linked parm has its row.
    func storeParmLinks() {
        for aParm in linkableParms() {
            aParm.storeLinkMaster(aParm.linkMaster?.linkRow())
        }
    }

    // MARK: load diagnostic

    /// DIAGNOSTIC 2026-09-18: every image the stack loads is cached and scaled to
    /// RenderTargetSize (PGLAsset #runCacheLoad, #startImageRequestTask,
    /// PGLImageList #scaleToFrame), so a RenderTargetSize carrying pixels where it used
    /// to carry points multiplies the footprint of a loaded stack by the square of the
    /// display scale. Log the sizes at load: compare RenderTargetSize against the point
    /// size of the window, and against the size this stack was saved with.
    func logLoadSizeDiagnostic(cdStack: CDFilterStack) {
        guard LogDiagnostic else { return }
        let displayScale = UITraitCollection.current.displayScale
        let savedWidth = cdStack.globalSizeWidth
        let savedHeight = cdStack.globalSizeHeight
        let filterCount = cdStack.filters?.count ?? 0
        let pointWidth = displayScale > 0 ? RenderTargetSize.width / displayScale : RenderTargetSize.width
        let pointHeight = displayScale > 0 ? RenderTargetSize.height / displayScale : RenderTargetSize.height

        Logger(subsystem: LogSubsystem, category: LogMemoryRelease).notice("DIAGNOSTIC stack load '\(self.stackName, privacy: .public)' filters = \(filterCount, privacy: .public) RenderTargetSize = \(RenderTargetSize.width, privacy: .public) x \(RenderTargetSize.height, privacy: .public) savedGlobalSize = \(savedWidth, privacy: .public) x \(savedHeight, privacy: .public) displayScale = \(displayScale, privacy: .public) RenderTargetSize in points = \(pointWidth, privacy: .public) x \(pointHeight, privacy: .public)")
    }

    // MARK: release CoreData graph

    /// Turn the Core Data rows this stack realized back into faults, then drop the
    /// in-memory references to them.
    ///
    /// Managed objects hold each other strongly through fired relationship faults -
    /// CDFilterStack.filters / CDStoredFilter.stack, CDStoredFilter.input /
    /// CDParmImage.filter, CDParmImage.inputAssets / CDImageList.parm - so a realized
    /// stack graph is a reference cycle. Releasing the PGLFilterStack and its filters is
    /// not enough: ARC never collects a cycle, so every stack the user opens leaves its
    /// rows in memory for the life of the process even though the contexts do not retain
    /// their registered objects.
    ///
    /// refresh(_ :mergeChanges: false) turns a row into a fault, which breaks its strong
    /// references to the related rows. The row stays valid and refires from the store on
    /// next access - unlike NSManagedObjectContext #reset, which invalidates every
    /// outstanding reference including any fetchedResultsController results.
    ///
    /// Faulting only the root CDFilterStack is not enough - the filter / parm / value
    /// cluster still holds itself - so every row reached from the stack is faulted. The
    /// CDImageList rows do not need to be visited: a CDImageList is only reachable
    /// through CDParmImage.inputAssets, so faulting the CDParmImage releases it.
    ///
    /// Call at a teardown boundary only - see PGLAppStack #releaseTopStack - and always
    /// after a save or a rollback. A row with unsaved changes is retained by its context
    /// until then, and faulting it would discard the edit, so those rows are skipped.
    ///
    /// This is deliberately not part of releaseVars(). #removeAllFilters routes through
    /// releaseVars() and the removed filters still need storedFilter set so the next
    /// #writeCDStack can unlink them from the saved stack.
    func releaseCDGraph() {
        var cdRows = [NSManagedObject]()
        var visitedStacks = Set<ObjectIdentifier>()

        collectCDRows(into: &cdRows, visited: &visitedStacks)
        faultCDRows(cdRows)

        visitedStacks.removeAll()
        releaseCDVars(visited: &visitedStacks)
    }

    /// Gather every Core Data row held by this stack, its filters and its child stacks.
    ///
    /// Walks the PGL side references only - no Core Data relationship is fired here, so a
    /// row that a rollback already discarded cannot raise an inaccessible fault.
    /// Child stacks are shared (an image parm and its image list can reach the same
    /// stack) so visited guards against walking one twice.
    fileprivate func collectCDRows(into cdRows: inout [NSManagedObject], visited: inout Set<ObjectIdentifier>) {
        guard visited.insert(ObjectIdentifier(self)).inserted
        else { return }

        if let cdStack = storedStack {
            cdRows.append(cdStack)
        }

        for aFilter in activeFilters + removedFilters {
            if let cdFilter = aFilter.storedFilter {
                cdRows.append(cdFilter)
            }
            for anAttribute in aFilter.attributes {
                if let cdParmValue = anAttribute.storedParmValue {
                    cdRows.append(cdParmValue)
                }
                if let cdParmImage = (anAttribute as? PGLFilterAttributeImage)?.storedParmImage {
                    cdRows.append(cdParmImage)
                }
                anAttribute.inputStack?.collectCDRows(into: &cdRows, visited: &visited)
                anAttribute.inputCollection?.inputStack?.collectCDRows(into: &cdRows, visited: &visited)
            }
        }
    }

    /// Refresh the collected rows into faults. Grouped by context so each refresh runs on
    /// the queue of the context that owns the row.
    fileprivate func faultCDRows(_ cdRows: [NSManagedObject]) {
        var idsByContext = [ObjectIdentifier: (context: NSManagedObjectContext, rowIDs: [NSManagedObjectID])]()

        for aRow in cdRows {
            guard let context = aRow.managedObjectContext
            else { continue }
                // a nil context means the row was already discarded - a rolled back insert
            idsByContext[ObjectIdentifier(context), default: (context, [NSManagedObjectID]())].rowIDs.append(aRow.objectID)
        }

        for (_, group) in idsByContext {
            let context = group.context
            let rowIDs = group.rowIDs
                // pass the ids and re-resolve inside the block - a managed object is not
                // Sendable and #performAndWait takes a @Sendable closure
            context.performAndWait {
                for aRowID in rowIDs {
                    guard let aRow = context.registeredObject(for: aRowID)
                    else { continue }
                    if aRow.isFault || aRow.hasChanges {
                        // already a fault, or holds an unsaved edit that a
                        // mergeChanges: false refresh would discard
                        continue
                    }
                    context.refresh(aRow, mergeChanges: false)
                }
            }
        }
    }

    /// Drop the in-memory references to the Core Data rows so the faults are released when
    /// the stack, filters and attributes are released.
    fileprivate func releaseCDVars(visited: inout Set<ObjectIdentifier>) {
        guard visited.insert(ObjectIdentifier(self)).inserted
        else { return }

        for aFilter in activeFilters + removedFilters {
            for anAttribute in aFilter.attributes {
                anAttribute.inputStack?.releaseCDVars(visited: &visited)
                anAttribute.inputCollection?.inputStack?.releaseCDVars(visited: &visited)
                anAttribute.storedParmValue = nil
                (anAttribute as? PGLFilterAttributeImage)?.storedParmImage = nil
            }
            aFilter.storedFilter = nil
        }
        storedStack = nil
    }

    func forceSaveToNewCDVars(moContext: NSManagedObjectContext) {
        // a filter deleted from the stack is not included in this refresh..
        // what to do to refresh so the old stack is the same

        for filterIndex in 0..<activeFilters.count {
            let aFilter = activeFilters[filterIndex]
            aFilter.forceSaveToNewCDVars(moContext: moContext)

        }
        for deletedFilter in removedFilters {
            // the relationship of the deleted filter-filterStack in the oldstack


            deletedFilter.forceSaveToNewCDVars(moContext: moContext)
            // no relationship exists in the new stack
        }
        
        removedFilters = [PGLSourceFilter]() // reset this

        NSLog("PGLFilterStack #forceSaveToNewCDVars name = \(stackName) storedStack = \(String(describing: storedStack))")
        /// restore stored cdStack to saved version
        if let myCDStoredStack = storedStack {
//            let changes = myCDStoredStack.changedValues()
//            let committedValues = myCDStoredStack.committedValues(forKeys: nil)


            myCDStoredStack.managedObjectContext?.refresh(myCDStoredStack, mergeChanges: false)
                // refresh sets it to be a fault for reread
                // make sure the fetchedResults are reread after this
                // refresh through the object's own context - it may not be registered in moContext
            storedStack = nil // force creation of a new cdStack
        }
    }

    enum StackSaveState: String  {
        case newStack
        case existingStack
        case saveAsNewName
        case reNameUnTitledStack
    }

    /// return the StackSaveState for the user stack compared to the saved stack
    func compareSaveState(storedStack: CDFilterStack?) -> StackSaveState {
        // both stack name and stack title are optional entries
        // one or both may be empty or changed

        if storedStack == nil {
            return  StackSaveState.newStack
        }

        let savedStackName = storedStack?.title ?? ""
        let savedStackType = storedStack?.type ?? ""

        if (savedStackName.isEmpty || savedStackType.isEmpty) {
            // compare each one..
            if (!stackName.isEmpty) && (savedStackName.isEmpty) {
                // there is an input to replace the empty value either type or name
                return  StackSaveState.reNameUnTitledStack }
            else {
                if (!stackType.isEmpty) && (savedStackType.isEmpty) {
                return  StackSaveState.reNameUnTitledStack }
            }

        }
        if ((savedStackName != stackName ) || (savedStackType != stackType)) {
                // an existing stack  is changed
                // save as a new stack
            return StackSaveState.saveAsNewName
        }
        if ((savedStackName == stackName ) && (savedStackType == stackType)) {
            return StackSaveState.existingStack
            }

        // default state
        return StackSaveState.newStack
    }

    func writeCDStack(moContext: NSManagedObjectContext) -> CDFilterStack {

        storedStack = moContext.rehome(storedStack)
        let stackState = compareSaveState(storedStack: storedStack)

        if stackState == .saveAsNewName {
                // an existing stack name is changed
                // save as a new stack
            self.forceSaveToNewCDVars(moContext: moContext) // implied saveAs with the name change
            }

        if (stackState == .newStack || stackState == .saveAsNewName ) { // new stack needed
            storedStack = NSEntityDescription.insertNewObject(forEntityName: "CDFilterStack", into: moContext) as? CDFilterStack
            if (storedStack == nil) { fatalError("FAILED CDFilterStack NSEntityDescription.insertNewObject(forEntityName:")}
            storedStack?.created = Date()
            }

        /// now update with user entered name and type
        storedStack?.modified = Date()  // modified date may equal created on first save
        storedStack?.title = stackName
        storedStack?.type = stackType

        storedStack?.exportAlbumName = exportAlbumName
        storedStack?.exportAlbumIdentifier = exportAlbumIdentifier

        // only on the top level stack should a thumbnail be saved
        // skip child stack thumbnails
    if parentAttribute == nil {
        storedStack?.thumbnail = thumbnail  // data format of small png image as Data
        }
    //        for aFilter in activeFilters {
        for filterIndex in 0..<activeFilters.count {
            let aFilter = activeFilters[filterIndex]
            aFilter.storedFilter = moContext.rehome(aFilter.storedFilter)
            if aFilter.storedFilter == nil {
                let theFilterStoredObject = aFilter.createCDFilterObject(moContext: moContext, stackPosition: Int16(filterIndex))
                // moves images to cache to reduce storage
                // does not need to add if the filter exists in the relation already
                // storedStack!.addToFilters(theFilterStoredObject)
                // add at the correct position !
                storedStack?.addToFilters(theFilterStoredObject)


            } else {
                // further check on the relationship
                aFilter.storedFilter?.stackPosition = Int16(filterIndex)
                    // always reset this for order changes

                if aFilter.storedFilter?.stack == nil {
                    // make sure we have the order correct
                    // appends cdStoredfilter to the stack relationship

                    storedStack?.addToFilters(aFilter.storedFilter!)
                }
            }
            aFilter.writeFilter(moContext: moContext) // handles imageparms move to cache etc..


        }

        if stackState == .existingStack || stackState == .reNameUnTitledStack {
            // the saved stack is updated in place - delete the rows of the filters removed from it.
            // Not for .saveAsNewName: forceSaveToNewCDVars has already left the removed
            // filters on the original stack, which must keep them.
            // After the active filters are written, so a child stack that moveInputsFrom
            // handed to a replacing filter is already re-linked to that filter's parm.
            deleteRemovedCDFilters(moContext: moContext)
        }

            // always write the current RenderTargetSize
        storedStack!.globalSizeWidth = RenderTargetSize.width
        storedStack!.globalSizeHeight = RenderTargetSize.height

        return storedStack!  // force error if not set
    }

    /// Delete the CDStoredFilter rows of the filters removed from this saved stack.
    ///
    /// Only unlinking them (removeFromFilters) left the rows behind with no stack, holding
    /// their CDParmImage, CDImageList and CDParmValue rows - 394 such filters on 2026-10-04.
    /// The delete cascades to the parm images (and their image lists) and to the parm values.
    ///
    /// CDParmImage.inputStack is a Cascade relationship, so a child stack still attached to
    /// a removed filter's parm would be deleted with it. A child stack that an active filter
    /// now uses is detached first - normally the re-link in #createNewCDImageParm has
    /// already moved it, this guards the case where it has not.
    func deleteRemovedCDFilters(moContext: NSManagedObjectContext) {
        var activeFilterIDs = Set<NSManagedObjectID>()
        var activeChildStackIDs = Set<NSManagedObjectID>()
        for anActiveFilter in activeFilters {
            if let activeCDFilter = anActiveFilter.storedFilter {
                activeFilterIDs.insert(activeCDFilter.objectID)
            }
            for anImageParm in anActiveFilter.imageParms() ?? [PGLFilterAttributeImage]() {
                if let childCDStack = anImageParm.inputStack?.storedStack {
                    activeChildStackIDs.insert(childCDStack.objectID)
                }
            }
        }

        // removedFilters and their storedFilter references are left in place: writeCDStack
        // does not save. If the caller's save fails and rolls back, the delete is undone and
        // the next save deletes the row again. After a successful save the deleted row has no
        // context, so rehome answers nil and the filter is skipped.
        for aRemovedFilter in removedFilters {
            guard let removedCDFilter = moContext.rehome(aRemovedFilter.storedFilter),
                  !removedCDFilter.isDeleted
            else {
                continue  // never saved, or already deleted by an earlier save
            }
            if activeFilterIDs.contains(removedCDFilter.objectID) {
                continue  // the row is still in use by an active filter
            }
            for aCDParmImage in (removedCDFilter.input as? Set<CDParmImage>) ?? Set<CDParmImage>() {
                if let childCDStack = aCDParmImage.inputStack,
                   activeChildStackIDs.contains(childCDStack.objectID) {
                    aCDParmImage.inputStack = nil  // keep the child stack an active filter uses
                }
            }
            // unlink now - Core Data only drops a deleted object from storedStack.filters
            // at processPendingChanges or save, so a reload before the save would still see it
            storedStack?.removeFromFilters(removedCDFilter)
            moContext.delete(removedCDFilter)
        }
    }

//    func restoreCDstackImageCache() {
//        // drill to all the filters and restoreImageCache after the moContext.save()
//        for aFilter in activeFilters {
//            aFilter.restoreImageInputsFromCache()
//        }
//
//    }

  
//    func stackThumbnail() -> Data? {
//        // output image in thumbnail size and png data format
//
//        let outputImage = stackOutputImage(false)
//        let uiOutput = outputImage.thumbnailUIImage()
//       return uiOutput.pngData() // converts to data
//
//    }

    func setThumbnail(image: CIImage) {
            // output image in thumbnail size and png data format
        let uiOutput = image.thumbnailUIImage()
        thumbnail = uiOutput.pngData()
    }

}
// ================= end extension PGLFilterStack ======================

extension PGLSourceFilter {
    // Core Data methods
    // MARK: CoreData

    class func readPGLFilter(myCDFilter: CDStoredFilter, savedSize: CGSize?) -> PGLSourceFilter? {
        guard let filterBuilder = PGLFilterCategory.getFilterDescriptor(aFilterName: myCDFilter.ciFilterName!, cdFilterClass: myCDFilter.pglSourceFilterClass!)
            else { return nil }
        if PGLExcludeFilters.list.contains(filterBuilder.filterName) {
            // don't load excluded filters - they have problems
            return nil
        }
         guard let newSource = filterBuilder.pglSourceFilter()
             else { return nil}
        if let aStoredCIFilter = myCDFilter.ciFilter {
            // old format before ParmTable added
            newSource.localFilter = aStoredCIFilter }
        else {
            // new format new filter from the filterBuilder
            // below - add stored values

        }
        // the ciFilter is no longer stored.. it is rebuilt with values from the CDParmValues table
        newSource.storedFilter = myCDFilter

//        newSource.resetAttributesToLocalFilter()
        // reset is not needed because filterbuilder has installed a
        // ciFilter per the name
        // the parm setting methods all put the values into the local ciFilter
        // don't confuse the local ciFilter with the cdFilter record object
        
        if let parmImages = myCDFilter.input?.allObjects as? [CDParmImage] {
            // attach the cdParmImage to the matching filter attribute
            for aCDParmImage in parmImages {
                if let thisImageAttribute = newSource.attribute(nameKey: aCDParmImage.parmName!) as? PGLFilterAttributeImage {
                    thisImageAttribute.readCDParmImage(cdImageParm: aCDParmImage)
                }
            }
        }
        // post a transition filter running if images exist for a transition
        _ = newSource.notifyTransitionsExist()
        // now read the saved non image parm values if they exist
        guard let myStoredValues = myCDFilter.values
            else { return newSource}
        for aParmValue in myStoredValues {
            guard let typedValue = aParmValue as? CDParmValue
            else { continue }
//            NSLog("\( String(describing: self) + "-" + #function) typedValue.attributeName \(typedValue.attributeName)")
            if let parmAttribute = newSource.attribute(nameKey: typedValue.attributeName!) {
                parmAttribute.setStoredValueToAttribute(typedValue)
                 parmAttribute.resizeFrom(savedSize: savedSize)
                if parmAttribute.hasAnimation() {  newSource.startAnimationBasic(attributeTarget: parmAttribute) }
            }

        }

        return newSource

    }

    func createCDFilterObject(moContext: NSManagedObjectContext, stackPosition: Int16) -> CDStoredFilter {
        // create cdFilter object
        // do not store filter image inputs in the CoreData..
        // saves storage memory - the localId will be saved and used to restore inputs
        // pglImageParms will handle the localId

        // get dictionary of attribute name and the current value in the filter

//        let moContext = PersistentContainer.viewContext

            if storedFilter == nil {
//                NSLog("PGLSourceFilter #cdFilterObject storedFilter insertNewObject \(String(describing: filterName))")
                storedFilter =  NSEntityDescription.insertNewObject(forEntityName: "CDStoredFilter", into: moContext) as? CDStoredFilter

            }
            let newStoredFilter = storedFilter!

            newStoredFilter.stackPosition = stackPosition
//            storedFilter!.ciFilter = self.localFilter
              /// values used by the filter will be stored into CDParmValue row
            /// do not store the filter
            newStoredFilter.ciFilter = nil

            newStoredFilter.ciFilterName = self.filterName
            newStoredFilter.pglSourceFilterClass = self.classStringName()

            return newStoredFilter
            // moContext save at the stack save

    }

    func writeFilter(moContext: NSManagedObjectContext) {

        // create imageList
        // assumes createCDFilterObject has created the storedFilter if needed
//        NSLog("PGLSourceFilter #writeFilter filter \(String(describing: filterName))")

            /// creates for all the image input parms
        createCDImageList(moContext: moContext)
        storeParmValue(moContext: moContext)

    }





    func removeOldImageList(imageParmName: String) {
  
        // 4EntityModel
        let myCDParmImages = readCDParmImages()
        // does not use the getCDParmImage(attribute:) method - that creates CDImageList if none exists..
        // we are deleting here.. don't create one to delete

        if let cdImageParm = myCDParmImages.first(where: {$0.parmName == imageParmName} ),
           let oldImageList = cdImageParm.inputAssets {
            // delete the row - just setting inputAssets = nil would orphan the
            // CDImageList (the Cascade rule only fires when the CDParmImage is deleted).
            // The delete nils cdImageParm.inputAssets through the Nullify inverse.
            oldImageList.managedObjectContext?.delete(oldImageList)
        }
    }

//    func readCDImageList(parentStack: PGLFilterStack)
    func forceSaveToNewCDVars(moContext: NSManagedObjectContext) {
        // implied saveAs the top level stack name has changed
        // set all of the core data vars to nil to save as new stack
        if storedFilter == nil {
            // no data updated if never saved !
           return
        }
        if let myImageParms = imageParms() {
            for anImageParm in myImageParms {
                if let childInputStack = anImageParm.inputStack {
                    childInputStack.forceSaveToNewCDVars(moContext: moContext) // will clear child filters
                }
                if anImageParm.storedParmImage != nil {
                    NSLog("PGLSourceFilter #forceSaveToNewCDVars  \(String(describing: filterName)) ")
                    // Only drop the in-memory reference so the save creates new rows.
                    // Do NOT touch the old CDParmImage.inputAssets here: setting it to nil
                    // also nils the inverse CDImageList.parm, and a refresh of the
                    // CDParmImage cannot revert that inverse. The severed CDImageList
                    // then commits and syncs, so other devices import the old stack
                    // with inputAssets = nil (image fails to load there).
                    anImageParm.storedParmImage = nil
                        // cause creation of new storedValue row

                }
            }
        }
        for aParm in persistedParms() {
            if let thisStoredValue = aParm.storedParmValue{
                thisStoredValue.managedObjectContext?.refresh(thisStoredValue, mergeChanges: false)
                aParm.storedParmValue = nil
                    // cause creation of new storedValue row
            }

        }
        storedFilter = nil // force creation of a new cdStoredFilter
    }
    
    func createCDImageList(moContext: NSManagedObjectContext) {
        // 4EntityModel
        // create new CDImageList for every parm

        // remove - the source filter should not create the Image List
        // the ParmImage should control the Image List relationship

        if let myImageParms = imageParms() {
            for anImageParm in myImageParms {
                anImageParm.createNewCDImageParm(moContext: moContext)
                 // creates where relationship does not exist
                createCDClipboardData(filterImageAttribute: anImageParm , moContext: moContext)
            }
        }

    }

@objc func storeParmValue(moContext: NSManagedObjectContext) {
            // 4EntityModel
            /// create a CDParmValue for every parm that is not an image parm
//        let parmValues = NSMutableSet()
        for aParm in persistedParms() {
          aParm.storedParmValue = moContext.rehome(aParm.storedParmValue)
          aParm.storeParmValue(moContext: moContext)
          aParm.storeVaryRate()
            // existing rows also need the current vary rate - not just new inserts

        }
        // storedFilter?.values = parmValues
        // MARK: add relationship

    }

    func readCDParmImages() -> [CDParmImage] {
        // 4EntityModel
        // load all the cdParmImages
        if let result = storedFilter?.input?.allObjects as? [CDParmImage] {
            for aParmImage in result {
                if let cdChildStack = aParmImage.inputStack {
                    let pglChildStack = PGLFilterStack()
                    pglChildStack.on(cdStack: cdChildStack)

                }
            }
            return result
        } else { return [CDParmImage]() }

    }

    // MARK: PGLSourceFilter support


    func imageParms() -> [PGLFilterAttributeImage]? {
         // 4EntityModel
        // all parms that take an image as input

        if imageInputAttributeKeys.isEmpty {return nil }
        var imageAttributes = [PGLFilterAttributeImage]()

        for imageParmKey in imageInputAttributeKeys {
            if let thisImageAttribute = attribute(nameKey: imageParmKey) as? PGLFilterAttributeImage {
                imageAttributes.append(thisImageAttribute) }
            else { continue // to next element in the loop }
            }
        }
        return imageAttributes
    }

    func nonImageParms() -> [PGLFilterAttribute] {
        return attributes.filter({!($0 is PGLFilterAttributeImage )} )
    }

}  // ================ end extension PGLSourceFilter =========================

extension PGLFilterAttributeImage {

    func readCDParmImage(cdImageParm: CDParmImage) {
        // load relationships to the imageParm either input stack or Image List
        storedParmImage = cdImageParm

//       in the UI sequencedFilter is handled by
        // aSourceFilter.addChildSequenceStack(appStack: <#T##PGLAppStack#>)
        if let rawImageDataRow = cdImageParm.parmImageData  {

            return loadImageData(cdImageRow: rawImageDataRow)
        }
        if let childStack = cdImageParm.inputStack  {
            guard let mySourceFilter = aSourceFilter
                else { return }
            let newPGLChildStack = mySourceFilter.setUpStack(onParentImageParm: self)
//                 aSourceFilter that is a SequencedFilters will create a PGLSequenceStack
//                 all other filters create a normal PGLFilterStack
            newPGLChildStack.on(cdStack: childStack)
            newPGLChildStack.parentAttribute = self

            loadInputAssets(cdImageParm: cdImageParm)
                // need to read the parent sequencedFilter imageList too.
            newPGLChildStack.stackName = parentParmFilterName()
            self.inputStack = newPGLChildStack
                // in the UI inputStack is set with the PGLAppStack.addChildStackTo:(parm:)
                // Notice the didSet in inputStack: it hooks output of stack to input of the attribute
            setImageParmState(newState: ParmInputState.inputChildStack)



        } else {
            // NORMAL branch for all filters except sequencedFilters
            // load relation inputAssets and attach an ImageList as input
            // handles childStacks that are not sequence stacks
            loadInputAssets(cdImageParm: cdImageParm)
            NSLog( #function + "cdImageParm = \(cdImageParm)" )
        }
    }

    func loadInputAssets(cdImageParm: CDParmImage) {
        if let inputImageList = cdImageParm.inputAssets {

            if inputImageList.attributeName == PGLLimitedAccessPickMarker {
                // the saved source image was a limited Photos access pick - not stored
                (UIApplication.shared.delegate as? AppDelegate)?.appStack.postLimitedAccessLoadNotice()
            }

            let storedAssetStrings = inputImageList.assetIDs ?? [String]()
            let storedAlbumStrings = inputImageList.albumIds ?? [String]()

            let localIds: [String]
            let localAlbums: [String]
            var missingPhotos = [PGLMissingPhoto]()

            if let deviceTag = inputImageList.machineName {
                // the stored identifiers are device-local Photos identifiers,
                // not iCloud identifiers.
                guard deviceTag == PGLCurrentDeviceID else {
                    // a cloud-synced record saved on a different physical device.
                    // The local identifiers are invalid here - do not transfer
                    // them to a PGLImageList or its PGLAssets.
                    Logger(subsystem: LogSubsystem, category: LogCategory).info("\(#function) skipping device-local assetIDs from another device" )
                    return
                }
                // same physical device - the local identifiers are valid as stored
                localIds = storedAssetStrings
                localAlbums = storedAlbumStrings
            } else {
                // convert the stored cloudIDs in the cdImageParm to localIdentifiers
                let resolved = cloudId2LocalIdKeepingMissing(storedCloudStrings: storedAssetStrings)
                localIds = resolved.localIds
                missingPhotos = resolved.missing

                let cloudAlbumIDs: [PHCloudIdentifier] = storedAlbumStrings.map({ (cloudString: String )
                    in  PHCloudIdentifier(stringValue: cloudString )})
                localAlbums = cloudId2LocalId(assetCloudIdentifiers: cloudAlbumIDs)
            }

            let newImageList = PGLImageList(localAssetIDs: (localIds),albumIds: (localAlbums) )
                // in limited Library mode some photos may not load
            newImageList.missingPhotos = missingPhotos
                // kept for the save - not displayed
            newImageList.validateLoad()
            if !missingPhotos.isEmpty {
                (UIApplication.shared.delegate as? AppDelegate)?.appStack.postMissingPhotosLoadNotice(count: missingPhotos.count)
            }

            newImageList.on(imageParm: self)

        }
    }

    func loadImageData(cdImageRow: CDImageData) {
        // image not in the PhotoLibrary. Usually pasted from clipboard
        if !(aSourceFilter?.supportsImageClipboardData() ?? false)  {
            return
        }


        if let rawData = cdImageRow.imageData  {
            let newImage = UIImage(data: rawData) ?? UIImage()
            let clipBoardImage = newImage.ciImage ?? CIImage(cgImage: newImage.cgImage!)
            if let myClipBoardFilter = aSourceFilter as? PGLPasteUIImageFilter {
                myClipBoardFilter.setImageValue(newValue: clipBoardImage, keyName: kUIImagePasteFilter)
            } else {
                return // did not load the filter
            }
        }
    }

    func createNewCDImageParm(moContext: NSManagedObjectContext) {
        // 4EntityModel
//        NSLog("PGLFilterAttributeImage #createNewCDImageParm filter \(String(describing: attributeName ))")
//        let moContext = PersistentContainer.viewContext

        storedParmImage = moContext.rehome(storedParmImage)
            // a stale storedParmImage from a replaced or rolled-back context makes the
            // inputAssets relationship assignment below throw and abort the app

        if self.storedParmImage == nil {
            guard let newCDImageParm =  NSEntityDescription.insertNewObject(forEntityName: "CDParmImage", into: moContext) as? CDParmImage
                else {
                Logger(subsystem: LogSubsystem, category: LogNavigation).error("Data Create failure for CDParmImage")
                DispatchQueue.main.async {
                    // put back on the main UI loop for the user alert
                    let alert = UIAlertController(title: "Data Create Error", message: "Data creation failure CDParmImage ", preferredStyle: .alert)

                    alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Default action"), style: .default, handler: { _ in
                        Logger(subsystem: LogSubsystem, category: LogCategory).error("The userSaveErrorAlert Data Create Error")
                    }))
                    let myAppDelegate =  UIApplication.shared.delegate as! AppDelegate
                    myAppDelegate.displayUser(alert: alert)
                    }
                return
            }
            newCDImageParm.parmName = self.attributeName
            if self.aSourceFilter?.storedFilter != nil {
                // production fix in version 2.1
                newCDImageParm.filter = self.aSourceFilter?.storedFilter // creates relationship
            }
            self.storedParmImage = newCDImageParm
        }

        // create related CDImageList
        if self.inputCollection != nil {
            if storedParmImage?.inputAssets == nil{
                guard let storedImageList =  NSEntityDescription.insertNewObject(forEntityName: "CDImageList", into: moContext) as? CDImageList
                    else {
                    Logger(subsystem: LogSubsystem, category: LogNavigation).error("Data Create failure for CDImageList")
                    DispatchQueue.main.async {
                        // put back on the main UI loop for the user alert
                        let alert = UIAlertController(title: "Data Create Error", message: "Data creation failure CDImageList ", preferredStyle: .alert)

                        alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Default action"), style: .default, handler: { _ in
                            Logger(subsystem: LogSubsystem, category: LogCategory).error ("The userSaveErrorAlert Data Create Error.")
                        }))
                        let myAppDelegate =  UIApplication.shared.delegate as! AppDelegate
                        myAppDelegate.displayUser(alert: alert)
                        }
                    return
                }
                    storedParmImage?.inputAssets = storedImageList // sets up the relationship parm to inputAssets
                }
            // Convert the local Photos identifiers to iCloud identifiers so the
            // image list can be restored on any device through cloud sync.
            // When the conversion cannot complete (photos not yet synced to
            // iCloud, offline, etc.) store the local identifiers instead and tag
            // the row with this device's machineName. The load path uses the tag
            // to know the identifiers are only valid on this physical device.
            let localAssetIdentifiers: [String]
            if let theAssetIdentifiers = self.inputCollection?.assetIDs, !theAssetIdentifiers.isEmpty {
                // on the iPhone PHPicker the imageAssets do not have the identifiers
                // use the inputCollection identifiers
                localAssetIdentifiers = theAssetIdentifiers
            } else {
                // transient picker-only images (limited Photos mode) are not stored
                localAssetIdentifiers = self.inputCollection?.imageAssets.filter({ !$0.isTransient }).map({$0.localIdentifier}) ?? [String]()
            }

            // limited Photos access picks are not stored - mark the list so the
            // load path can tell the user to pick the source image again
            let hasLimitedAccessPick = self.inputCollection?.hasTransientAssets ?? false
            storedParmImage?.inputAssets?.attributeName = hasLimitedAccessPick ? PGLLimitedAccessPickMarker : nil
            if hasLimitedAccessPick && localAssetIdentifiers.isEmpty {
                // the list is only limited access picks - clear any ids stored by an earlier save
                storedParmImage?.inputAssets?.assetIDs = [String]()
                storedParmImage?.inputAssets?.machineName = nil
            }

            // saved photos no longer in the Photos library are kept at their saved position
            // until the user removes them in the save sheet
            let missingPhotos = self.inputCollection?.missingPhotos ?? [PGLMissingPhoto]()
            let missingPhotosChanged = self.inputCollection?.missingPhotosChanged ?? false

            var storedAsLocalDevice = false
            if !localAssetIdentifiers.isEmpty {
                let conversion = convertToCloudIds(localIdentifiers: localAssetIdentifiers)
                if conversion.allConverted {
                    storedParmImage?.inputAssets?.assetIDs = PGLImageList.mergeMissing(missingPhotos, into: conversion.cloudIds)
                    storedParmImage?.inputAssets?.machineName = nil
                        // a successful cloudId conversion clears the device-local tag
                } else {
                    if !missingPhotos.isEmpty {
                        // device-local ids can not be mixed with the missing iCloud ids
                        Logger(subsystem: LogSubsystem, category: LogCategory).error("\(#function) iCloud conversion incomplete - \(missingPhotos.count) missing photo ids not kept in this save" )
                    }
                    // iCloud conversion incomplete - keep the local identifiers
                    // (valid only on this device) rather than discarding them, and
                    // mark the row so a later save can retry the cloud conversion.
                    storedAsLocalDevice = true
                    storedParmImage?.inputAssets?.assetIDs = localAssetIdentifiers
                    storedParmImage?.inputAssets?.machineName = PGLCurrentDeviceID
                    Logger(subsystem: LogSubsystem, category: LogCategory).info("\(#function) stored device-local assetIDs, will retry cloud conversion on next save" )
                }
            } else if !missingPhotos.isEmpty || missingPhotosChanged {
                // every saved photo is missing, or the user removed the last missing rows
                storedParmImage?.inputAssets?.assetIDs = PGLImageList.mergeMissing(missingPhotos, into: [String]())
                storedParmImage?.inputAssets?.machineName = nil
            }
            self.inputCollection?.missingPhotosChanged = false

            // albums are set in the getAssets(localIds: [String],albums: [String])
            if let localListAssets = self.inputCollection?.imageAssets {
                let myAlbumIds = localListAssets.map({$0.albumId})
                if storedAsLocalDevice {
                    // keep local album identifiers to match the local asset identifiers
                    storedParmImage?.inputAssets?.albumIds = myAlbumIds.filter({ !$0.isEmpty })
                } else {
                    var mappedCloudIds = [String]()
                    for eachAlbumID in myAlbumIds {
                        if eachAlbumID.isEmpty { continue }
                        let thisAlbumMapping  = localId2CloudId(localIdentifiers: [ eachAlbumID ] )
                        mappedCloudIds.append(contentsOf: thisAlbumMapping)
                    }

                    // local2CloudId will return a single cloudAlbum if the albumIds are the same...
                    // we expect a matching same size array.. every local image asset has a cloudAlbumId
                   // therefore need to iterate and map each albumID one, by one

                    storedParmImage?.inputAssets?.albumIds = mappedCloudIds
                }
            }

        }
//        else {
            // nothing wrong here if the input image is from the prior filter output.. no imageList is needed.
//            Logger(subsystem: LogSubsystem, category: LogNavigation).error( "PGLFilterAttributeImage.writeCDStack: unexpected nil inputAssets - NO CDImageList " )
//        }
        
        if self.inputStack != nil {
            // a child stack exists
            let childCDStack = self.inputStack?.writeCDStack(moContext: moContext)
                // save or create a cdFilterStack for the child stack input to the parm
                //  writeCDStack creates a new cdFilterStack if needed.
            if childCDStack !== self.storedParmImage?.inputStack {
                self.storedParmImage?.inputStack = childCDStack
                    // store the relationship
                }
            }

    }

    func localId2CloudIdRetrying(locals: [String]) -> [String : Result<PHCloudIdentifier, any Error>] {
        // use a while loop as the surrounding code is concurrent
        var mappedIdentifiers = [String : Result<PHCloudIdentifier, any Error>]()
        let library = PHPhotoLibrary.shared()

        mappedIdentifiers = library.cloudIdentifierMappings(forLocalIdentifiers: locals)
        if mappedIdentifiers.count == locals.count {
            return mappedIdentifiers
        } else {
            var tryCount = 0
            let maxTryCount = 10
            while mappedIdentifiers.count < locals.count {
                mappedIdentifiers = library.cloudIdentifierMappings(forLocalIdentifiers: locals)
                if mappedIdentifiers.count == locals.count {
                    break
                }
                tryCount += 1
                if tryCount > maxTryCount {
                    break
                    // give up and return mappedIdentifiers with any errors
                }
            } // while loop for maxTryCount
            Logger(subsystem: LogSubsystem, category: LogCategory).info("localId2CloudIdWaiting: \(tryCount) tries" )

        }
        if mappedIdentifiers.count == locals.count {
            Logger(subsystem: LogSubsystem, category: LogCategory).info("localId2CloudIdRetrying: mapped all \(locals.count) identifiers" )
        } else {
            Logger(subsystem: LogSubsystem, category: LogCategory).error("localId2CloudIdRetrying: incomplete mapping \(mappedIdentifiers.count) of \(locals.count) identifiers" )
        }

        return mappedIdentifiers

    }

    /// Convert local Photos identifiers to iCloud identifiers.
    /// Returns the mapped cloud ids and `allConverted`, which is true only when
    /// every unique identifier converted successfully. A partial or empty
    /// conversion (photos not yet synced to iCloud, offline, etc.) reports
    /// `allConverted == false` so the caller can fall back to storing the
    /// device-local identifiers instead of silently losing them.
    func convertToCloudIds(localIdentifiers: [String]) -> (cloudIds: [String], allConverted: Bool) {
        var mappedIdentifiers = [String]()
        let iCloudIDs = localId2CloudIdRetrying(locals: localIdentifiers)
        // answer the cloud ids in the order of the local ids (each id once) -
        // the dictionary order is arbitrary, and missing photos are put back by position
        var seenLocalIds = Set<String>()
        for aLocalId in localIdentifiers where seenLocalIds.insert(aLocalId).inserted {
            guard let cloudResult = iCloudIDs[aLocalId]
                else { continue }
            switch cloudResult {
                case .success(let success):
                    mappedIdentifiers.append(success.stringValue)
                case .failure(let failure):
                    // Do not alarm the user here - the caller recovers by storing
                    // the local identifiers and tagging the row for a later retry.
                    Logger(subsystem: LogSubsystem, category: LogCategory).error("convertToCloudIds iCloud mapping failed: \(failure.localizedDescription)" )
            }
        }
        let uniqueLocalCount = Set(localIdentifiers).count
        let allConverted = !localIdentifiers.isEmpty && (mappedIdentifiers.count == uniqueLocalCount)
        return (mappedIdentifiers, allConverted)
    }

    func localId2CloudId(localIdentifiers: [String]) -> [String] {
        return convertToCloudIds(localIdentifiers: localIdentifiers).cloudIds
    }

    /// Maps the stored iCloud identifier strings to local identifiers in order.
    /// An identifier that is not found (the photo is no longer in the Photos library)
    /// is answered as a PGLMissingPhoto with its stored position, so a save keeps it.
    func cloudId2LocalIdKeepingMissing(storedCloudStrings: [String]) -> (localIds: [String], missing: [PGLMissingPhoto]) {
        let cloudIDs = storedCloudStrings.map({ PHCloudIdentifier(stringValue: $0) })
        let mappings = PHPhotoLibrary.shared().localIdentifierMappings(for: cloudIDs)
        var localIDs = [String]()
        var missing = [PGLMissingPhoto]()
        for (storedIndex, cloudIdentifier) in cloudIDs.enumerated() {
            switch mappings[cloudIdentifier] {
                case .success(let localId):
                    localIDs.append(localId)
                case .failure(let failure):
                    if (failure as? PHPhotosError)?.code == .identifierNotFound {
                        missing.append(PGLMissingPhoto(cloudId: storedCloudStrings[storedIndex], storedIndex: storedIndex))
                        Logger(subsystem: LogSubsystem, category: LogCategory).notice("\(#function) photo not in the Photos library \(storedCloudStrings[storedIndex], privacy: .public)")
                    } else {
                        Logger(subsystem: LogSubsystem, category: LogCategory).error("\(#function) local identifier lookup failed for \(storedCloudStrings[storedIndex], privacy: .public) \(failure.localizedDescription, privacy: .public)")
                    }
                case .none:
                    Logger(subsystem: LogSubsystem, category: LogCategory).error("\(#function) no mapping for \(storedCloudStrings[storedIndex], privacy: .public)")
            }
        }
        return (localIDs, missing)
    }

    func cloudId2LocalId(assetCloudIdentifiers: [PHCloudIdentifier]) -> [String] {
            // patterned error handling per documentation
        // two possible errors
        // see https://developer.apple.com/wwdc21/10046?time=734
        //  PHPhotosError.identifierNotFound -it's missing
        //  PHPhotosError.multipleIdentifiersFound - multiple matches - prompt to pick one
        var localIDs = [String]()
        let localIdentifiers: [PHCloudIdentifier: Result<String, any Error>]
           = PHPhotoLibrary
                .shared()
                .localIdentifierMappings(
                  for: assetCloudIdentifiers)

        for cloudIdentifier in assetCloudIdentifiers {
            guard let identifierMapping = localIdentifiers[cloudIdentifier] else {
                print("Failed to find a mapping for \(cloudIdentifier).")
                continue
            }
            switch identifierMapping {
                case .success(let success):
                    localIDs.append(success)
                case .failure(let failure) :
                    let thisError = failure as? PHPhotosError
                    switch thisError?.code {
                        case .identifierNotFound:
                            // Skip the missing or deleted assets.
                            print("Failed to find the local identifier for \(cloudIdentifier). \(String(describing: thisError?.localizedDescription)))")
                        case .multipleIdentifiersFound:
                            // Prompt the user to resolve the cloud identifier that matched multiple assets.
                            print("Found multiple local identifiers for \(cloudIdentifier). \(String(describing: thisError?.localizedDescription))")
//                            if let selectedLocalIdentifier = promptUserForPotentialReplacement(with: thisError.userInfo[PHLocalIdentifiersErrorKey]) {
//                                localIDs.append(selectedLocalIdentifier)

                        default:
                            print("Encountered an unexpected error looking up the local identifier for \(cloudIdentifier). \(String(describing: thisError?.localizedDescription))")
                    }
              }
            }
        return localIDs
    }
}




// ================ end extension PGLFilterAttributeImage =========================

// ================ start extension PGLImageList  =========================
extension PGLImageList {
    func on(imageParm: PGLFilterAttributeImage) {
//        self.setUserSelection(toAttribute: imageParm)
        imageParm.setImageCollectionInput(cycleStack: self)
    }
}

// ================ end extension PGLImageList  =========================

// ================ start extension PGLAppStack =========================
extension PGLAppStack {
     func viewerStackOrPushedFirstStack() -> PGLFilterStack? {
        if pushedStacks.isEmpty {
          return  viewerStack
        } else { return pushedStacks.first}
    }

    func rollbackStack() {
        // removes unsaved changes from the NSManagedObjectContext
        dataProvider.rollback()


    }

    func writeCDStacks(){
        // store starting from the top level
        // each stack will write in turn as it is referenced
        // do not need to iterate the collection

        // stop the display timer while writing the stacks to core data
        // filter image inputs are nil for core data then restored on completion
        

        let initialStack =  self.outputStack
        guard let dataViewContext = dataProvider.providerManagedObjectContext
        else { userSaveErrorAlert(withError: (savePhotoError.nilReturn))
            return
        }
        let myCDStack = initialStack.writeCDStack(moContext: dataViewContext)
        pruneParmLinks()
        initialStack.storeParmLinks()
            // after all filters are written - a link may point to a parm row written later in the stack

        let didSave = dataProvider.saveStack(aStack: myCDStack, in: dataViewContext , shouldSave: true )

        guard didSave else {
            // save(with:) has already rolled back the context and alerted the user.
            // Do not tell the open-stack list about a stack that was not persisted -
            // its objectID may be a temporary id that never reached the store.
            Logger(subsystem: LogSubsystem, category: LogCategory).error("writeCDStacks: save failed, stack not persisted")
            return
        }

            // post notification to update PGLOpenStackViewController
            // with the new or updated stack
            // send only the objectID to the main UI process

        let stackHasSavedNotification = Notification(name: PGLStackHasSavedNotification, object: nil, userInfo: [ "stackObjectID": myCDStack.objectID, "stackType" : myCDStack.type as Any])
        NotificationCenter.default.post(stackHasSavedNotification)

    }



    func userSaveErrorAlert(withError: any Error) {
        DispatchQueue.main.async {
            // all UI needs to be in the main queue including creation of UIAlertController
        let alert = UIAlertController(title: "Photo Library Save Error", message: "Did not save to the Photo Library. \(withError.localizedDescription)", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Default action"), style: .default, handler: { _ in
            Logger(subsystem: LogSubsystem, category: LogCategory).error ("The userSaveErrorAlert \(withError.localizedDescription)")
        }))

        let userAlertNotification =  Notification(name: PGLUserAlertNotice, object: nil , userInfo: ["alertController" : alert])
        NotificationCenter.default.post(userAlertNotification)
        }
    }


    /// Message for a saved stack whose source image was a limited Photos access pick
    static let LimitedAccessSaveMessage = String(localized: "The output has been saved to Photos. The source image was picked from outside the limited access 'Selected Photos' so it is not saved with the stack. Pick the source image again when the stack is opened.", comment: "Alert message after saving a stack whose source image was a limited Photos access pick")

    /// After the output is saved to Photos tell the user that a limited access
    /// source image is not saved with the stack
    func postLimitedAccessSaveNotice() {
        guard outputStack.hasLimitedAccessPickedImages() else { return }
        DispatchQueue.main.async {
            let alert = UIAlertController(title: String(localized: "Save Completed", comment: "Alert title after the stack output is saved to Photos"), message: PGLAppStack.LimitedAccessSaveMessage, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Default action"), style: .default))
            (UIApplication.shared.delegate as? AppDelegate)?.displayUser(alert: alert)
        }
    }

    /// A loaded stack had a limited Photos access source image that was not stored.
    /// Called for each image parm with the marker - shows one alert per stack load.
    func postLimitedAccessLoadNotice() {
        if limitedAccessLoadNoticePending { return }
        limitedAccessLoadNoticePending = true
        DispatchQueue.main.async {
            self.limitedAccessLoadNoticePending = false
            let message = String(localized: "The source images of this stack were picked from outside the limited access 'Selected Photos' and were not saved. Pick the source images again for display.", comment: "Alert message when a loaded stack had limited Photos access source images that were not saved")
            let alert = UIAlertController(title: String(localized: "Pick Source Images", comment: "Alert title when a loaded stack needs its source images picked again"), message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Default action"), style: .default))
            (UIApplication.shared.delegate as? AppDelegate)?.displayUser(alert: alert)
        }
    }

    /// One notice per stack load - counts the missing photos from every image list loaded
    /// in the same run loop turn.
    func postMissingPhotosLoadNotice(count: Int) {
        missingPhotosLoadNoticeCount += count
        if missingPhotosLoadNoticeCount > count { return }
            // already scheduled for this load
        DispatchQueue.main.async {
            let missingCount = self.missingPhotosLoadNoticeCount
            self.missingPhotosLoadNoticeCount = 0
            // localizedStringWithFormat + NSLocalizedString selects the catalog's plural variation for the count
            let message = String.localizedStringWithFormat(NSLocalizedString("%d photos used by this stack are no longer in the Photos library. They are skipped for display and kept with the stack. Use Save to see or remove them.", comment: "Alert message when a loaded stack has saved photos that are no longer in the Photos library"), missingCount)
            let alert = UIAlertController(title: String(localized: "Missing Photos", comment: "Alert title when a loaded stack has photos no longer in the Photos library"), message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Default action"), style: .default))
            (UIApplication.shared.delegate as? AppDelegate)?.displayUser(alert: alert)
        }
    }

    func setToNewStack() {
        // save as.. command..
        // reset core data vars to nil for save as new records
        rollbackStack() // discards any coredata changes
            // or update to persistant state

        outputStack.forceSaveToNewCDVars(moContext: dataProvider.providerManagedObjectContext) // create new
//        self.viewerStackOrPushedFirstStack()?.setToNewStack()
//        self.outputOrViewFilterStack().setToNewStack()
    }

    func saveStack() {
        // does not need the metalRender object to save

        DoNotDraw = true
        defer {
            DoNotDraw = false }

        let ciOutput = outputStack.stackOutputImage(false)
        outputStack.setThumbnail(image: ciOutput)
        self.writeCDStacks()
    }

    func saveToPhotoLibrary(metalRender: Renderer) {
        let targetStack =  self.viewerStackOrPushedFirstStack()!
                    // this should be outputStack ????

        if  runTimeSeconds > 0 {
            // appRenderer.isRunningFrameUpdates() {
            // [weak self]: myCaptureSession (owned by metalRender, owned by self.appRenderer)
            // holds this closure, so a strong self here would be a retain cycle.
            metalRender.startCaptureSession(runTimeSeconds) { [weak self] videoURL in
                self?.saveVideoToPhotosLibrary(stack: targetStack, videoURL: videoURL)
            }
            metalRender.DoCapture = true
            DoNotDraw = false
            // triggers save of 2 sec video burst
            // frame by frame for 20 frames
        }

        else {
                //  normal save single frame to photos library
            DoNotDraw = true
            defer {
                DoNotDraw = false } // executes at the end of this function
            switch metalRender.currentPhotoFileFormat {
                case .JPEG:
                    self.saveJPEGToPhotosLibrary(stack: targetStack, metalRender: metalRender)
                case .HEIF:
                    self.saveToHEIFPhotosLibrary(stack: targetStack, metalRender: metalRender)
                default:
                    return // not supported format??
            }
        }
    }

        // Gives a PGLCaptureOutput video the same stackName/exportAlbum treatment
        // that saveToHEIFPhotosLibrary/photoLibPerformHEIFChange give still photos,
        // instead of the un-albumed save PGLCaptureOutput used to do on its own.
    fileprivate func saveVideoToPhotosLibrary(stack: PGLFilterStack, videoURL: URL) {
        var assetCollection: PHAssetCollection?
        fetchExistingAlbum(stack, &assetCollection)

        do {
            try PHPhotoLibrary.shared().performChangesAndWait {
                let creationRequest = PHAssetCreationRequest.forAsset()
                let fileNameOption = PHAssetResourceCreationOptions()
                fileNameOption.originalFilename = stack.stackName
                    // the temp file is only used for this import, so let Photos
                    // move it instead of copying the whole video.
                fileNameOption.shouldMoveFile = true
                creationRequest.addResource(with: .video, fileURL: videoURL, options: fileNameOption)

                self.basicPhotoLibChange(placeholder: creationRequest.placeholderForCreatedAsset!, stack, assetCollection)
            }
        } catch {
            userSaveErrorAlert(withError: error)
        }
    }

    fileprivate func fetchExistingAlbum(_ stack: PGLFilterStack, _ assetCollection: inout PHAssetCollection?) {
        // ======== move album logic to method
        //        NSLog("saveToPhotosLibrary = \(String(describing: stack.exportAlbumIdentifier))")
        if let existingAlbumId = stack.exportAlbumIdentifier {
            let fetchResult  = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [existingAlbumId], options: nil)
            assetCollection = fetchResult.firstObject
            //                NSLog("PGLImageController #saveToPhotosLibrary append to existing assetCollection \(String(describing: assetCollection))")
        } else {
            // check for existing albumName
            if let aAlbumExportName = stack.exportAlbumName { // maybe nil

                // find it or or create it.
                // leave assetCollection as nil to create

                // fatalError( "PHAssetCollection needs to search for a matching album title #saveToPhotosLibrary")
                // how to do this???
                let albums = stack.getAlbums()
                let matching = stack.filterAlbums(source: albums, titleString: aAlbumExportName)
                if matching.count > 0 {
                    assetCollection = matching.last!.assetCollection
                }
            }
        }
    }

    fileprivate func basicPhotoLibChange(placeholder: PHObjectPlaceholder, _ stack: PGLFilterStack, _ assetCollection: PHAssetCollection?) {
        // AlbumPrefix is never added to the stack name as shown in Rift Effects
        // only the export to photos has the added prefix
        let userEnteredAlbumName = stack.exportAlbumName ?? "" // user may leave it blank
        if (assetCollection == nil) && (stack.exportAlbumName != nil) {
            let prefixedExportAlbumName = AlbumPrefix + " " + userEnteredAlbumName
            NSLog(#function + ": creating new album \(prefixedExportAlbumName)")
            let assetCollectionRequest = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: prefixedExportAlbumName)
            assetCollectionRequest.addAssets([placeholder] as NSArray)
            stack.exportAlbumIdentifier = assetCollectionRequest.placeholderForCreatedAssetCollection.localIdentifier
        } else {
            if let assetCollection {
                let addAssetRequest = PHAssetCollectionChangeRequest(for: assetCollection)
                if let existingTitle = addAssetRequest?.title {
                    if !existingTitle.hasPrefix(AlbumPrefix) {
                        addAssetRequest!.title = AlbumPrefix + " " + userEnteredAlbumName
                        NSLog(#function + ": title changed to \(addAssetRequest!.title)")
                    }
                } else {
                    NSLog(#function + ": title NOT changed \(addAssetRequest!.title)")
                }
                addAssetRequest?.addAssets([placeholder] as NSArray)
            }
        }
    }
    
    fileprivate func
    photoLibPerformHEIFChange(_ stack: PGLFilterStack, _ heifData: Data?, _ assetCollection: PHAssetCollection?) {
        // fill in HEIF data and do photoLib change save

        do { try PHPhotoLibrary.shared().performChangesAndWait( {

            let creationRequest = PHAssetCreationRequest.forAsset()
            let fileNameOption = PHAssetResourceCreationOptions()
            fileNameOption.originalFilename = stack.stackName
            creationRequest.addResource(
                with: PHAssetResourceType.photo,
                data: heifData!,
                options: fileNameOption)

            self.basicPhotoLibChange(placeholder: creationRequest.placeholderForCreatedAsset!, stack, assetCollection)

        } )
            postLimitedAccessSaveNotice()
        } catch  { userSaveErrorAlert(withError: error)}
    }

    func saveToHEIFPhotosLibrary( stack: PGLFilterStack, metalRender: Renderer ) {
                // NOT called if targetStack.shouldExportToPhotos = false
                // check if the album exists..)
               // save the output of this stack to the photos library
                // Create a new album with the entered title.
              
        var assetCollection: PHAssetCollection?
        var heifData: Data?

        fetchExistingAlbum(stack, &assetCollection)
        // ======== move album logic to method

               // Add the asset to the photo library
                // album name may not be entered or used if limited photo library access
            do {
                heifData = try metalRender.captureHEIFImage()
                //throw saveHEIFError.nilReturn
            }
            catch {
//                Logger(subsystem: LogSubsystem, category: LogCategory).error ("saveToPhotosLibrary metalRender failed at capture image data)
                userSaveErrorAlert(withError: error)
                return
            }
            photoLibPerformHEIFChange(stack, heifData, assetCollection)

           }

    fileprivate func photoLibPerformJPEGChange(_ uiImageOutput: UIImage?, _ assetCollection: PHAssetCollection?, _ stack: PGLFilterStack) {
        if uiImageOutput == nil {
            let imageRenderError = savePhotoError.otherSaveError
            userSaveErrorAlert(withError: imageRenderError)
            return
        }
        do { try PHPhotoLibrary.shared().performChangesAndWait( {

            let creationRequest = PHAssetChangeRequest.creationRequestForAsset(from: uiImageOutput!)

            self.basicPhotoLibChange(placeholder: creationRequest.placeholderForCreatedAsset!, stack, assetCollection)

        } )
            postLimitedAccessSaveNotice()
        } catch  { userSaveErrorAlert(withError: error)}
    }

    func saveJPEGToPhotosLibrary( stack: PGLFilterStack, metalRender: Renderer ) {
                // NOT called if targetStack.shouldExportToPhotos = false
                // check if the album exists..)
               // save the output of this stack to the photos library
                // Create a new album with the entered title.

        var assetCollection: PHAssetCollection?

        var uiImageOutput: UIImage?

        fetchExistingAlbum(stack, &assetCollection)

               // Add the asset to the photo library
                // album name may not be entered or used if limited photo library access
            do {
                   uiImageOutput = try metalRender.captureImage()
            }

            catch {
//                Logger(subsystem: LogSubsystem, category: LogCategory).error ("saveToPhotosLibrary metalRender failed at capture image data)
                userSaveErrorAlert(withError: error)
                return
            }

            photoLibPerformJPEGChange(uiImageOutput, assetCollection, stack)

           }

}
// ================ end extension PGLAppStack =========================

extension PGLTriangleGradientFilter {
    @objc override func storeParmValue(moContext: NSManagedObjectContext) {
        
        // the parm for the linear Filter needs to changed to a relationship
        // with the parent PGLGradientFilter
        super.storeParmValue(moContext: moContext)
        for aParm in nonImageParms() {
            if let aGradientParm = aParm as? PGLGradientVectorAttribute {
                // skips over the centerPoint which is a PGLFilterAttributeVectorUI
                aGradientParm.storedParmValue?.storedFilter = storedFilter
                    // this storedFilter is the PGLTriangleGradientFilter (or subclass)
            }
        }
    }
}

extension PGLFilterAttribute {
    @objc func storeParmValue(moContext: NSManagedObjectContext)   {
            // abstract super class implementation

    }

    @objc func setStoredValueToAttribute(_ value: CDParmValue)   {
            // abstract super class implementation
            // all subclasses should implement
            storedParmValue = value
                // keep ref to stored object
            setVaryRate()


    }
    /// Maps a legacy saved-vector coordinate space to `destination` (defaults to the live
    /// `RenderTargetSize`, for the Affine/Rectangle attributes that still store live-space
    /// values). `PGLFilterAttributeVector` calls this with `destination: FilterCanvasSize`
    /// since its canonical storage is not RenderTargetSize-relative.
    /// A pure per-axis scale about the shared LLO origin - no translate term, since both
    /// coordinate spaces are anchored at the same working-rect origin.
    func resizeStoredTransform(_ savedSize: CGSize?, destination: CGSize = RenderTargetSize) -> CGAffineTransform {
        guard let savedSize, savedSize.width > 0, savedSize.height > 0 else {
            return CGAffineTransform.identity
        }
        let xScale = destination.width / savedSize.width
        let yScale = destination.height / savedSize.height
        return CGAffineTransform(scaleX: xScale, y: yScale)
    }



    @objc func setVaryRate() {
        // copy the stored core data vary values into the attribute
        if storedParmValue == nil {
            return
        }

        attributeValueDelta = storedParmValue!.attributeValueDelta as? Float
        varyTotalFrames = Int(storedParmValue!.varyTotalFrames )
        varyStepCounter = Int(storedParmValue!.varyStepCounter )

    }
    @objc func setCDParmValueRelation() {
        // all subclasses should call this super method
        // assumes that NSEntityDescription.insertNewObject has already created the coreData entity

        guard let parmValue = storedParmValue
            else { return }
        parmValue.attributeName = attributeName
            // redudant assignement since the relationship to the attribute parm exists.
            // just checking ....
        parmValue.pglParmClass = String(describing: (type(of:self).self))
            // this is the runtime self - a subclass of PGLFilterAttribute
        parmValue.storedFilter = aSourceFilter?.storedFilter // creates relationship
            // creates relation of many to 1 from the many side.
            // storedFilter may have many parmValues

        storeVaryRate()
    }

    /// copy the vary rate values into the stored parm value.
    /// Runs on every save (PGLSourceFilter.storeParmValue) - setCDParmValueRelation only
    /// runs when a new row is inserted, so a re-save of a loaded stack kept the old
    /// rate (and a cancelled Vary) in the existing row
    @objc func storeVaryRate() {
        guard let parmValue = storedParmValue
            else { return }
        // assign only on change - an unchanged row should not be dirtied
        // (each dirty row is another CloudKit upload)
        let newDelta = attributeValueDelta.map { $0 as NSNumber }
        if parmValue.attributeValueDelta != newDelta
            { parmValue.attributeValueDelta = newDelta }
        if parmValue.varyStepCounter != Int64(varyStepCounter)
            { parmValue.varyStepCounter = Int64(varyStepCounter) }
        if parmValue.varyTotalFrames != Int64(varyTotalFrames)
            { parmValue.varyTotalFrames = Int64(varyTotalFrames) }
    }

    // MARK: parm link rows
    /// the row that holds the linkMaster relationship of this parm - nil if parm links are not stored
    @objc func linkRow() -> NSManagedObject? {
        return nil
    }

    /// the stored master row of this parm
    @objc func storedLinkMasterRow() -> NSManagedObject? {
        return nil
    }

    /// set the linkMaster relationship of this parm row to masterRow
    @objc func storeLinkMaster(_ masterRow: NSManagedObject?) {
        // subclasses with stored links override
    }
}

extension PGLFilterAttributeVector {
    // center point links are stored on the CDAttributeVector rows

    @objc override func linkRow() -> NSManagedObject? {
        return storedParmValue as? CDAttributeVector
    }

    @objc override func storedLinkMasterRow() -> NSManagedObject? {
        return (storedParmValue as? CDAttributeVector)?.linkMaster
    }

    @objc override func storeLinkMaster(_ masterRow: NSManagedObject?) {
        guard let cdVector = storedParmValue as? CDAttributeVector
            else { return }
        let cdMaster = masterRow as? CDAttributeVector
        if cdVector.linkMaster !== cdMaster {
            // only assign on change - avoids dirtying unchanged rows for CloudKit export
            cdVector.linkMaster = cdMaster
        }
    }
}

extension PGLFilterAttributeImage {
    // image input links are stored on the CDParmImage rows

    @objc override func linkRow() -> NSManagedObject? {
        return storedParmImage
    }

    @objc override func storedLinkMasterRow() -> NSManagedObject? {
        // a master image parm, or (model 2.5) the filter whose output this input shows
        return storedParmImage?.linkMaster ?? storedParmImage?.outputLinkMaster
    }

    @objc override func storeLinkMaster(_ masterRow: NSManagedObject?) {
        guard let cdParmImage = storedParmImage
            else { return }
        let cdMaster = masterRow as? CDParmImage
        if cdParmImage.linkMaster !== cdMaster {
            // only assign on change - avoids dirtying unchanged rows for CloudKit export
            cdParmImage.linkMaster = cdMaster
        }
        let cdOutputMaster = masterRow as? CDStoredFilter
        if cdParmImage.outputLinkMaster !== cdOutputMaster {
            cdParmImage.outputLinkMaster = cdOutputMaster
        }
    }
}

extension PGLFilterAttributeOutput {
    // a filter output link is stored on the target CDParmImage.outputLinkMaster (model 2.5)
    // pointing at the CDStoredFilter row of the source filter

    @objc override func linkRow() -> NSManagedObject? {
        return aSourceFilter?.storedFilter
    }

    @objc override func storedLinkMasterRow() -> NSManagedObject? {
        // an output is only a master
        return nil
    }

    @objc override func storeLinkMaster(_ masterRow: NSManagedObject?) {
        // an output is only a master - the targets hold the relationship
    }
}

//================== PGLFilterAttribute extension ====================

extension PGLAttributeRectangle {

    @objc override func storeParmValue(moContext: NSManagedObjectContext)  {
        var cdRectangle: CDAttributeRectangle
        if let existingParmValue = storedParmValue as? CDAttributeRectangle {
            cdRectangle = existingParmValue
        } else {
            // storedParmValue is nil or holds an unexpected entity type (cloud sync/model drift)
            if storedParmValue != nil {
                Logger(subsystem: LogSubsystem, category: LogNavigation).error("storeParmValue replacing stored value of unexpected type with CDAttributeRectangle")
            }
            cdRectangle =  ((NSEntityDescription.insertNewObject(forEntityName: "CDAttributeRectangle", into: moContext)) as! CDAttributeRectangle)
            storedParmValue = cdRectangle
            setCDParmValueRelation()
        }
        // canvasRect is canonical (FilterCanvasSize units); persist it relative to the live
        // RenderTargetSize, matching globalSizeWidth/Height - resizeFrom(savedSize:) converts it
        // back on load. Older stacks stored the render-pixel rect, which reads the same way.
        let storedRect = CIVector(cgRect: canvasRect).scaledFromCanvas(toRenderSize: RenderTargetSize).cgRectValue
        cdRectangle.xPoint = storedRect.minX
        cdRectangle.yPoint = storedRect.minY
        cdRectangle.width = storedRect.width
        cdRectangle.height = storedRect.height

    }

    @objc override func setStoredValueToAttribute(_ value: CDParmValue)   {
        super.setStoredValueToAttribute(value)
        guard let storedValue = value as? CDAttributeRectangle
            else { return }
        // relative to the saved render size - #resizeFrom(savedSize:) converts it to canvas units
        canvasRect = CGRect(x: storedValue.xPoint, y: storedValue.yPoint, width: storedValue.width, height: storedValue.height)
        parmInputState = .inputValueSet
        pushToFilter(mapping: currentParmMapping())
        isCropped = true //var for Vary/Cancel swipe cells on the UI
    }


}

extension PGLFilterAttributeAffine {
    @objc override func storeParmValue(moContext: NSManagedObjectContext)  {
            // six CDAttributeAffine rows per affine attribute: (vectorX, vectorY) selects the
            // matrix component and vectorZ holds the value - setStoredValueToAttribute(_:)
            // accumulates all six rows before building the CGAffineTransform.
            // Update rows from a prior save in place; inserting again leaves stale
            // duplicate rows that load in undefined order and corrupt the transform.
        var existingRows = [CDAttributeAffine]()
        if let priorValues = aSourceFilter?.storedFilter?.values {
            existingRows = priorValues.compactMap( { $0 as? CDAttributeAffine })
                .filter( { $0.attributeName == childUIAttributeName })
        }

        let components: [(x: Float, y: Float, z: Float)] = [
            (1, 1, Float(affine.a)),
            (1, 2, Float(affine.b)),
            (2, 1, Float(affine.c)),
            (2, 2, Float(affine.d)),
            (3, 1, Float(affine.tx)),
            (3, 2, Float(affine.ty)) ]

        for component in components {
            let matchingRows = existingRows.filter( { ($0.vectorX == component.x) && ($0.vectorY == component.y) })
            if let firstRow = matchingRows.first {
                firstRow.vectorZ = component.z
                storedParmValue = firstRow
                for extraRow in matchingRows.dropFirst() {
                    // stale duplicate row from a prior save that inserted instead of updating
                    moContext.delete(extraRow)
                }
                continue
            }
            let cdAffine = ((NSEntityDescription.insertNewObject(forEntityName: "CDAttributeAffine", into: moContext)) as! CDAttributeAffine)
            storedParmValue = cdAffine
            setCDParmValueRelation()
            cdAffine.attributeName = childUIAttributeName
                // points to RotationUI attribute
            cdAffine.vectorX = component.x
            cdAffine.vectorY = component.y
            cdAffine.vectorZ = component.z
        }
    }

    @objc override func setStoredValueToAttribute(_ value: CDParmValue)   {
        super.setStoredValueToAttribute(value)
        guard let storedValue = value as? CDAttributeAffine
            else { return }

        switch (storedValue.vectorX, storedValue.vectorY) {
            case (1,1):
                a = Double(storedValue.vectorZ)
            case (1,2):
                b = Double(storedValue.vectorZ)
            case (2,1):
                c = Double(storedValue.vectorZ)
            case (2,2):
                d = Double(storedValue.vectorZ)
            case (3,1):
                tx = Double(storedValue.vectorZ)
            case (3,2):
                ty = Double(storedValue.vectorZ)
            default:
                return
        }
        if (a != nil), (b != nil), (c != nil ), (d != nil ),
           (tx != nil ), (ty != nil ) {

            affine = CGAffineTransform(a: a!, b: b!, c: c!, d: d!, tx: tx!, ty: ty!)
            setAffine()
        }

    }
}

extension PGLFilterAttributeAngle {
    @objc override func storeParmValue(moContext: NSManagedObjectContext)  {
        var cd: CDAttributeAngle
        if let existingParmValue = storedParmValue as? CDAttributeAngle {
            cd = existingParmValue
        } else {
            // storedParmValue is nil or holds an unexpected entity type (cloud sync/model drift)
            if storedParmValue != nil {
                Logger(subsystem: LogSubsystem, category: LogNavigation).error("storeParmValue replacing stored value of unexpected type with CDAttributeAngle")
            }
            cd =  ((NSEntityDescription.insertNewObject(forEntityName: "CDAttributeAngle", into: moContext)) as! CDAttributeAngle)
            storedParmValue = cd
            setCDParmValueRelation()
        }
        cd.doubleValue = Double(truncating: getNumberValue() ?? 0.0)
    }

    @objc override func setStoredValueToAttribute(_ value: CDParmValue)   {
        super.setStoredValueToAttribute(value)
        guard let storedValue = value as? CDAttributeAngle
            else { return }

        set(storedValue.doubleValue)
    }

}

extension PGLFilterAttributeAttributedString {
    @objc override func storeParmValue(moContext: NSManagedObjectContext)  {
        var cd: CDAttributeAttributedString
        if let existingParmValue = storedParmValue as? CDAttributeAttributedString {
            cd = existingParmValue
        } else {
            // storedParmValue is nil or holds an unexpected entity type (cloud sync/model drift)
            if storedParmValue != nil {
                Logger(subsystem: LogSubsystem, category: LogNavigation).error("storeParmValue replacing stored value of unexpected type with CDAttributeAttributedString")
            }
            cd =  ((NSEntityDescription.insertNewObject(forEntityName: "CDAttributeAttributedString", into: moContext)) as! CDAttributeAttributedString)
            storedParmValue = cd
            setCDParmValueRelation()
        }


      cd.stringValue = getStringValue() as String?
        // parmValue.attribute = some format data - font/size/family

    }

    @objc override func setStoredValueToAttribute(_ value: CDParmValue)   {
        super.setStoredValueToAttribute(value)
        guard let storedValue = value as? CDAttributeAttributedString
            else { return }

        set( storedValue.stringValue as Any)
    }
}

extension PGLFilterAttributeColor {
    @objc override func storeParmValue(moContext: NSManagedObjectContext)  {
        var cd: CDAttributeColor
        if let existingParmValue = storedParmValue as? CDAttributeColor {
            cd = existingParmValue
        } else {
            // storedParmValue is nil or holds an unexpected entity type (cloud sync/model drift)
            if storedParmValue != nil {
                Logger(subsystem: LogSubsystem, category: LogNavigation).error("storeParmValue replacing stored value of unexpected type with CDAttributeColor")
            }
            cd =  ((NSEntityDescription.insertNewObject(forEntityName: "CDAttributeColor", into: moContext)) as! CDAttributeColor)
            storedParmValue = cd
            setCDParmValueRelation()
        }
        if let myColor = getColorValue() {
            cd.redValue = Float(myColor.red)
            cd.greenValue = Float(myColor.green)
            cd.blueValue = Float(myColor.blue)
            cd.alphaValue = Float(myColor.alpha)
        }
    }

    @objc override func setStoredValueToAttribute(_ value: CDParmValue)   {
        super.setStoredValueToAttribute(value)
        guard let storedValue = value as? CDAttributeColor
            else { return }

        red = CGFloat(storedValue.redValue)
        green = CGFloat(storedValue.greenValue)
        blue = CGFloat(storedValue.blueValue)
        alpha = CGFloat(storedValue.alphaValue)
        let storedColor = CIColor(red: red, green: green, blue: blue, alpha: alpha)
        aSourceFilter?.setColorValue(newValue: storedColor, keyName: attributeName!)
    }
}

extension PGLFilterAttributeData {
    @objc override func storeParmValue(moContext: NSManagedObjectContext)  {
        var cd: CDAttributeData
        if let existingParmValue = storedParmValue as? CDAttributeData {
            cd = existingParmValue
        } else {
            // storedParmValue is nil or holds an unexpected entity type (cloud sync/model drift)
            if storedParmValue != nil {
                Logger(subsystem: LogSubsystem, category: LogNavigation).error("storeParmValue replacing stored value of unexpected type with CDAttributeData")
            }
            cd =  ((NSEntityDescription.insertNewObject(forEntityName: "CDAttributeData", into: moContext)) as! CDAttributeData)
            storedParmValue = cd
            setCDParmValueRelation()
        }
        guard let myData = getDataValue()
            else { return }
        cd.binaryValue = Data(myData)



    }

    @objc override func setStoredValueToAttribute(_ value: CDParmValue)   {
        super.setStoredValueToAttribute(value)
        guard let storedValue = value as? CDAttributeData
            else { return }

        set(storedValue.binaryValue as Any)
    }
}

extension PGLFilterAttributeImage {

//    @objc override func storeParmValue() {
//        // do nothing. images are stored into the imageList table
//    }
    // now store this instance values into the storedParmValue
}

extension PGLFilterAttributeNumber {
    @objc override func storeParmValue(moContext: NSManagedObjectContext)  {
        var cd: CDAttributeNumber
        if let existingParmValue = storedParmValue as? CDAttributeNumber {
            cd = existingParmValue
        } else {
            // storedParmValue is nil or holds an unexpected entity type (cloud sync/model drift)
            if storedParmValue != nil {
                Logger(subsystem: LogSubsystem, category: LogNavigation).error("storeParmValue replacing stored value of unexpected type with CDAttributeNumber")
            }
            cd =  ((NSEntityDescription.insertNewObject(forEntityName: "CDAttributeNumber", into: moContext)) as! CDAttributeNumber)
            storedParmValue = cd
            setCDParmValueRelation()
        }

        guard let myNum = getNumberValue()
        else { return }

        if usesCanvasDistance() {
            // getNumberValue() answers canvas units; persist the RenderTargetSize-relative distance
            // to match globalSizeWidth/Height - resizeFrom(savedSize:) converts it back on load.
            // Older stacks stored the raw pixel value at their saved size, which reads the same way.
            cd.doubleValue = myNum.doubleValue * Double(canvasUniformFitScale(size: RenderTargetSize))
        } else {
            cd.doubleValue = myNum.doubleValue
        }
            // double used to preserve precision.


    }

    @objc override func setStoredValueToAttribute(_ value: CDParmValue)   {
        super.setStoredValueToAttribute(value)
        guard let storedValue = value as? CDAttributeNumber
            else { return }

        set(storedValue.doubleValue)
    }
}

extension PGLFilterAttributeString {
    @objc override func storeParmValue(moContext: NSManagedObjectContext)  {
        var cd: CDAttributeString
        if let existingParmValue = storedParmValue as? CDAttributeString {
            cd = existingParmValue
        } else {
            // storedParmValue is nil or holds an unexpected entity type (cloud sync/model drift)
            if storedParmValue != nil {
                Logger(subsystem: LogSubsystem, category: LogNavigation).error("storeParmValue replacing stored value of unexpected type with CDAttributeString")
            }
            cd =  ((NSEntityDescription.insertNewObject(forEntityName: "CDAttributeString", into: moContext)) as! CDAttributeString)
            storedParmValue = cd
            setCDParmValueRelation()
        }

        guard let myString = getStringValue()
        else { return }

        cd.stringValue = String(myString)

    }


    @objc override func setStoredValueToAttribute(_ value: CDParmValue)   {
        super.setStoredValueToAttribute(value)
        guard let storedValue = value as? CDAttributeString
            else { return }

        set(storedValue.stringValue as Any)
    }
}

extension PGLFilterAttributeTime {
    @objc override func storeParmValue(moContext: NSManagedObjectContext)  {
        var cd: CDAttributeTime
        if let existingParmValue = storedParmValue as? CDAttributeTime {
            cd = existingParmValue
        } else {
            // storedParmValue is nil or holds an unexpected entity type (cloud sync/model drift)
            if storedParmValue != nil {
                Logger(subsystem: LogSubsystem, category: LogNavigation).error("storeParmValue replacing stored value of unexpected type with CDAttributeTime")
            }
            cd =  ((NSEntityDescription.insertNewObject(forEntityName: "CDAttributeTime", into: moContext)) as! CDAttributeTime)
            storedParmValue = cd
            setCDParmValueRelation()
        }
        cd.floatValue = uiSliderValue
        cd.attributeValueDelta = attributeValueDelta as NSNumber?

    }

    @objc override func setStoredValueToAttribute(_ value: CDParmValue)   {
        super.setStoredValueToAttribute(value)
        guard let storedValue = value as? CDAttributeTime
            else { return }

        set(storedValue.floatValue)
    }
}

extension PGLFilterAttributeVector {

    @objc override func storeParmValue(moContext: NSManagedObjectContext)  {
        var cd: CDAttributeVector
        if let existingParmValue = storedParmValue as? CDAttributeVector {
            cd = existingParmValue
        } else {
            // storedParmValue is nil or holds an unexpected entity type (cloud sync/model drift)
            if storedParmValue != nil {
                Logger(subsystem: LogSubsystem, category: LogNavigation).error("storeParmValue replacing stored value of unexpected type with CDAttributeVector")
            }
            cd =  ((NSEntityDescription.insertNewObject(forEntityName: "CDAttributeVector", into: moContext)) as! CDAttributeVector)
            storedParmValue = cd
            setCDParmValueRelation()
        }


        // getVectorValue() answers the canonical FilterCanvasSize-relative value; persist
        // it in live RenderTargetSize-relative coordinates instead, matching the meaning of
        // globalSizeWidth/Height (the live size at save time) so resizeFrom(savedSize:) on
        // load - which converts from that saved live space to FilterCanvasSize - stays a
        // single, correct conversion for both legacy and newly-saved stacks.
        guard let canvasValue = getVectorValue()
            else { return }
        let myVector = storedVector(fromCanvas: canvasValue)
//        NSLog("PGLVectorAttribute storeParmValue \(myVector)")
        cd.vectorX = (myVector.x) as NSNumber
        cd.vectorY = (myVector.y) as NSNumber
        if let canvasEndPoint = endPoint {
            let myEndPoint = storedVector(fromCanvas: canvasEndPoint)
            // endpoint used in the vary scenerio
            cd.vectorEndX = (myEndPoint.x) as NSNumber
            cd.vectorEndY = (myEndPoint.y) as NSNumber
        }

    }

    @objc override func setStoredValueToAttribute(_ value: CDParmValue)   {
        super.setStoredValueToAttribute(value)
        guard let storedValue = value as? CDAttributeVector
            else { return }

        if let theVaryDelta = attributeValueDelta
            { storedValue.attributeValueDelta = ((theVaryDelta) as NSNumber) }
        else { storedValue.attributeValueDelta = nil}
        guard let vectorX = (storedValue.vectorX)
            else { return }
        guard let vectorY = storedValue.vectorY
            else { return }
        let startVector = canvasValue(fromStored: CIVector(x: CGFloat(truncating: vectorX), y: CGFloat( truncating: vectorY)))

        set(startVector)
        startPoint = startVector
        guard let vectorEndX = (storedValue.vectorEndX)
            else { return }
        guard let vectorEndY = storedValue.vectorEndY
            else { return }

        let endVector = canvasValue(fromStored: CIVector(x: CGFloat(truncating: vectorEndX), y: CGFloat(truncating: vectorEndY)))
        endPoint = endVector
        // did not call setVectorEndPoint.. not clear on this

    }

    /// canvas value -> the value written to CDAttributeVector.
    /// Points are stored in live RenderTargetSize space; resizeFrom(savedSize:) converts back.
    /// PGLAttributeVectorExpand (Tone Curve) overrides to store its raw 0...1 values.
    @objc func storedVector(fromCanvas canvasVector: CIVector) -> CIVector {
        return canvasVector.scaledFromCanvas(toRenderSize: RenderTargetSize)
    }

    /// CDAttributeVector value -> the value passed to set(_:) on load.
    /// Default is unchanged - resizeFrom(savedSize:) converts it afterward.
    @objc func canvasValue(fromStored storedVector: CIVector) -> CIVector {
        return storedVector
    }
}

extension PGLNumericSliderUI {
    // implements parms in the parent PGLAttributeWeightsVector of the PGLConvolutionFilter
    // one UI object for each weight value in the weightsVector

    @objc override func storeParmValue(moContext: NSManagedObjectContext)  {
        var cd: CDAttributeVector
        if let existingParmValue = storedParmValue as? CDAttributeVector {
            cd = existingParmValue
        } else {
            // storedParmValue is nil or holds an unexpected entity type (cloud sync/model drift)
            if storedParmValue != nil {
                Logger(subsystem: LogSubsystem, category: LogNavigation).error("storeParmValue replacing stored value of unexpected type with CDAttributeVector")
            }
            cd =  ((NSEntityDescription.insertNewObject(forEntityName: "CDAttributeVector", into: moContext)) as! CDAttributeVector)
            storedParmValue = cd
            setCDParmValueRelation()
        }
        guard let myValue = getWeightValue()
            else { return }

        // x,y are the weights row, column
        // endX is the weights value

        cd.vectorX = row as NSNumber
        cd.vectorY = column as NSNumber

            // endpoint used in the vary scenerio?
        cd.vectorEndX = (myValue) as NSNumber

    }

    @objc override func setStoredValueToAttribute(_ value: CDParmValue)   {
        // assumes that parent attribute with convolutionWeights CIVector exists

        super.setStoredValueToAttribute(value)
        guard let storedValue = value as? CDAttributeVector
            else { return }

        if let theVaryDelta = attributeValueDelta
            { storedValue.attributeValueDelta = ((theVaryDelta) as NSNumber) }
        else { storedValue.attributeValueDelta = nil}
        let row = Int(truncating: storedValue.vectorX ?? 0 )

        let column = Int(truncating: storedValue.vectorY ?? 0 )


        guard let weightValue = storedValue.vectorEndX
            else { return }
//        NSLog("\( String(describing: self) + "-" + #function) weightValue \(weightValue)")
        convolutionWeights.setWeight(newValue: Double(truncating: weightValue) , row: row, column: column)


        // did not call setVectorEndPoint.. not clear on this

    }
}

extension PGLAttributeVectorNumericUI {
    @objc override func storeParmValue(moContext: NSManagedObjectContext)  {
        self.parentVectorAttribute?.storeParmValue(moContext: moContext)
    }

    @objc override func setStoredValueToAttribute(_ value: CDParmValue)   {
        // not expected to invoke this ... the UI instance would only be
        // built from the User Interface level
        self.parentVectorAttribute?.setStoredValueToAttribute(value)
        // need to copy from parent to this UI


    }
}

extension PGLAttributeVectorNumeric {
    @objc override func storeParmValue(moContext: NSManagedObjectContext)  {
        var cd: CDAttributeVector
        if let existingParmValue = storedParmValue as? CDAttributeVector {
            cd = existingParmValue
        } else {
            // storedParmValue is nil or holds an unexpected entity type (cloud sync/model drift)
            if storedParmValue != nil {
                Logger(subsystem: LogSubsystem, category: LogNavigation).error("storeParmValue replacing stored value of unexpected type with CDAttributeVector")
            }
            cd =  ((NSEntityDescription.insertNewObject(forEntityName: "CDAttributeVector", into: moContext)) as! CDAttributeVector)
            storedParmValue = cd
            setCDParmValueRelation()
        }


        guard let myVector = getVectorValue()
            else { return }

        cd.vectorX = (myVector.x) as NSNumber
        cd.vectorY = (myVector.y) as NSNumber

        cd.vectorEndX = (myVector.z) as NSNumber
        cd.vectorEndY = (myVector.w) as NSNumber
//        NSLog("PGLAttributeVectorNumeric storeParmValue \(cd)")

    }

    @objc override func setStoredValueToAttribute(_ value: CDParmValue)   {
        // not expected to invoke this ... the UI instance would only be
        // built from the User Interface level
        super.setStoredValueToAttribute(value)
        guard let storedValue = value as? CDAttributeVector
            else { return }

        if let theVaryDelta = attributeValueDelta
            { storedValue.attributeValueDelta = ((theVaryDelta) as NSNumber) }
        else { storedValue.attributeValueDelta = nil}

         let vectorX = CGFloat(truncating: (storedValue.vectorX ?? 0.0))
         let vectorY = CGFloat(truncating: (storedValue.vectorY ?? 0.0))
         let vectorEndX = CGFloat(truncating: (storedValue.vectorEndX ?? 0.0))
         let vectorEndY = CGFloat(truncating: (storedValue.vectorEndY ?? 0.0))

        let colorVector = CIVector(x: vectorX,
                                   y: vectorY,
                                   z: vectorEndX,
                                   w: vectorEndY)
//        NSLog("PGLAttributeVectorNumeric setStoredValueToAttribute \(colorVector)")
        set(colorVector)

    }
}


extension PGLRotateAffineUI {
    @objc override func storeParmValue(moContext: NSManagedObjectContext)  {

        affineParent?.childUIAttributeName = attributeName ?? "empty"
        affineParent?.storeParmValue(moContext: moContext)
        // the parent will store the complete affine matrix
        // the UI parm gets the store message and invokes the
        // not visible parent attribute store
    }

    @objc override func setStoredValueToAttribute(_ value: CDParmValue)   {
        affineParent?.setStoredValueToAttribute(value)

    }

}

extension PGLScaleAffineUI {
    @objc override func storeParmValue(moContext: NSManagedObjectContext)  {
//        var cd: CDAttributeScaleAffine
//        if storedParmValue == nil {
//            cd =  ((NSEntityDescription.insertNewObject(forEntityName: "CDAttributeScaleAffine", into: moContext)) as! CDAttributeScaleAffine)
//            storedParmValue = cd
//            setCDParmValueRelation()
//
//        } else {
//            cd = storedParmValue as! CDAttributeScaleAffine
//        }
//
//        guard let myRotation = getValue() as? PGLFilterAttributeAffine
//        else { return }
//
//        cd.scaleX = Float(myRotation.scale.x)
//        cd.scaleY = Float(myRotation.scale.y)
//            // affines do not have a scale accesssor..
//            // this should never work right.. it is intialized as zero
//            // and will stay zero in the current implementation

    }

    @objc override func setStoredValueToAttribute(_ value: CDParmValue)   {
//        super.setStoredValueToAttribute(value)
//        guard let storedValue = value as? CDAttributeScaleAffine
//            else { return }
//        let scaleVector = CIVector(x: CGFloat(storedValue.scaleX), y: CGFloat(storedValue.scaleY))
//
//        affineParent?.scale = scaleVector

    }
}

extension PGLTimerRateAttributeUI {
    @objc override func storeParmValue(moContext: NSManagedObjectContext)  {
        var cd: CDAttributeTime
        if let existingParmValue = storedParmValue as? CDAttributeTime {
            cd = existingParmValue
        } else {
            // storedParmValue is nil or holds an unexpected entity type (cloud sync/model drift)
            if storedParmValue != nil {
                Logger(subsystem: LogSubsystem, category: LogNavigation).error("storeParmValue replacing stored value of unexpected type with CDAttributeTime")
            }
            cd =  ((NSEntityDescription.insertNewObject(forEntityName: "CDAttributeTime", into: moContext)) as! CDAttributeTime)
            storedParmValue = cd
            setCDParmValueRelation()
        }

        
        cd.floatValue = getTimerDt()

    }

    @objc override func setStoredValueToAttribute(_ value: CDParmValue)   {
        super.setStoredValueToAttribute(value)
        guard let storedValue = value as? CDAttributeTime
            else { return }

        set(storedValue.floatValue)

    }
    
}

extension PGLTranslateAffineUI {
    @objc override func storeParmValue(moContext: NSManagedObjectContext)  {
//        var cd: CDAttributeVector
//        if storedParmValue == nil {
//            cd =  ((NSEntityDescription.insertNewObject(forEntityName: "CDAttributeVector", into: moContext)) as! CDAttributeVector)
//            storedParmValue = cd
//            setCDParmValueRelation()
//
//        } else {
//            cd = storedParmValue as! CDAttributeVector
//        }
//
//        guard let myTranslate = getValue() as? CIVector
//        else { return }
//
//        cd.vectorX = myTranslate.x as NSNumber
//        cd.vectorY = myTranslate.y as NSNumber

    }

    @objc override func setStoredValueToAttribute(_ value: CDParmValue)   {
        super.setStoredValueToAttribute(value)
//        guard let storedValue = value as? CDAttributeVector
//            else { return }
//
//        guard let vectorX = (storedValue.vectorX)
//            else { return }
//        guard let vectorY = storedValue.vectorY
//            else { return }
//        let storedVector = CIVector(x: CGFloat(truncating: vectorX), y: CGFloat(truncating: vectorY))
//
//        affineParent?.translate = storedVector

    }

}

extension PGLFilterAttributeVector3 {
    @objc override func storeParmValue(moContext: NSManagedObjectContext)  {
        var cd: CDAttributeVector3
        if let existingParmValue = storedParmValue as? CDAttributeVector3 {
            cd = existingParmValue
        } else {
            // storedParmValue is nil or holds an unexpected entity type (cloud sync/model drift)
            if storedParmValue != nil {
                Logger(subsystem: LogSubsystem, category: LogNavigation).error("storeParmValue replacing stored value of unexpected type with CDAttributeVector3")
            }
            cd =  ((NSEntityDescription.insertNewObject(forEntityName: "CDAttributeVector3", into: moContext)) as! CDAttributeVector3)
            storedParmValue = cd
            setCDParmValueRelation()
        }

        // getVectorValue() (canvasVector) is the always-populated canonical x/y/z - startPoint
        // is only set during the vary/animation flow and is nil for an ordinary set-and-save,
        // which previously meant only zValue (stored separately below) ever got persisted.
        // Persist in live RenderTargetSize-relative coordinates, matching globalSizeWidth/Height's
        // meaning - see the matching comment in PGLFilterAttributeVector.storeParmValue.
        let liveVector = getVectorValue()?.scaledFromCanvas(toRenderSize: RenderTargetSize)
        cd.vectorX = liveVector?.x as? NSNumber
        cd.vectorY = liveVector?.y as? NSNumber
        cd.vectorZ = Float(liveVector?.z ?? canvasScalar(zValue, renderSize: RenderTargetSize))
    }

    @objc override func setStoredValueToAttribute(_ value: CDParmValue)   {
        super.setStoredValueToAttribute(value)
        guard let storedValue = value as? CDAttributeVector3
            else { return }

        // z alone must still be restored even for older saves missing x/y (see the
        // storeParmValue fix above) - don't bail out of the whole restore on a missing x/y.
        let newZValue = CGFloat(storedValue.vectorZ)
        if let vectorX = storedValue.vectorX, let vectorY = storedValue.vectorY {
            let storedVector = CIVector(x: CGFloat(truncating: vectorX), y: CGFloat(truncating: vectorY))
            // route through set3ValueVector so canvasVector (used by resizeFrom) is populated too
            set3ValueVector(storedVector, newZValue: newZValue)
        } else {
            set3ValueVector(newZValue)
        }
        startPoint = getVectorValue()

    }

}


