//
//  PGLCoreDataStack.swift
//  WillsFilterTool
//
//  Created by Will on 8/29/21.
//  Copyright © 2021 Will Loew-Blosser. All rights reserved.
//  based on Apple Sample app "Synchronizing a Local Store to the Cloud"
//
/*
See LICENSE folder for this sample’s licensing information.

Abstract:
A class to set up the Core Data stack, observe Core Data notifications, process persistent history, and deduplicate tags.
*/

import Foundation
@preconcurrency import CoreData
import CloudKit
import os
import UIKit

// MARK: - Core Data Stack

/**
 Core Data stack setup including history processing.
 */
class CoreDataWrapper: @unchecked Sendable  {

    enum DataMigrationError: Error {
        case orphanFilterError
        case orphanStackError
        case orphanParmImageError
    }


    /// Set once the "iCloud storage full" notice has been shown, so the
    /// repeating export retries show it only once per app session.
    /// Only read and written on the main actor.
    private var hasShownQuotaNotice = false

    lazy var persistentContainer: NSPersistentContainer = {

        // Create a container that can load CloudKit-backed stores
        let container = NSPersistentCloudKitContainer(name: appStackName)

        // Enable history tracking and remote notifications
        guard let description = container.persistentStoreDescriptions.first else {
            fatalError("###\(#function): Failed to retrieve a persistent store description.")
        }
        description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
//        description.setOption(true as NSNumber, forKey: NSPersistentStoreRemoteChangeNotificationPostOptionKey)

        description.cloudKitContainerOptions =
                NSPersistentCloudKitContainerOptions(
                    containerIdentifier: iCloudDataContainerName)
        container.persistentStoreDescriptions = [description]
        container.loadPersistentStores(completionHandler: { (_, error) in
            guard let error = error as NSError? else { return }
//            fatalError("###\(#function): Failed to load persistent stores:\(error)")
            DispatchQueue.main.async {

                let myAppDelegate =  UIApplication.shared.delegate as! AppDelegate
                myAppDelegate.displayDataError(error: error)
            }
        })
        container.viewContext.retainsRegisteredObjects = false
        container.viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
        container.viewContext.transactionAuthor = appTransactionAuthorName
        container.viewContext.undoManager = nil // We don't need undo so set it to nil.
        container.viewContext.shouldDeleteInaccessibleFaults = true

        // Pin the viewContext to the current generation token and set it to keep itself up to date with local changes.
        container.viewContext.automaticallyMergesChangesFromParent = true
        do {
            try container.viewContext.setQueryGenerationFrom(.current)
        } catch {
            // not fatal - continue unpinned. This fails when the store did not load;
            // the loadPersistentStores completion above has already alerted the user
            Logger(subsystem: LogSubsystem, category: LogNavigation).fault("###\(#function): Failed to pin viewContext to the current generation:\(error)")
        }

        // Observe Core Data remote change notifications.
        NotificationCenter.default.addObserver(
            self, selector: #selector(type(of: self).storeRemoteChange(_:)),
            name: .NSPersistentStoreRemoteChange, object: container.persistentStoreCoordinator)
        Logger(subsystem: LogSubsystem, category: LogNavigation).info("CoreDataWrapper  notificationBlock storeRemoteChange")

        // Observe CloudKit mirroring events so a failed import/export - and the
        // record ID that is blocking the sync queue - are written to the log.
        // The logged recordName can be pasted into the CloudKit Console to find
        // and delete the offending record. See cloudKitEventChanged(_:).
        NotificationCenter.default.addObserver(
            self, selector: #selector(type(of: self).cloudKitEventChanged(_:)),
            name: NSPersistentCloudKitContainer.eventChangedNotification, object: container)

        return container
    }()

    /**
     Track the last history token processed for a store, and write its value to file.

     The historyQueue reads the token when executing operations, and updates it after processing is complete.
     */
    private var lastHistoryToken: NSPersistentHistoryToken? = nil {
        didSet {
            guard let token = lastHistoryToken,
                let data = try? NSKeyedArchiver.archivedData( withRootObject: token, requiringSecureCoding: true) else { return }

            do {
                try data.write(to: tokenFile)
            } catch {
                print("###\(#function): Failed to write token data. Error = \(error)")
            }
        }
    }

