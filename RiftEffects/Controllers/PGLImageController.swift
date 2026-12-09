//
//  PGLImageController.swift
//  PictureGlance
//
//  Created by Will Loew-Blosser on 5/7/17.
//  Copyright © 2017 Will Loew-Blosser LBSoftwareArtist. All rights reserved.
//

import UIKit
import AVFoundation
//import GLKit
import MetalKit
import Photos
import os
import StoreKit
import ReplayKit
import Combine
import MusicKit
import MediaPlayer
import SwiftUI

enum PGLFilterPick: Int {
    case category = 0, filter

    static func numFilterPicks() -> Int
    { return 2 }

}

enum SliderColor: Int {
    case Alpha = 0
    case Blue = 1
    case Green = 2
    case Red = 3
}

//let UndoActionSelector = sel_registerName("undo:")
//let RedoActionSelector = sel_registerName("redo:")

let  PGLHideParmControlsOnFilterChange = NSNotification.Name(rawValue: "PGLHideParmControlsOnFilterChange")
//let  PGLOutputImageChange = NSNotification.Name(rawValue: "PGLOutputImageChange")
let  PGLUserAlertNotice = NSNotification.Name(rawValue: "PGLUserAlertNotice")
let  PGLUpdateLibraryMenu = NSNotification.Name(rawValue: "PGLUpdateLibraryMenu")
let  PGLHideImageViewReleaseStack = NSNotification.Name(rawValue: "PGLHideImageViewReleaseStack")
let PGLHideParmUIControls = NSNotification.Name(rawValue: "PGLHideParmUIControls")
let PGLStackStartSave =  NSNotification.Name(rawValue:  "PGLStackStartSave")
let PGLStackSavePerform = NSNotification.Name(rawValue:  "PGLStackSavePerform")

let ExportAlbumId = "ExportAlbumId"
let ExportAlbum = "ExportAlbum"

let ShowHelpPageAtStartupKey = "DisplayStartHelp"
let kBtnVideoPlay = "VideoPlayBtn"

@MainActor
class PGLImageController: PGLCommonController, UIDynamicAnimatorDelegate, UINavigationBarDelegate,  RPScreenRecorderDelegate, @MainActor RPPreviewViewControllerDelegate, MPMediaPickerControllerDelegate {


        // controller in detail view - shows the image as filtered - knows the current filter

        // MARK: Property vars

    static var LibraryMenuIdentifier = UIAction.Identifier("Library")
    static var TemplateMenuIdentifier = UIAction.Identifier("Template")
    static var EditMenuIdentifier = UIAction.Identifier("Edit")
        //


    var myScale: CGFloat = 1.0
    var myScaleFactor: CGFloat = 1.0
    var myScaleTransform: CGAffineTransform = CGAffineTransform.identity

    var filterStack: () -> PGLFilterStack?  = { PGLFilterStack() } // a function is assigned to this var that answers the filterStack



    var parmController: PGLSelectParmController?
    var metalController: PGLMetalController?

    let debugLogDrawing = false
    let crossPoint = UIImage(systemName: "plus.circle.fill")
        //    let reverseCrossPoint = UIImage(systemName: "plus.circle")

        // MARK: video vars
    static  var isActive = false
    weak var previewControllerDelegate: (any RPPreviewViewControllerDelegate)?
    var controlsWindow: UIWindow?
        //    var cameraView: UIView?


        // MARK: control Vars

    var keepParmSlidersVisible = false
        // when navigating in .phone vertical compact from parms keep
        // parm value controllers visible in the imageController

    /// Storyboard positions `sliders`/`parmSlider` with one absolute anchor per
    /// axis: 104pt from this view's own leading edge, and 33pt above the
    /// bottom layout guide. That was safe when this view was a narrower image
    /// column beside a separate control column. Now that this view is
    /// full-bleed and PGLTwoColumnSplitController's glass drawer floats on top
    /// of it, those same coordinates land inside the drawer in one axis per
    /// orientation (the drawer's left band in landscape, its bottom band in
    /// portrait). `drawerAvoidanceGuide` mirrors the drawer's own footprint so
    /// the sliders can be pinned just outside it instead.
    private var drawerAvoidanceGuide: UILayoutGuide?
    private var drawerAvoidanceGuideConstraints: [NSLayoutConstraint] = []
    private var sliderLeadingOverride: NSLayoutConstraint?
    private var sliderBottomOverride: NSLayoutConstraint?
    private var sliderAvoidanceIsPortrait: Bool?

    @IBOutlet weak var parmSlider: UISlider!


    @IBAction func sliderValueEvent(_ sender: UISlider) {

        sliderValueDidChange(sender)
            // should be self sliderValueDidChange...
            // hook up the event triggers !
    }

        // MARK: Gesture vars
    var startPoint = CGPoint.zero
    var endPoint = CGPoint.zero
    var panner: UIPanGestureRecognizer?
    var tapGesture: UITapGestureRecognizer?
    var tap2Gesture: UITapGestureRecognizer?
    var selectedParmControlView: UIView?
    var tappedControl: UIView?


        // MARK: Navigation Buttons

    @IBOutlet var sliders: [UISlider]! { didSet {
        for aSlider in sliders {
            taggedSliders[aSlider.tag] = aSlider
        }
    }}

    var taggedSliders = [Int:UISlider]()

    deinit {
        // Option 3: confirms off-screen / popped instances are actually released.
        // AnyCancellable subscriptions and the metal controller are torn down by
        // ARC as this instance deallocates; no MainActor work is done here.
        Logger(subsystem: LogSubsystem, category: LogMemoryRelease).info("\( String(describing: self) + " - deinit" )")
    }

    @IBOutlet weak var templateBtn: UIBarButtonItem!
    @IBOutlet weak var helpBtn: UIBarButtonItem!

    @IBOutlet weak var moreBtn: UIBarButtonItem!




    @IBOutlet weak var toggleAnimationPauseBtyn: UIBarButtonItem!

    /// shown across the top of the image while paused - steps the animation forward/back
    var jogWheel: PGLJogWheel?

    @IBAction func toggleAnimationPause(_ sender: UIBarButtonItem) {
        let updateNotification = Notification(name:PGLPauseAnimation)
        NotificationCenter.default.post(name: updateNotification.name, object: nil, userInfo: nil )
    }

    @IBOutlet weak var recordBtn: UIBarButtonItem!


    @IBAction func recordBtnAction(_ sender: UIBarButtonItem) {
        recordButtonTapped(controllerRecordBtn: sender)

    }

    // MARK: Image List Overlay
    var imageListViewModel = PGLImageListViewModel()
    var imageListHostingController: UIViewController?

    @IBAction func templateBtnAction(_ sender: UIBarButtonItem) {
        NSLog("PGLImageController addRandom button click")

        let demoGenerator = PGLDemo()
            //        appStack.removeDefaultEmptyFilter()

        PGLDemo.withRandomImages { [weak self] in
            guard let self else { return }
            await demoGenerator.generateRandomStack( thisAppStack: self.appStack )
        }


    }




        // MARK: save btn Actions

    func saveStackActionBtn(_ sender: UIBarButtonItem) {
        notifyStackStartSave()
    }

    func basicSaveStackAction () {
            // stack controller save button sends notification
        self.updateStackNameToNavigationBar()
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        saveStack()
    }

    func notifyStackStartSave() {
            // tells stackController to open the save stack header to enter name/albuum
        NotificationCenter.default.post(name:PGLStackStartSave, object: nil)
    }

    func openStackActionBtn(_ sender: UIBarButtonItem) {

            //            let pickStoredStackViewController = storyboard!.instantiateViewController( withIdentifier: "OpenStackController")
        let pickStoredStackViewController = PGLLibraryController()

        pickStoredStackViewController.modalPresentationStyle = .popover

        guard let popOverPresenter = pickStoredStackViewController.popoverPresentationController
        else { return }
        popOverPresenter.canOverlapSourceViewRect = true // or barButtonItem
        popOverPresenter.delegate = self

        popOverPresenter.barButtonItem = sender

        let sheet = popOverPresenter.adaptiveSheetPresentationController //adaptiveSheetPresentationController
        sheet.detents = [.medium(), .large()]
            //        sheet.prefersScrollingExpandsWhenScrolledToEdge = false
        sheet.prefersEdgeAttachedInCompactHeight = true
        sheet.widthFollowsPreferredContentSizeWhenEdgeAttached = true

        present(pickStoredStackViewController, animated: true )

    }


    @IBAction func helpBtnAction(_ sender: UIBarButtonItem) {
        guard let helpController = storyboard?.instantiateViewController(withIdentifier: "PGLHelpPageController") as? PGLHelpPageController
        else {
            return
        }
        helpController.modalPresentationStyle = .popover
            // specify anchor point?
        guard let popOverPresenter = helpController.popoverPresentationController
        else { return }
        popOverPresenter.canOverlapSourceViewRect = true // or barButtonItem
                                                         // popOverPresenter.popoverLayoutMargins // default is 10 points inset from device edges
                                                         //      popOverPresenter.sourceView = view
                                                         //        popOverPresenter.sourceRect = view.frame.insetBy(dx: 300.0, dy: 20.0)
        popOverPresenter.barButtonItem = sender //helpBtn

        let sheet = popOverPresenter.adaptiveSheetPresentationController //adaptiveSheetPresentationController
        sheet.detents = [.medium(), .large()]
            //        sheet.prefersScrollingExpandsWhenScrolledToEdge = false
        sheet.prefersEdgeAttachedInCompactHeight = true
        sheet.widthFollowsPreferredContentSizeWhenEdgeAttached = true

        present(helpController, animated: true )
    }




    func isLimitedPhotoLibAccess() -> Bool {
        let accessLevel: PHAccessLevel = .readWrite // or .addOnly
        let authorizationStatus = PHPhotoLibrary.authorizationStatus(for: accessLevel)

        switch authorizationStatus {
            case .limited :
                return true
            default:
                    // all other authorizationStatus values
                return false
        }
    }

    func saveStack() {
        // The save is broadcast via NotificationCenter to every live PGLImageController.
        // Only the active (visible) controller should perform it, otherwise stale/off-screen
        // instances also run the save (duplicate work, and previously a nil-metalRender crash).
        // activeImageController is set in viewDidAppear(); if it is somehow unset, adopt self
        // so a save still happens.
        if appStack.activeImageController == nil {
            appStack.activeImageController = self
        }
        guard self === appStack.activeImageController
        else {
            Logger(subsystem: LogSubsystem, category: LogNavigation).info("\(String(describing: self)) saveStack skipped - not the active image controller")
            return
        }

        if isLimitedPhotoLibAccess() {
            self.appStack.viewerStackOrPushedFirstStack()?.exportAlbumName = nil
        }

        splitViewController?.preferredDisplayMode = .secondaryOnly
            // go to full screen to render the save image
            // preferredStatusBarStyle left to user action

        if appStack.runTimeSeconds > 0 {
            showProgressBar(secondsTotal: appStack.runTimeSeconds) // long running video save
        }
        self.appStack.saveStack()
        saveToPhotoLibrary()
        self.incrementCountForAppReview()
        // if saving video (runTime >0) then the video completion will hide the progress bar
        // see PGLVideoHasSavedNotification update handler in PGLImageController

    }

    func saveToPhotoLibrary() {
        // Use the single shared renderer on the appStack rather than reaching through
        // this instance's metalController. The save is broadcast via NotificationCenter
        // to every live PGLImageController, and a stale/off-screen instance may have a
        // released metalController (metalRender == nil), which crashed here. appRenderer
        // is the same object every metalController uses and is never nil.
        self.appStack.saveToPhotoLibrary(metalRender: self.appStack.appRenderer)
    }

