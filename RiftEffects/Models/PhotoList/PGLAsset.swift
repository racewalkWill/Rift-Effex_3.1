//
//  PGLImageSourcePath.swift
//  Glance
//
//  Created by Will on 2/20/20.
//  Copyright © 2020 Will Loew-Blosser. All rights reserved.
//

import Foundation
import UIKit
import Photos
import CoreImage
import os



struct PGLDevicePosition {
    var orientation: UIInterfaceOrientation = .unknown
    var device: AVCaptureDevice.Position = .unspecified
}

@MainActor
class PGLAsset: Hashable, Equatable, Identifiable {
    // a wrapper object around PHAsset
       // holds the sourceInfo so it can be displayed
       // does this cause any caching memory problems??
       // because the assetCollection is held??
       // other option is to capture localIdentifier & title only
    nonisolated(unsafe) var asset: PHAsset?
        // nil for a transient picker-only image - see init(pickerItemProvider:)

        /// image source when there is no PHAsset
    private var pickerItemProvider: NSItemProvider?

        /// true when the image came from the PHPicker but is outside the limited library selection.
        /// The image may be rendered but its id must not be stored or reused.
    var isTransient: Bool { asset == nil }

    // sourceInfo not needed.. PHAsset.fetchAssets(withLocalIdentifiers already set
    lazy var sourceInfo: PHAssetCollection? =
        { let fetchResult = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumId], options: nil)
            return fetchResult.firstObject
                // may be nil
        }()
           // remove this after albumId & album title are implemented

    var albumId: String  // must have an albumId
    var collectionTitle = String()
    var isSelected = false


    // video
    var assetVideo: PGLAssetVideoPlayer?

    let localIdentifier: String

    nonisolated var id: String { return localIdentifier }
        // return ObjectIdentifier(self) }

    var cache: PGLCachedImageMgr?
    private var imageRequestID: PHImageRequestID?
     var thumbnail: UIImage?
  private var ciImage: CIImage?
    var centerScaler: PGLCenterScaler?
//    var imageScaler: PGLImageScaler?
    var onImageReady: ((CIImage) -> Void)?

    let thumbnailSize: CGSize = CGSize(width: 100, height: 100)

    // MARK: Hash, Equatable
    nonisolated static func == (lhs: PGLAsset, rhs: PGLAsset) -> Bool {
       return lhs.localIdentifier == rhs.localIdentifier
    }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(localIdentifier)
    }

    static  func runCacheLoad(_ pglAssetItems: [PGLAsset]) -> [PGLAsset] {
            // start caching the assets ??
        let itemsToCache = pglAssetItems
            // The nonisolated(unsafe) annotation tells the compiler that items​To​Cache is safe to send across the concurrency boundary, which is true here since it's a freshly created local array that isn't accessed again after being captured by the Task.
        NSLog("\(#function) start caching \(itemsToCache.count) assets")
        let appStack = (UIApplication.shared.delegate as? AppDelegate)?.appStack
        Task {
            let cacheTargetSize = RenderTargetSize
            await appStack?.photoMgr.startCaching(for: itemsToCache, targetSize: cacheTargetSize)

            // DIAGNOSTIC 2026-09-18: the PHCachingImageManager holds a decoded image per
            // asset at cacheTargetSize (.highQualityFormat, .exact), which does not show
            // up as a heap instance in the memory graph. Log the running count and the
            // bytes it implies at 4 bytes per pixel, to compare against the app footprint.
            if LogDiagnostic, let photoMgr = appStack?.photoMgr {
                let cachedCount = await photoMgr.cachedImageCount
                let estimatedMB = (Double(cachedCount) * cacheTargetSize.width * cacheTargetSize.height * 4.0) / (1024.0 * 1024.0)
                Logger(subsystem: LogSubsystem, category: LogMemoryRelease).notice("DIAGNOSTIC photo cache: added \(itemsToCache.count, privacy: .public) now caching \(cachedCount, privacy: .public) assets at \(cacheTargetSize.width, privacy: .public) x \(cacheTargetSize.height, privacy: .public) ~ \(estimatedMB, privacy: .public) MB")
            }

            for item in itemsToCache {
                NSLog("\(#function) startImageRequestTask for localIdentifer \(item.localIdentifier)")
                item.startImageRequestTask()
            }
        }
        return pglAssetItems
    }