    /**
     The file URL for persisting the persistent history token.
    */
    private lazy var tokenFile: URL = {
        let url = NSPersistentContainer.defaultDirectoryURL().appendingPathComponent(appStackName, isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            do {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: nil)
            } catch {
                print("###\(#function): Failed to create persistent container URL. Error = \(error)")
            }
        }
        return url.appendingPathComponent("token.data", isDirectory: false)
    }()

    // MARK: dbVersion file text
     var dbVersionTxt: String? = nil {
        didSet {

            guard let version = dbVersionTxt,
                  let data = try? NSKeyedArchiver.archivedData(withRootObject: version, requiringSecureCoding: true) else {return }
            do {
                try data.write(to: dbVersionFile)
            } catch {
                Logger(subsystem: LogSubsystem, category: LogMigration).error("Failed to write dbVersion to text file")
            }
        }
    }
    private lazy var dbVersionFile: URL = {
        let url = NSPersistentContainer.defaultDirectoryURL().appendingPathComponent(appStackName, isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            do {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: nil)
            } catch {
                Logger(subsystem: LogSubsystem, category: LogMigration).error("Failed to create persistent container for dbVersionFile URL")
            }
        }
        return url.appendingPathComponent("dbVersion.txt", isDirectory: false)
    }()

//    func lastDbVersionMigration() -> String {
//        var answer = "0.0"
//
//        if let tokenData = try? Data(contentsOf: dbVersionFile) {
//            do {
//                answer = try NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(tokenData) as! String
//            } catch {
//                Logger(subsystem: LogSubsystem, category: LogMigration).error("Failed to unarchive dbVersionFile.")
//            }
//        }
//        return answer
//    }

    /**
     An operation queue for handling history processing tasks: watching changes, deduplicating tags, and triggering UI updates if needed.
     */
    private lazy var historyQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    /**
     The URL of the thumbnail folder.
     */
    static let attachmentFolder: URL = {
        var url = NSPersistentContainer.defaultDirectoryURL().appendingPathComponent(appStackName, isDirectory: true)
        url = url.appendingPathComponent("attachments", isDirectory: true)

        // Create it if it doesn’t exist.
        if !FileManager.default.fileExists(atPath: url.path) {
            do {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: nil)

            } catch {
                print("###\(#function): Failed to create thumbnail folder URL: \(error)")
            }
        }
        return url
    }()

    init() {
        // Load the last token from the token file.
//        let dbTokenFileURL = tokenFile
        if FileManager.default.fileExists(atPath: tokenFile.absoluteString ) {
            if let tokenData = try? Data(contentsOf: tokenFile) {
                do {
                    lastHistoryToken = try NSKeyedUnarchiver.unarchivedObject(ofClass: NSPersistentHistoryToken.self, from: tokenData)
                } catch {
                    print("###\(#function): Failed to unarchive NSPersistentHistoryToken. Error = \(error)")
                }
            }
        }
    }

}
// MARK: - Notifications

extension CoreDataWrapper {
    /**
     Handle remote store change notifications (.NSPersistentStoreRemoteChange).
     */
    @objc
    func storeRemoteChange(_ notification: Notification) {
        print("###\(#function): Merging changes from the other persistent store coordinator.")

        // Process persistent history to merge changes from other coordinators.
        historyQueue.addOperation {
            self.processPersistentHistory()
        }
    }

