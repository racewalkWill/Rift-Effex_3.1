//
//  PGLCommonParmController.swift
//  RiftEffects
//
//  Created by Will on 5/4/22.
//  Copyright © 2022 Will Loew-Blosser. All rights reserved.
//

import Foundation
import UIKit
import Combine
import os


class PGLCommonController: UIViewController, UIAdaptivePresentationControllerDelegate, UIPopoverPresentationControllerDelegate, UITextFieldDelegate, UIFontPickerViewControllerDelegate {
    // provides single parm logic for both
    // PGLSelectParmController and the PGLImageController

    var appStack: PGLAppStack! {
        // now a computed property
        guard let myAppDelegate =  UIApplication.shared.delegate as? AppDelegate
            else { Logger(subsystem: LogSubsystem, category: LogCategory).fault("PGLSelectParmController viewDidLoad fatalError(AppDelegate not loaded")
            fatalError("PGLSelectParmController could not access the AppDelegate")
        }
       return  myAppDelegate.appStack
    }

    var publishers = [any Cancellable]()
    var cancellable: (any Cancellable)?

    override var undoManager: UndoManager? {
        // subclasse PGLImageController and PGLSelectParmController will use this implmentation
           // Return a shared or per-document undo manager
        if let myAppStack = appStack {
            return myAppStack.appStackUndoManager }
        else {
             return  super.undoManager
            }
       }

        // MARK:  UIFontPickerViewControllerDelegate
    func showFontPicker(_ sender: Any) {

      let fontConfig = UIFontPickerViewController.Configuration()
      fontConfig.includeFaces = false
      let fontPicker = UIFontPickerViewController(configuration: fontConfig)
        fontPicker.delegate = self

        if traitCollection.userInterfaceIdiom == .phone {
          fontPicker.modalPresentationStyle = .popover
          fontPicker.preferredContentSize = CGSize(width: 200, height: 350.0)
          // specify anchor point?
          guard let popOverPresenter = fontPicker.popoverPresentationController
          else { return }
//                    popOverPresenter.sourceView = filterCell
          let sheet = popOverPresenter.adaptiveSheetPresentationController //adaptiveSheetPresentationController
          sheet.detents = [.medium(), .large()]
  //        sheet.prefersScrollingExpandsWhenScrolledToEdge = false
          sheet.prefersEdgeAttachedInCompactHeight = true
          sheet.widthFollowsPreferredContentSizeWhenEdgeAttached = true


          }
        present(fontPicker, animated: true, completion: nil)
      }

    func fontPickerViewControllerDidPickFont(_ viewController: UIFontPickerViewController) {

        if let target = appStack.targetAttribute {
            if target.isFontUI() {
                let theFont = viewController.selectedFontDescriptor
                target.set(theFont?.postscriptName as Any)
            }

        }
    }


        // MARK: UITextFieldDelegate
            // called from the textFields of the ImageController
        func textFieldDidEndEditing(_ textField: UITextField, reason: UITextField.DidEndEditingReason) {

            // are there any senders of this?

            // input text from the imageController
//           NSLog("PGLImageController textFieldDidEndEditing ")
            if let target = appStack.targetAttribute {
                if target.isTextInputUI() && reason == .committed {
                // put the new value into the parm
                target.set(textField.text as Any)
                textField.isHidden = true
            }
            }
        }

        internal func textFieldShouldReturn(_ textField: UITextField) -> Bool {

            textField.resignFirstResponder()
            return true
        }

        internal func textFieldShouldEndEditing(_ textField: UITextField) -> Bool {
            return true
        }

    func addTextChangeNotification(textAttributeName: String) {

//        NSLog("PGLSelectParmController addTextChangeNotification for \(textAttributeName)")
        let myCenter =  NotificationCenter.default
        guard let textField = appStack.parmControls[ textAttributeName ] as? UITextField else
            {return }

       cancellable = myCenter.publisher(for: UITextField.textDidChangeNotification)
            .sink() {[weak self]
                myUpdate in
                Logger(subsystem: LogSubsystem, category: LogNavigation).info("PGLCommonController  notificationBlock UITextField.textDidChangeNotification")
                if let target = self?.appStack.targetAttribute {
                    if target.isTextInputUI()  {
                        // shows changes as they are typed.. no commit reason
                    // put the new value into the parm
                        target.set(textField.text as Any)
                    }
                }
            }
        publishers.append(cancellable!)

    }

    //MARK: hide/show parm controls

    func togglePosition(theControlView: UIView, enable: Bool) {
        guard let thePositionView = theControlView as? UIImageView
        else { return }
        // does NOT hide or show.. just changes appearance of UIImageView
        thePositionView.applyPositionMarkerLook(selected: enable)
    }

    func highlight(viewNamed: String) {

        // a switch statement might be cleaner
        // both UIImageView and UIControls need to be hidden or shown
        Logger(subsystem: LogSubsystem, category: LogCategory).notice("highlight viewNamed \(String(viewNamed))")
        for aParmControlTuple in appStack.parmControls {
            if aParmControlTuple.key == viewNamed {
                // show this view
//                Logger(subsystem: LogSubsystem, category: LogCategory).debug("highlight  \(viewNamed) isHidden = \(aParmControlTuple.value.isHidden)")
                if let imageControl = (aParmControlTuple.value) as? UIImageView {
                    
                    togglePosition(theControlView: imageControl, enable: true)
                    imageControl.isHighlighted = true
                    imageControl.isHidden = false
                    imageControl.superview?.bringSubviewToFront(imageControl)

//                    Logger(subsystem: LogSubsystem, category: LogCategory).debug("highlight UIImageView \(viewNamed) isHidden = \(aParmControlTuple.value.isHidden)")
                } else {if let viewControl = (aParmControlTuple.value) as? UITextField {
                    viewControl.isHidden = false
                    viewControl.isHighlighted = true
                    viewControl.becomeFirstResponder()
//                    Logger(subsystem: LogSubsystem, category: LogCategory).debug("highlight UITextField set isHidden = false, hightlight = true")
                    }

                }

            }
            else {
                // turn off highlight on other positionControls (UIImageViews)
                if let viewToDim = (aParmControlTuple.value) as? UIImageView {
                    togglePosition(theControlView: viewToDim, enable: false)
                }
            }

        }
    }

}

extension UIImageView {

    /// Point parm marker look - a white ring plus a dark shadow keeps the marker
    /// visible over both light and dark image areas.
    /// selected markers are blue and opaque; the others are gray and translucent.
    func applyPositionMarkerLook(selected: Bool) {
        layer.cornerRadius = bounds.width / 2.0
        layer.borderWidth = 2.0
        layer.borderColor = UIColor.white.cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.9
        layer.shadowRadius = 3.0
        layer.shadowOffset = .zero
        if selected {
            isOpaque = true
            alpha = 1.0
            tintColor = .systemBlue
        } else {
            isOpaque = false
            alpha = 0.75
            tintColor = .systemGray
        }
        setNeedsDisplay()
    }
}