// MARK: init


    init(_ sourceAsset: PHAsset, collectionId: String?, collectionLocalTitle: String?) {
        if collectionId == nil
          {  albumId = "" }
        else { albumId = collectionId! }
        asset = sourceAsset
        localIdentifier = sourceAsset.localIdentifier

        guard let myAppDelegate =  UIApplication.shared.delegate as? AppDelegate
                        else { Logger(subsystem: LogSubsystem, category: LogCategory).fault ("PGLFilterTableController viewDidLoad fatalError AppDelegate not loaded")
                            return
                    }
        cache = myAppDelegate.appStack.photoMgr

    }

    convenience init(sourceAsset: PHAsset, sourceCollection: PHAssetCollection) {
        self.init(sourceAsset, collectionId: sourceCollection.localIdentifier, collectionLocalTitle: sourceCollection.localizedTitle)
        sourceInfo = sourceCollection
    }

    convenience init(sourceAsset: PHAsset) {
        self.init(sourceAsset, collectionId: nil, collectionLocalTitle: nil)
    }

    /// Limited library mode - the user picked a photo outside the allowed selection.
    /// PHAsset.fetchAssets does not answer it, so the image loads from the picker
    /// item provider. The localIdentifier is a new in-memory id, not the Photos id,
    /// so the photo cannot be stored or reused.
    init(pickerItemProvider: NSItemProvider) {
        asset = nil
        albumId = ""
        self.pickerItemProvider = pickerItemProvider
        localIdentifier = "picked-" + UUID().uuidString

        guard let myAppDelegate =  UIApplication.shared.delegate as? AppDelegate
                        else { Logger(subsystem: LogSubsystem, category: LogCategory).fault ("PGLAsset init fatalError AppDelegate not loaded")
                            return
                    }
        cache = myAppDelegate.appStack.photoMgr
    }

    @MainActor func releaseVars() {

        sourceInfo = nil
        assetVideo?.releaseVars()
        assetVideo = nil
            // the player is torn down - drop it so it and its AVQueuePlayer release

        }

    /// Drop the cached images. ciImage is a full RenderTargetSize CIImage and
    /// centerScaler holds a transform built from it, so an asset still referenced
    /// anywhere keeps that image alive.
    ///
    /// Deliberately not part of releaseVars(). That runs from the
    /// PGLFilterAttribute #inputCollection didSet, so it fires every time an image
    /// list is replaced - and #setImageCollectionInput reads imageAtTargetSize() of
    /// the new first asset right after, which can be an asset the replaced list also
    /// held (PGLUserAssetSelection #merge keeps the current selectedAssets). Nilling
    /// ciImage there would blank an image still in use. Everything releaseVars()
    /// clears is recoverable - sourceInfo is a lazy var that refetches - and ciImage
    /// is not, short of a new PHImageManager request.
    ///
    /// Call at a teardown boundary only: PGLFilterStack #releaseCachedImages, reached
    /// from PGLAppStack #releaseTopStack.
    @MainActor func releaseCachedImages() {
        // Cancel an in-flight request first: its completion assigns self.ciImage back
        // on the main actor, which would restore the image after this release.
        if let inFlightRequestID = imageRequestID {
            let imageCache = cache
            imageRequestID = nil
            Task { await imageCache?.cancelImageRequest(for: inFlightRequestID) }
        }
        onImageReady = nil
        centerScaler = nil
        ciImage = nil
        thumbnail = nil
    }


    func isNull() -> Bool {
        return  asset?.localIdentifier.hasPrefix("(null)/") ?? false
            // "(null)/L0/001" is error string
    }

    func assetIdAlbumId() -> (assetId: String, albumId: String) {
        return (assetId: localIdentifier, albumId: albumId)
    }



