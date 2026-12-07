//
//  PGLStackController.swift
//  Glance
//
//  Created by Will on 5/22/19.
//  Copyright © 2019 Will. All rights reserved.
//

import UIKit
import Photos
import os
import Combine
import SwiftUI

let PGLUpdateSplitView = NSNotification.Name(rawValue: "PGLUpdateSplitView")
let PGLSaveStackAction = NSNotification.Name(rawValue: "PGLSaveStackAction")

class PGLStackController: UITableViewController, UINavigationControllerDelegate, UIPopoverPresentationControllerDelegate, UIAdaptivePresentationControllerDelegate {
    // tableview of the filters in the stack
    // opens on cell select the masterFilterController to pick new filter
    // on cell select opens parmController to change filter parms
    // swipe cell Link feeds the filter output to image inputs of later filters
    // edit order by drag or delete a filter in the edit mode

    var appStack: PGLAppStack!
    var filterShiftBtn: UIBarButtonItem!
//    var filterShiftImage: UIBarButtonItem!
    var upChevronBtn: UIBarButtonItem!
    var downChevronBtn: UIBarButtonItem!
    var toolBarSpacer: UIBarButtonItem!

    var longPressGesture: UILongPressGestureRecognizer!
    var longPressStart: IndexPath?
    var segueStarted = false  // set to true during prepareFor segue

    var saveStackHostingController: UIViewController?
    var myButtonHeader: PGLEffexButtonsHeader?

    var publishers = [any Cancellable]()
    var cancellable: (any Cancellable)?

    override var undoManager: UndoManager? {
           // Return a shared or per-document undo manager
        if let myAppStack = appStack {
            return myAppStack.appStackUndoManager }
        else {
             return  super.undoManager
            }
       }

    var runTimeSeconds: Int = 0 {
        didSet {
            appStack.runTimeSeconds = runTimeSeconds
        }
    }

    enum StackSections: Int {
        case header = 0
        case filters = 1
    }

    // MARK: View LifeCycle

    
    override func viewDidLoad() {
        super.viewDidLoad()
        Logger(subsystem: LogSubsystem, category: LogNavigation).info("\( String(describing: self) + "-" + #function)")

        if #available(iOS 26.0, *) {
            // Keep the top row crisp. The default soft scroll-edge effect blurs
            // the first table row where it sits under the translucent navigation bar.
            tableView.topEdgeEffect.isHidden = true
        }

        // Inside PGLTwoColumnSplitController's glass drawer: clear the table's
        // own opaque background so the glass material behind it is visible.
        if parent is PGLTwoColumnSplitController {
            tableView.backgroundColor = .clear
            tableView.backgroundView = nil
        }

        guard let myAppDelegate =  UIApplication.shared.delegate as? AppDelegate
            else {
            Logger(subsystem: LogSubsystem, category: LogCategory).fault ("PGLStackController viewDidLoad fatalError(AppDelegate not loaded")
            return
        }

        appStack = myAppDelegate.appStack

        // Uncomment the following line to preserve selection between presentations
         self.clearsSelectionOnViewWillAppear = false

        // Uncomment the following line to display an Edit button in the navigation bar for this view controller.



        let myCenter =  NotificationCenter.default
        cancellable = myCenter.publisher(for:  PGLHideParmControlsOnFilterChange)
            .sink() { [weak self]
                myUpdate in
                guard let self = self else { return } // a released object sometimes receives the

                Logger(subsystem: LogSubsystem, category: LogNavigation).info( "PGLStackController  notificationBlock PGLHideParmControlsOnFilterChange")

                self.updateDisplay()
            }
        publishers.append(cancellable!)

        let stackChangePublisher = myCenter.publisher(for: PGLStackChange, object: nil)
        let updateSplitViewPublisher = myCenter.publisher(for: PGLUpdateSplitView, object: nil)
        cancellable = Publishers.Merge(stackChangePublisher, updateSplitViewPublisher)
            .sink() { [weak self]
            myUpdate in
            Logger(subsystem: LogSubsystem, category: LogNavigation).info( "PGLStackController  notificationBlock PGLStackChange")

            guard let self = self else { return } // a released object sometimes receives the notification
                          // the guard is based upon the apple sample app 'Conference-Diffable'

            self.appStack = myAppDelegate.appStack
            self.updateDisplay()
        }
        publishers.append(cancellable!)


        cancellable = myCenter.publisher(for:  PGLSelectActiveStackRow)
            .sink() { [weak self]
            myUpdate in
            Logger(subsystem: LogSubsystem, category: LogNavigation).info("PGLStackController  notificationBlock PGLSelectActiveStackRow")
            guard let self = self else { return } // a released object sometimes receives the notification

            self.selectActiveFilterRow()
        }
        publishers.append(cancellable!)

        cancellable = myCenter.publisher(for:  PGLStackStartSave)
            .sink() { [weak self]
                myUpdate in
                self?.presentSaveStackSheet()
        }
        publishers.append(cancellable!)

        updateNavigationBar()
        setLongPressGesture()