    func removeFiltersFromStack() {
        self.appStack.removeFiltersFromStack()
    }

    func removeImagesFromStack() {
        _ = self.appStack.removeImagesFromStack()
    }


    @IBAction func newStackActionBtn(_ sender: UIBarButtonItem) {
            // confirm user action if current stack is not saved
            // from the trash action button -
            // new means the old one is discarded

        confirmTrashDisplayStack(sender)

    }


    // MARK: Save Progress
        // Shown on top of the metal image view while a long-running
        // PGLCaptureOutput video save (appStack.runTimeSeconds > 0) is in
        // progress. Driven by PGLVideoSaveProgressNotification from
        // PGLCaptureOutput rather than an indeterminate spinner, so the user
        // can see how much of the capture remains and cancel it.
        // Backing panel so the progress bar reads clearly against the video
        // content playing behind it, instead of a bare, hard-to-see track.
    lazy var saveProgressBackground: UIView = {
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.backgroundColor = UIColor.black.withAlphaComponent(0.65)
        container.layer.cornerRadius = 10
        container.layer.borderWidth = 1
        container.layer.borderColor = UIColor.white.withAlphaComponent(0.8).cgColor
        return container
    }()

    lazy var saveProgressView: UIProgressView = {
        let bar = UIProgressView(progressViewStyle: .default)
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.trackTintColor = UIColor.white.withAlphaComponent(0.3)
        bar.progressTintColor = .systemBlue
        return bar
    }()