//    static let ImageLogger = OSLog(subsystem: "com.apple.Photos", category: "PGLAsset")
    // MARK: Image
    /// return the CIImage
    /// moved from the PGLImageList
    @MainActor
    func imageFrom() -> CIImage? {
        // • When self​.image is already cached (from a previous request), it's immediately converted via convert2​CIImage() and returned as a CIImage
//        • The Task to fetch from the cache only fires when image is nil (first call)
//        • On the first call it still returns nil, but once the async fetch completes and sets self​.image, subsequent calls will return the converted CIImage

//        os_signpost(.begin, log: PGLAsset.ImageLogger, name: "imageFrom")
//        defer {
//            os_signpost(.end, log: PGLAsset.ImageLogger, name: "imageFrom")
//        }
        if isVideo() {
            if assetVideo != nil {

                if let answerFrame = assetVideo?.imageFrom() {
                    return answerFrame
                } // else continue to read the PHImageManager still frame
            }
        }

        if let myCIImage = ciImage {
            return myCIImage
        }


        return nil
               // nil on first call; image will be available on subsequent calls
      } // end imageFrom()



        /// convert UIImage to CIImage and correct orientation to downMirrored
    @MainActor func convert2CIImage(aUIImage: UIImage) -> CIImage? {
            var pickedCIImage: CIImage?

            if let convertedImage = CoreImage.CIImage(image: aUIImage ) {

             let theOrientation = CGImagePropertyOrientation(aUIImage.imageOrientation)
             if PGLImageList.isDeviceASimulator() {
                     pickedCIImage = convertedImage.oriented(CGImagePropertyOrientation.downMirrored)
                 } else {
//                     NSLog("PGLAsset #convert2CIImage theOrientation = \(theOrientation)")
                     pickedCIImage = convertedImage.oriented(theOrientation) }
             }
            return pickedCIImage
        }

    func imageAtTargetSize() -> CIImage?
    {    guard self.imageFrom() != nil else
            { return  nil }

        if let myCI = self.ciImage {
            return self.centerScaler?.imageForTargetSize(image: myCI)
        } else {
            return nil
        }

    }

    func imageAtNativeSize() -> CIImage? {
        return self.ciImage
    }

    func startImageRequestTask()  {
        if isTransient {
            // picker-only image - load from the item provider, not the PHCachingImageManager
            guard let provider = pickerItemProvider, let cache = cache else { return }
            cache.loadImage(from: provider) { @Sendable returnUIImage in
                Task { @MainActor in
                    if let returnUIImage {
                        self.imageLoaded(returnUIImage)
                    }
                    self.postRedrawFilterNotification()
                }
            }
            return
        }
        Task {
            guard let cache = cache else { return }
//            NSLog(#function, #line)
            imageRequestID = await cache.requestImage(for: self, targetSize: RenderTargetSize) { @Sendable result in
                Task { @MainActor in
//                    NSLog("\(#function) process: \(ProcessInfo.processInfo.processName) time: \(Date()) result: \(String(describing: result))")
                    if let returnUIImage = result?.image {
                        self.imageLoaded(returnUIImage)
                    }
                    self.postRedrawFilterNotification()
                    }  // child TASK close
                }
            } // parent TASK close
    }

    /// set the thumbnail, ciImage and centerScaler from a loaded image
    private func imageLoaded(_ returnUIImage: UIImage) {
        NSLog("\(#function) image cached for \(localIdentifier)")
        thumbnail = returnUIImage.preparingThumbnail(of: thumbnailSize)
        ciImage = convert2CIImage(aUIImage: returnUIImage)

        if let ciImage = ciImage {
            centerScaler = setCenterScaler(to: ciImage)
            if let resizedImage = imageAtTargetSize() {
                onImageReady?(resizedImage) }
            else {
                onImageReady?(ciImage) }
        }
    }

    func postRedrawFilterNotification() {
        let notificationRedrawFilter = Notification(name: PGLRedrawFilterChange)
        NotificationCenter.default.post(name: notificationRedrawFilter.name, object: nil, userInfo: ["filterHasChanged" : true as AnyObject])
    }

    func imageNotAvailable() -> Bool {
        // ciImage is private just return status
        // a request may be issued (imageRequestID set) before the image arrives
       return ciImage == nil
    }

    func imageIsAvailable() -> Bool {
        return !imageNotAvailable()
    }

    /// true while a library request for the image is in flight
    func isAwaitingImage() -> Bool {
        return imageNotAvailable() && imageRequestID != nil
    }

    /// true if there is no image and no request for one - a released asset
    /// (see #releaseCachedImages) needs a new #startImageRequestTask.
    /// Transient picker images have no request ID so never answer true
    func needsImageRequest() -> Bool {
        return imageNotAvailable() && imageRequestID == nil && !isTransient
    }

    func resetCenterScaler() {
        if ciImage == nil { return }
        centerScaler = setCenterScaler(to: ciImage!)
        NSLog("\(#function) centerScaler: \(String(describing: centerScaler))")
        // now update ciImage with the scaler
        
    }

    func setCenterScaler(to ciImage: CIImage) -> PGLCenterScaler? {
        let newCenterScaler = PGLCenterScaler(centerCIImage: ciImage)
    // comment PGLImageScaler is just a struct that holds the transformed image

//        let centeredImage = centerScaler.displayTransform(image: ciImage)
//        let myScaler = PGLImageScaler(image: centeredImage, centerScaler: centerScaler)
        return newCenterScaler

        
    }