    /**
     Handle NSPersistentCloudKitContainer mirroring events (setup / import / export).

     A failed import or export is almost always a `CKError.partialFailure` whose
     per-record errors are keyed by `CKRecord.ID` under `CKPartialErrorsByItemIDKey`.
     A single bad record (a dangling reference, an oversized field, or a field not
     present in the deployed Production schema) makes the whole batch fail and retry
     forever, blocking all further sync imports. Logging the `recordName` gives a
     value that can be searched in the CloudKit Console to find and delete the
     record that is holding up the queue.
     */
    @objc
    func cloudKitEventChanged(_ notification: Notification) {
        guard let event = notification.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                as? NSPersistentCloudKitContainer.Event else { return }

        // Only report events that have finished and carry an error.
        guard event.endDate != nil, let error = event.error as NSError? else { return }

        let phase: String
        if event.type == .import {
            phase = "import"
        } else if event.type == .export {
            phase = "export"
        } else {
            phase = "setup"
        }

        let syncLog = Logger(subsystem: LogSubsystem, category: "CloudKitSync")
        syncLog.error("CloudKit \(phase, privacy: .public) event failed: \(error.localizedDescription, privacy: .public)")

        if let partialErrors = error.userInfo[CKPartialErrorsByItemIDKey] as? [CKRecord.ID: NSError] {
            for (recordID, itemError) in partialErrors {
                syncLog.error("CloudKit blocking recordName=\(recordID.recordName, privacy: .public) zone=\(recordID.zoneID.zoneName, privacy: .public) reason=\(itemError.localizedDescription, privacy: .public)")
            }
        }

        if Self.isQuotaExceeded(error) {
            Task { @MainActor in
                self.showQuotaExceededNotice()
            }
        }
    }

    /**
     True when CloudKit refused the sync because the user's iCloud storage is full.
     The private database counts against the user's own iCloud quota, so only the
     user can fix it. The quota error may be the event error itself, a per-record
     error inside a `partialFailure`, or wrapped as the underlying error.
     */
    static func isQuotaExceeded(_ error: NSError) -> Bool {
        if error.domain == CKError.errorDomain {
            if error.code == CKError.Code.quotaExceeded.rawValue { return true }
            if let partialErrors = error.userInfo[CKPartialErrorsByItemIDKey] as? [AnyHashable: NSError],
               partialErrors.values.contains(where: { isQuotaExceeded($0) }) {
                return true
            }
        }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
            return isQuotaExceeded(underlying)
        }
        return false
    }

    /// Tell the user once per session that stacks are kept on this device but
    /// will not sync until iCloud storage is freed. The export keeps retrying,
    /// so sync resumes on its own once space is available.
    @MainActor
    func showQuotaExceededNotice() {
        guard !hasShownQuotaNotice,
              let myAppDelegate = UIApplication.shared.delegate as? AppDelegate,
              myAppDelegate.frontViewController() != nil
            // no window yet - a later retry will show the notice
        else { return }
        hasShownQuotaNotice = true

        let alert = UIAlertController(
            title: NSLocalizedString("iCloud Storage Full", comment: "Alert title when CloudKit sync fails because the user's iCloud storage is full"),
            message: NSLocalizedString("Your stacks are saved on this device but can't sync to your other devices. Free up iCloud storage in Settings and syncing will resume automatically.", comment: "Alert message when CloudKit sync fails because the user's iCloud storage is full"),
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Default action"), style: .default))
        myAppDelegate.displayUser(alert: alert)
    }
}

/**
 Custom notifications in this sample.
 */
extension Notification.Name {
    static let didFindRelevantTransactions = Notification.Name("didFindRelevantTransactions")
}



extension CoreDataWrapper {

    // MARK: count table rows
        func countParmsTable() -> Int {

            let fetchRequest:NSFetchRequest<CDParmImage> = CDParmImage.fetchRequest()
            fetchRequest.predicate = NSPredicate(value: true)
            let number = try? persistentContainer.viewContext.count(for: fetchRequest)
            return number ?? 0
        }

        func countFilterTable() -> Int {

            let fetchRequest:NSFetchRequest<CDStoredFilter> = CDStoredFilter.fetchRequest()
            fetchRequest.predicate = NSPredicate(value: true)
            let number = try? persistentContainer.viewContext.count(for: fetchRequest)
            return number ?? 0
        }

        func countStackTable() -> Int {

            let fetchRequest:NSFetchRequest<CDFilterStack> = CDFilterStack.fetchRequest()
            fetchRequest.predicate = NSPredicate(value: true)
            let number = try? persistentContainer.viewContext.count(for: fetchRequest)
            return number ?? 0
        }