    lazy var cancelSaveButton: UIButton = {
        let button = UIButton(type: .system)
        button.setTitle(NSLocalizedString("Cancel", comment: "Cancel a long running video save"), for: .normal)
        button.setTitleColor(.white, for: .normal)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addTarget(self, action: #selector(cancelVideoSaveBtn), for: .touchUpInside)
        return button
    }()

    var saveProgressConstraints: [NSLayoutConstraint] = []

    func showProgressBar(secondsTotal: Int) {
        saveProgressView.progress = 0
        saveProgressBackground.addSubview(saveProgressView)
        saveProgressBackground.addSubview(cancelSaveButton)
        view.addSubview(saveProgressBackground)
        view.bringSubviewToFront(saveProgressBackground)

        if saveProgressConstraints.isEmpty {
            saveProgressConstraints = [
                saveProgressBackground.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                saveProgressBackground.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                saveProgressBackground.widthAnchor.constraint(equalTo: view.widthAnchor, multiplier: 0.75),

                saveProgressView.topAnchor.constraint(equalTo: saveProgressBackground.topAnchor, constant: 16),
                saveProgressView.leadingAnchor.constraint(equalTo: saveProgressBackground.leadingAnchor, constant: 16),
                saveProgressView.trailingAnchor.constraint(equalTo: saveProgressBackground.trailingAnchor, constant: -16),

                cancelSaveButton.topAnchor.constraint(equalTo: saveProgressView.bottomAnchor, constant: 12),
                cancelSaveButton.centerXAnchor.constraint(equalTo: saveProgressBackground.centerXAnchor),
                cancelSaveButton.bottomAnchor.constraint(equalTo: saveProgressBackground.bottomAnchor, constant: -16)
            ]
        }
        NSLayoutConstraint.activate(saveProgressConstraints)
    }

    func updateProgressBar(secondsElapsed: Int, secondsTotal: Int) {
        guard secondsTotal > 0 else { return }
        let progress = Float(secondsElapsed) / Float(secondsTotal)
        saveProgressView.setProgress(min(max(progress, 0), 1.0), animated: true)
    }

    func hideProgressBar() {
        saveProgressBackground.removeFromSuperview()
    }

    @objc func cancelVideoSaveBtn() {
        self.appStack.appRenderer.cancelCaptureSession()
        hideProgressBar()
    }

        //MARK: App Review save count
    func incrementCountForAppReview() {
            // based on Apple sample StoreKitReviewRequest example code
            // ver 3.5 change to user open of the app. not saves
        
        var saveCount = UserDefaults.standard.integer(forKey: PGLUserDefaultKeys.processCompletedCountKey)
        saveCount += 1
        UserDefaults.standard.set(saveCount, forKey: PGLUserDefaultKeys.processCompletedCountKey)

            // Get the current bundle version for the app
        let infoDictionaryKey = kCFBundleVersionKey as String
        guard let currentVersion = Bundle.main.object(forInfoDictionaryKey: infoDictionaryKey) as? String
        else { fatalError("Expected to find a bundle version in the info dictionary") }

        let lastVersionPromptedForReview = UserDefaults.standard.string(forKey: PGLUserDefaultKeys.lastVersionPromptedForReviewKey)

        if saveCount >= 4 && currentVersion != lastVersionPromptedForReview {
            let twoSecondsFromNow = DispatchTime.now() + 2.0
            DispatchQueue.main.asyncAfter(deadline: twoSecondsFromNow) {

                if let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene {
                    AppStore.requestReview(in: scene)
                }

                UserDefaults.standard.set(currentVersion, forKey: PGLUserDefaultKeys.lastVersionPromptedForReviewKey)

            }
        }
    }

    func displayPrivacyPolicy(_ sender: UIBarButtonItem) {
        let infoPrivacyController = storyboard!.instantiateViewController(
            withIdentifier: "infoPrivacy") as! PGLInfoPrivacyController
            // the navigation bar holds the close button
        let navController = UINavigationController(rootViewController: infoPrivacyController)

        if ( parent is PGLStackImageContainerController ) {
            navController.modalPresentationStyle = .popover
                // specify anchor point?
            guard let popOverPresenter = navController.popoverPresentationController
            else { return }
            popOverPresenter.canOverlapSourceViewRect = true // or barButtonItem
                                                             // popOverPresenter.popoverLayoutMargins // default is 10 points inset from device edges
                                                             //        popOverPresenter.sourceView = view

            let sheet = popOverPresenter.adaptiveSheetPresentationController //adaptiveSheetPresentationController
            sheet.detents = [.medium(), .large()]
                //        sheet.prefersScrollingExpandsWhenScrolledToEdge = false
            sheet.prefersEdgeAttachedInCompactHeight = true
            sheet.widthFollowsPreferredContentSizeWhenEdgeAttached = true

            popOverPresenter.barButtonItem = moreBtn
            present(navController, animated: true )
        } else {
                // on the iPad.. just present full size
            present(navController, animated: true)
        }
    }

        // MARK: trash button action
    fileprivate func hideViewReleaseStack() {
            // Respond to user selection of the action
        hideParmControls()
        DoNotDraw = true
        metalController?.metalRender.hideAirPlay()
//        self.metalController?.view.isHidden = true
            // makes the image go blank after the trash button loads a new stack.
            // set visible again when new images are selected in
            //        notification PGLCurrentFilterChange

        self.appStack.releaseTopStack()
        let newStack = PGLFilterStack()

        self.appStack.resetOutputAppStack(newStack)


    }

    fileprivate func trashOldStartNewStack() {
        self.hideViewReleaseStack()
        self.updateStackNameToNavigationBar()
            // next back out of the parm controller since the filter is removed

        if ( self.parmController?.isViewLoaded ?? false ) {  // or .isBeingPresented?
            Logger(subsystem: LogSubsystem, category: LogNavigation).info( "\("#popViewController " + String(describing: self))")
            self.parmController?.navigationController?.popViewController(animated: true)
                // parmController in the master section of the splitView has a different navigation stack
                // from the PGLImageController
        }

        if splitViewController is PGLSplitViewController {
                // navigate back any open controllers
                // myParentSplit is not found on navigation back from parm to select filter
                // myParentSplit is found on forward navigation from stack to filter controller..
                // with no splitController then the startupImage stuff does not run
                // this is with filterController open to select a filter.. it goes  blank
                // and you are stil selecting a filter... not too bad of result.

                //            myParentSplit.requestStartupImage()
                /// don't request a new starting image - just go to blank empty stack

            self.showStackControllerAction()
        }

    }

    func confirmTrashDisplayStack(_ sender: UIBarButtonItem)  {

        let discardAction = UIAlertAction(title: NSLocalizedString("Start Over", comment: "Trash alert action"),
                                          style: .default) { (action) in
            self.trashOldStartNewStack()
                //            self.hideViewReleaseStack()

                // videoMgr gets resetVars
        }

            //        let discardSaveAction = UIAlertAction(title: "Save and Start Over",
            //                                              style: .destructive) { (action) in
            //            self.saveStack()
            //            self.trashOldStartNewStack()
            //
            //        }

        let removeFilters = UIAlertAction(title: NSLocalizedString("Remove Filters", comment: "Trash alert action"),
                                          style: .default) { (action) in
            self.removeFiltersFromStack()
                // remove filters keep first one (or keep all images in first image filter?
        }

        let removeImages = UIAlertAction(title: NSLocalizedString("Remove Images", comment: "Trash alert action"),
                                         style: .default) { (action) in
                // remove all image parm inputs
            self.removeImagesFromStack()
        }

        let cancelAction = UIAlertAction(title: NSLocalizedString("Cancel", comment: "Alert cancel button"),
                                         style: .cancel) { (action) in
                // do nothing
        }


        let alert = UIAlertController(title: NSLocalizedString("Trash", comment: "Trash alert title")   ,
                                      message: NSLocalizedString("This cannot be undone", comment: "Trash alert message"),
                                      preferredStyle: .alert)
        alert.addAction(discardAction)
        alert.addAction(removeFilters)
        alert.addAction(removeImages)

        alert.addAction(cancelAction)

            // emphasize 'Start Over' as the highlighted tint-color button.
            // .default style - red .destructive text on grey was hard to read on iPhone.
            // System colors keep it readable in light & dark mode.
        alert.preferredAction = discardAction

            // On iPad, action sheets must be presented from a popover.
        alert.popoverPresentationController?.barButtonItem = sender
        self.present(alert, animated: true) {
                // The alert was presented
        }

    }

    func displayUser(alert: UIAlertController) {
            // presents an alert on top of the open viewController
            // informs user to try again with 'Save As'

        present(alert, animated: true )



    }

        // MARK:  Navigation
    func showStackControllerAction() {
            // other part of split should navigate back to the stack controller
            // after the Random button is clicked
        let goToStack = Notification(name: PGLLoadedDataStack)
        NotificationCenter.default.post(goToStack)

    }


    func postCurrentFilterChange() {
        let updateFilterNotification = Notification(name:PGLHideParmControlsOnFilterChange)
        NotificationCenter.default.post(name: updateFilterNotification.name, object: nil, userInfo: ["sender" : self as AnyObject])
    }

    func postImageViewWillAppear() {
                    NSLog("\(String(describing: self) + " - " + #function)")
        let imageViewWillAppearNotification = Notification(name:PGLImageViewWillAppear)
        NotificationCenter.default.post(imageViewWillAppearNotification)
    }





    func doImageCollectionOpen(assetInfo: PGLAlbumSource) {

        if appStack.isImageControllerOpen {

            performSegue(withIdentifier: "showCollection", sender: assetInfo)
                // does not use should performSegue..
                // alternate path to the assetGrid
        } else {
                // notify that the
        }



    }

    override func prepare(for segue: UIStoryboardSegue, sender: Any?) {
        let segueId = segue.identifier
        Logger(subsystem: LogSubsystem, category: LogNavigation).info("\( String(describing: self) + "-" + #function) + \(String(describing: segueId))")
            //            if segueId == "showCollection" {
            //                if let info = sender as? PGLAlbumSource {
            //                    if let pictureGrid = segue.destination as? PGLImagesSelectContainer {
            //                        if let aUserAssetSelection = info.filterParm?.getUserAssetSelection() {
            //                            // there is an existing userSelection in progress.. use it
            //                            Logger(subsystem: LogSubsystem, category: LogCategory).notice("PGLImageController prepare destination but OPEN..")
            //                            // use navController and cancel the segue???
            //
            //                            pictureGrid.userAssetSelection = aUserAssetSelection
            //                        }
            //                        else {
            //                            let userSelectionInfo = PGLUserAssetSelection(assetSources: info)
            //                            // create a new userSelection
            //                            pictureGrid.userAssetSelection = userSelectionInfo
            //                            pictureGrid.title = info.sectionSource?.localizedTitle
            //
            //                            Logger(subsystem: LogSubsystem, category: LogCategory).debug("PGLImageController #prepare for segue showCollection")
            //                        }
            //                            }
            //                    }
            //                }
    }

    func updateStackNameToNavigationBar() {
        self.navigationItem.title = self.appStack.viewerStackOrPushedFirstStack()?.stackName
        setNeedsStatusBarAppearanceUpdate()
    }

    func updateSequenceCurrentFilterToBar(filterName: String) {
        self.navigationItem.title = filterName
        setNeedsStatusBarAppearanceUpdate()
    }


        // MARK: viewController lifecycle


    override func viewWillLayoutSubviews() {

            //     navigationItem.leftBarButtonItem = splitViewController?.displayModeButtonItem
            // turns on the full screen toggle button on the left nav bar
            // Do not change the configuration of the returned button.
            // The split view controller updates the button’s configuration and appearance automatically based on the current display mode
            // and the information provided by the delegate object.
            // mode is controlled by targetDisplayModeForAction(in svc: UISplitViewController) -> UISplitViewController.DisplayMode

        navigationItem.leftItemsSupplementBackButton = true

        if parent is PGLTwoColumnSplitController {
            let portrait = view.bounds.height > view.bounds.width
            updateSliderDrawerAvoidance(portrait: portrait)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        repositionPointControls()
        positionJogWheel()
    }

    /// Move each point marker to its parm's position in the current view size.
    /// addPositionControl places a marker once; after a rotation or other resize the
    /// marker kept the old orientation's view coordinates while the filter's point
    /// (canvas value mapped to the new render size) moved with the image.
    func repositionPointControls() {
        let viewSize = view.bounds.size
        guard viewSize.width > 0, viewSize.height > 0 else { return }
        for (attributeName, controlView) in appStack.parmControls {
            guard controlView.superview === view,
                  let attribute = appStack.parms[attributeName],
                  attribute.isPointUI(),
                  let positionVector = attribute.getVectorValue()
                else { continue }
            controlView.center = attribute.mapVector2Point(vector: positionVector, viewSize: viewSize)
        }
        repositionRectOverlay()
    }

    /// Move the rectangle overlay to its attribute's rect (pending edit or committed) in the
    /// current mapping - not while the overlay is being dragged.
    func repositionRectOverlay() {
        guard let activeRectController = rectController,
              let rectAttribute = activeRectController.thisCropAttribute,
              activeRectController.view.superview === view
            else { return }
        if let panState = panner?.state, panState == .began || panState == .changed {
            return
        }
        rectAttribute.filterRect = rectAttribute.overlayViewRect(viewSize: view.bounds.size)
        activeRectController.updateFrame()
    }

    /// One-time setup: replace the storyboard's two absolute slider-stack
    /// anchors (104pt from this view's leading edge, 33pt above the bottom
    /// layout guide) with our own, then perform the first orientation-specific
    /// placement. Safe to call multiple times - only acts once.
    private func installSliderDrawerAvoidanceIfNeeded() {
        guard drawerAvoidanceGuide == nil,
              parent is PGLTwoColumnSplitController,
              let sliderView = parmSlider
        else { return }

        let containerView: UIView = view
        let matchingLeading = containerView.constraints.filter {
            ($0.firstItem as? UIView === sliderView && $0.firstAttribute == .leading && $0.secondItem as? UIView === containerView)
                || ($0.secondItem as? UIView === sliderView && $0.secondAttribute == .leading && $0.firstItem as? UIView === containerView)
        }
        let matchingBottom = containerView.constraints.filter {
            ($0.firstItem as? UIView === sliderView && $0.firstAttribute == .bottom)
                || ($0.secondItem as? UIView === sliderView && $0.secondAttribute == .bottom)
        }
        NSLayoutConstraint.deactivate(matchingLeading + matchingBottom)

        let guide = UILayoutGuide()
        containerView.addLayoutGuide(guide)
        drawerAvoidanceGuide = guide

        let portrait = view.bounds.height > view.bounds.width
        updateSliderDrawerAvoidance(portrait: portrait)
    }

    /// Re-pins `drawerAvoidanceGuide` to whichever screen band
    /// PGLTwoColumnSplitController's drawer currently occupies (bottom in
    /// portrait, leading in landscape - same fractions it uses), then points
    /// whichever slider-stack axis that band affects at the guide's far edge
    /// instead of the original storyboard anchor. The other axis keeps its
    /// original 104pt / 33pt value, since that band doesn't overlap it.
    private func updateSliderDrawerAvoidance(portrait: Bool) {
        guard let guide = drawerAvoidanceGuide,
              let sliderView = parmSlider,
              portrait != sliderAvoidanceIsPortrait
        else { return }
        sliderAvoidanceIsPortrait = portrait

        let containerView: UIView = view
        let safeArea = containerView.safeAreaLayoutGuide
        let margin: CGFloat = 12.0

        NSLayoutConstraint.deactivate(drawerAvoidanceGuideConstraints)
        sliderLeadingOverride?.isActive = false
        sliderBottomOverride?.isActive = false

        let leadingOverride: NSLayoutConstraint
        let bottomOverride: NSLayoutConstraint

        if portrait {
            drawerAvoidanceGuideConstraints = [
                guide.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor),
                guide.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor),
                guide.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor),
                guide.heightAnchor.constraint(equalTo: safeArea.heightAnchor, multiplier: PGLTwoColumnSplitController.drawerPortraitHeightFraction)
            ]
            leadingOverride = sliderView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 104)
            // In portrait PGLTwoColumnSplitController already ends this view at
            // the drawer's top edge, so the drawer band does not overlap it.
            // Pinning to guide.topAnchor double-avoided the drawer and left the
            // sliders mid-image. Pin near this view's bottom instead; the
            // stacked color sliders are chained above parmSlider in the
            // storyboard, so the whole stack moves down with it.
            bottomOverride = sliderView.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -margin)
        } else {
            drawerAvoidanceGuideConstraints = [
                guide.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor),
                guide.topAnchor.constraint(equalTo: safeArea.topAnchor),
                guide.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor),
                guide.widthAnchor.constraint(equalTo: safeArea.widthAnchor, multiplier: PGLTwoColumnSplitController.drawerLandscapeWidthFraction)
            ]
            leadingOverride = sliderView.leadingAnchor.constraint(equalTo: guide.trailingAnchor, constant: margin)
            bottomOverride = sliderView.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -33)
        }

        leadingOverride.priority = UILayoutPriority(999)
        bottomOverride.priority = UILayoutPriority(999)
        sliderLeadingOverride = leadingOverride
        sliderBottomOverride = bottomOverride
        NSLayoutConstraint.activate(drawerAvoidanceGuideConstraints + [leadingOverride, bottomOverride])
    }

    func setAnimation(_ animationState: PGLAnimationState, _ barButtonItem: UIBarButtonItem) {
            //         NSLog(#function + " \(animationState) ")
        switch animationState {
            case .none:
                barButtonItem.isHidden = true
            case  .paused:
                barButtonItem.isHidden = false
                if let playPause = UIImage(systemName: "play.circle.fill") {
                    barButtonItem.setSymbolImage(playPause, contentTransition: .replace)
                }

            case .running:
                barButtonItem.isHidden = false
                if let playPause = UIImage(systemName: "pause.circle.fill") {
                    barButtonItem.setSymbolImage(playPause, contentTransition: .replace)
                }
        }
        updateJogWheel(animationState)
            //         NSLog(#function + " on \(barButtonItem)")
            //         NSLog(#function + " now isHidden:\(barButtonItem.isHidden)")
    }

    func setAnimationToggleBtn(barButtonItem: UIBarButtonItem) {
        let animationState = appStack.animationState()
        setAnimation(animationState, barButtonItem)
    }

    // MARK: Pause jog wheel

    /// paused - show the jog wheel across the top of the image
    func updateJogWheel(_ animationState: PGLAnimationState) {
        guard animationState == .paused else {
            jogWheel?.isHidden = true
            if case .jog = PGLAnimationClock.shared.mode {
                PGLAnimationClock.shared.mode = .paused
            }
            return
        }
        let wheel = jogWheel ?? makeJogWheel()
        wheel.refreshBackwardEnabled()
        wheel.isHidden = false
        view.bringSubviewToFront(wheel)
        positionJogWheel()
    }

    private func makeJogWheel() -> PGLJogWheel {
        let wheel = PGLJogWheel(frame: CGRect(x: 0, y: 0, width: PGLJogWheel.minWidth, height: PGLJogWheel.wheelHeight))
        wheel.canStepBackward = { [weak self] in
            self?.appStack.canStepBackward() ?? false
        }
        wheel.singleStep = { direction in
            PGLAnimationClock.shared.requestSingleStep(direction)
        }
        wheel.addTarget(self, action: #selector(jogWheelChanged(_:)), for: .valueChanged)
        view.addSubview(wheel)
        jogWheel = wheel
        return wheel
    }

    @objc func jogWheelChanged(_ sender: PGLJogWheel) {
        let animationClock = PGLAnimationClock.shared
        if animationClock.isRunning {
            return  // play was tapped during the drag
        }
        if sender.rate == 0.0 {
            animationClock.mode = .paused  // released - spring back to the hold
        } else {
            animationClock.mode = .jog(rate: sender.rate)
        }
    }

    /// 2/3 of the image width, centered just below the top safe area
    func positionJogWheel() {
        guard let wheel = jogWheel, !wheel.isHidden
            else { return }
        let usableWidth = view.bounds.width - view.safeAreaInsets.left - view.safeAreaInsets.right
        let wheelWidth = min(max(usableWidth * 2.0 / 3.0, PGLJogWheel.minWidth),
                             min(PGLJogWheel.maxWidth, usableWidth - 16.0))
        let centerX = view.safeAreaInsets.left + usableWidth / 2
        wheel.frame = CGRect(x: centerX - wheelWidth / 2,
                             y: view.safeAreaInsets.top + 8.0,
                             width: wheelWidth,
                             height: PGLJogWheel.wheelHeight)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Subscribe only while on-screen (see viewDidDisappear for the matching
        // unsubscribe). registerImageControllerNotifications() clears any prior
        // subscriptions first, so this is safe to call on every appearance.
        registerImageControllerNotifications()
        if metalController === nil {
            loadMetalController()
        }
        setMetalViewPaused(false)
        setGestureRecogniziers()
            //        toggleViewControls(hide: false ) // restore removed position & text controls
        if appStack.videoMgr.videoState != .None {

            appStack.videoMgr.addStartStopButton(imageController: self)
                // if controller already has video button, then nothing added
        }
        if traitCollection.userInterfaceIdiom == .phone {
            metalController?.updateDrawableSize()
            NSLog(String(describing:self) + "viewWillAppear and metalController updateDrawableSize \(String(describing: view))")
        }

            /// this animationToggle is not needed..
            //       setAnimationToggleBtn(barButtonItem: toggleAnimationPauseBtyn)


        postImageViewWillAppear()

    }

    // MARK: Menus

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
//        NSLog(#function + "\(String(describing: action))")
          if action == #selector(paste(_:)) {

              let hasImages =   UIPasteboard.general.hasImages
//              NSLog(#function + "hasImages:\(hasImages) "  + String(describing: self ))
              return hasImages
          }

        if action == #selector(copy(_ : )) {
//            NSLog(#function  + String(describing: self ) +  " #selector(copy) ")
            return true // image controller always has an image.. maybe CIImage.empty

        }


        if action == #selector(undo)   {