//    func setImageLoad(attribute: PGLFilterAttribute, completionHandler: { }()->Void )

    func uiImage() -> UIImage? {
        return thumbnail

    }

    /// Where this image is drawn in `renderSize` - the aspect-fit rect of PGLCenterScaler,
    /// or the whole render area for a video (PGLImageList #scaleToFrame) and in
    /// FullScreenAspectFillMode. Uses the loaded image, else the PHAsset pixel size, so it is
    /// known before the image loads. nil when no size is known yet.
    @MainActor
    func fittedRect(renderSize: CGSize) -> CGRect? {
        let renderRect = CGRect(origin: .zero, size: renderSize)
        if isVideo() || FullScreenAspectFillMode {
            return renderRect
        }
        var imageSize: CGSize
        if let loadedExtent = ciImage?.extent, !loadedExtent.isInfinite, !loadedExtent.isEmpty {
            imageSize = loadedExtent.size
        } else if let asset, asset.pixelWidth > 0, asset.pixelHeight > 0 {
            imageSize = CGSize(width: asset.pixelWidth, height: asset.pixelHeight)
        } else {
            return nil
        }
        guard renderSize.width > 0, renderSize.height > 0 else { return nil }
        let uniformScale = min(renderSize.width / imageSize.width, renderSize.height / imageSize.height)
        let fitWidth = imageSize.width * uniformScale
        let fitHeight = imageSize.height * uniformScale
        // the same rounded centering as PGLCenterScaler #setAspectFitTransform
        return CGRect(x: round((renderSize.width - fitWidth) * 0.5),
                      y: round((renderSize.height - fitHeight) * 0.5),
                      width: fitWidth, height: fitHeight)
    }



    //MARK: Video
    func isVideo() -> Bool {
        return asset?.mediaType == .video
    }


    @MainActor  func requestVideo() {
        assetVideo = PGLAssetVideoPlayer(parentAsset: self)
        assetVideo?.setUpVideoPlayAssets()

    }

    /// create the video player on the first request for this video's frames.
    /// Covers picked, loaded and cloned lists, and a player dropped by #releaseVars
    /// of another list sharing this asset
    @MainActor func requestVideoIfNeeded() {
        if isVideo() && assetVideo == nil {
            requestVideo()
        }
    }

}