        func countImageListTable() -> Int {

            let fetchRequest:NSFetchRequest<CDImageList> = CDImageList.fetchRequest()
            fetchRequest.predicate = NSPredicate(value: true)
            let number = try? persistentContainer.viewContext.count(for: fetchRequest)
            return number ?? 0
        }

    // MARK: clean up delete

//        func build14DeleteOrphanStacks() -> Bool {
//                Logger(subsystem: LogSubsystem, category: LogCategory).notice( "build14DeleteOrphanStacks")
//            let imageListProcessed =  deleteOrphanImageList()
//                Logger(subsystem: LogSubsystem, category: LogCategory).notice( "completed deleteOrphanImageList")
//            let parmsProcessed =  deleteOrphanParms()
//                Logger(subsystem: LogSubsystem, category: LogCategory).notice( "completed deleteOrphanParms")
//            let filtersProcessed =  deleteOrphanFilters()
//                Logger(subsystem: LogSubsystem, category: LogCategory).notice( "completed deleteOrphanFilters")
//            let stacksProcessed =  deleteOrphanStacks()
//                Logger(subsystem: LogSubsystem, category: LogCategory).notice( "completed deleteOrphanStacks")
////                resaveStackThumbnails()
//            return ( stacksProcessed && filtersProcessed && parmsProcessed && imageListProcessed)
//
//
//        }

//    func resaveStackThumbnails() {
//        // before build 14, version 12, the thumbnails were full size
//        // resave as real thumbnails
//        let backgroundContext = persistentContainer.backgroundContext()
//            backgroundContext.performAndWait {
//            let fetchRequest:NSFetchRequest<CDFilterStack> = CDFilterStack.fetchRequest()
//            fetchRequest.predicate = NSPredicate(value: true)
//                var sortArray = [NSSortDescriptor]()
//                sortArray.append(NSSortDescriptor(key: "title", ascending: true))
//            fetchRequest.sortDescriptors = sortArray
//                // all rows in the filterStack table
//            let stackController = NSFetchedResultsController(fetchRequest: fetchRequest,
//                                                             managedObjectContext: backgroundContext,
//                                                             sectionNameKeyPath: nil, cacheName: nil)
//            do {
//                try stackController.performFetch()
//            } catch {
//                Logger(subsystem: LogSubsystem, category: LogCategory).error( "resaveStackThumbnails: Failed to performFetch")
//            }
//            for aStack in stackController.fetchedObjects! {
//                let pglStack = PGLFilterStack.init()
//                pglStack.on(cdStack: aStack)
//                // now everything is connected
//
//                _ = pglStack.writeCDStack(moContext: backgroundContext)
//                // filter images are moved to a cache before the save
//                backgroundContext.perform {
//                    try? backgroundContext.save()
//                    }
//                }
//        }  // end performAndWait
//
//
//    }

        func batchDelete(deleteIds: [NSManagedObjectID], aContext: NSManagedObjectContext) {
            if deleteIds.isEmpty { return  }

            let batchDelete = NSBatchDeleteRequest(objectIDs: deleteIds)
            batchDelete.resultType = .resultTypeObjectIDs
            do {
                let batchDeleteResult = try aContext.execute(batchDelete) as? NSBatchDeleteResult
                // NSBatchDeleteRequest deletes rows directly in the store, bypassing every
                // NSManagedObjectContext. Without this merge, aContext (and the viewContext,
                // which does not learn about batch deletes via automaticallyMergesChangesFromParent)
                // keep stale registered objects and any FRC bound to them can show deleted rows
                // again on the next fetch.
                if let deletedObjectIDs = batchDeleteResult?.result as? [NSManagedObjectID] {
                    NSManagedObjectContext.mergeChanges(fromRemoteContextSave: [NSDeletedObjectsKey: deletedObjectIDs], into: [aContext, persistentContainer.viewContext])
                }
            } catch {
                print("###\(#function): Failed to batch delete existing records: \(error)")
            }
    }