//            NSLog(#function  + String(describing: self ) +  " #selector(undo) ")
//            NSLog("undoManager \(String(describing: undoManager))")
            let isUndoable = undoManager?.canUndo ?? false
//            NSLog("undoManager canUndo \(isUndoable)")
            return isUndoable
        }
        if action == #selector(redo)   {
                //            NSLog(#function  + String(de {
//            NSLog("undoManager \(String(describing: undoManager))")
            let isRedoable = undoManager?.canRedo ?? false
//            NSLog("undoManager isRedoable \(isRedoable)")
            return isRedoable
        }

        else {
//            return super.canPerformAction(action, withSender: sender)
            return false  // do not run up the UIResponder chain
        }

      }

  @objc  func undo( _: Any?) {
//        NSLog(#function + String(describing: self ))
        if (undoManager?.canUndo ?? false) == false { return }
        undoManager?.undo()
    }

    @objc  func redo( _: Any?) {
//          NSLog(#function + String(describing: self ))
        if (undoManager?.canRedo ?? false) == false { return }
          undoManager?.redo()
      }

    override func copy(_ sender: Any?) {
        NSLog(#function)

        guard let myMetalController = self.metalController
        else { return }
        if let clipboardImage = try? myMetalController.metalRender.captureImage()
        {
            let pb = UIPasteboard.general

            pb.image = clipboardImage }
        else {
            return
        }
    }


    override func paste(_ sender: Any?) {
          // Handle paste from UIPasteboard
//          NSLog(#function + String(describing: self ))
          let pb = UIPasteboard.general

          if let uiImage = pb.image {
              if let ci =  CIImage.init(image: uiImage) {
                  let theOrientation = CGImagePropertyOrientation(uiImage.imageOrientation)
                  let pickedCIImage = ci.oriented(theOrientation)
                  pasteCIImage(pickedCIImage)
                  return
              }
          }

      }

    func pasteCIImage(_ ciImage: CIImage) {
//        NSLog(#function + String(describing: self ))
        appStack.outputOrViewFilterStack().pasteCIImage(ciImage)
    }

    func updateLibraryMenu() {
        // from open stack delete command or the saveActionBtns
        // enable/disable the More button library menu item
//        if traitCollection.userInterfaceIdiom == .pad
//            { return
//                // leave as default ie disabled on the iPad
//        }
        if let mySplitView =  splitViewController as? PGLSplitViewController {
            guard let theActions = moreBtn.menu?.children
            else { return }
            for aMenuAction in theActions {
                if let thisAction = aMenuAction as? UIAction {
                    if thisAction.identifier == PGLImageController.LibraryMenuIdentifier {
                        if mySplitView.stackProviderHasRows() {
                            thisAction.attributes = []  // ie not disabled
                        } else {
                            thisAction.attributes = [.disabled]
                        }
                    break
                    }
                }
            }

        }
    }

    func setTemplateBtnMenu() {
        let imageName = "photo.stack"
        let contextMenu = UIMenu(title: "",
                                 children: [
                                    UIDeferredMenuElement.uncached { [weak self] completion in
                                        let randomAction = UIAction.init(title: PGLMenuLabel.random.localizedTitle, image: UIImage(systemName: "plus.diamond"), identifier: PGLImageController.TemplateMenuIdentifier, discoverabilityTitle: "Template", attributes: [], state: UIMenuElement.State.off) {
                                                [weak self ]
                                                action in
                                                guard let self else { return }
                                                self.templateBtnAction(self.templateBtn)
                                            }
                                        let randomPhotosAction = UIAction(title: PGLMenuLabel.RandomPhotos.localizedTitle, image: UIImage(systemName: "photo.on.rectangle")) { _ in
                                                Task { await PGLDemo.chooseRandomImages() }
                                            }
                                        let demoActions = [
//                                            UIAction(title: PGLMenuLabel.Guide.localizedTitle , image: UIImage(systemName: "flag.circle"), state: PGLDemo.GuideMode == true ? .on : .off, handler: { (action) in
//                                                PGLDemo.toggleGuideMode()
//                                                let stackNotification = Notification(name:PGLStackChange)
//                                                NotificationCenter.default.post(stackNotification)
//                                                        }),
                                            UIAction(title: PGLMenuLabel.Blend.localizedTitle, image:UIImage(systemName: imageName)) {
                                                [weak self ]
                                                action in
                                                guard let self else { return }
                                                let demoGenerator = PGLDemo()
                                                demoGenerator.iPhoneCompact = false  // now on the iPad
                                                PGLDemo.withRandomImages { demoGenerator.blendTemplate(appStack: self.appStack) }
                                            },
                                            UIAction(title: PGLMenuLabel.Sequence.localizedTitle, image:UIImage(systemName: imageName)) {
                                                [weak self ]
                                                action in
                                                guard let self else { return }
                                                self.loadDemoStack(self.templateBtn)
                                            },
                                            UIAction(title: PGLMenuLabel.Edge.localizedTitle, image:UIImage(systemName: imageName)) {
                                                [weak self ]
                                                action in
                                                guard let self else { return }
                                                let demoGenerator = PGLDemo()
                                                PGLDemo.withRandomImages { demoGenerator.edgeTemplate(appStack: self.appStack) }
                                            },

                                            // place holder - change to demo methods
                                            UIAction(title: PGLMenuLabel.Tone.localizedTitle, image:UIImage(systemName: imageName)) {
                                                [weak self ]
                                                action in
                                                guard let self else { return }
                                                let demoGenerator = PGLDemo()
                                                PGLDemo.withRandomImages { demoGenerator.toneTemplate(appStack: self.appStack) }
                                            },
                                            // place holder - change to demo methods
                                            UIAction(title: PGLMenuLabel.Kaleidoscope.localizedTitle, image:UIImage(systemName: imageName)) {
                                                [weak self ]
                                                action in
                                                guard let self else { return }
                                                let demoGenerator = PGLDemo()
                                                demoGenerator.iPhoneCompact = false  // now on the iPad
                                                PGLDemo.withRandomImages { demoGenerator.kaleidoscopeTemplate(appStack: self.appStack) }

                                            },
                                        ]// demoActions closing bracket
                                        let demosMenu = UIMenu(title: PGLMenuLabel.Demos.localizedTitle, image: UIImage(systemName: imageName), children: demoActions)
                                        completion([randomAction, randomPhotosAction, demosMenu])
                                    } // closing uncached bracket
        ]) // ] is for childern and ) is for UIManu

     templateBtn.menu = contextMenu

    }

    func setMoreBtnMenu() {

        let libraryMenu = UIAction.init(title: PGLMenuLabel.Library.localizedTitle, image: UIImage(systemName: "folder"), identifier: PGLImageController.LibraryMenuIdentifier, discoverabilityTitle: "Library", attributes: [], state: UIMenuElement.State.off) { [weak self]
            action in
            guard let self else { return }
            self.openStackActionBtn(self.moreBtn)
        }

        if let mySplitView =  splitViewController as? PGLSplitViewController {
                //                if traitCollection.userInterfaceIdiom == .pad {
                //                    libraryMenu.attributes = [.disabled] // always disabled on iPad
                //                } else {
            if !mySplitView.stackProviderHasRows() {
                libraryMenu.attributes = [.disabled]
                    //                    }
            }

        }


        let contextMenu = UIMenu(title: "",
         children: [ libraryMenu ,

         UIAction(title: PGLMenuLabel.Save.localizedTitle, image:UIImage(systemName: "square.and.arrow.down")) { [weak self]
           action in
           guard let self else { return }
           self.saveStackActionBtn(self.moreBtn)
       },
         UIAction(title: PGLMenuLabel.Record.localizedTitle, image:UIImage(systemName: "recordingtape")) { [weak self]
            action in
            guard let self else { return }
            self.recordButtonTapped(controllerRecordBtn: self.recordBtn)
        },
         UIAction(title: PGLMenuLabel.Music.localizedTitle, image:UIImage(systemName: "music.note.list")) { [weak self]
            action in
            guard let self else { return }
            self.musicButtonTapped(controllerMusicBtn: self.moreBtn)
        } ,
            ] )
        moreBtn.menu = contextMenu
    }

    func setHelpBtnMenu() {

        let helpMenu = UIAction.init(title: PGLMenuLabel.Help.localizedTitle, image: UIImage(systemName: "folder"), identifier: PGLImageController.LibraryMenuIdentifier, discoverabilityTitle: "Help", attributes: [], state: UIMenuElement.State.off) { [weak self]
            action in
                guard let self else { return }
                self.helpBtnAction(self.helpBtn)

        }


        let contextMenu = UIMenu(title: "",
                                 children: [ helpMenu ,

          UIAction(title: PGLMenuLabel.Privacy.localizedTitle , image:UIImage(systemName: "info.circle")) { [weak self]
            action in
            guard let self else { return }
            self.displayPrivacyPolicy(self.helpBtn)
        }
            ] )
        helpBtn.menu = contextMenu
    }
    
    func loadDemoStack(_ sender: UIBarButtonItem)  {
        PGLDemo.withRandomImages { [weak self] in
            guard let self else { return }
            self.appStack.createDemoStack(view: self.view)
        }
    }


    // MARK: Notifications
    fileprivate func registerImageControllerNotifications() {
        let myCenter =  NotificationCenter.default

        // Called on every viewWillAppear — drop any prior subscriptions so we
        // never end up double-subscribed for the same notification.
        releaseNotifications()

        Logger(subsystem: LogSubsystem, category: LogNavigation).info("\( String(describing: self) + "-" + #function)")
        
        cancellable = myCenter.publisher(for: PGLStackChange)
            .sink() {[weak self]
            myUpdate in

            Logger(subsystem: LogSubsystem, category: LogNavigation).info("\( String(describing: self) + " notificationBlock PGLStackChange") ")

            self?.updateStackNameToNavigationBar()
            if !(self?.keepParmSlidersVisible ?? false) {
                self?.hideParmControls()
            }

//
        }
        publishers.append(cancellable!)

        // PGLStackNameChange
        // a filter's parm mapping changed (rotation, another photo shape, a transition)
        // - move the position markers onto the new positions
        cancellable = myCenter.publisher(for: PGLParmMappingChange)
            .sink() {[weak self]
            myUpdate in
                guard let self, !self.appStack.parmControls.isEmpty else { return }
                self.repositionPointControls()
        }
        publishers.append(cancellable!)

        cancellable = myCenter.publisher(for: PGLStackNameChange)
            .sink() {[weak self]
            myUpdate in
//            guard let self = self else { return }
                // a released object sometimes receives the notification
                                                  // the guard is based upon the apple sample app 'Conference-Diffable'
            Logger(subsystem: LogSubsystem, category: LogNavigation).info("\( String(describing: self) + " notificationBlock PGLStackNameChange") ")
            self?.updateStackNameToNavigationBar()
        }
        publishers.append(cancellable!)


        cancellable = myCenter.publisher(for: PGLCurrentSequenceFilterName)
            .sink() {[weak self]
            myUpdate in
            if let userDataDict = myUpdate.userInfo {
                if let newFilterName = userDataDict["newFilterName"] {
                    self?.updateSequenceCurrentFilterToBar(filterName: newFilterName as! String)
                }
            }
        }
        publishers.append(cancellable!)

        cancellable = myCenter.publisher(for: PGLHideParmControlsOnFilterChange)
            .sink() { [weak self]
            myUpdate in
            Logger(subsystem: LogSubsystem, category: LogNavigation).info("\( String(describing: self) + "notificationBlock PGLCurrentFilterChange") " )
            if !(self?.keepParmSlidersVisible ?? false) {
                self?.hideParmControls()
            }
            if DoNotDraw {
                DoNotDraw = false
            }
            // needed to refresh the view after the trash creates a new stack.
        }
        publishers.append(cancellable!)

//        cancellable = myCenter.publisher(for: PGLAttributeAnimationChange )
//            .sink() { [weak self ]
//            myUpdate in
//        }
//        publishers.append(cancellable!)

        cancellable = myCenter.publisher(for: PGLUserAlertNotice)
            .sink() {[weak self]
            myUpdate in

            Logger(subsystem: LogSubsystem, category: LogNavigation).info("PGLImageController  notificationBlock PGLUserAlertNotice")
            if let userDataDict = myUpdate.userInfo {
                if let anAlertController = userDataDict["alertController"] as? UIAlertController {
                    self?.displayUser(alert: anAlertController)
                }
            }
        }
        publishers.append(cancellable!)

        cancellable = myCenter.publisher(for: PGLUpdateLibraryMenu)
            .sink() { [weak self ]
            myUpdate in
            Logger(subsystem: LogSubsystem, category: LogNavigation).info("PGLImageController  notificationBlock PGLUpdateLibraryMenu")
            self?.updateLibraryMenu()
        }
        publishers.append(cancellable!)

        cancellable = myCenter.publisher(for: PGLHideImageViewReleaseStack )
            .sink() { [weak self ]
            myUpdate in
            Logger(subsystem: LogSubsystem, category: LogNavigation).info("PGLImageController  notificationBlock PGLHideImageViewReleaseStack")
            self?.hideViewReleaseStack()
        }
        publishers.append(cancellable!)


//        aNotification = myCenter.addObserver(forName: PGLImageCollectionOpen, object: nil , queue: OperationQueue.main) { [weak self]
//            myUpdate in

        cancellable = myCenter.publisher(for: PGLHideParmUIControls)
            .sink() { [weak self]
            myUpdate in

            Logger(subsystem: LogSubsystem, category: LogNavigation).info("\( String(describing: self) + " notificationBlock PGLHideParmUIControls") " )
            self?.hideParmControls()
        }
        publishers.append(cancellable!)

        cancellable = myCenter.publisher(for: PGLVideoLoaded )
            .sink() { [weak self]
            myUpdate in
            // could use the image attribute in the update dict
            
            Logger(subsystem: LogSubsystem, category: LogNavigation).info("\( String(describing: self) + " notificationBlock PGLVideoLoaded") " )

                    if let theAssetPlayer = myUpdate.object as? PGLAssetVideoPlayer {
                        self?.appStack.setupVideoPlayer(newVideo: theAssetPlayer, controller: self)

                    NSLog("\(String(describing: self?.description)) PGLVideoLoaded ran addVideoControls")
                } 
                if let appDelegate = UIApplication.shared.delegate as? AppDelegate {
                    appDelegate.closeWaitingIndicator()
                }

        }
        publishers.append(cancellable!)

        cancellable = myCenter.publisher(for: PGLVideoHasSavedNotification)
            .sink() { [weak self]
            myUpdate in
                // turn off the progress bar first
                self?.hideProgressBar()
                var message = String(localized: "Video has been saved to Photos", comment: "Alert message after the stack video output is saved to Photos")
                if self?.appStack.outputStack.hasLimitedAccessPickedImages() ?? false {
                    message = PGLAppStack.LimitedAccessSaveMessage
                }
                let alert = UIAlertController(title: String(localized: "Save Completed", comment: "Alert title after the stack output is saved to Photos"), message: message, preferredStyle: .alert)

                alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Default action"), style: .default) )

                self?.present(alert, animated: true, completion: nil)
            }

        publishers.append(cancellable!)

        cancellable = myCenter.publisher(for: PGLVideoSaveProgressNotification)
            .sink() { [weak self]
            myUpdate in
                if let userInfo = myUpdate.userInfo,
                   let secondsElapsed = userInfo["secondsElapsed"] as? Int,
                   let secondsTotal = userInfo["secondsTotal"] as? Int {
                    self?.updateProgressBar(secondsElapsed: secondsElapsed, secondsTotal: secondsTotal)
                }
            }

        publishers.append(cancellable!)

        cancellable = myCenter.publisher(for: PGLAnimationStateChanged)
            .sink() {
            [weak self]
            myUpdate in
            if let userDataDict = myUpdate.userInfo {
                if let newState = userDataDict["animationState"]  as? PGLAnimationState  {
                    self?.setAnimation(newState , self!.toggleAnimationPauseBtyn)
                }
            }
        }
        publishers.append(cancellable!)


        cancellable = myCenter.publisher(for: PGLSaveStackAction)
            .sink() {
            [weak self]
            myUpdate in
            self?.saveStack()
        }
        publishers.append(cancellable!)

        cancellable = myCenter.publisher(for: PGLStackSavePerform)
            .sink() {
            [weak self]
            myUpdate in
                self?.basicSaveStackAction()
        }
        publishers.append(cancellable!)

    }

    // MARK: setup Metal
    fileprivate func loadMetalController() {
        if let myMetalControllerView = storyboard!.instantiateViewController(withIdentifier: "MetalController") as? PGLMetalController {
                // does the metalView extend under the navigation bar?? change constraints???
                //            myMetalControllerView.view.frame = self.view.bounds
            Logger(subsystem: LogSubsystem, category: LogNavigation).info("\( String(describing: self)) loadMetalController start" )
            addChild(myMetalControllerView)
                // tried to use NSLayoutConstraint instead of setting the frame..
            if let theMetalView = myMetalControllerView.view {
                theMetalView.translatesAutoresizingMaskIntoConstraints = false
                view.addSubview(theMetalView)
                view.bringSubviewToFront(theMetalView)
                metalController = myMetalControllerView  // hold the ref

                NSLayoutConstraint.activate([
                    theMetalView.topAnchor.constraint(equalTo: view.topAnchor),
                    theMetalView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                    theMetalView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                    theMetalView.centerYAnchor.constraint(equalTo: view.centerYAnchor),

                    theMetalView.widthAnchor.constraint(equalTo: view.widthAnchor ),

                ])

                myScaleFactor = theMetalView.contentScaleFactor
                myScaleTransform = CGAffineTransform(scaleX: myScaleFactor, y: myScaleFactor )
                myMetalControllerView.didMove(toParent: self)
                Logger(subsystem: LogSubsystem, category: LogNavigation).info("\( String(describing: self)) loadMetalController() completed" )
            }
            
        }
    }
    
    override func viewDidLoad() {
        // conversion to Metal based on Core Image Programming Guide
        // https://developer.apple.com/library/archive/documentation/GraphicsImaging/Conceptual/CoreImaging/ci_tasks/ci_tasks.html#//apple_ref/doc/uid/TP30001185-CH3-SW5
        // see Listing 1-7  Setting up a Metal view for Core Image rendering
        super.viewDidLoad()
//        Logger(subsystem: LogSubsystem, category: LogNavigation).info("\( String(describing: self) + "-" + #function)")
        Logger(subsystem: LogSubsystem, category: LogNavigation).info("viewDidLoad() \( String(describing: self) + "-" + #function)")

        installSliderDrawerAvoidanceIfNeeded()
//      view has been typed as MTKView in the PGLView subclass
//        and the view assigned in the setter of effectView var

        // [weak self]: filterStack is a stored closure property, so `{ self... }`
        // is a retain cycle (self -> filterStack -> closure -> self). releaseVars()
        // resets it, but instances that never hit releaseVars would leak otherwise.
        filterStack = { [weak self] in self?.appStack.outputOrViewFilterStack() }

        loadMetalController()
        // Notifications are registered in viewWillAppear and cancelled in
        // viewDidDisappear so that only the on-screen image controller responds
        // to NotificationCenter broadcasts. Off-screen instances stay silent.



        setMoreBtnMenu()
        setHelpBtnMenu()
//        addImageListBarButton()
        var iPad: Bool

        if splitViewController != nil  {
            iPad = !(splitViewController!.isCollapsed)
        } else {
            iPad = UIDevice.current.userInterfaceIdiom == .pad
        }
        // alternatively !(splitViewController?.isCollapsed
        if iPad  {
            // on iPhone the TwoColumnControllers have different buttons
            // to hook up for the menu
            // this fixes problem with memory leak  - too many ImageController instances
            setTemplateBtnMenu()
        }



        updateStackNameToNavigationBar()
        
        // Video
        RPScreenRecorder.shared().delegate = self


        // end video
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

         appStack.isImageControllerOpen = true
         appStack.activeImageController = self // the visible controller is the save target
        Logger(subsystem: LogSubsystem, category: LogNavigation).info("\( String(describing: self) + "-" + #function)")

        // first-startup help is NOT presented here: it would block the
        // PGLSplitViewController.requestStartupImage photo pick presentation.
        // PGLImageListPicker calls showStartupHelpIfNeeded() after the
        // startup pick (photo chosen or canceled) is dismissed.
//        Logger(subsystem: LogSubsystem, category: LogNavigation).info("\( self.appStack.parmControls)")
//        if traitCollection.userInterfaceIdiom == .phone {
//            // assumes that addPositionControl has created all the parmControls
//            // on iPhone they are added/removed as navigation occurs
//            // the iPhone segue navigation with the twoControllers creates multiple
//            // PGLImageControllers.. so add the parmControls as each imageController
//            // becomes visible..
//            // kind of yucky.. but the seque navigation bug forces this
//            for aControlView in appStack.parmControls {
//                view.addSubview(aControlView.value)
////                metalController?.view.addSubview(aControlView.value)
//
//            }
//        }


    }
    /// Show the first-startup help page. Called after the startup photo pick
    /// (photo chosen or canceled) has been dismissed so the help presentation
    /// does not conflict with the PHPicker presentation.
    /// Must be called with the view in the window hierarchy - presenting from
    /// viewDidLoad is silently dropped on iPhone.
    func showStartupHelpIfNeeded() {
        if ShowHelpOnOpen {
            // if the key does not exist then bool answers false
            helpBtnAction(helpBtn)
            // PGLHelpPageController will set to false after showing help
        }
    }

    func releaseVars() {
        Logger(subsystem: LogSubsystem, category: LogNavigation).info("\( String(describing: self) + "-" + #function)")
        parmController = nil

        selectedParmControlView = nil
        releaseNotifications() // reset

        removeMetalController()
        moreBtn.menu = nil // reset in the load.
        helpBtn.menu = nil


    }

    /// detach the metal controller child and its MTKView.
    /// Setting metalController = nil without removing the view left the old
    /// MTKView (and its constraint set) inside this controller's view;
    /// each viewWillAppear #loadMetalController then stacked another MTKView
    /// on top - offset image area after rotations and filter changes.
    /// Safe to call from viewDidDisappear - the navigation transition has completed.
    func removeMetalController() {
        metalController?.willMove(toParent: nil)
        metalController?.view.removeFromSuperview()
        metalController?.removeFromParent()
        metalController = nil
    }

    override func resetVars()
    {
        filterStack = { PGLFilterStack() }
        parmController = nil
        removeMetalController()
        tappedControl = nil
        panner = nil
        tapGesture = nil
        tap2Gesture = nil
        tappedControl = nil
        templateBtn = nil
        
        Logger(subsystem: LogSubsystem, category: LogNavigation).info("\( String(describing: self) + "-" + #function)")


    }

   override func releaseNotifications() {
       for aCancel in publishers {
           aCancel.cancel()
       }
       publishers = [any Cancellable]()
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // pause at the start of the push/pop transition - both image views are on screen
        // during the animation; the outgoing view keeps its last frame while it slides away.
        // A cancelled swipe-back calls viewWillAppear again, which resumes it.
        setMetalViewPaused(true)
        // leaving the screen ends any rect edit - the crop shows its output again
        rectController?.croppingFilter?.isEditingRect = false
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        appStack.isImageControllerOpen = false // selection of new image or image list is started

        // Option 2: unsubscribe while off-screen so NotificationCenter broadcasts
        // are not delivered to a controller the user cannot see. viewWillAppear
        // re-registers when this controller becomes visible again.
        releaseNotifications()
        removeGestureRecogniziers()

        Logger(subsystem: LogSubsystem, category: LogNavigation).info("\( String(describing: self) + "-" + #function)")
    }

    /// Stop drawing while another screen covers this one. On iPhone the filter screen's
    /// view stays in the window under a pushed parm screen; both MTKViews share the one
    /// Renderer, so the covered view kept drawing and every frame flipped RenderTargetSize
    /// between the two drawable sizes (re-pushing all parms each time).
    func setMetalViewPaused(_ paused: Bool) {
        guard let compactMetalView = metalController?.view as? MTKView else { return }
        compactMetalView.isPaused = paused
    }

        // MARK: RPPreviewViewControllerDelegate
    func previewControllerDidFinish(_ previewController: RPPreviewViewController) {
        NSLog("previewControllerDidFinish...")
        self.dismiss(animated: true, completion: nil)
        // Indicates that the preview view controller is ready to be dismissed.

//        myVideoPreview.dismiss(animated: true,completion: nil )
    }

    func previewController(myVideoPreview: RPPreviewViewController, didFinishWithActivityTypes: Set<String>) {
        // static let saveToCameraRoll: UIActivity.ActivityType
        NSLog("video recording previewController didFinish...")
        myVideoPreview.dismiss(animated: true, completion: nil)
    }

//    override func didReceiveMemoryWarning() {
//        super.didReceiveMemoryWarning()
//        // Dispose of any resources that can be recreated.
//    }


    // MARK: parmUI
    func addParmControls() {
        if appStack.parmControls.count > 0 {
//            NSLog("PGLImageController should remove old parm buttons")
            removeParmControls()
        }
        for attribute in appStack.parms {
            // should use the attribute methods isPointUI() or isRectUI()..
            // testing only on attributeType  misses CIAttributeTypeOffset & CIVector combo in
            // CINinePartStretched attribute inputGrowAmount
            /*CINinePartStretched category CICategoryDistortionEffect NOT UI Parm attributeName= Optional("inputGrowAmount") attributeDisplayName= Optional("Grow Amount") attributeType=Optional("CIAttributeTypeOffset") attributeClass= Optional("CIVector")
             */
            // also var parms =  [String : PGLFilterAttribute]() // string index by attributeName
            // attribute is actuallly the value of the tuple in parms
            let parmAttribute = attribute.value
                if parmAttribute.isPointUI() {
                    addPositionControl(attribute: parmAttribute)
                }
                if parmAttribute.isRectUI() {
                    if let rectAttribute = parmAttribute as? PGLAttributeRectangle {
                            addRectControl(attribute: rectAttribute)
                            setRectTintAndCornerViews(attribute: rectAttribute)

                    //rectController!.view.isHidden = false   // constraints still work?
                    }
                }
            if parmAttribute.isTextInputUI() {
                addTextInputControl(attribute: parmAttribute)
            }
        }
    }

    func hideParmControls() {
        // restore from delete in R83.07
        // was it a testing change that was committed??

        //  R83.07 removed blank toolbar after filter pick on the iPhone. Storyboard changes: Main Filter Controller setting hidesBottomBarWhenPushed="YES". Same on ParmSettingsViewController, Parm Image Controller, Filter Image Controller, Stack Image Container Controller. Logging changes to track navigation
        Logger(subsystem: LogSubsystem, category: LogCategory).debug("\( String(describing: self) + "-" + #function)")
        hideSliders()
        // leave video button alone.. maybe hidden or visible
//        if appStack.videoMgr.videoState != .None
//            { hideVideoPlayBtn() }
        panner?.isEnabled = false
//        Logger(subsystem: LogSubsystem, category: LogCategory).debug("hide all controls hide = true")
        toggleViewControls(hide: true, uiTypeToShow: nil )
            // toggle all view controls to hide
        parmSlider?.isHidden = true

    }



    func showRectInput(aRectInputFilter: PGLRectangleFilter) {
        guard let thisRectController = rectController
        else { return }

        thisRectController.croppingFilter = aRectInputFilter
//        thisRectController.thisCropAttribute = aRectInputFilter.cropAttribute
        showRectView(setIsHidden: false)
        
    }

    func toggleViewControls(hide: Bool, uiTypeToShow: AttrUIType?) {
        // hide == true hides every parm control.
        // hide == false shows only the controls whose uiType matches uiTypeToShow (nil matches every type),
        // deferring to shouldHidePosition(userSelected:) to decide whether an individual control is shown.
        // gradientCornerUI controls act as one group, not individually: they all show together
        // whenever the currently targeted attribute is a corner, and all hide otherwise -
        // since PGLTriangleGradientFilter and PGL4SidedGradientFilter need every corner handle
        // visible at once to let the user drag any of them.
        let cornerIsSelected = appStack.targetAttribute?.isGradientCorner() ?? false

        for nameAttribute in appStack.parms {
            let parmAttribute = nameAttribute.value
            let parmView = appStack.parmControls[nameAttribute.key]

            if parmAttribute.isRectUI() {
                if hide {
                    if parmAttribute is PGLAttributeRectangle {
                        hideRectControl()
                    }
                } else if (uiTypeToShow == nil) || (uiTypeToShow == parmAttribute.attributeUIType()) {
                    hideRectControl()
                }
                continue
            }

            if hide {
                if parmAttribute.isPointUI() || parmAttribute.isTextInputUI() {
                    parmView?.isHidden = true
                    NSLog(#function +  " hide  \(nameAttribute.key)" )
                }
                continue
            }

            // hide == false: showing controls
            if parmAttribute.isGradientCorner() {
                parmView?.isHidden = !cornerIsSelected
                continue
            }

            guard (uiTypeToShow == nil) || (uiTypeToShow == parmAttribute.attributeUIType())
            else { continue }

            NSLog(#function +  " hide false \(nameAttribute.key)" )
            let isSelected = (appStack.targetAttribute === parmAttribute)
            parmView?.isHidden = parmAttribute.shouldHidePosition(userSelected: isSelected)
        } // end for appStack.parm

        // leave video buttons in current state hidden or visible
//            appStack.setVideoBtnIsHidden(hide: hide)

    } // end toggleViewControls(hide:..)


    func removeParmControls() {
        // should use the attribute methods isPointUI() or isRectUI()..
        for nameAttribute in appStack.parms {
            let parmAttribute = nameAttribute.value

            if parmAttribute.isPointUI() || parmAttribute.isTextInputUI() {

                let parmView = appStack.parmControls[nameAttribute.key]
                if parmAttribute.isTextInputUI() {
                    if let textInputField = parmView as? UITextField {
//                        NSLog("ImageController removeParmControls on textField -- end editing?")
//                    textInputField.endEditing(true)
                    // end editing should cause resignFirstResponder and keyboard disappears
                   textInputField.resignFirstResponder()
                    }
                }
                parmView?.gestureRecognizers?.forEach { parmView?.removeGestureRecognizer($0) }
                parmView?.removeFromSuperview()
                appStack.parmControls.removeValue(forKey: nameAttribute.key)
                }
//                    NSLog("PGLImageController #removeParmControls removed parm \(String(describing: nameAttribute.value.attributeName))" )

                if parmAttribute.isRectUI() {
                    if parmAttribute is PGLAttributeRectangle {
                            hideRectControl()
                        }

//                    NSLog("PGLImageController #removeParmControls is skipping parm \(String(describing: nameAttribute.value.attributeName))" )
                }
//                if parmAttribute.isTextInputUI() {
//                    let parmView = parmTextControls[nameAttribute.key]
//                    parmView?.removeFromSuperview()
//                    parmTextControls.removeValue(forKey: nameAttribute.key)
//                }
//                appStack.removeVideoButtons()

        }
        Logger(subsystem: LogSubsystem, category: LogCategory).debug("PGLImageController removeParmControls completed")

    }
/// add circlePoint UI for vector parm value changes
/// adds subview for drag to new value of the vector
    func addPositionControl(attribute: PGLFilterAttribute) {

        if let positionVector = attribute.getVectorValue() {
            // fails if no vector
            let newSize = CGSize(width: 60.0, height: 60.0)
            Logger(subsystem: LogSubsystem, category: LogNavigation).info("\( String(describing: self)) addPositionControl start" )
            Logger(subsystem: LogSubsystem, category: LogNavigation).info("\( String(describing: self.metalController)) " )

            let newView = UIImageView(image: crossPoint)
            newView.bounds.size = newSize

            // initial disabled look
            // changed in #togglePosition(theControlView:
            // to enabled look
            newView.applyPositionMarkerLook(selected: false)
            newView.isUserInteractionEnabled = true

            view.addSubview(newView)
        //    metalController?.view.addSubview(newView)
   // should the metalView receive the .addSubView
            setPositionTapRecognizer(view: newView)

            appStack.parmControls[attribute.attributeName!] = newView
            newView.isHidden = true

            // addPositionControl runs during initial column setup, before this view
            // controller's view is actually installed in a window - view.bounds still
            // reports its pre-layout (full-container) size at this point, so the
            // proportional image/control split hasn't taken effect yet. Defer the actual
            // placement to the next run loop turn, by which point the navigation/embed
            // transaction has completed and view.bounds reflects the real, laid-out size.
            DispatchQueue.main.async { [weak self, weak newView] in
                guard let self, let newView else { return }
                self.view.window?.layoutIfNeeded()
                let viewSize = self.view.bounds.size
                let centerPoint = attribute.mapVector2Point(vector: positionVector, viewSize: viewSize)
                newView.center = centerPoint
                Logger(subsystem: LogSubsystem, category: LogParms).info(" addPositionControl at \(String(describing: centerPoint))" )
            }
        }
        else {
            Logger(subsystem: LogSubsystem, category: LogCategory).error("PGLImageController #addPositionControl fails on no vector value ")}
    }

    func setPositionTapRecognizer(view: UIView) {
        let tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(positionControlTapped(_:)))
        tapRecognizer.numberOfTapsRequired = 1
        view.addGestureRecognizer(tapRecognizer)
    }

    @objc func positionControlTapped(_ sender: UITapGestureRecognizer) {
        guard let tappedView = sender.view else { return }

        // Reverse-lookup the attribute name from the tapped position control view
        guard let attributeName = appStack.parmControls.first(where: { $0.value === tappedView })?.key
        else { return }

        // Highlight the tapped control and dim all others
        highlight(viewNamed: attributeName)

        // Select the corresponding row in the parm controller table
        if let parmController = parmController {
            for (section, sectionAttributes) in parmController.filterParms.enumerated() {
                for (row, attribute) in sectionAttributes.enumerated() {
                    if attribute.attributeName == attributeName {
                        let indexPath = IndexPath(row: row, section: section)
                        parmController.activateEmptyRow(parmRow: indexPath)
                        return
                    }
                }
            }
        }
    }

    func addTextInputControl(attribute: PGLFilterAttribute) {
        // similar to addPositionControl adds text input box for
            // CIAttributedTextImageGenerator inputText,
            // CIAztecCodeGenerator inputMessage
            // CICode128BarcodeGenerator  inputMessage
            // CIPDF417BarcodeGenerator  inputMessage
            // CIQRCodeGenerator  inputMessage
            // CITextImageGenerator inputText inputFontName
        //
        let fieldWidth = 200.0
        let fieldHeight = 30.0

        var centerPoint: CGPoint
        let textValue = attribute.getValue() as? String // need to put implementations in the above classes
        // put in the center of the control
        let imageControllerView = view


        centerPoint = (imageControllerView!.center)

        centerPoint.y = (centerPoint.y / 2) - (fieldHeight/2.0)
        centerPoint.x = (centerPoint.x / 2) - (fieldWidth/2.0)
        let boxSize = CGSize(width: fieldWidth, height: fieldHeight)
        let boxFrame = CGRect(origin: centerPoint, size: boxSize)

        let inputView = UITextField(frame: boxFrame)
        inputView.borderStyle = UITextField.BorderStyle.bezel
        inputView.placeholder = textValue
        inputView.backgroundColor = UIColor.systemBackground
//        inputView.isOpaque = true
        if traitCollection.userInterfaceIdiom == .phone {
            // on the iPHone layout
            inputView.delegate = self
        } else {
            inputView.delegate = parmController }
//        NSLog("addTextInputControl textDelegate = \(String(describing: inputView.delegate))")

        imageControllerView!.addSubview(inputView)
        appStack.parmControls[attribute.attributeName!] = inputView
            // on iPHone need to move up to avoid getting hidden by the keyboad
        let margins = view.layoutMarginsGuide
         NSLayoutConstraint.activate([
//            inputView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
//            inputView.topAnchor.constraint(greaterThanOrEqualToSystemSpacingBelow: margins.topAnchor, multiplier: 0.0),
            inputView.topAnchor.constraint(lessThanOrEqualTo: margins.topAnchor, constant: 60) ,
            inputView.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, multiplier: 0.66, constant: 0)
                                    ])
        inputView.isHidden = true
//        NSLog("addTextInputControl attributeValue = \(textValue)")

        addTextChangeNotification(textAttributeName: attribute.attributeName!)
    }

    // MARK: rectangle
    var rectController: PGLRectangleController?




    func cropAction(rectAttribute: PGLAttributeRectangle) {

        // assumes RectController is setup
        guard let metalView = metalController?.view,
              let newFrame = rectController?.panEnded(startPoint: self.startPoint, newPoint: self.endPoint, inView: metalView)
            else { return }
        // panEnded answers the overlay frame (view points in this view) after a move or resize.
        // The filter mapping converts it to canvas units - the same mapping that placed it.
        rectAttribute.commitOverlay(viewRect: newFrame, viewSize: view.bounds.size)

    }


    func addRectControl(attribute: PGLAttributeRectangle) {
        // may remove this method if the type conversion is not needed to get the
        // correct super or subclass implementation of #controlImageView()
        // combine with addPositionControl


            // display the rect with corners for crop move and resize
        if rectController == nil {
            rectController =  storyboard!.instantiateViewController(withIdentifier: "RectangleController") as? PGLRectangleController
        }

    }
    func setRectTintAndCornerViews(attribute: PGLAttributeRectangle) {
        if rectController != nil
            {  let newInsetRectFrame = attribute.overlayViewRect(viewSize: self.view.bounds.size)
                // the overlay shows the attribute value (or its pending edit) through the filter mapping
            attribute.filterRect = newInsetRectFrame

            rectController!.view.frame = newInsetRectFrame
            rectController!.scaleTransform = myScaleTransform
                // .concatenating(glkScaleTransform) // for mapping the rect vector to the image coordinates
                // combines the scaleFactor of 2.0 with the ULO flip for applying the crop to the glkImage

            Logger(subsystem: LogSubsystem, category: LogCategory).debug("PGLImageController #setRectTintAndCornerViews rectController.scaleTransform = \(String(describing: self.rectController!.scaleTransform))")

            Logger(subsystem: LogSubsystem, category: LogCategory).debug("PGLImageController #setRectTintAndCornerViews rectController.view.frame inset from bounds = \(self.view)")
            NSLog("PGLImageController #setRectTintAndCornerViews rectController.view.frame now = \(newInsetRectFrame)")
            let rectCropView = rectController!.view!
            view.addSubview(rectCropView)
            appStack.parmControls[attribute.attributeName!] = rectCropView
                //parmControls = [String : UIView]() - string index by attributeName
            rectCropView.isHidden = true

            // there are constraint errors reported from here..


            // next is not needed??
            for aCorner in rectController!.controlViewCorners {
                if let thisCorner = aCorner {
                    rectCropView.bringSubviewToFront(thisCorner)
//                    NSLog("PGLImageController #addRectControls to front \(thisCorner)")

                }
                view.bringSubviewToFront(rectCropView)
            }
        }
        

    }
    func showRectView(setIsHidden: Bool) {

        if rectController != nil {
//            NSLog("PGLImageController #showCropTintViews isHidden changing to \(setIsHidden)")
            rectController!.view.isHidden = setIsHidden
            rectController!.setCorners(isHidden: setIsHidden)
            // a crop shows its uncropped input while the overlay is open
            rectController!.croppingFilter?.isEditingRect = !setIsHidden

        }
        else {
            Logger(subsystem: LogSubsystem, category: LogCategory).error ("PGLImageController #showCropTintViews rectController = nil - corners NOT SET for isHidden = \(setIsHidden)")
        }
    }

    func hideRectControl() {
        showRectView(setIsHidden: true)
        if rectController != nil {
            rectController!.view.isHidden = true
        }
    }

// MARK: Sliders
    func showSliderControl(attribute: PGLFilterAttribute)  {
        hideSliders() // start with all hidden

        switch attribute {
            case let aColorAttribute as PGLFilterAttributeColor:

                taggedSliders[SliderColor.Alpha.rawValue]?.setValue(Float(aColorAttribute.alpha), animated: false )
                taggedSliders[SliderColor.Blue.rawValue]?.setValue(Float(aColorAttribute.blue ), animated: false )
                taggedSliders[SliderColor.Green.rawValue]?.setValue(Float(aColorAttribute.green), animated: false )
                taggedSliders[SliderColor.Red.rawValue]?.setValue(Float(aColorAttribute.red), animated: false )

                for aSlider in sliders {
                    aSlider.isHidden = false
                    view.bringSubviewToFront(aSlider)
            }

            case _ as PGLFilterAttributeAngle:
                if let numberValue = attribute.getNumberValue()?.floatValue {
                    parmSlider?.maximumValue = attribute.sliderMaxValue! // init to 2pi Radians
                    parmSlider?.minimumValue = attribute.sliderMinValue!  // init to 0.0
                    parmSlider?.setValue( numberValue, animated: false )
                }
                parmSlider.isHidden = false
                 view.bringSubviewToFront(parmSlider)
//            case let rectAttribute as PGLFilterAttributeRectangle:
//                NSLog("Should not hit this case where addSlider control called for a rectangle attribute")
            case _ as PGLFilterAttributeAffine:
                parmSlider?.maximumValue = 2 *  Float.pi  // this is the rotation part of the Affine
                parmSlider?.minimumValue = 0.0
                parmSlider?.isHidden = false
                view.bringSubviewToFront(parmSlider)
            default: if let numberValue = attribute.getNumberValue()?.floatValue {
                    parmSlider?.maximumValue = attribute.sliderMaxValue ?? 100.0
                    parmSlider?.minimumValue = attribute.sliderMinValue ?? 0.0
                    parmSlider?.setValue( numberValue, animated: false )
                    }
                    else { // sort of assuming angle.. need to explore this else statement further
                        parmSlider?.maximumValue = 2 *  Float.pi  // assuming this is for angle radians - see Straighten Filter
                        parmSlider?.minimumValue = 0.0
                        // defaults value to 0.0

                    }

                parmSlider?.isHidden = false
                guard parmSlider != nil
                    else {return}
                view.bringSubviewToFront(parmSlider)
//            NSLog("PGLImageController addSliderControl \(attribute.description)")
//            NSLog("slider min = \(parmSlider.minimumValue) max = \(parmSlider.maximumValue) value = \(parmSlider.value)")

        }



    }

    func hideSliders() {
        if let mySliderControls = sliders {
            for aSlideControl in mySliderControls {
                aSlideControl.isHidden = true
            }
        }
    }

    @objc func buttonWasPressed(_ sender: UIButton , forEvent: UIEvent) {
        if let buttonIndex = appStack.parmControls.firstIndex(where: { $0.value.tag == sender.tag } )
       {
            let matchedAttributeName = appStack.parmControls[buttonIndex].key
            _ = appStack.parms[matchedAttributeName]
//        NSLog("PGLImageController #buttonWasPressed attribute = \(String(describing: matchedAttribute))")
        }
    }

}