        // Not `splitViewController?.isCollapsed` here: at cold launch this
        // viewDidLoad runs before the split view has resolved its initial
        // collapse state, so `isCollapsed` reads false even on iPhone. That
        // let this iPad-only branch also perform "showFilterController" on
        // the very first launch, racing PGLStackImageContainerController's
        // own empty-stack "showFilterImageContainer" push and stranding a
        // bare PGLMainFilterController in the nav stack (pruneEditContainers
        // only recognizes PGLTwoColumnSplitController subclasses, so it
        // never gets cleaned up — an extra back tap was needed to skip it).
        // `parent` is set synchronously by addChild before this view loads,
        // so it's a reliable signal, matching the check already used
        // elsewhere (PGLSourceFilter#cellFilterAction, #addFilterBtn).
        if !(parent is PGLStackImageContainerController) {
            navigationController?.isToolbarHidden = false
            addToolBarButtons(toController: self)

            postPGLHideParmUIControls()
            if appStack.outputStack.isEmptyStack() {
                    // just skip ahead to the filter controller since there is no filter now

//                Logger(subsystem: LogSubsystem, category: LogNavigation).info("PGLStackController  notificationBlock emptyStack segue to filter controller")
                self.performSegue(withIdentifier: "showFilterController" , sender: nil)
            }
        }
        registerCellNibs()
    }



    override func viewWillAppear(_ animated: Bool) {
        // parm links may have changed in the PGLSelectParmController
        refreshLinkIndicators()

//        appStack.postSelectActiveStackRow()
        if traitCollection.horizontalSizeClass == .compact {
            modalPresentationStyle = .formSheet
            let myPresentation =  presentationController
            myPresentation?.delegate = self
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        Logger(subsystem: LogSubsystem, category: LogCategory).notice("\( String(describing: self) + "-" + #function)")
        super.viewDidAppear(animated)
//        appStack.resetViewStack()
        segueStarted = false  // reset flag
        if PGLDemo.GuideMode {
            // NOT checking for place in the guide script

            // go to default cell in the stackController
            selectStackBottomRowFilter()
//            let thisStep = PGLGuideStep(controller: "PGLStackController", filter: nil, parmName: nil)
//            if let guide = PGLGuide.Steps.contains(thisStep) {
//                myButtonHeader?.arrowBtn.isHidden = false } else {
//                    myButtonHeader?.arrowBtn.isHidden = true
//                }
//        } else {
//            myButtonHeader?.arrowBtn.isHidden = true
            }
    }
    
    func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle {
        if traitCollection.verticalSizeClass == .compact {
            return .none }
        else { return .automatic }
    }
    
    override func viewDidDisappear(_ animated: Bool) {
        super .viewDidDisappear(animated)
        NSLog("PGLStackController #viewDidDisappear removing notification observor")

        NotificationCenter.default.removeObserver(self, name: PGLHideParmControlsOnFilterChange, object: self)
        NotificationCenter.default.removeObserver(self, name: PGLStackChange, object: self)
        NotificationCenter.default.removeObserver(self, name: PGLSelectActiveStackRow, object: self)
    }


     func updateDisplay() {
        // called by the action buttons
         Logger(subsystem: LogSubsystem, category: LogCategory).info ("\( String(describing: self) + "-" + #function) ")
        appStack.resetCellFilters() // updates the flattened cell filter array

         tableView.reloadData()
         if let myButtonHeader { setGuideModeState(myButtonHeader) } // iPhone drawer header is outside the table
         setShiftBtnState()
         updateNavigationBar()
                 //         highlightViewerStackCells()


    }

    func selectStackBottomRowFilter()
    {   let sectionCount = tableView.numberOfSections

        let bottomRow  = tableView.numberOfRows(inSection: sectionCount - 1)

        let bottomIndexPath = IndexPath(row: bottomRow - 1, section: sectionCount - 1)
        tableView.selectRow(at: bottomIndexPath, animated: true, scrollPosition: .bottom)
        moveToFilterRow(at: bottomIndexPath)
            // not didSelectRowAt - a row select now opens the parm controller

    }

    override func releaseNotifications() {
        for aCancel in publishers {
            aCancel.cancel()
        }
        publishers = [any Cancellable]()
    }

        ///empty method PGLStackController  does not need to release
   override func resetVars() {


    }


    // MARK: ToolBar

    @IBOutlet weak var openParmsBtn: UIBarButtonItem!

    @IBAction func openParmsAction(_ sender: UIBarButtonItem) {

        
        segueToParmController()
    }
    
    /// Creates the Single/All and filter up/down chevron items. The state
    /// methods (setShiftBtnState, setChevronState) update these same items
    /// wherever they are installed.
    func makeToolBarButtons() -> [UIBarButtonItem] {
        // removed reduant button filterShiftBtn

        filterShiftBtn = UIBarButtonItem(title: "", style: .plain, target: self , action: #selector(singleFilterOutput))
//        filterShiftImage = UIBarButtonItem(title: "", style: .plain, target: self , action: #selector(singleFilterOutput))
//        filterShiftImage.width = 24.0

        // both use the same selector...

//        filterShiftImage.image = UIImage(systemName: "chart.bar.doc.horizontal")
        filterShiftBtn.possibleTitles = [StackDisplayMode.Single.localizedTitle, StackDisplayMode.All.localizedTitle]

        upChevronBtn = UIBarButtonItem(title: "", style: .plain, target: self , action: #selector(upChevronAction))
        upChevronBtn.width = filterShiftBtn.width
        upChevronBtn.image = UIImage(systemName:"chevron.up")

        downChevronBtn = UIBarButtonItem(title: "", style: .plain, target: self , action: #selector(downChevronAction))
        downChevronBtn.width = filterShiftBtn.width

        downChevronBtn.image = UIImage(systemName:"chevron.down")
        toolBarSpacer = UIBarButtonItem.fixedSpace(15.0)
        setShiftBtnState()
        setChevronState()
        return [ filterShiftBtn, toolBarSpacer, upChevronBtn, downChevronBtn] // removed  elements  filterShiftBtntoolBarSpacer
    }

    /// iPad: the buttons go in the navigation toolbar.
    /// iPhone uses PGLTwoColumnSplitController.setDrawerHandleItems instead.
    func addToolBarButtons(toController: UIViewController) {
        toController.setToolbarItems(makeToolBarButtons(), animated: true)
    }

    @objc func singleFilterOutput() {
        appStack.toggleShowFilterImage()
        setShiftBtnState()
        if appStack.showFilterImage { appStack.postSelectActiveStackRow() }
        else { // deselect row

        }
        setChevronState()
//        postCurrentFilterChange()
    }

    func setShiftBtnState() {
        if filterShiftBtn != nil {
            filterShiftBtn.isEnabled = (appStack.flatRowCount() > 1)
//            filterShiftImage.isEnabled = (appStack.flatRowCount() > 1 )
            setChevronState()
            if (appStack.showFilterImage) {
                filterShiftBtn.title  = StackDisplayMode.Single.localizedTitle
            } else {
                filterShiftBtn.title  = StackDisplayMode.All.localizedTitle
            }
        }

    }

    @objc func upChevronAction(_ sender: UIBarButtonItem) {


            // if on a child stack (indented cell) then outputFilterStack is
            // not set right... how to handle this?
        appStack.moveActiveBack()
        setChevronState()
        postCurrentFilterChange()
        if appStack.showFilterImage {appStack.postSelectActiveStackRow()}

    }

    @objc func downChevronAction(_ sender: UIBarButtonItem) {

        appStack.moveActiveAhead() // changes to child if needed

        setChevronState()
        postCurrentFilterChange()
        if appStack.showFilterImage {appStack.postSelectActiveStackRow()}

    }

    func setChevronState() {
        if !appStack.showFilterImage {
            upChevronBtn.isEnabled = false
            downChevronBtn.isEnabled = false
            return
        }

        let rowCount = appStack.flatRowCount()

        if (rowCount <= 1) {
            // disable both chevrons
            upChevronBtn.isEnabled = false
            downChevronBtn.isEnabled = false
            return
        }
        let theSelectedRow = appStack.activeFilterCellRow()
            switch theSelectedRow {
                case 0 :
                    // on first.. can't go further
                    upChevronBtn.isEnabled = false
                    downChevronBtn.isEnabled = true
                case rowCount - 1 :
                    // on last filter can't go further
                    upChevronBtn.isEnabled = true
                    downChevronBtn.isEnabled = false
                default:
                    // in the middle enable both
                    upChevronBtn.isEnabled = true
                    downChevronBtn.isEnabled = true
            }
    }


    func selectActiveFilterRow() {

        if tableView.numberOfRows(inSection: StackSections.filters.rawValue ) == 0 {
            return
            // empty table.. trashed the stack.. nothing to show..
        }
        guard let activeRow = appStack.activeFilterCellRow()
            else { return }
        let rowPath = IndexPath(row: activeRow, section: StackSections.filters.rawValue)
        if appStack.showFilterImage {

            tableView.selectRow(at: rowPath, animated: true, scrollPosition: .middle)
        } else {
            // deselect - no rows should be selected
            tableView.deselectRow(at: rowPath, animated: true)
            updateDisplay()  // only update to remove row selection !
        }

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


    // MARK: - Table view delegate
    override func indexPathForPreferredFocusedView(in tableView: UITableView) -> IndexPath? {
        guard let targetRow = appStack.activeFilterCellRow()
        else { return nil }
        return IndexPath(row: targetRow, section: StackSections.filters.rawValue)
    }
    
    // MARK: Table Setup
    override func numberOfSections(in tableView: UITableView) -> Int {
        //  return the number of sections
//        let mySectionCount =  appStack.stackSections().count
//        return mySectionCount + 1 // + 1 for the header
        return 2

    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        //  return the number of rows

           switch section {
               case 0:
                   // save-stack title/album form now presented as a sheet, not table rows
                   return 0
               case 1:
                   return appStack.flatRowCount()
               default:
                   return 0
           }


    }

    // MARK: TableView cells

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        return filterCellFor(tableView, indexPath)
    }





    fileprivate func setCellImageView(_ aFilterIndent: PGLFilterIndent, _ cell: UITableViewCell) {
        if aFilterIndent.stack is PGLSequenceStack {
            cell.imageView?.image = PGLFilterAttribute.SequenceSymbol }
        
        else {
            switch aFilterIndent.level {
                case 0:
                    cell.imageView?.image = PGLFilterAttribute.TopStackSymbol
                case 1:
                    cell.imageView?.image = PGLFilterAttribute.ChildStack1Symbol
                case 2:
                    cell.imageView?.image = PGLFilterAttribute.ChildStack2Symbol
                case 3:
                    cell.imageView?.image = PGLFilterAttribute.ChildStack3Symbol
                case 4:
                    cell.imageView?.image = PGLFilterAttribute.ChildStack4Symbol
                case 5:
                    cell.imageView?.image = PGLFilterAttribute.ChildStack5Symbol
                default:
                    cell.imageView?.image = PGLFilterAttribute.ChildStackSymbol
            }
        }
        
        if appStack.isOutputFilter(aFilterIndent) {
                // shows in single mode the filter being displayed in the image
                // or in All mode the last filter of the output
            cell.imageView?.image = PGLFilterAttribute.OutputFilterSymbol
        }
    }
    
    fileprivate func filterCellFor(_ tableView: UITableView, _ indexPath: IndexPath) -> UITableViewCell {
        // filter cell section
        let cell = tableView.dequeueReusableCell(withIdentifier: "filterRowCell", for: indexPath)

        if !appStack.isIndexPathInRangeForFlattendFilters(indexPath: indexPath) {
            return cell
                // empty cell
        }

        let aFilterIndent = appStack.filterAt(indexPath: indexPath)

        cell.textLabel?.text = aFilterIndent.descriptorDisplayName  // same text as the filterController cell
        cell.indentationLevel = aFilterIndent.level
        if appStack.isLastFilterOfSection(currentFilter: aFilterIndent)  {
            // child stack is indented
            // only label the bottom filter with the detailText
            cell.detailTextLabel?.text = aFilterIndent.stack.stackName
                    // stackName is set in #addChildStackBasic with #parentParmName
//            cell.detailTextLabel?.backgroundColor = UIColor.secondaryLabel
        } else {
            cell.detailTextLabel?.text = ""
//            cell.detailTextLabel?.backgroundColor = UIColor.clear
        }
        aFilterIndent.setCellViewerStackBackground(aCell: cell, viewerStack: appStack.viewerStack)

        setCellImageView(aFilterIndent, cell)
        aFilterIndent.setCellViewerStackBackground(aCell: cell, viewerStack: appStack.viewerStack)

            // Configure the cell...
        if appStack.isImageControllerOpen {
                // disable the detail disclosure button until the image controller shows
                // other controllers in the detail are the PGLAssetGridController and the PGLAssetController
                // these select an image or imageList for image parms
                //            cell.accessoryType = .detailDisclosureButton
        } else { cell.accessoryType = .none}

        setCellLinkIndicator(aFilterIndent, cell)

        return cell
    }

    /// blue circle "L" on the filter row when the filter output or any parm
    /// is a link master or link target
    fileprivate func setCellLinkIndicator(_ aFilterIndent: PGLFilterIndent, _ cell: UITableViewCell) {
        if aFilterIndent.filter.hasLinks {
            let linkSymbol = UIImageView(image: UIImage(systemName: "l.circle.fill"))
            linkSymbol.tintColor = .systemBlue
            cell.accessoryView = linkSymbol
        } else {
            cell.accessoryView = nil
        }
    }

    /// parm links change in the PGLSelectParmController - refresh the indicators
    /// of the visible rows without a reload that would drop the row selection
    func refreshLinkIndicators() {
        for anIndexPath in tableView.indexPathsForVisibleRows ?? [] {
            guard anIndexPath.section == StackSections.filters.rawValue,
                  appStack.isIndexPathInRangeForFlattendFilters(indexPath: anIndexPath),
                  let aCell = tableView.cellForRow(at: anIndexPath)
            else { continue }
            setCellLinkIndicator(appStack.filterAt(indexPath: anIndexPath), aCell)
        }
    }





//    override func tableView( _ tableView: UITableView, didHighlightRowAt indexPath:IndexPath ) {
//        // make the viewerStack visible for this filter
//        if let filterIndentHightlighted = appStack.filterIndent(atIndex: indexPath) {
//            appStack.moveTo(filterIndent: filterIndentHightlighted)
//        }
//
//    }

    fileprivate func postRedrawFilterChange() {
        let notificationRedrawFilter = Notification(name: PGLRedrawFilterChange)
        NotificationCenter.default.post(name: notificationRedrawFilter.name, object: nil, userInfo: ["filterHasChanged" : true as AnyObject])
    }

    fileprivate func postshowImageList() {
        let notificationRedrawFilter = Notification(name: PGLShowImageListOverLay)
        NotificationCenter.default.post(notificationRedrawFilter)
//        NotificationCenter.default.post(name: notificationRedrawFilter.name, object: nil, userInfo: ["filterHasChanged" : true as AnyObject])
    }

    /// row select opens the parm controller of the filter - was the 'Open' swipe action.
    /// The trailing swipe now holds Link.
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        if isSwipeActionActive || tableView.isEditing {
            // a tap that closes the swipe actions does not open the filter
            return
        }
        if indexPath.section == StackSections.header.rawValue {
            // no segue naviation on header cells
            return
        }
        if !appStack.isIndexPathInRangeForFlattendFilters(indexPath: indexPath) {
            return // nothing here
        }
        let cellIndent = appStack.flatCellFilters[indexPath.row]
        let oldActiveRow = appStack.activeFilterCellRow()
        // set appStack and stack indexes to the selected filter
        _ = appStack.moveTo(filterIndent: cellIndent)
        for aRow in [oldActiveRow, indexPath.row].compactMap({ $0 }) where aRow < appStack.flatCellFilters.count {
            // the output filter symbol may move to the selected row
            if let aCell = tableView.cellForRow(at: IndexPath(row: aRow, section: StackSections.filters.rawValue)) {
                setCellImageView(appStack.flatCellFilters[aRow], aCell)
            }
        }
        Logger(subsystem: LogSubsystem, category: LogCategory).info("PGLStackController didSelectRowAt Open")
        postRedrawFilterChange()
        setShiftBtnState()
        segueToParmController()
    }

    /// iPad hardware keyboard: arrow keys only move the focus highlight; Return/Space selects.
    /// A select pushes the parm controller - selection following focus re-opened the parms on
    /// every focus restore after back navigation (loop) and pushed inside a focus update (UIFocusSystem SIGABRT).
    override func tableView(_ tableView: UITableView, selectionFollowsFocusForRowAt indexPath: IndexPath) -> Bool {
        false
    }

    /// true while the trailing swipe actions of a row show
    var isSwipeActionActive = false

    override func tableView(_ tableView: UITableView, willBeginEditingRowAt indexPath: IndexPath) {
        super.tableView(tableView, willBeginEditingRowAt: indexPath)
        isSwipeActionActive = true
    }

    override func tableView(_ tableView: UITableView, didEndEditingRowAt indexPath: IndexPath?) {
        super.tableView(tableView, didEndEditingRowAt: indexPath)
        isSwipeActionActive = false
    }

    /// select the filter of the row without opening its parms - toggles the single filter image.
    /// The row select before the 'Open' swipe moved to didSelectRowAt; used by the guide mode start.
    func moveToFilterRow(at indexPath: IndexPath) {

        if indexPath.section == StackSections.header.rawValue {
            // no segue naviation on header cells
            return
        }
        if appStack.flatCellFilters.isEmpty {
            return // nothing here
        }

     let cellIndent = appStack.flatCellFilters[indexPath.row]
        if appStack.isActive(filterIndent: cellIndent) {
          // no move needed just toggle the showFilterImage state
            appStack.showFilterImage = !appStack.showFilterImage
            if let currentCell = tableView.cellForRow(at: indexPath) {
                setCellImageView(cellIndent, currentCell)
            }
            if let lastOutputCellIndent = appStack.flatCellFilters.last {
                let lastOutputCellIndex = IndexPath(row: appStack.flatCellFilters.count - 1, section: StackSections.filters.rawValue)

                if let lastOutputCell = tableView.cellForRow(at: lastOutputCellIndex) {
                    setCellImageView(lastOutputCellIndent, lastOutputCell)
                }


            }
            // need to trigger a redraw on the imageController
            postRedrawFilterChange()
            setShiftBtnState()
            return // no further action needed
        }
        else {
            if let oldIndexOfFlatCellFilters = appStack.activeFilterCellRow() {
                // set old filter to non selected
                let oldIndex = IndexPath(row: oldIndexOfFlatCellFilters, section: StackSections.filters.rawValue)
                if let oldCell = tableView.cellForRow(at: oldIndex) {
                    // the settings in filterCellfor.. need to be applied
                    setCellImageView(cellIndent, oldCell)
                }
            }
        }
        _ = appStack.moveTo(filterIndent: cellIndent)

            /// make the imageController show the new output either single filter or stack output
        appStack.showFilterImage = !appStack.showFilterImage

        postRedrawFilterChange()
        setShiftBtnState()

//            self.updateDisplay()

        guard let selectedCell = tableView.cellForRow(at: indexPath)
            else {
                return }

        if selectedCell.isSelected  {
            return // nothing to update
        } else {
            selectedCell.setSelected(true, animated: true)
        }
                // in iOS26 this else clause setSelected starts an infinite loop
                // prior to iOS26 setSelected does NOT call this delegate didSelectRowAt again
    }

    func segueToParmController() {
            if splitViewController?.isCollapsed ?? false {
                performSegue(withIdentifier: "twoContainers", sender: self)
            } else {
                performSegue(withIdentifier: "ParmSettings", sender: self)
            }
    }



    // MARK: Header setup

    fileprivate func registerCellNibs() {
        let effexButtonsCellNib = UINib(nibName: PGLEffexButtonsHeader.nibName, bundle: nil)
        tableView.register(effexButtonsCellNib , forHeaderFooterViewReuseIdentifier: PGLEffexButtonsHeader.reuseIdentifer)
    }

    static let buttonsHeaderHeight: CGFloat = 50

    /// iPhone: the buttons header is a fixed strip in PGLTwoColumnSplitController's
    /// drawer above the table (see `makeDrawerButtonsHeader`). As a pinned
    /// plain-table section header it sat transparent over the glass drawer and
    /// the filter rows scrolled visibly underneath the buttons.
    private var isButtonsHeaderInDrawer: Bool {
        parent is PGLTwoColumnSplitController
    }

    override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        if section == 0 {
            return 0
        }
        if section == 1 {
            return isButtonsHeaderInDrawer ? 0 : Self.buttonsHeaderHeight
        }
        return 0
    }

    override func tableView( _ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        if section == 0 {
            return nil
        }
        if section == 1 {
            if isButtonsHeaderInDrawer { return nil }
            return makeButtonsHeader()
        }
        return nil // no other headers
    }

    /// The buttons header for the parent drawer to show above the table.
    /// Kept in myButtonHeader so updateDisplay can refresh its GuideMode state.
    func makeDrawerButtonsHeader() -> PGLEffexButtonsHeader? {
        myButtonHeader = makeButtonsHeader()
        return myButtonHeader
    }

    private func makeButtonsHeader() -> PGLEffexButtonsHeader? {
            if  let myButtonHeader = tableView.dequeueReusableHeaderFooterView(withIdentifier: PGLEffexButtonsHeader.reuseIdentifer) as? PGLEffexButtonsHeader {

                myButtonHeader.addFilterBtn.addTarget(self, action: #selector(addFilterToStack ), for: .touchUpInside)
                myButtonHeader.editFiltersBtn.addTarget(self, action: #selector(toggleEditing ), for: .touchUpInside)
                myButtonHeader.imageListBtn.addTarget(self, action: #selector(showImageList ), for: .touchUpInside)
                setGuideModeState(myButtonHeader)
                return myButtonHeader
            }
        return nil
    }

    private func setGuideModeState(_ myButtonHeader: PGLEffexButtonsHeader) {
                if PGLDemo.GuideMode {
                    myButtonHeader.arrowBtn.isHidden = false // always on during GuideMode
                    myButtonHeader.backgroundColor = .systemYellow
//                    let thisStep = PGLGuideStep(controller: "PGLStackController", filter: nil, parmName: nil)
//                    if let guide = PGLGuide.Steps.contains(thisStep) {
//                        myButtonHeader.arrowBtn.isHidden = false } else {
//                            myButtonHeader.arrowBtn.isHidden = true
//                        }
                } else {
                    myButtonHeader.arrowBtn.isHidden = true
                    myButtonHeader.backgroundColor = nil // the drawer header is not re-dequeued when GuideMode ends
                }
                myButtonHeader.setNeedsLayout() // re-center the buttons for the arrow shown/hidden
    }


        // MARK: Bar Buttons

    @objc func addFilterToStack() {
        // hideParmControls()
        self.appStack.setFilterChangeModeToAdd()

        postFilterNavigationChange()
        if let myParentTwoColumnStack = parent as? PGLStackImageContainerController {
            myParentTwoColumnStack.addFilterBtn()
        } else {
            performSegue(withIdentifier: "showFilterController", sender: self)
                // chooses new filter
        }
    }


    @IBAction func showImageControllerAction(_ sender: UIBarButtonItem) {

        // if splitViewController.isCollapsed then show(.secondary) does nothing
        splitViewController?.show(.secondary)
        postCurrentFilterChange() // triggers PGLImageController to set view.isHidden to false
            // show the new results !


    }

    func presentSaveStackSheet() {
        guard presentedViewController == nil else { return }

        runTimeSeconds = 0 // default; only set below if the stack renders motion/video
        var showsRunSeconds = false
        if appStack.appRenderer.isRunningFrameUpdates() {
            runTimeSeconds = Int(appStack.outputStack.estimateStackRunSeconds())
            showsRunSeconds = runTimeSeconds > 0
        }

        let myStack = appStack.outputStack
        // provide the album names (aka stackTypes) for the save-sheet's album picker menu.
        // Fetched on each presentation so an album typed in on a previous save is listed.
        // A dictionary fetch of the distinct types - was the section names of a
        // fetchedResultsController over every CDFilterStack row, which retained all of them
        let existingAlbums = appStack.dataProvider.stackTypes()
        // saved photos no longer in the Photos library - shown so the user may remove them
        let missingPhotoEntries = myStack.missingPhotoRows()
        let missingRowCount = missingPhotoEntries.count
        let sheet = PGLSaveStackSheet(
            originalTitle: myStack.stackName,
            originalAlbum: myStack.stackType,
            existingAlbums: existingAlbums,
            showsRunSeconds: showsRunSeconds,
            estimatedSeconds: runTimeSeconds,
            isNewStack: myStack.storedStack == nil,
            missingPhotoRows: missingPhotoEntries.map({ $0.row }),
            onCancel: { [weak self] in
                self?.dismiss(animated: true)
            },
            onVideoToggle: { [weak self] isVideo in
                // grow/shrink the popover or edge-attached sheet to show/hide the timer wheel
                guard let hosting = self?.saveStackHostingController else { return }
                let newSize = PGLSaveStackSheet.Layout.preferredSize(showsVideoRow: showsRunSeconds, showsWheel: isVideo, missingRowCount: missingRowCount)
                hosting.preferredContentSize = newSize
                if let sheetPresentation = hosting.popoverPresentationController?.adaptiveSheetPresentationController {
                    sheetPresentation.animateChanges {
                        sheetPresentation.detents = [.custom { _ in newSize.height }]
                    }
                }
            },
            onSave: { [weak self] title, album, seconds, removedMissingRowIds in
                // the removed missing photos are dropped by this save
                for anEntry in missingPhotoEntries where removedMissingRowIds.contains(anEntry.row.id) {
                    anEntry.imageList.removeMissingPhoto(id: anEntry.row.missingPhotoId)
                }
                self?.saveStack(title: title, album: album, seconds: showsRunSeconds ? seconds : nil)
            })

        let hosting = UIHostingController(rootView: sheet)
        saveStackHostingController = hosting

        // present small, like popUpFilterDescription below, instead of a full-window sheet
        hosting.modalPresentationStyle = .popover
        let preferredSize = PGLSaveStackSheet.Layout.preferredSize(showsVideoRow: showsRunSeconds, showsWheel: false, missingRowCount: missingRowCount)
        hosting.preferredContentSize = preferredSize

        if let popOverPresenter = hosting.popoverPresentationController {
            popOverPresenter.sourceView = view
            popOverPresenter.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 0, height: 0)
            popOverPresenter.permittedArrowDirections = []

            let sheetPresentation = popOverPresenter.adaptiveSheetPresentationController
            sheetPresentation.prefersEdgeAttachedInCompactHeight = true
            sheetPresentation.widthFollowsPreferredContentSizeWhenEdgeAttached = true
            sheetPresentation.detents = [.custom { _ in preferredSize.height }]
        }

        present(hosting, animated: true)
    }

    func saveStack(title: String, album: String, seconds: Int?) {
        let thisStack = appStack.outputStack
        var didChangeName = false

        if title != thisStack.stackName {
            thisStack.stackName = title
            didChangeName = true
        }
        if album != thisStack.stackType {
            thisStack.stackType = album
            thisStack.exportAlbumName = album
            didChangeName = true
        }
        if let seconds, seconds >= 0 {
            runTimeSeconds = seconds
        }
        if didChangeName {
            postStackNameChange()
        }

        // dismiss the save sheet first, then post notification to the imageController.
        // Save alerts (limited access notice, save errors) present on the front view
        // controller - if the save runs while the sheet is dismissing the alert is
        // presented on the sheet whose view is leaving the window and is not shown.
        dismiss(animated: true) {
            let notifier = Notification(name: PGLStackSavePerform)
            NotificationCenter.default.post(notifier)
        }
        saveStackHostingController = nil
    }

//    func showStackControllerAction() {
//        // other part of split should navigate back to the stack controller
//        // after the Random button is clicked
//        let goToStack = Notification(name: PGLLoadedDataStack)
//        NotificationCenter.default.post(goToStack)
//
//    }

    // MARK: - LongPressGestures
    func setLongPressGesture() {

        longPressGesture = UILongPressGestureRecognizer(target: self , action: #selector(PGLMainFilterController.longPressAction(_:)))
          if longPressGesture != nil {

//                 " defaults to 0.5 sec 1 finger 10 points allowed movement"
              tableView.addGestureRecognizer(longPressGesture!)
              longPressGesture!.isEnabled = true
//            NSLog("PGLStackController setLongPressGesture \(String(describing: longPressGesture))")
          }
      }

    func removeGestureRecogniziers(targetView: UIView) {
       // not called in viewWillDissappear..
       // recognizier does not seem to get restored if removed...
        if longPressGesture != nil {
            tableView.removeGestureRecognizer(longPressGesture!)
            longPressGesture!.removeTarget(self, action: #selector(PGLMainFilterController.longPressAction(_:)))
            longPressGesture = nil
//           NSLog("PGLStackController removeGestureRecogniziers ")
       }

    }

    @objc func longPressAction(_ sender: UILongPressGestureRecognizer) {

        let point = sender.location(in: tableView)

        if sender.state == .began
        {   Logger(subsystem: LogSubsystem, category: LogCategory).debug("PGLStackController longPressAction begin")
            guard let longPressIndexPath = tableView.indexPathForRow(at: point) else {
                longPressStart = nil // assign to var
                return
            }
            longPressStart = longPressIndexPath // assign to var
        }
        if longPressStart?.section == 0 {
            // header cells album,title buttons
            return
        }
        if sender.state == .recognized {  // could also use .ended but there is slight delay
            // open popup with filter userDescription
            if longPressStart != nil {

                guard let tableCell = tableView.cellForRow(at: longPressStart!) else { return  }
                let aFilterIndent = appStack.filterAt(indexPath: longPressStart!)
                if let description = aFilterIndent.filter.filterUserDescription() {
                // now need the PGLFilterDescriptor from the filter..
                // filter should be able to get it's descriptor from
                // filter name and class
                    let myDisplayName = aFilterIndent.filter.descriptorDisplayName ?? "Filter"
                    popUpFilterDescription(filterName: myDisplayName, filterText: description, filterCell: tableCell)
                } else { return }
            }
        }



    }

    func popUpFilterDescription(filterName: String, filterText: String, filterCell: UITableViewCell) {
        if segueStarted { return }
            // don't open if the navigation is already triggered
        guard let helpController = storyboard?.instantiateViewController(withIdentifier: "PGLPopUpFilterInfo") as? PGLPopUpFilterInfo
        else {
            return
        }
        helpController.modalPresentationStyle = .popover
        let popUpWidth = view.frame.width * 0.8
        let popUpHeight = view.frame.height * 0.6
       helpController.preferredContentSize = CGSize(width: popUpWidth, height: popUpHeight)

        guard let popOverPresenter = helpController.popoverPresentationController
        else { return }
        popOverPresenter.canOverlapSourceViewRect = true // or barButtonItem
//        popOverPresenter.popoverLayoutMargins // default is 10 points inset from device edges
       popOverPresenter.sourceView = filterCell

        let sheet = popOverPresenter.adaptiveSheetPresentationController //adaptiveSheetPresentationController
        sheet.detents = [.medium(), .large()]
//        sheet.prefersScrollingExpandsWhenScrolledToEdge = false
        sheet.prefersEdgeAttachedInCompactHeight = true
        sheet.widthFollowsPreferredContentSizeWhenEdgeAttached = true

        helpController.textInfo =  filterText
        helpController.filterName = filterName

        present(helpController, animated: true )

    }


// MARK: Navigation

    func highlightViewerStackCells() {
        // change background of cells in the current viewerStack
        // viewerStack is used to add new filter.. thus
        // a new filter can be added to a childstack if it is highlighted

        for aFilterIndent in appStack.flatCellFilters {
            let cellIndex = appStack.indexPathFor(filterIndent: aFilterIndent)
            guard let cell = tableView.cellForRow(at: cellIndex)
                else { 
                Logger(subsystem: LogSubsystem, category: LogNavigation).info( "PGLStackController  #highlightViewerStackCells failed for cellIndex \(cellIndex)")
                    return }
            if aFilterIndent.stack === appStack.viewerStack {
                Logger(subsystem: LogSubsystem, category: LogNavigation).info( "PGLStackController  #highlightViewerStackCells SETS cellIndex \(cellIndex)")
                cell.backgroundColor = UIColor.systemGroupedBackground
                    // .withAlphaComponent(0.2)
                
                }
            else {
                cell.backgroundColor = nil
            }
        }

    }


    func updateNavigationBar() {

        setNeedsStatusBarAppearanceUpdate()
    }

    func postFilterNavigationChange() {
//        postCurrentFilterChange()  // should only have one sender

    }

    func postPGLHideParmUIControls(){
        let updateFilterNotification = Notification(name:PGLHideParmUIControls)
        NotificationCenter.default.post(updateFilterNotification)
    }

    func postCurrentFilterChange() {
        let updateFilterNotification = Notification(name: PGLHideParmControlsOnFilterChange)

        NotificationCenter.default.post(name: updateFilterNotification.name, object: nil, userInfo: ["sender" : self as AnyObject])
    }

    //PGLSelectActiveStackRow

    override func prepare(for segue: UIStoryboardSegue, sender: Any?) {
        // can check  if segue.identifier == "showCollection" and
        // segue.destination as? PGLImageCollectionMasterController ...
        // but currently only one segue so just set the model object for the cell

//        if let cellDetail = sender as? UITableViewCell  {
//
//            if let thePath = tableView.indexPath(for: cellDetail) {
//                let cellObject = appStack.cellFilters[thePath.row]
//                appStack.moveTo(filterIndent: cellObject)
//            }
//
//        }
        let segueId = segue.identifier
        Logger(subsystem: LogSubsystem, category: LogNavigation).info("\( String(describing: self) + "-" + #function) + \(String(describing: segueId))")
        let filterName = appStack.currentFilter?.filterName

        Logger(subsystem: LogSubsystem, category: LogNavigation).info(" \(String(describing: segueId))  + \(String(describing:filterName) )")


        switch segueId {
            case "showImageController":
                let controller = segue.destination as! PGLImageController

                controller.navigationItem.leftBarButtonItem = splitViewController?.displayModeButtonItem
                controller.navigationItem.leftItemsSupplementBackButton = true
            case "showParmSettings" :
                    // didSelectRowAt has set the appStack model
                return
            case "showFilterController" :
                // iPhone compact
                return
            default:
                return
        }

//        if segue.identifier == "showParmSettings" {
//            // didSelectRowAt has set the appStack model
//            return //
//        }


    }

    // MARK: Swipe Actions

    override func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        // on swipe from the filter list open the parm controller
          var contextActions = [UIContextualAction]()

        let cellFilter: PGLFilterIndent =  appStack.flatCellFilters[indexPath.row]
        let thisSourceFilter = cellFilter.filter
        appStack.pruneParmLinks()
            // the Link or Unlink swipe answers the current links
        contextActions = thisSourceFilter.cellFilterAction(stackController: self, indexPath: indexPath)

         return UISwipeActionsConfiguration(actions: contextActions)
    }

    // MARK: Output Link

    /// Link swipe action of a filter row - pick the image inputs of later filters that show
    /// the output of this filter. A single candidate links directly.
    func presentOutputLinkPicker(master: PGLFilterAttributeOutput, sourceIndexPath: IndexPath) {
        let candidates = appStack.outputLinkCandidates(for: master)
        if candidates.isEmpty { return }
        if candidates.count == 1 {
            master.link(target: candidates[0])
            outputLinkChanged()
            return
        }
        let candidateForId = Dictionary(uniqueKeysWithValues: candidates.map { (ObjectIdentifier($0), $0) })
        let sheetCandidates = candidates.map {
            PGLLinkPickerSheet.Candidate(id: ObjectIdentifier($0),
                                         name: $0.parentParmFilterName(),
                                         inLinkAll: master.linkAllIncludes($0))
        }
        let sheet = PGLLinkPickerSheet(
            title: master.linkPickerTitle(),
            message: master.linkPickerMessage(),
            candidates: sheetCandidates,
            onCancel: { [weak self] in
                self?.dismiss(animated: true)
            },
            onLink: { [weak self] selectedIds in
                for anId in selectedIds {
                    if let aTarget = candidateForId[anId] {
                        master.link(target: aTarget)
                    }
                }
                self?.dismiss(animated: true)
                self?.outputLinkChanged()
            })

        let hosting = UIHostingController(rootView: sheet)
        // popover from the swiped row on iPad, an edge attached sheet on iPhone
        hosting.modalPresentationStyle = .popover
        let preferredSize = PGLLinkPickerSheet.Layout.preferredSize(candidateCount: candidates.count)
        hosting.preferredContentSize = preferredSize

        if let popOverPresenter = hosting.popoverPresentationController {
            let sourceCell = tableView.cellForRow(at: sourceIndexPath)
            popOverPresenter.sourceView = sourceCell ?? tableView
            popOverPresenter.sourceRect = sourceCell?.bounds ?? tableView.bounds

            let sheetPresentation = popOverPresenter.adaptiveSheetPresentationController
            sheetPresentation.prefersEdgeAttachedInCompactHeight = true
            sheetPresentation.widthFollowsPreferredContentSizeWhenEdgeAttached = true
            sheetPresentation.detents = [.medium(), .large()]
        }
        present(hosting, animated: true)
    }

    /// refresh the link symbols of the filter rows and redraw the output
    func outputLinkChanged() {
        updateDisplay()
        postRedrawFilterChange()
    }

    override func shouldPerformSegue(withIdentifier identifier: String, sender: Any?) -> Bool {
        Logger(subsystem: LogSubsystem, category: LogCategory).notice("shouldPerformSegue \(identifier)")
         segueStarted = true
        // don't open a popOverController seque is starting
//        let iPhoneCompact = (traitCollection.userInterfaceIdiom == .phone) &&
//                            (traitCollection.horizontalSizeClass == .compact)
        let iPhoneCompact = splitViewController?.isCollapsed ?? false

        switch identifier {
            case "ParmSettings":
                if iPhoneCompact {
                    return false
                } else
                { return true }

            case "showFilterController" :
                if iPhoneCompact {
                    return true
                } else
                { return true }

            case "twoContainers" :
                if iPhoneCompact  {
                    return true
                } else
                { return false }
            default:
                return true
        }

    }
    func removeFilter(indexPath: IndexPath) {


        let cellIndent = appStack.flatCellFilters[indexPath.row]
        // need to know the receiver of the output of this cellIndent

        // usually receiver of removedFilter output is the next cell first image input attribute..
        // but not always !
        // check the description of the cell

        _ = appStack.moveTo(filterIndent: cellIndent)
            // sets the activeFilterIndex of the childStack
            // makes the childStack the viewerStack
//        let thisStack = appStack.getViewerStack()
        let thisStack = cellIndent.stack
       // let positionOfRemovedFilter = thisStack.activeFilterIndex
        let positionOfRemovedFilter = cellIndent.filterPosition

        _ = thisStack.removeFilter(position: positionOfRemovedFilter)     
            //registerUndoRemoveFilter( removedFilter)
//            registerUndoRemoveFilter( removedFilter, oldIndex: cellIndent)


        registerUndoRemoveFilter( cellIndent)


        // needs work here... the parent of the child stack needs to
        // set the inputStack to nil and update the inputParmState to
        // missingInput

        // change back to the mainstck
        appStack.resetViewStack()

        
       self.updateDisplay()
        if appStack.showFilterImage {appStack.postSelectActiveStackRow()}
   // need this?     postRedrawFilterChange()
        // other updates in PGLImageController
    //            updateNavigationBar()
//                postCurrentFilterChange()
//                postStackChange()

    }



    // MARK: editing support

         override func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
             if indexPath.section == StackSections.header.rawValue {
                 // disable the header delete, move edits
                 return false
             } else {
                 return true
             }
             
         }

    override func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        if editingStyle == .delete {
//            if let identifierToDelete = itemIdentifier(for: indexPath) {
//                var snapshot = self.snapshot()
//                snapshot.deleteItems([identifierToDelete])
//                apply(snapshot)
            }
        }


    // MARK: reordering support

    override func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
        return true
    }

    override func tableView(_ tableView: UITableView, moveRowAt sourceIndexPath: IndexPath, to destinationIndexPath: IndexPath) {
        // delete row at sourceIndexPath
        // insert row at destination
        // if moving up the stack then inserts before the existing destination
        // if moving down the stack then inserts after the existing destination

        appStack.moveFilter(fromSourceRow: sourceIndexPath, destinationRow: destinationIndexPath )
        updateDisplay()  // or just reloadData?
    }

        // MARK: - Edit Image Btns

    @objc func toggleEditing() {
        tableView.setEditing(!tableView.isEditing, animated: true)

    }

    @objc func showImageList() {
        // trigger notification to the parent SplitViewController
        postshowImageList()
    }

}

extension PGLStackController {

    func postStackNameChange() {

        // trigger the imageController  to refresh
        let stackNotification = Notification(name:PGLStackNameChange)
        NotificationCenter.default.post(stackNotification)

    }

}