    fileprivate func deleteOrphanStacks() -> Bool {
        // all child stacks
        // Does not seem to find orphan child stacks in development..
        // Not needed?
//        let startingCount =  countStackTable()

        let backgroundContext = persistentContainer.backgroundContext()
        backgroundContext.performAndWait {

            let stackRequest: NSFetchRequest<CDFilterStack> = CDFilterStack.fetchRequest()
            stackRequest.sortDescriptors = [NSSortDescriptor(key:"title", ascending: true)]
            stackRequest.predicate = NSPredicate(format:"outputToParm != null")
            let stackController = NSFetchedResultsController(fetchRequest: stackRequest,
                                                             managedObjectContext: backgroundContext,
                                                             sectionNameKeyPath: nil, cacheName: nil)
            do {
                try stackController.performFetch()
            } catch {

                Logger(subsystem: LogSubsystem, category: LogCategory).error( "deleteOrphanStacks: Failed to performFetch")
            }

            var orphanStacks = [CDFilterStack]()
            for aChildStack in stackController.fetchedObjects! {
                if let imageParm = aChildStack.outputToParm {
                    guard let parmFilter = imageParm.filter
                    else {
                        // no filter related.. this stack is an orphan
                        orphanStacks.append(aChildStack)
                        continue  // to next childStack in the loop
                    }
                    let theParentStack = parmFilter.stack
                    if theParentStack == nil {
                        orphanStacks.append(aChildStack)
                    }
                } else {
                    // no image parm this stack is an orphan
                    orphanStacks.append(aChildStack)
                }

            }

            var orphanStackIDs = [NSManagedObjectID]()

            for aFilterObject in orphanStacks {
                orphanStackIDs.append(aFilterObject.objectID)
            }

            Logger(subsystem: LogSubsystem, category: LogMigration).debug("deleteOrphanStacks count = \(orphanStackIDs.count)")
            batchDelete(deleteIds: orphanStackIDs, aContext: backgroundContext)
        }
//        let endingCount =  countStackTable()
        return true  // no errors
    }

    fileprivate func deleteOrphanFilters() -> Bool {
        //  builds before build 14 did not have the delete rule to remove child stacks
        // at startup appDelegate checks db version, build
        // if they do not match. ie. not migrated migrated run this func
        // rows to delete...
        // remember that the delete cascade rule is now used for the relationships
        // it was a nullify rule in the previous db versions

        //  filters that are orphaned from a filter stack
        let backgroundContext = persistentContainer.backgroundContext()

        let startingCount = countFilterTable()
        Logger(subsystem: LogSubsystem, category: LogMigration).debug("starting Filter Count = \(startingCount)")
        Logger(subsystem: LogSubsystem, category: LogMigration).debug( "starting deleteOrphanFilters")
        backgroundContext.performAndWait {
            let filterRequest: NSFetchRequest<CDStoredFilter> = CDStoredFilter.fetchRequest()
            filterRequest.sortDescriptors = [NSSortDescriptor(key:"ciFilterName", ascending: true)]
            filterRequest.predicate = NSPredicate(format:"stack = null")
            Logger(subsystem: LogSubsystem, category: LogCategory).notice( "line 392 deleteOrphanFilters")
            let filterController = NSFetchedResultsController(fetchRequest: filterRequest,
                                                              managedObjectContext: backgroundContext,
                                                              sectionNameKeyPath: nil, cacheName: nil)
            Logger(subsystem: LogSubsystem, category: LogCategory).notice( "line 394 deleteOrphanFilters")
            do {
                try filterController.performFetch()
                Logger(subsystem: LogSubsystem, category: LogCategory).notice( "line 399 deleteOrphanFilters")
            } catch {
                Logger(subsystem: LogSubsystem, category: LogCategory).error( "deleteOrphanFilters: Failed to performFetch")
            }
            // delete the orphan filters
            var filterDeleteIDs = [NSManagedObjectID]()

            for aFilterObject in filterController.fetchedObjects! {
                filterDeleteIDs.append(aFilterObject.objectID)
            }
            Logger(subsystem: LogSubsystem, category: LogCategory).notice( "line 409 deleteOrphanFilters")
            let endingCount = countFilterTable()

            Logger(subsystem: LogSubsystem, category: LogCategory).notice( "line 411 deleteOrphanFilters")
            batchDelete(deleteIds: filterDeleteIDs, aContext: backgroundContext)
            Logger(subsystem: LogSubsystem, category: LogCategory).notice( "line 414 deleteOrphanFilters")
            Logger(subsystem: LogSubsystem, category: LogCategory).notice( "deleteOrphanFilters starting count = \(startingCount, privacy: .public) ending = \(endingCount, privacy: .public)")

        }


        return true  // no errors
    }