extension PGLImageController: UIGestureRecognizerDelegate {

    /// the point parm pan moves the selected marker to the finger anywhere in the view -
    /// a drag on the jog wheel must not move the marker
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if let wheel = jogWheel, !wheel.isHidden,
           let touchedView = touch.view, touchedView.isDescendant(of: wheel) {
            return false
        }
        return true
    }

    // MARK: Sliders


    func colorSliderValueDidChange(_ sender: UISlider) {

        // from the imageController sliderValueDidChange
        //        NSLog("PGLSelectParmController #sliderValueDidChange to \(sender.value)")
        let senderIndex: Int = Int(sender.tag)
        if let colorAttribute = appStack.targetAttribute as? PGLFilterAttributeColor {
            if let aColor = SliderColor(rawValue: senderIndex) {
                let sliderValue = (CGFloat)(sender.value)
                colorAttribute.setColor(color: aColor , newValue: sliderValue  )
//                attributeValueChanged()
                view.setNeedsDisplay()
            }
        }
    }

    func sliderValueDidChange(_ sender: UISlider) {

        // slider in the imageController on the image view
        if let target = appStack.targetAttribute {
//          NSLog("PGLSelectParmController #sliderValueDidChange target = \(target) value = \(sender.value)")
            target.uiIndexTag = Int(sender.tag)
                // multiple controls for attribute distinguished by tag
                // color red,green,blue for single setColor usage

            target.set(sender.value)
        } 


//        attributeValueChanged()
        view.setNeedsDisplay()
    }

        // MARK: Gestures


        func setGestureRecogniziers() {
            if tapGesture == nil {
                tapGesture = UITapGestureRecognizer(target: self, action: #selector(PGLImageController.userSingleTapAction ))
                if tapGesture != nil {
                    tapGesture?.numberOfTapsRequired = 1
                    view.addGestureRecognizer(tapGesture!)
                }
            }
            if tap2Gesture == nil {
                tapGesture = UITapGestureRecognizer(target: self, action: #selector(PGLImageController.userDoubleTapAction ))
                if tapGesture != nil {
                    tapGesture?.numberOfTapsRequired = 2
                    view.addGestureRecognizer(tapGesture!)
                }
            }
            if (tap2Gesture != nil) && (tapGesture != nil) {
                tapGesture!.shouldRequireFailure(of: tap2Gesture!)
            }

            if panner != nil {
                NSLog("PGLImageController  SKIP #setGestureRecogniziers, panner exists")
                return
                // it is already set
            }
            panner = UIPanGestureRecognizer(target: self, action: #selector(PGLImageController.panAction(_:)))
            if panner != nil {
                NSLog("PGLImageController #setGestureRecogniziers")
                panner!.delegate = self
                    // ignores touches on the jog wheel - see gestureRecognizer(_:shouldReceive:)
                view.addGestureRecognizer(panner!)
                panner!.isEnabled = false
            }

        }


        func removeGestureRecogniziers() {

            if panner != nil {
//                NSLog("PGLImageController #removeGestureRecogniziers")
                view.removeGestureRecognizer(panner!)
                panner?.removeTarget(self, action: #selector(PGLImageController.panAction(_:)) )
                panner = nil
            }
            if tapGesture != nil {
                view.removeGestureRecognizer(tapGesture!)
                tapGesture!.removeTarget(self, action: #selector(PGLImageController.userSingleTapAction ))
                tapGesture = nil
            }
            if tap2Gesture != nil {
                view.removeGestureRecognizer(tap2Gesture!)
                tap2Gesture!.removeTarget(self, action: #selector(PGLImageController.userDoubleTapAction ))
                tap2Gesture = nil
            }


        }
    func panMoveChange( endingPoint: CGPoint, parm: PGLFilterAttribute) {

        // add move or resize mode logic
        // delta logic - the startPoint is just the previous change method endingPoint
        // also note that startPoint is an instance var. should be parm also, like the ending point??

        switch parm {
        case  _ as PGLAttributeRectangle:
             if rectController != nil {
                rectController!.movingChange(startPoint: startPoint, newPoint: endingPoint, inView: view)
                view.setNeedsLayout()

            }
        default:
            tappedControl?.center = endingPoint // this makes the screen update for point
//            parm.movingChange(startPoint: startPoint, newPoint: endingPoint, inView: (myimageController?.view)!)

            parm.set(parm.mapPoint2Vector(point: endingPoint, viewSize: view.bounds.size))
            if parm is PGLAttributeVectorExpand, let clampedVector = parm.getVectorValue() {
                // tone curve points are clamped to the image - keep the marker on the clamped point
                tappedControl?.center = parm.mapVector2Point(vector: clampedVector, viewSize: view.bounds.size)
            }

        }
        // make the display show this
    }


    func panEnded( endingPoint: CGPoint, parm: PGLFilterAttribute) {
            if let rectAttribute = parm as? PGLAttributeRectangle {
                // keep the dragged overlay frame as the pending edit until OK
                if let overlayFrame = rectController?.view.frame {
                    rectAttribute.setPendingOverlay(viewRect: overlayFrame, viewSize: view.bounds.size)
                }
                return
            }

            let newVector = parm.mapPoint2Vector(point: endingPoint, viewSize: view.bounds.size)
            parm.set(newVector)
            (parm as? PGLFilterAttributeVector)?.rebaseVary()
                // a varying point continues from where it was dragged
//        NSLog("PGLImageController #panEnded endingPoint = \(endingPoint)")
//        NSLog("PGLImageController #panEnded newVector = \(newVector)")

    }

    @objc func panAction(_ sender: UIPanGestureRecognizer) {


        // should enable only when a point parm is selected.
        let gesturePoint = sender.location(in: view)
        // this changing as an ULO - move down has increased Y

//        NSLog("panAction changed gesturePoint = \(gesturePoint) " )

        // expected that one is ULO and the other is LLO point
        let tappedAttribute = appStack.targetAttribute
        if tappedAttribute?.isLinkTarget ?? false {
            // a linked center follows its master - do not drag it
            return
        }

        switch sender.state {

        case .began: startPoint = gesturePoint
            endPoint = startPoint // should be the same at began
//         NSLog("panAction began gesturePoint = \(gesturePoint)")
//         NSLog("panAction began tappedControl?.frame.origin  = \(String(describing: tappedControl?.frame.origin))")
                if selectedParmControlView != nil {
                    tappedControl = selectedParmControlView
//                 NSLog("panAction began startPoint = \(startPoint)")
                    if (tappedAttribute as? PGLAttributeRectangle) != nil {
                        if let activeRectController = rectController {
                            let tapLocation = sender.location(in: selectedParmControlView)  // not the same as the location in the myimageController.view
                            if activeRectController.hitTestCorners(location: tapLocation, controlView: selectedParmControlView!) != nil {
//                                NSLog("PGLSelectParmController #panAction found hit corner = \(tappedCorner)")

                            }
                        }
                    }


                }

        case .ended:
                endPoint = gesturePoint
                if tappedAttribute != nil {panEnded(endingPoint:  endPoint, parm: tappedAttribute!) }
                tappedControl = nil

        case .changed:
                    startPoint = endPoint // of last changed message .. just process the delta
                    endPoint = gesturePoint
                    tappedControl?.center = gesturePoint
                    if tappedAttribute != nil {panMoveChange(endingPoint:  endPoint, parm: tappedAttribute!) }

//           NSLog("panAction changed NOW tappedControl?.frame.origin  = \(String(describing: tappedControl?.frame.origin))")
            case .cancelled, .failed:
                tappedControl = nil

            case .possible: break
            default: break
        }
    }

// MARK: Video Controls
    /// add Play button - initially hidden
    func addVideoControls() -> UIButton {
        // similar to addPositionControl(attribute:
        // assumes that imageAttribute has video input

        let playButton = UIButton()

        let playSymbol = UIImage(systemName: "play.circle")
        playButton.setImage(playSymbol, for: .normal)
        let buttonFactor = 4.0
        let buttonMultiplier = 1/buttonFactor
        let symbolPoints = (view.frame.height)/buttonFactor
        playButton.setPreferredSymbolConfiguration(UIImage.SymbolConfiguration(pointSize: symbolPoints), forImageIn: .normal)
        playButton.isOpaque = true

        playButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(playButton)
        
        NSLog("\(String(describing: self)) \(String(describing: view)) \(playButton)")

        // all videos will share the same video prefix
//        let videoParmKey = kBtnVideoPlay + self.description


        // set existing buttons to newHideState
//        appStack.setVideoBtnIsHidden(hide: newHideState)

        // set the new button to same state & add to parmControls
        playButton.isHidden = appStack.videoMgr.hideBtnState()


        NSLayoutConstraint.activate([

            playButton.widthAnchor.constraint(equalTo: view.widthAnchor, multiplier: buttonMultiplier),
            playButton.heightAnchor.constraint(equalTo: view.heightAnchor, multiplier: buttonMultiplier),
//            playButton.centerXAnchor.constraint(lessThanOrEqualTo: view.centerXAnchor, constant: -symbolPoints),
            playButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            playButton.centerYAnchor.constraint(equalTo: view.centerYAnchor)

        ])
        playButton.addTarget(self, action: #selector(playVideoBtnClick), for: .touchUpInside)

//        let repeatButton = UIButton()
//        let repeatSymbol = UIImage(systemName: "repeat.circle")
//        repeatButton.setImage(repeatSymbol, for: .normal)

        // resize and center
        // button frame, center = ??
        return playButton


    }

    func removeVideoControl(aVideoButton: UIButton) {

        aVideoButton.removeTarget(self, action: #selector(playVideoBtnClick), for: .touchUpInside)
        aVideoButton.removeFromSuperview()
    }

    @objc func playVideoBtnClick() {
        NSLog("\(String(describing: self.description)) notify playVideoBtnClick ")
        let notification = Notification(name: PGLPlayVideo)
        NotificationCenter.default.post(name: notification.name, object: self, userInfo: [ : ])
    }

//    fileprivate func hideVideoPlayBtn() {
//            // hide the play button now after clicking to run
//        appStack.videoMgr.setStartStop(newState: .Running)
//
//
//    }
    
    func stopVideoAction() {
        
//        let notification = Notification(name: PGLStopVideo)
//        NotificationCenter.default.post(name: notification.name, object: self, userInfo: [ : ])
//        appStack.videoMgr.setStartStop(newState: .Pause)
//
//        NSLog("\(String(describing: self.description)) notify stopVideoAction ")



    }

    @objc func userSingleTapAction(sender: UITapGestureRecognizer) {
            // double tap is required to fail before the single tap is tested
            // single tap in the button area will stop the video
        switch appStack.videoMgr.videoState {
            case .Running :
                // stop the video
                let theTapPoint =  sender.location(in: view)
                if let theVideoButton = appStack.videoMgr.startStopButtons[self] {
                    if theVideoButton.frame.contains(theTapPoint) {
                        stopVideoAction()
                    }
                }
            default:
                return
        }
    }

    @objc func userDoubleTapAction(sender: UITapGestureRecognizer) {
        // double tap is required to fail before the single tap is tested
        // a double tap in the button will still stop the video
        switch appStack.videoMgr.videoState {
            case .Running :
                // stop the video
                let theTapPoint =  sender.location(in: view)
                if let theVideoButton = appStack.videoMgr.startStopButtons[self] {
                    if theVideoButton.frame.contains(theTapPoint) {
                        stopVideoAction()
                    }
                    else {
                        // double tap not on the button
                        fullScreenImage()
                    }
                } else {
                    fullScreenImage()
                }
            default:
                // two taps and no video running
                // open a dialog full screen on the imageController
                fullScreenImage()
                return
        }
    }


}

extension PGLImageController {
    // fullScreen code

    func fullScreenImage() {
        if appStack.viewerStack.isEmptyStack() {
            return
        }
        // to turn off iPhone fullScreen just return
//        if traitCollection.userInterfaceIdiom == .phone {
//            return
//        }
        guard let newImageController = storyboard?.instantiateViewController(withIdentifier: "MetalController") as? PGLMetalController
        else {return }
        newImageController.isFullScreen = true

        // The compact MTKView is paused by viewWillDisappear (setMetalViewPaused)
        // when the fullscreen controller is presented, and resumed by viewWillAppear
        // on dismiss - both views share the one Renderer, so only one may draw.
//        NSLog("\(self.debugDescription) " + #function)
//        NSLog("newImageController = \(newImageController.debugDescription)")
        // turns on gesture recogniziers to dismiss, zoom, pan

//        let nav = UINavigationController(rootViewController: newImageController)
//                nav.modalPresentationStyle = .fullScreen
        newImageController.modalPresentationStyle = .fullScreen
        self.navigationController?.present(newImageController, animated: true)
//       present(newImageController, animated: true )
    }
}

//extension UIImage {
//  class func image(from layer: CALayer) -> UIImage? {
//    UIGraphicsBeginImageContextWithOptions(layer.bounds.size,
//  layer.isOpaque, UIScreen.main.scale)
//
//    defer { UIGraphicsEndImageContext() }
//
//    // Don't proceed unless we have context
//    guard let context = UIGraphicsGetCurrentContext() else {
//      return nil
//    }
//
//    layer.render(in: context)
//    /* UIGraphicsGetImageFromCurrentImageContext()
//       You should call this function only when a bitmap-based graphics context is the current graphics context. If the current context is nil or was not created by a call to UIGraphicsBeginImageContext(_:), this function returns nil.
//        */
//
//    return UIGraphicsGetImageFromCurrentImageContext()
//  }
//}
//

