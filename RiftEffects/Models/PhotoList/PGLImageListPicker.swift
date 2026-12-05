//
//  PGLImageListPicker.swift
//  RiftEffects
//
//  Created by Will on 1/15/24.
//  Copyright © 2024 Will Loew-Blosser. All rights reserved.
//

import UIKit
import PhotosUI
import os

    /// answers new PGLImageList containing picked items from thephotos library
    /// used by both PGLSplitViewController and PGLSelectParmController
@MainActor
class PGLImageListPicker:  PHPickerViewControllerDelegate {

    var pickingImageList: PGLImageList
    var controller: UIViewController
    var parmAttribute: PGLFilterAttributeImage?

    /// vars from PHPickerDemo
    /// WWDC21 session 10046: Improve access to Photos in your app.
    private var selection = [String: PHPickerResult]()
    private var selectedAssetIdentifiers = [String]()
    private var currentAssetIdentifier: String?

    init(targetList: PGLImageList?, controller: UIViewController) {

        self.pickingImageList =  targetList ?? PGLImageList()
        self.controller = controller
    }


    func set(targetAttribute: PGLFilterAttributeImage? ) -> PHPickerViewController? {

        // targetAttribute will be nil for the PGLSplitViewController case
        parmAttribute = targetAttribute
        var configuration = PHPickerConfiguration.init(photoLibrary: .shared())

        if (targetAttribute?.isTransitionFilter ??  false ) {
            configuration.selectionLimit = 0
        } else {
            configuration.selectionLimit = 1
        }
                // Set the selection behavior to respect the user’s selection order.

        // by default a configuration object displays all asset types: images, Live Photos, and videos.
        configuration.preferredAssetRepresentationMode = .automatic
        configuration.selection = .ordered

        configuration = loadExistingSelection(configuration: &configuration, sourceAttribute: targetAttribute)

        let myPickerView = PHPickerViewController(configuration: configuration)
        myPickerView.delegate = self
        NSLog(#function + " \(myPickerView.description) ")
        return myPickerView
    }

        /// put current selection identifiiers into the pickerConfiguration
    func loadExistingSelection( configuration: inout PHPickerConfiguration, sourceAttribute: PGLFilterAttributeImage?) -> PHPickerConfiguration  {
            if let mySelection = sourceAttribute?.inputCollection?.assetIDs {
                configuration.preselectedAssetIdentifiers = mySelection
            }
            return configuration
    }


    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        

        NSLog(#function + " \(picker.description) ")
            // startup pick case (controller is the split view): first-startup
            // help must wait until the picker is fully dismissed - presenting
            // it earlier blocks one of the two presentations
        let startupSplitController = controller as? PGLSplitViewController
        picker.dismiss(animated: true) { [weak startupSplitController] in
            startupSplitController?.startupImagePickFinished()
        }
        picker.delegate = nil
        
        loadImageListFromPicker(results: results, theController: controller)
        // calls myTargetParm.postListSizeChange( newList: pickingImageList) to postTransitionFilterAdd() or remove()
        if pickingImageList.isEmpty() { return }
        if let parmController = controller as? PGLSelectParmController {
            parmController.pickerCompletion(pickerController:picker, pickedImageList: pickingImageList)
            // controller drills down to a filter level notifyTransistionExists
            // and ALSO calls to postTransitionFilterAdd() or remove()
        }

    }

    func loadImageListFromPicker(results: [PHPickerResult], theController: UIViewController){
            //PHPickerResult has
            //var assetIdentifier: String? and var itemProvider: NSItemProvider

        // =========== new picker
        let existingSelection = self.selection
        var newSelection = [String: PHPickerResult]()
        for result in results {
            let identifier = result.assetIdentifier!
            newSelection[identifier] = existingSelection[identifier] ?? result
        }

        // Track the selection in case the user deselects it later.
        selection = newSelection // has full PHPickerResult in dict by assetIdentifier
        selectedAssetIdentifiers = results.map(\.assetIdentifier!)

        if selection.isEmpty {
            pickingImageList = PGLImageList()
            return
        }

        // =========== end new picker
            // keep the picker selection order
        let orderedResults = selectedAssetIdentifiers.compactMap { selection[$0] }
        let selectedImageList = PGLImageList(localPGLAssets: PGLAsset.runCacheLoad(PGLAsset.pickedAssets(from: orderedResults)))

        pickingImageList =  selectedImageList

        //

        if let myTargetParm = parmAttribute {
            // when setting inputs to the parm controller
            // not used for the PGLSplitViewController case
//            myTargetParm.postListSizeChange( newList: pickingImageList)

            //register undo here
            if let oldInputs = myTargetParm.inputCollection {
                if !oldInputs.isEmpty() {
                    if let parmController = controller as? PGLSelectParmController {
                        parmController.registerUndoImageChange(
                            imageAttribute: myTargetParm,
                            oldImageList: oldInputs)
                    }
                }
            }

            myTargetParm.inputCollection = pickingImageList
        } else {
            if let mySplitController = controller as? PGLSplitViewController {
                mySplitController.startupImageList = pickingImageList
                let notifier = Notification(name: PGLUpdateSplitView)
                NotificationCenter.default.post(notifier)
//                if #available(iOS 26.0, *) {
//                    controller.setNeedsUpdateProperties()
//                    Logger(subsystem: LogSubsystem, category: LogCategory).notice("\( String(describing: self) + "- calls setNeedsUpdateProperties") ")
//                }
                mySplitController.imageListPicker = nil // release

            }
        }

    }

//    func loadLocalVideoURL(thisAsset: PGLAsset, pickerResult: PHPickerResult ) {
////        let progress: Progress?
//
//         pickerResult.itemProvider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { [weak self] url, error in
//            do {
//                guard let url = url, error == nil else {
//                    throw error ?? NSError(domain: NSFileProviderErrorDomain, code: -1, userInfo: nil)
//                }
//               let localURL = FileManager.default.temporaryDirectory.appendingPathComponent(url.lastPathComponent)
//
//                if (FileManager.default.fileExists(atPath: localURL.absoluteString ))
//                    { try FileManager.default.removeItem(at: localURL)
//                    }
//                try FileManager.default.copyItem(at: url, to: localURL)
//
//                Task{ // was  await MainActor.run
//                    await self?.handleVideoCompletion(asset: thisAsset, object: localURL)
//                }
//            } catch let caughtError {
//                Task {  // was  MainActor.run
//                    await self?.handleVideoCompletion(asset: thisAsset, object: nil, error: caughtError)
//                }
//            }
//    }
//        if loadProgress.isFinished {
//            Task{ // was  await MainActor.run
//                await self?.handleVideoCompletion(asset: thisAsset, object: url)
//            }
//        }
//
//  }

//    func handleVideoCompletion(asset: PGLAsset, object: Any?, error: (any Error)? = nil) {
//        //based on sample app PHPickerDemo same  method
//
////        if let livePhoto = object as? PHLivePhoto {
////            displayLivePhoto(livePhoto)
////        } else if let image = object as? UIImage {
////            displayImage(image)
////        } else
//
////        if let url = object as? URL {
////            asset.requestVideo(videoURL: url)
////        } else if let error = error {
////            NSLog("Couldn't display \(asset.localIdentifier) with error: \(error)")
//
////            displayErrorImage()
////        } else {
////            displayUnknownImage()
//        }
//    }
//
}

extension PGLAsset {
        /// answers PGLAssets for the picker results in the same order.
        /// In limited Photos mode a pick outside the allowed selection fetches no PHAsset -
        /// it becomes a transient asset loaded from the item provider (its id is not kept).
        /// Videos start loading their player.
        /// Callers run PGLAsset.runCacheLoad when the images are needed.
    static func pickedAssets(from results: [PHPickerResult]) -> [PGLAsset] {
        let identifiers = results.compactMap(\.assetIdentifier)
        let fetchAssetResult = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)

        var fetchedById = [String: PHAsset]()
        for fetchAsset in fetchAssetResult.objects {
            fetchedById[fetchAsset.localIdentifier] = fetchAsset
        }

        var pickedAssets = [PGLAsset]()
        for pickedResult in results {
            let newAsset: PGLAsset
            if let pickedId = pickedResult.assetIdentifier, let phAsset = fetchedById[pickedId] {
                newAsset = PGLAsset(sourceAsset: phAsset)
            } else {
                newAsset = PGLAsset(pickerItemProvider: pickedResult.itemProvider)
            }
            if pickedResult.itemProvider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                newAsset.requestVideo()
            }
            pickedAssets.append(newAsset)
        }
        return pickedAssets
    }
}