    fileprivate func deleteOrphanParms() -> Bool {
        //  remaining ParmImages that are orphaned from a filter
        let startingParmCount = countParmsTable()
        let backgroundContext = persistentContainer.backgroundContext()
        backgroundContext.performAndWait {
            let parmRequest: NSFetchRequest<CDParmImage> = CDParmImage.fetchRequest()
            parmRequest.sortDescriptors = [NSSortDescriptor(key:"parmName", ascending: true)]
            parmRequest.predicate = NSPredicate(format:"filter = null")
            let parmController = NSFetchedResultsController(fetchRequest: parmRequest,
                                                            managedObjectContext: backgroundContext,
                                                            sectionNameKeyPath: nil, cacheName: nil)
            do {
                try parmController.performFetch()
            } catch {
                Logger(subsystem: LogSubsystem, category: LogCategory).error( "deleteOrphanParms: Failed to performFetch")
            }
            // delete the orphan filters
            if let parmDeleteIds = parmController.fetchedObjects?.map( {$0.objectID} )
            { Logger(subsystem: LogSubsystem, category: LogMigration).debug("deleteOrphanParms count = \(parmDeleteIds.count)")
                batchDelete(deleteIds: parmDeleteIds, aContext: backgroundContext)
            }
        }
        let endingParmCount = countParmsTable()
        Logger(subsystem: LogSubsystem, category: LogMigration).debug("startingParmCount = \(startingParmCount) ending = \(endingParmCount)")
        return true  // no errors
    }

    fileprivate func deleteOrphanImageList() -> Bool {
        //  remaining ParmImages that are orphaned from a filter
        let startingParmCount = countImageListTable()
        let backgroundContext = persistentContainer.backgroundContext()
        backgroundContext.performAndWait {
            let parmRequest: NSFetchRequest<CDImageList> = CDImageList.fetchRequest()
            parmRequest.sortDescriptors = [NSSortDescriptor(key:"attributeName", ascending: true)]
            parmRequest.predicate = NSPredicate(format:"parm = null")
            let listController = NSFetchedResultsController(fetchRequest: parmRequest,
                                                            managedObjectContext: backgroundContext,
                                                            sectionNameKeyPath: nil, cacheName: nil)
            do {
                try listController.performFetch()
            } catch {
                Logger(subsystem: LogSubsystem, category: LogCategory).error( "deleteOrphanImageList: Failed to performFetch")
            }
            // delete the orphan filters
            if let listDeleteIds = listController.fetchedObjects?.map( {$0.objectID} )
            { Logger(subsystem: LogSubsystem, category: LogMigration).debug("deleteOrphanImageList count = \(listDeleteIds.count)")
                batchDelete(deleteIds: listDeleteIds, aContext: backgroundContext)
            }
        }
        let endingParmCount = countImageListTable()
        Logger(subsystem: LogSubsystem, category: LogMigration).debug("startingParmCount = \(startingParmCount) ending = \(endingParmCount)")
        return true  // no errors
    }


    // MARK: - Persistent history processing
    /**
     Process persistent history, posting any relevant transactions to the current view.
     */
    func processPersistentHistory() {
        let taskContext = persistentContainer.newBackgroundContext()
        taskContext.performAndWait {

            // Fetch history received from outside the app since the last token
            let historyFetchRequest = NSPersistentHistoryTransaction.fetchRequest!
            historyFetchRequest.predicate = NSPredicate(format: "author != %@", appTransactionAuthorName)
            let request = NSPersistentHistoryChangeRequest.fetchHistory(after: lastHistoryToken)
            request.fetchRequest = historyFetchRequest

            let result = (try? taskContext.execute(request)) as? NSPersistentHistoryResult
            guard let transactions = result?.result as? [NSPersistentHistoryTransaction],
                  !transactions.isEmpty
                else { return }

            // Post transactions relevant to the current view.
            // commented out 2024-08-23  no view is listening for didFindRelevantTransactions
//            DispatchQueue.main.async {
//                NotificationCenter.default.post(name: .didFindRelevantTransactions, object: self, userInfo: ["transactions": transactions])
//            }


            var newObjectIDs = [NSManagedObjectID]()


            for transaction in transactions where transaction.changes != nil {
                for change in transaction.changes!
//                    where change.changedObjectID.entity.name == tagEntityName && change.changeType == .insert
                {
                    newObjectIDs.append(change.changedObjectID)
                }
            }
            if !newObjectIDs.isEmpty {
                processStoreChange(objectIDs: newObjectIDs)
            }

            // Update the history token using the last transaction.
            lastHistoryToken = transactions.last!.token
        }
        taskContext.reset()
    }
}

// MARK: - Deduplicate tags

extension CoreDataWrapper {
    /**
     Deduplicate tags with the same name by processing the persistent history, one tag at a time, on the historyQueue.

     All peers should eventually reach the same result with no coordination or communication.
     */
    private func processStoreChange(objectIDs: [NSManagedObjectID]) {
        // Make any store changes on a background context
        let taskContext = persistentContainer.backgroundContext()

        // Use performAndWait because each step relies on the sequence. Since historyQueue runs in the background, waiting won’t block the main queue.
       _ = taskContext.performAndWait {
//            objectIDs.forEach { anID in
//                self.deduplicate(tagObjectID: anID, performingContext: taskContext)
//            }
            // Save the background context to trigger a notification and merge the result into the viewContext.
            taskContext.save(with: .deduplicate)
        }
        taskContext.reset()
    }

    /**
     Deduplicate a single tag.
     */
//    private func deduplicate(tagObjectID: NSManagedObjectID, performingContext: NSManagedObjectContext) {
//        guard let tag = performingContext.object(with: tagObjectID) as? PGLTag,
//            let tagName = tag.name else {
//            fatalError("###\(#function): Failed to retrieve a valid tag with ID: \(tagObjectID)")
//        }
//
//        // Fetch all tags with the same name, sorted by uuid
//        let fetchRequest: NSFetchRequest<PGLTag> = PGLTag.fetchRequest()
//        fetchRequest.sortDescriptors = [NSSortDescriptor(key: Schema.PGLTag.uuid.rawValue, ascending: true)]
//        fetchRequest.predicate = NSPredicate(format: "\(Schema.PGLTag.name.rawValue) == %@", tagName)
//
//        // Return if there are no duplicates.
//        guard var duplicatedTags = try? performingContext.fetch(fetchRequest), duplicatedTags.count > 1 else {
//            return
//        }
//        print("###\(#function): Deduplicating tag with name: \(tagName), count: \(duplicatedTags.count)")
//
//        // Pick the first tag as the winner.
//        let winner = duplicatedTags.first!
//        duplicatedTags.removeFirst()
//        remove(duplicatedTags: duplicatedTags, winner: winner, performingContext: performingContext)
//    }

    /**
     Remove duplicate tags from their respective posts, replacing them with the winner.
     */
//    private func remove(duplicatedTags: [PGLTag], winner: PGLTag, performingContext: NSManagedObjectContext) {
//        duplicatedTags.forEach { tag in
//            defer { performingContext.delete(tag) }
//            guard let posts = tag.posts else { return }
//
//            for case let post as Post in posts {
//                if let mutableTags: NSMutableSet = post.tags?.mutableCopy() as? NSMutableSet {
//                    if mutableTags.contains(tag) {
//                        mutableTags.remove(tag)
//                        mutableTags.add(winner)
//                    }
//                }
//            }
//        }
//    }
}
