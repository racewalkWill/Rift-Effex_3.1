//
//  PGLFilterAttribute.swift
//  PictureGlance
//
//  Created by Will on 8/19/17.
//  Copyright © 2017 Will Loew-Blosser All rights reserved.
//

import Foundation
import UIKit
import Photos
import CoreImage
import Accelerate
import os
import Combine


enum AttrClass: String {
    case Color = "CIColor"
    case Number = "NSNumber"
    case Vector = "CIVector"
    case Image = "CIImage"
    case Data =  "NSData"
    case Value = "NSValue"
    case Object = "NSObject"
    case String = "NSString"
    case AttributedString = "NSAttributedString"
}

enum AttrType: String {
    case Rectangle = "CIAttributeTypeRectangle"
    case Image = "CIAttributeTypeImage"
    case Scalar = "CIAttributeTypeScalar"
    case Position = "CIAttributeTypePosition"
    case Distance = "CIAttributeTypeDistance"
    case Angle = "CIAttributeTypeAngle"
    case Color = "CIAttributeTypeColor"
    case Time = "CIAttributeTypeTime"
    case Offset = "CIAttributeTypeOffset"
    case OpaqueColor =  "CIAttributeTypeOpaqueColor"
    case Position3 = "CIAttributeTypePosition3"
    case TypeCount = "CIAttributeTypeCount"
    case Transform = "CIAttributeTypeTransform"
    case Boolean = "CIAttributeTypeBoolean"
    case Gradient = "CIAttributeTypeGradient"

}

enum AttrUIType {

    case pointUI
    case rectUI
    case sliderUI
    case imagePickUI
    case filterPickUI
    case integerUI
    case timerSliderUI
    case textInputUI
    case fontUI
    case gradientCornerUI
    case booleanUI

}

enum VaryDissolveState {
    // state1 - Initial - actions are 'From' point 1 or run DissolveWrapper on 'Faces' points
    // state2 - VaryPt1 point1 is set - actions are 'To' point 2 & 'Cancel' back to state1
    // state3 - VaryPt1Pt2 point1 & point2 set - animation is running. action is 'Cancel' back to state1
    // state4 - DissolveWrapper is running - 'Cancel' back to state 1
    case Initial
    case VaryPt1
    case VaryPt1Pt2
    case DissolveWrapper
}

@MainActor
class PGLFilterAttribute {

    static let FlowChartSymbol = UIImage(systemName: "point.bottomleft.forward.to.arrowtriangle.uturn.scurvepath")
            //"flowchart")
    static let PhotoSymbol = UIImage(systemName: "photo.on.rectangle")
    static let PhotoSymbolSingle = UIImage(systemName: "photo")
    
//    static let PriorFilterSymbol = UIImage(systemName: "square.and.arrow.down.on.square")
    static let PriorFilterSymbol = UIImage(systemName:"chevron.down.square")

    static let MissingPhotoInput = UIImage(systemName: "rectangle") // looks empty...
    static let CurrentStackSymbol = UIImage(systemName: "square.stack.3d.up.fill")

//    static let ChildStackSymbol = UIImage(systemName: "bubble.middle.bottom")
    static let ChildStackSymbol = UIImage(systemName:"square.3.layers.3d.down.forward")
    
    static let ParentStackSymbol = UIImage(systemName: "arrow.down.doc")
    static let TopStackSymbol = UIImage(systemName: "square.stack.3d.up")
    static let SequenceSymbol = UIImage(systemName: "rectangle.portrait.arrowtriangle.2.outward")
    static let SequenceSymbolFilled = UIImage(systemName: "rectangle.portrait.on.rectangle.portrait.fill")

    // version 3.2 child stack levels
    static let ChildStack1Symbol = UIImage(systemName: "square.2.layers.3d")
    // was  "square.and.arrow.down"
    
    static let ChildStack2Symbol = UIImage(systemName: "square.2.layers.3d.bottom.filled")
    static let ChildStack3Symbol = UIImage(systemName: "square.3.layers.3d.bottom.filled")
    static let ChildStack4Symbol = UIImage(systemName: "square.stack" )
    static let ChildStack5Symbol = UIImage(systemName: "square.on.square.squareshape.controlhandle")
    static let CropSymbool = UIImage(systemName: "crop")
    static let OutputFilterSymbol = UIImage(systemName: "photo.badge.checkmark.fill")


                                           // arrow.down.doc
            // or
                //    doc.plaintext
                //    Arrow.up.doc
                //    Arrow.down.doc
                //    Bubble.middle.top
                //    Sidebar.squares.leading
                //    Square.stack.3d.up
                //    List.bullet.indent

   @objc var myFilter: CIFilter {
        didSet {
             self.aSourceFilter?.localFilter = myFilter // keep the two refs to the filter aligned
        }
    }
    var attributeName: String?
    var attributeDisplayName: String?
    var attributeType: String?
    var attributeClass: String?
    var classForAttribute: AnyClass?
    var attributeDescription: String?
    var minValue: Float?
    var sliderMinValue: Float?
    var sliderMaxValue: Float?
    var defaultValue: Float?
    var identityValue: Float?
//    var attributeStartValue: Float!
    var attributeValueDelta: Float? // usually nil, when nil parent filter timer controls the rate of change
//    var attributeFrameDelta: Float = 0.0
    var varyStepCounter = 0
    var varyTotalFrames = 600 // 10 secs @ 60 fps
    var storedParmValue: CDParmValue?


    var uiIndexPath: IndexPath?

    var initDict = [String:Any]()

    var inputCollection: PGLImageList? {
    // more general either ImageList or FilterList  why not incrment a set of filters too?
        didSet {
            // the picker sets the same list twice (PGLImageListPicker then #setUserPick) -
            // releasing it would tear down the new list's video players before they play
            if let oldValue, oldValue !== inputCollection {
                oldValue.releaseVars()
            }
        }
    }

    /// the image list that answers status - isSingular, isMultiple, isEmpty, count.
    /// A linked image target answers the list of its master - see PGLFilterAttributeImage
    var statusImageList: PGLImageList? {
        return inputCollection
    }


     weak var aSourceFilter: PGLSourceFilter?
    // weak: attributes can outlive their filter (table cells, stored closures, async saves)
    // so accesses become no-ops instead of dangling-reference crashes
    // This holds the real ciFilter in via the var PGLSourceFilter.localFilter
    // but attribute also holds the real ciFilter in myFilter var

    //    var keyPathString = \PGLFilterAttribute.myFilter.inputSaturation
    //    ReferenceWritableKeyPath<PGLFilterAttribute, Any>
    // add attributeMin, Max and Identity? They are strings in the dict.. need conversion to floating Point

    var isTransitionFilter = false  // cache at init time aSourceFilter is a weak var.

    var inputSourceMetadata: PGLAsset? // photo or filter name used as input data store

    var inputStack: PGLFilterStack? {
        didSet{
            // assign the output of the child to the input of this attribute
            if inputStack != nil {
                self.set( inputStack?.stackOutputImage(false) as Any)
                    // false means use the final image in the child stack... BUT
                    // the child is being created so it is the dynamic output at runtime that is the input
                    // to this attribute.
                    // this is a problem...

                inputSourceDescription = inputStack?.stackName ?? "filterStack"
            }
        }
    }
        // typically an image output from a stack is the input to the attribute

    var inputSource: (source: PGLFilterStack, at: Int)?  // usually the filter that feeds to this input

    var inputSourceDescription: String? // inputCollection or childStack or.... shows on the title of the parm cell

        // really should only be a var on the subclass PGLFilterAttributeImage..
        // but assignment methods are in this superclass


    var indentLevel = 0
    var indentWidth: CGFloat = 30.0

    // default rate is .005 
//    let timeRateMininium: Double = 0.00001 // not used 2020-11-22  Remove
    var uiIndexTag:Int = 0 // used by color and maybe others?
    var varyState: VaryDissolveState = .Initial
    var hasFilterInput: Bool?
        // flag for parm description
        // nil before any input is set by the UI
        // PGLUserAssetSelection sets to false when images are selected
        // PGLFilterStack sets to true when filter input is set

    var parmInputState = ParmInputState.valueParmNotSet

  required init?(pglFilter: PGLSourceFilter, attributeDict: [String:Any], inputKey: String ) {
        initDict = attributeDict // save for creating valueParms such as PGLRotateAffineUI
        myFilter = pglFilter.localFilter
        aSourceFilter = pglFilter  // weak var - nil after the filter is released
        attributeType = attributeDict[kCIAttributeType] as? String
        attributeClass = attributeDict[kCIAttributeClass] as? String
        if let rawDisplayName = attributeDict[kCIAttributeDisplayName] as? String {
            attributeDisplayName = NSLocalizedString(rawDisplayName, comment: "Filter attribute display name")
        }
        attributeDescription = attributeDict[kCIAttributeDescription] as? String
        attributeName = inputKey
        // CIFilter attribute dict values are NSNumber boxing a Double, so `as? Float`
        // fails even when a value is present - use .floatValue to convert unconditionally.
        minValue = (attributeDict[kCIAttributeMin] as? NSNumber)?.floatValue
        sliderMinValue = (attributeDict[kCIAttributeSliderMin] as? NSNumber)?.floatValue
        sliderMaxValue = (attributeDict[kCIAttributeSliderMax] as? NSNumber)?.floatValue
        defaultValue = (attributeDict[kCIAttributeDefault] as? NSNumber)?.floatValue // nil for affineTransform
        identityValue = (attributeDict[kCIAttributeIdentity] as? NSNumber)?.floatValue // nil for affineTransform

        isTransitionFilter = pglFilter.isTransitionCategoryFilter()
            // // cache at init time aSourceFilter is a weak var and may become nil

        if attributeClass != nil {
            classForAttribute = NSClassFromString(("RiftEffects." + attributeClass!)) }
    
//        inputSourceDescription = attributeDisplayName ?? "blank"

//        keyPathString = \self.class + "." + "myFilter" + "." + attributeName
        }

    func releaseVars() {
        unlinkAll(restoreSelf: false)
        inputCollection?.releaseVars()
        inputCollection = nil 
        inputStack = nil


    }

//    deinit {
//        Logger(subsystem: LogSubsystem, category: LogMemoryRelease).info("\( String(describing: self) + " - deinit" )")
//    }

    func movingCorner(atCorner: Vertex, startPoint: CGPoint, newPoint: CGPoint) {
           // implemented by rectangle subclass
       }

       // maybe subclassed if a attribute needs some special logic
       // knows the name of the attribute, the class and the type
       // hold ref to the filter, gets and sets the attribute values into the filter
       // this is the data object for a table cell row of filter attributes
       // PGLSourceFilter holds these.. subclass of  PGLSourceFilter if filter specific logic needed across multiple attributes
       // i.e. if constraints exist between attributes the PGLSourceFilter implements the filter as a subclass

       class func parmClass(parmDict: [String : Any ]) -> PGLFilterAttribute.Type {
           // based upon the attribute kCIAttributeClass value use this class
           // provides creation of correct subclass for the attribute

           let attributeTypeString = parmDict[kCIAttributeType] as? String
           let parmClassString = parmDict[kCIAttributeClass] as? String

           if parmClassString != nil {
                // many filter attributes do not have a value for the class string.. be careful with nil check!
               switch parmClassString!{
                   case AttrClass.Color.rawValue:
                       return PGLFilterAttributeColor.self

                   case  AttrClass.Number.rawValue :
                       switch attributeTypeString {
                           case AttrType.Angle.rawValue:
                               return PGLFilterAttributeAngle.self
                           case AttrType.Time.rawValue:
                               return PGLFilterAttributeTime.self
                           default:
                               return PGLFilterAttributeNumber.self
                       }

                   case AttrClass.Vector.rawValue  :
                       switch attributeTypeString {
                           case AttrType.Rectangle.rawValue:
                               return PGLAttributeRectangle.self
                       case AttrType.Position3.rawValue:
                               return PGLFilterAttributeVector3.self
                       default: return PGLFilterAttributeVector.self
                       }

                   case AttrClass.Image.rawValue :
                       if attributeTypeString == kPChildSequenceStack {
                           return PGLFilterAttrSequenceStack.self
                       } else {
                           return PGLFilterAttributeImage.self }

                  case  AttrClass.Data.rawValue  :
                        return PGLFilterAttributeData.self

                   case AttrClass.Value.rawValue  :
                       if attributeTypeString == AttrType.Transform.rawValue
                           {  return PGLFilterAttributeAffine.self }
                       else { return PGLFilterAttribute.self }

                   case AttrClass.Object.rawValue  :
                       return PGLFilterAttribute.self

                   case  AttrClass.String.rawValue :
                       return PGLFilterAttributeString.self

                case AttrClass.AttributedString.rawValue :
                    return PGLFilterAttributeAttributedString.self

                   default: return PGLFilterAttribute.self
               }
           } else {return PGLFilterAttribute.self}
       }


    func postUIChange(attribute: PGLFilterAttribute) {
        let uiNotification = Notification(name:PGLAttributeAnimationChange, object: attribute,userInfo: nil)

        NotificationCenter.default.post(uiNotification)
    }

    func parentParmFilterName() -> String {
        // answer name of the parent stack parm and filter
        return  (aSourceFilter?.descriptorDisplayName ?? "filter") +  ">" + (attributeDisplayName ?? "parm") 
    }

    func setUICellDescription(_ uiCell: UITableViewCell) {
        uiCell.textLabel?.text = attributeDisplayName ?? ""

        if let cellSlider = uiCell as?  PGLTableCellSlider {
            cellSlider.showTextValueInCell()
        }
        else if let cellSwitch = uiCell as? PGLTableCellSwitch {
            cellSwitch.switchControl?.isOn = getNumberValue()?.boolValue ?? false
        }
        else {
//            NSLog("PGLFilterAttribute #setUICellDescription \(uiCell.textLabel!.text)")
            uiCell.detailTextLabel?.text = valueString()
//            NSLog("PGLFilterAttribute #setUICellDescription detailTextLabel.text = \(uiCell.detailTextLabel?.text)")
        }
        uiCell.indentationLevel = indentLevel  // subclasses such as timer will indent parm
    }

    func descriptiveNameDetail() -> String {
        return (attributeDisplayName ?? "parm" ) //  + " " + (attributeDescription ?? "")
    }

    // MARK: image Collection input

    func setImageCollectionInput(cycleStack: PGLImageList) {

        let firstAsset = cycleStack.imageAssets.first
        setImageCollectionInput(cycleStack: cycleStack, firstAssetData: firstAsset)
        
    }

    
    func postListSizeChange( newList: PGLImageList) {
        guard let myCurrentList = statusImageList
        else { if newList.isMultiple()  {
                    postTransitionFilterAdd()   }
                return }
        if myCurrentList.isMultiple() && newList.isMultiple() {
            return // no change
        }
        if !myCurrentList.isMultiple() && newList.isMultiple() {
                // change notice
            postTransitionFilterAdd()
            return
        }
        if myCurrentList.isMultiple() && !newList.isMultiple() {
            postTransitionFilterRemove()
            return
        }
        if !myCurrentList.isMultiple() && !newList.isMultiple() {
            postTransitionFilterRemove()
            return
        }
    }

    func removeTransitionCounts() {
        // if filter is removed then remove its transition counts
        guard let myCurrentList = statusImageList
            else { return }
        if myCurrentList.isMultiple() {
            postTransitionFilterRemove()
        }
    }

    func addTransitionCounts() {
        // if filter is added then post its transition increment
        guard let myCurrentList = statusImageList
            else { return }
        if myCurrentList.isMultiple() {
            postTransitionFilterAdd()
        }
    }

    func postTransitionFilterAdd() {
        let updateNotification = Notification(name:PGLTransitionExists)
        NotificationCenter.default.post(name: updateNotification.name, object: nil, userInfo: ["transitionFilterAdd" : +1 ])
    }

    func postTransitionFilterRemove() {
        let updateNotification = Notification(name:PGLTransitionExists)
        NotificationCenter.default.post(name: updateNotification.name, object: nil, userInfo: ["transitionFilterAdd" : -1 ])
    }

    func setImageCollectionInput(cycleStack: PGLImageList, firstAssetData: PGLAsset?) {
        inputCollection = cycleStack
        inputSourceMetadata = firstAssetData  // provides description titles - optional

        inputCollection?.inputStack = inputStack // keep these aligned
        inputSourceDescription = cycleStack.collectionTitle
        guard attributeName != nil else
        { setImageParmState(newState: ParmInputState.missingImageInput)
            return
        }
        // use the loaded image when available; otherwise set an empty default
        // and wait for the cache request to deliver it
        if let availableImage = firstAssetData?.imageAtTargetSize() ?? firstAssetData?.imageAtNativeSize() {
            self.set(availableImage)
        } else {
                // wait for onImageReady
            self.set(CIImage.empty)
            firstAssetData?.onImageReady = { [weak self] ciImage in
                guard let self = self else { return }
                    //            self.aSourceFilter.setImageValue(newValue: ciImage, keyName: myAttributeName)
                self.set(ciImage)
                NSLog(#function + " set imageInput: \(ciImage)" )
            }
        }
        postRedrawFilterChange()
        if cycleStack.isEmpty() {
            setImageParmState(newState: ParmInputState.missingImageInput)
        } else {
            setImageParmState(newState: ParmInputState.inputPhoto) }
// also state of
//        ImageParm.inputChildStack
//        ImageParm.inputPriorFilter

        _ = aSourceFilter?.notifyTransitionsExist()
        if !cycleStack.isEmpty() {
                // ends the .none animation state of Trash 'Remove Images'
                // a still running Vary timer shows the play/pause button again
            NotificationCenter.default.post(name: PGLImageInputAdded, object: nil)
        }
    }

    func setTargetAttributeOfUserAssetCollection() {
        // if an inputCollection has a userAssetCollection
        // set it's targetFilterAttribute to self
        inputCollection?.userSelection?.myTargetFilterAttribute = self
    }

    func updateFromInputStack() {
        // if there is a child stack then get the current output as the input to this attribute
        if inputStack != nil {
            self.set( inputStack?.stackOutputImage(false) as Any)
        }
    }

    func setImageParmState(newState: ParmInputState) {
        // empty implementation in the superclass
        // see PGLFilterAttributeImage

    }

// MARK: flattened Filters
    func stackRowCount() -> Int {
       return inputStack?.stackRowCount() ?? 0
    }

    func addChildFilters(_ level: Int, into: inout Array<PGLFilterIndent>) {
       inputStack?.addChildFilters(level  , into: &into)
    }

    // MARK: description
    var description: String {
        get {
            var outputString =  "attributeName= " + String(describing: attributeName)
            outputString = outputString + " attributeDisplayName= " + String(describing: attributeDisplayName)

            outputString = outputString + " attributeType=" + String(describing: attributeType)
            outputString = outputString + " attributeClass= " + String(describing:  attributeClass)
            outputString = outputString + " classForAttribute= " + String(describing:  classForAttribute)
            outputString = outputString + " attributeDescription= " + String(describing:  attributeDescription)
            outputString = outputString + " minValue= " + String(describing:  minValue)
            outputString = outputString + " sliderMinValue= " + String(describing: sliderMinValue)
            outputString = outputString + " sliderMaxValue= " + String(describing: sliderMaxValue)
            outputString = outputString + " defaultValue= " + String(describing: defaultValue)
            outputString = outputString + " identityValue= " + String(describing: identityValue)
            return outputString
        }
    }

    func uiCellIdentifier() -> String {

        if isBooleanUI() { return "parmSwitchInputCell" }
        return  "parmNoDetailCell"
    }

    func getSourceDescription(imageType: ParmInputState) -> String {
        return inputSourceDescription ?? ""

    }

    func hasImageInput() -> Bool? {
        // super class this is not defined
        // only imageAttribute should answer true/false
        return nil
    }

    /// only PGLFilterAttributeImage has video input
    func videoInputExists() -> Bool {
        // subclass PGLFilterAttributeImage implements
        return false
    }

    func inputParmType() -> ParmInputState {
        // superclass default
        // see PGLFilterAttributeImage
        return parmInputState
    }

    func isMissingInput() -> Bool {
        switch parmInputState {
            case .valueParmNotSet , .missingImageInput:
                return true
            default:
                return false
        }

    }

    func getInputThumbnail(dimension: CGFloat = 200.0 ) -> UIImage{
        if hasFilterStackInput() || isImageInput() {
            if  let ciInput = getImageValue() {
                return ciInput.thumbnailUIImage(dimension)

                }
        }
        return UIImage()
    }

    func hasFilterStackInput() -> Bool {
        return inputStack != nil

    }

    func isSingleSourceInput() -> Bool {
        // PGLFilterAttrSequenceStack answers false
        // it will use a sequence of stacks as visual input
        return true
    }

    func valueString() -> String {
        // subclasses such as number will restrict the number of decimial places
        return String(describing: (getValue() ?? "") )
    }

        // MARK: Filter Updates

        /// some parms are authored/stored in FilterCanvasSize-relative coordinates and need
        /// to be converted to the live RenderTargetSize before the CIFilter runs.
        ///  does not apply to non position vector parms (such as color vectors)
    func usesCanvasCoordinates() -> Bool {
        // only some PGLFilterAttributeVectors use canvas coordinates
        return false
    }

    /// Convert this attribute's canonical (FilterCanvasSize-relative) value through
    /// `mapping` and push it into the actual CIFilter.
    /// Called once per output-image evaluation from `PGLSourceFilter.outputImageBasic()`.
    /// Default no-op; overridden by attributes that store canvas coordinates.
    func applyMapping(_ mapping: PGLParmMapping) {
    }

    /// The child stack feeding this image parm - directly or through its image list.
    /// Its reference rect is where that stack's image is drawn.
    func childStackForReference() -> PGLFilterStack? {
        if let inputStack {
            return inputStack
        }
        if inputCollection?.hasImageStack() ?? false {
            return inputCollection?.inputStack
        }
        return nil
    }

    /// the owning filter's mapping now - for value changes made outside a render pass
    /// (slider, drag, animation steps, load)
    func currentParmMapping() -> PGLParmMapping {
        return aSourceFilter?.parmMapping() ?? PGLParmMapping.current(referenceRect: nil)
    }
    // MARK: value change

    fileprivate func postRedrawFilterChange() {
        let notificationRedrawFilter = Notification(name: PGLRedrawFilterChange)
        NotificationCenter.default.post(name: notificationRedrawFilter.name, object: nil, userInfo: ["filterHasChanged" : true as AnyObject])
    }

    func set(_ value: Any ) {
        // use a system of double dispatch to address typing
        //
        parmInputState = .inputValueSet
        if attributeName != nil, attributeClass != nil {

            switch attributeClass! {
                //  moved to subclass ..Image               case  AttrClass.Image.rawValue : aSourceFilter.setImageValue(newValue: value as! CIImage, keyName: attributeName!)
                //                case  AttrClass.Number.rawValue : aSourceFilter.setNumberValue(newValue: value as! NSNumber, keyName: attributeName!)
                // Number case usually in subclass PGLFilterAttributeNumber method

            case AttrClass.Vector.rawValue :
                if let newVector = value as? CIVector {
                    aSourceFilter?.setVectorValue(newValue: newVector, keyName: attributeName!)}
                // vector case usually in subclass PGLFilterAttributeVector but Flash uses rectangle extent
            //                case AttrClass.Color.rawValue : aSourceFilter.setColorValue(newValue: value as! CIColor, keyName: attributeName!)
            case  AttrClass.Data.rawValue :
                if let data = value as? NSData {
                    aSourceFilter?.setDataValue(newValue: data, keyName: attributeName!) }

            case  AttrClass.Value.rawValue :
                if let myValue = value as? NSValue {
                    aSourceFilter?.setNSValue(newValue: myValue, keyName: attributeName!) }

            case  AttrClass.Object.rawValue :
                if let myObject = value as? NSObject {
                    aSourceFilter?.setObjectValue(newValue: myObject, keyName: attributeName!) }

            case  AttrClass.String.rawValue :
                if let myString = value as? NSString {
                    aSourceFilter?.setStringValue(newValue: myString, keyName: attributeName!) }

            default: Logger(subsystem: LogSubsystem, category: LogCategory).fault("Error- can not set value for unknown filter attribute class in \(String(describing: self.attributeName))")
                // raises error on a new attribute class
            }
        }
    }

    func getValue() -> Any? {
    // use a system of double dispatch to address typing?
        
    // return myFilter.value(forKey: attributeName!) as!
    // this is interesting .. the return type matters in Swift.. I was thinking smalltalk..
    // for a generic getValue setValue we actually need subclasses of this class
    // required subclass implementation with different return types..
    // think about this
    var generic: Any? = nil
    if attributeName != nil {
         generic = myFilter.value(forKey: attributeName!)
        }
//        NSLog("PGLFilterAttribute #getValue generic = \(generic)")
    return generic
    }
    
    func getImageValue() -> CIImage? {
        return getValue() as? CIImage
    }
    
    func getNumberValue() -> NSNumber? {
        let filterValue =  getValue() as? NSNumber
//        NSLog("PGLFilterAttribute #getValue filterValue = \(filterValue)")
       return filterValue

    }
    
    func getVectorValue() -> CIVector? {
        return getValue() as? CIVector
    }
    
    func getColorValue() -> CIColor? {
        return getValue() as? CIColor
    }
    
    func getDataValue() -> NSData? {
        return getValue() as? NSData
    }
    
    func getNSValue() -> NSValue? {
        return getValue() as? NSValue
    }
    func getObjectValue() -> NSObject? {
        return getValue() as? NSObject
    }
    func getStringValue() -> NSString? {
        return getValue() as? NSString
    }
  
    func isImageInput() -> Bool {
        return (attributeClass == "CIImage") || (attributeType == kCIAttributeTypeImage)
    }
    
    func isBackgroundImageInput() -> Bool {
       return (attributeType == kCIAttributeTypeImage) && (attributeName == kCIInputBackgroundImageKey)
      
    }

    func isMaskImageInput() -> Bool {
       return (attributeType == kCIAttributeTypeImage) && (attributeName == kCIInputMaskImageKey)

    }

    func isTimeTransition() -> Bool {
        // answer true if the attribute is for input time of a transition such as Dissolve
        return (attributeType == kCIAttributeTypeTime)
    }

    //MARK: Map Render/Filter values


   func logRenderTarget(newValue: String, oldValue: String, direction: String, keyName: String) {
       if PGLSourceFilter.LogRenderTargetSize {
           Logger(subsystem: LogSubsystem, category: LogParms).debug("logRenderTarget \(self.aSourceFilter?.descriptorDisplayName ?? "noFilterName") (  \(oldValue) -> \(newValue) ) \(direction) , \(keyName) )")
       }
   }

        /// Maps a UIKit view point (ULO) back to a FilterCanvasSize-relative CIVector (LLO).
        /// `viewSize` is the current metal/image view's own bounds size - the on-screen area
        /// the marker/drag gesture is relative to, independent of any global render-size state.
    func mapPoint2Vector(point: CGPoint, viewSize: CGSize) -> CIVector {

        let answerVector = currentParmMapping().canvasVector(for: point, viewSize: viewSize)
        logRenderTarget(newValue: answerVector.description, oldValue: point.debugDescription, direction: PGLSourceFilter.RenderMapDirection.uiToFilter.rawValue, keyName: self.attributeName ?? "noAttributeName")
        if PGLSourceFilter.LogParmValues {NSLog("\(String(describing:self)): mapPoint2Vector: \(point.debugDescription) -> \(answerVector.debugDescription)")
        }
        return answerVector
    }

    /// Maps a FilterCanvasSize-relative CIVector to a point in a UIKit view of `viewSize`.
    func mapVector2Point(vector: CIVector, viewSize: CGSize) -> CGPoint {
        var answerPoint: CGPoint
        if (vector.x < 0.0) || (vector.y < 0.0) {
            // it is some oddball initial neg value - place it at a reasonable default
            let reasonablePlace = FilterCanvasSize.height / 2.0
            let defaultVector = CIVector(x: reasonablePlace, y: reasonablePlace)
            answerPoint = currentParmMapping().viewPoint(for: defaultVector, viewSize: viewSize)
        } else {
            answerPoint = currentParmMapping().viewPoint(for: vector, viewSize: viewSize)
        }
        logRenderTarget(newValue: answerPoint.debugDescription, oldValue: vector.debugDescription, direction: PGLSourceFilter.RenderMapDirection.filterToUI.rawValue, keyName: self.attributeName ?? "noAttributeName")
        return answerPoint
    }

        ///  always display the position control view
        /// PGLFilterVectorAttributeVectorUI and PGLGradientVectorAttribute only shows if selected
    func shouldHidePosition(userSelected: Bool) -> Bool {
            // does not matter if the user selected this attribute
            // always show -
            // do not hide returns false
            return false
        }

    func okActionToSetValue() -> Bool {
        // subclass override to true if set value is deferred to the OK action of the parm cell
        return false
    }

    /// saved on different coordinate RenderTargetSize
    ///  map points to current Target size
    ///  ONLY used on read from dataStore
    func resizeFrom(savedSize: CGSize?) {
        // abstract superclass
        // only attribute parms with points need to implement
        // implementors will apply the #resizeStoredTransform(savedSize) to attribute values


    }

    // MARK: animation values
   

    func hasAnimation() -> Bool {
        return attributeValueDelta  != nil
    }

    /// true during reverseAnimationStepTime() - flipAnimationDirectionAtEnd() then
    /// marks the end of the prior segment instead of the start of the next
    var isReversingStep = false

    func addAnimationStepTime(direction: PGLStepDirection) {
        // called on every frame
        // if animationTime is nil then animation is not running
        // adds the delta value (currentDt) to the parm

        if !hasAnimation() { return }  // animationTime is Float
        switch direction {
            case .hold:
                return
            case .backward:
                reverseAnimationStepTime()
                return
            case .forward:
                break
        }

        // adjust animationTime by the current dt
        if (varyStepCounter > varyTotalFrames)  {
//            NSLog("PGLFilterAttribute addStepTime resetting from varyStepCounter = \(varyStepCounter)")
            flipAnimationDirectionAtEnd()
        }
        // now add the step

        varyStepCounter += 1
            // variationSteo not nil see hasAnimation() guard above
        incrementValueDelta()
    }

    /// the pause jog dial step backward - the inverse of the forward step.
    /// Forward: flip at varyStepCounter > varyTotalFrames, count up, add the delta.
    /// Backward: undo the flip at the segment start (counter 0), count down, subtract the delta.
    /// incrementValueDelta() runs with the delta negated so the subclasses
    /// (number, angle, color, affine) need no backward version.
    func reverseAnimationStepTime() {
        guard let delta = attributeValueDelta
            else { return }
        if varyStepCounter <= 0 {
            // back at the start of this segment - the forward step flipped here
            varyStepCounter = varyTotalFrames + 1
            attributeValueDelta = -delta
        }
        varyStepCounter -= 1
        isReversingStep = true
        attributeValueDelta = -(attributeValueDelta ?? delta)
        incrementValueDelta()
            // a value clamp at the min/max calls flipAnimationDirectionAtEnd()
        if let steppedDelta = attributeValueDelta {
            attributeValueDelta = -steppedDelta  // back to the forward sign
        }
        isReversingStep = false
    }

    func flipAnimationDirectionAtEnd() {
        // if the animation has reached  max value before the varyStepCounter
        // trigger the direction change
        varyStepCounter = isReversingStep ? varyTotalFrames + 1 : 0
            // stepping backward the clamp is the end of the prior segment
        if attributeValueDelta != nil
            { attributeValueDelta = attributeValueDelta! * -1 }
    }


    func setAnimationTimerDt(lengthSeconds: Float){
        // user has moved the rate of change control
        // value is 0...30
        // real step timing varies from min to max  from 0 sec to 30 sec
        // see #addStepTime() in #outputImage()
        // set the variationStep value
        // set the attributeValueDelta for change in each stop
        let framesPerSec: Float = 60.0 // later read actual framerate from UI
        let oldTotalFrames = varyTotalFrames
        varyTotalFrames = Int(framesPerSec * lengthSeconds)

        let attributeValueRange = (sliderMaxValue ?? 100.0) - (sliderMinValue ?? 0.0)
            // some filters do not define max or min values..

            // for total frames to increment to value
        if (varyTotalFrames > 0 ) // check for zero division nan
        {
            // a rate change on a running animation keeps its current direction -
            // a parm sweeping backward (negative delta) continues backward
            let direction: Float = (attributeValueDelta ?? 0.0) < 0.0 ? -1.0 : 1.0
            attributeValueDelta = direction * attributeValueRange / Float(varyTotalFrames)
            // hasAnimation is now true with value in attributeValueDelta
            rescaleVaryStepCounter(fromTotalFrames: oldTotalFrames)
        }
        else { attributeValueDelta = 0.0
                // keeps animation logic going but no changes in the attribute values
        }

        Logger(subsystem: LogSubsystem, category: LogCategory).notice( "#setAnimationTimerDt attributeValueDelta = \(String(describing: self.attributeValueDelta))")
    }


    /// keeps the same fraction of the current sweep when varyTotalFrames changes.
    /// Without this a shorter sweep can leave varyStepCounter past the new varyTotalFrames,
    /// so the next frame flips the direction (and a vector jumps to a new position)
    func rescaleVaryStepCounter(fromTotalFrames oldTotalFrames: Int) {
        guard oldTotalFrames > 0, varyTotalFrames > 0, oldTotalFrames != varyTotalFrames
            else { return }
        let sweepFraction = Float(varyStepCounter) / Float(oldTotalFrames)
        varyStepCounter = Int((sweepFraction * Float(varyTotalFrames)).rounded())
    }

    func getTimerDt() -> Float {
        return attributeValueDelta ?? 0.0
    }

    func incrementValueDelta() {
        // subclasses should override
        // see PGLFilterAttributeNumber for the numeric vary rate
    }
    func hasInputCollection() -> Bool {
        // more than one input image exists
        if let theSize = statusImageList?.maxAssetsOrImagesCount() {
            return theSize > 1
        }
        return false
    }

//    func hasUserAssetSelection() -> Bool {
//        if !hasInputCollection() { return false}
//        if (inputCollection?.userSelection) != nil {
//            return true
//        }
//        else {return false}
//    }

    func getUserAssetSelection() -> PGLUserAssetSelection? {

            return inputCollection?.userSelection

    }



    func isSingluar() -> Bool {

        if hasInputCollection()
            // this answers false if only one image in the collection
            { return statusImageList?.isSingular() ?? false }
        else { return false }
    }

    func hasOnePhoto() -> Bool {
        if let myList = statusImageList {
             return myList.isSingular()}
        else { return false }
    }

    func setToIncrementEach() {
        if let myInput = inputCollection {
            // may not have an input collection
            myInput.nextType = NextElement.each
        }

    }

    func increment() {
        if attributeClass == nil {
            return
        }
        switch attributeClass! {
            case  AttrClass.Image.rawValue :
                if hasInputCollection() {
                    if let nextImage = inputCollection?.increment() {

                        aSourceFilter?.setImageValue(newValue: nextImage, keyName: attributeName!)
                        }
                    }
            case  AttrClass.Number.rawValue : if let numberValue = self.getNumberValue() {
                        let newValue = numberValue.doubleValue + 1.0
                        self.set(newValue) }

            case AttrClass.Vector.rawValue :  if let vectorValue = self.getVectorValue() {
                       let newVector = CIVector(x: vectorValue.x + 1.0, y: vectorValue.y + 1.0)
                       self.set(newVector)
                    }

            case AttrClass.Color.rawValue : if let colorValue = self.getColorValue() {
                       let newColor = CIColor(red: colorValue.red + 0.1 , green: colorValue.green + 0.1, blue: colorValue.blue + 0.1)
                       self.set(newColor)
                        }
            case  AttrClass.Data.rawValue :   if let dataValue = getDataValue() {
                            set(dataValue as Any)  // increment semenatics do not work for a data object
    //                NSLog("PGLFilterAttribute increment on NSData ")
                    }
            case  AttrClass.Value.rawValue :  if let aNSValue = getNSValue() {
                            set(aNSValue as Any) // increment semenatics do not work for a data object
    //                NSLog("PGLFilterAttribute increment on NSValue ")
                }
            case  AttrClass.Object.rawValue :  if let objectValue = getObjectValue() {
                    set(objectValue as Any) }
            case  AttrClass.String.rawValue :  if let stringValue = getStringValue() {
                    set(stringValue as String + "increment") }

            default: Logger(subsystem: LogSubsystem, category: LogCategory).fault("new attribute class")
            }
    }

    /// the pause jog dial step backward - an image input moves back to the prior image.
    /// Only image lists step backward, the other increment() cases are not animation.
    func decrement() {
        if attributeClass == AttrClass.Image.rawValue, hasInputCollection() {
            if let priorImage = inputCollection?.decrement() {
                aSourceFilter?.setImageValue(newValue: priorImage, keyName: attributeName!)
            }
        }
    }

    // MARK: child attributes
    func valueInterface() -> [PGLFilterAttribute] {
        // subclasses such as PGLFilterAttributeAffine implement a attributeUI collection
        // single affine parm attribute needs three independent settings rotate, scale, translate
        // also use color as collection of valueUI cells
        return [self]
    }

    // MARK: Swipe support

        /// super class empty implementation
    func setChildStackMode(inAppStack: PGLAppStack) {

    }

    func varyTimerAttribute() -> PGLFilterAttribute? {
            // override to answer nil in some subclasses (image etc)

        guard let mySourceFilter = self.aSourceFilter
            else { return nil }
        if let newTimerRow = PGLTimerRateAttributeUI(pglFilter: mySourceFilter, attributeDict: self.initDict, inputKey: self.attributeName!) {
            newTimerRow.filterAttribute(parent: self)
                // triggers change to animation state
//            newTimerRow.startCellAnimationTimer()
            return newTimerRow}
        else { return nil }
    }

    func performAction(_ controller: PGLSelectParmController?) {
       
        // user has selected swipe cell action 'Vary'
        aSourceFilter?.animate(attributeTarget: self)

    }
    func performActionOff() {
        aSourceFilter?.attribute(removeAnimationTarget: self)

    }

    func postVaryTimerRunning(){
        let updateNotification = Notification(name:PGLVaryTimerRunning)
        NotificationCenter.default.post(name: updateNotification.name, object: nil, userInfo: ["varyTimerChange" : +1 as AnyObject])
    }

    func postVaryTimerOff(){
        let updateNotification = Notification(name:PGLVaryTimerRunning)
        NotificationCenter.default.post(name: updateNotification.name, object: nil, userInfo: ["varyTimerChange" : -1 as AnyObject])
    }


    // MARK: Parm Link
    // Linked parms form a star - one master drives one or more targets.
    // Subclasses that support links (PGLFilterAttributeVector center points,
    // PGLFilterAttributeImage image inputs) override isLinkable() and the hooks below.
    // Both directions are weak to avoid filter <-> filter retain cycles.

    weak var linkMaster: PGLFilterAttribute?
    private var linkTargetTable = NSHashTable<PGLFilterAttribute>.weakObjects()
    /// set by PGLSelectParmController before cellAction() - true if the app stack holds
    /// other parms this parm could link to
    var hasLinkCandidates = false

    var linkTargets: [PGLFilterAttribute] { linkTargetTable.allObjects }
    var isLinkMaster: Bool { linkTargetTable.count > 0 }
    var isLinkTarget: Bool { linkMaster != nil }
    var isLinked: Bool { isLinkMaster || isLinkTarget }

    /// true if this parm can take part in a link as master or target
    func isLinkable() -> Bool {
        return false
    }

    /// true if this parm can drive targets - may need more than isLinkable(), such as images to share
    func canBeLinkMaster() -> Bool {
        return isLinkable()
    }

    /// true if target is the same kind of parm as this master
    func canLink(to target: PGLFilterAttribute) -> Bool {
        return false
    }

    /// make target follow this parm. A target leaves any prior link group first.
    /// fromStore true restores a saved link - a master image parm whose photos are not on
    /// this device keeps its link instead of losing it on the next save.
    func link(target: PGLFilterAttribute, fromStore: Bool = false) {
        guard target !== self, !isLinkTarget, isLinkable(), target.isLinkable(), canLink(to: target)
            else { return }
        guard fromStore || canBeLinkMaster()
            else { return }
            // a target can not be a master - no chains
        target.unlinkAll()
        target.willBecomeLinkTarget()
        target.linkMaster = self
        linkTargetTable.add(target)
        didLink(target: target)
    }

    func unlink(target: PGLFilterAttribute, restoreTarget: Bool = true) {
        target.linkMaster = nil
        linkTargetTable.remove(target)
        if restoreTarget {
            target.didUnlinkFromMaster()
        }
    }

    /// remove this parm from its link group, as master or as target.
    /// restoreSelf false skips this parm's own restore - used on release.
    /// Targets of this parm live in other filters and are always restored.
    func unlinkAll(restoreSelf: Bool = true) {
        linkMaster?.unlink(target: self, restoreTarget: restoreSelf)
        for aTarget in linkTargets {
            unlink(target: aTarget)
        }
    }

    /// move the links of this parm to newParm - the matching parm of a replacing filter.
    /// Call after the inputs and input state of this parm are moved to newParm.
    /// A target that can not follow newParm shows its own input again.
    func moveLinks(to newParm: PGLFilterAttribute) {
        if let master = linkMaster {
            master.unlink(target: self, restoreTarget: false)
            master.link(target: newParm, fromStore: true)
        }
        for aTarget in linkTargets {
            unlink(target: aTarget, restoreTarget: false)
            newParm.link(target: aTarget, fromStore: true)
            if aTarget.linkMaster !== newParm {
                aTarget.didUnlinkFromMaster()
            }
        }
    }

    /// hook - called on the target before it joins a master
    func willBecomeLinkTarget() { }

    /// hook - called on the master after target joins - sync the target to the master value
    func didLink(target: PGLFilterAttribute) { }

    /// hook - called on the target after it leaves its master
    func didUnlinkFromMaster() { }

    /// name of this parm in link descriptions on the parm cells
    func linkDisplayName() -> String {
        return aSourceFilter?.descriptorDisplayName ?? "filter"
    }

    /// adds the link symbol and the "Linked to" / "Follows" subtitle to a parm cell
    func applyLinkDescription(to content: inout UIListContentConfiguration) {
        if isLinkMaster {
            content.image = UIImage(systemName: "link.circle.fill")
            content.imageProperties.tintColor = .tintColor
            let targetNames = linkTargets.map { $0.linkDisplayName() }
            let format = NSLocalizedString("Linked to %@", comment: "parm cell subtitle - center point drives the listed filters")
            content.secondaryText = String(format: format, targetNames.formatted(.list(type: .and)))
        } else if let master = linkMaster {
            content.image = UIImage(systemName: "link")
            content.imageProperties.tintColor = .tintColor
            let format = NSLocalizedString("Follows %@", comment: "parm cell subtitle - center point follows the named filter")
            content.secondaryText = String(format: format, master.linkDisplayName())
        }
    }

    /// literal keys so the compiler extracts the Link swipe labels into Localizable.xcstrings.
    /// PGLTableCellAction.localizedLabel looks them up by the English swipeLabel.
    static let linkSwipeLabels = [
        NSLocalizedString("Link", comment: "Swipe action label - link this center point to the center points of other filters"),
        NSLocalizedString("Unlink", comment: "Swipe action label - remove the center point link")
    ]

    func linkAction(_ label: String) -> PGLTableCellAction {
        let newLinkAction = PGLTableCellAction(action: label, newAttribute: nil, canPerformAction: true, targetAttribute: self)
        newLinkAction.performLink = true
        return newLinkAction
    }

    /// the Link or Unlink swipe action for this parm, or nil if it has neither
    func linkCellAction() -> PGLTableCellAction? {
        if isLinked {
            return linkAction("Unlink")
        }
        if hasLinkCandidates && (canBeLinkMaster() || isLinkable()) {
            // a master links its targets - a parm that can not be a master follows a master
            return linkAction("Link")
        }
        return nil
    }

    /// true if Link All in the link picker should link candidate - subclasses may skip some
    func linkAllIncludes(_ candidate: PGLFilterAttribute) -> Bool {
        return true
    }

    /// title and message of the link picker action sheet
    func linkPickerTitle() -> String {
        return NSLocalizedString("Link Point", comment: "action sheet title - link point parms of filters")
    }

    func linkPickerMessage() -> String {
        return NSLocalizedString("The linked point moves with this point.", comment: "action sheet message - link point parms")
    }

    /// action sheet message when this parm picks the master it follows
    func linkFollowPickerMessage() -> String {
        return linkPickerMessage()
    }

    func cellAction() -> [PGLTableCellAction] {
        //[(action:String,newCell:PGLFilterAttribute?) ]
        // subclasses override
        var allActions = [PGLTableCellAction]()
            // [(action:String,newCell:PGLFilterAttribute?) ]()

        if !hasAnimation() { // add Vary
            if let newVaryAttribute = varyTimerAttribute() {
                let varyAction = PGLTableCellAction(action: "Vary", newAttribute: newVaryAttribute, canPerformAction: true, targetAttribute: self)
                allActions.append(varyAction) }
            }
            else { // add Cancel
                let cancelVaryAction = PGLTableCellAction(action: "Cancel", newAttribute: nil, canPerformAction: true, targetAttribute: self)
                allActions.append(cancelVaryAction) }

            // the Vary cell needs to have it's own swipe actions of  Cancel, OK
            // the Vary cell controls the rate of change with it's own slider
            // the timerParent actually does the start / stop of the animation change to the parm value
            // it signals the filter
            //  currentFilter?.attribute(animateTarget: tappedAttribute)
            // or
            // currentFilter?attribute(removeAnimationTarget: PGLFilterAttribute)
            // the timer method is the #addStepTime


        return allActions
    }

    func segueName() -> String? {
          // subclasses override in the case where only a segue
        return nil
    }
    
    func performAction2(_ controller: PGLSelectParmController?) {
        // subclasses override in the case where only a segue or command is needed
        // a new subUI cell was not added by the actionCells method
     
    }

    func restoreOldValue() {
        // implement in subclasses for the various setValue types
        // each type should have a var for the last value to restore
        // future may be an array of changes.

    }

    // MARK: MoveTo Point
    func moveTo(startPoint: CGPoint, newPoint: CGPoint, inView: UIView) {
        // move is ended..
        switch attributeClass! {
        case AttrClass.Vector.rawValue :
            // map back to flipped vertical
            // this can be deleted.. moveTo... not called
            let flippedVertical = inView.bounds.height - newPoint.y
            let newVector = CIVector(x: newPoint.x, y: flippedVertical)
            self.set(newVector)
        case AttrClass.Color.rawValue: break
        case  AttrClass.Image.rawValue : break
        case  AttrClass.Number.rawValue :  break
        case  AttrClass.Data.rawValue :  break
        case  AttrClass.Value.rawValue : break
        case  AttrClass.Object.rawValue : break
        case  AttrClass.String.rawValue :  break
        case  AttrClass.AttributedString.rawValue : break

        default: assert(true == false)  // raises error on a new attribute class
        }
    }
    
    func movingChange(startPoint: CGPoint, newPoint: CGPoint, inView: UIView) {
        // pan move in progress.. update as needed
        switch attributeClass! {
        case AttrClass.Vector.rawValue :
            // map back to flipped vertical
             // this can be deleted for the ordinary point.. movingChange...
            // the rectangle subclass still uses this protocol

            let flippedVertical = inView.bounds.height - newPoint.y
            let newVector = CIVector(x: newPoint.x, y: flippedVertical)
            self.set(newVector)
        case AttrClass.Color.rawValue: break
        case  AttrClass.Image.rawValue : break
        case  AttrClass.Number.rawValue :  break
        case  AttrClass.Data.rawValue :  break
        case  AttrClass.Value.rawValue : break
        case  AttrClass.Object.rawValue : break
        case  AttrClass.String.rawValue :  break
         case  AttrClass.AttributedString.rawValue : break
            
        default: assert(true == false)  // raises error on a new attribute class
        }
    }

    // MARK: Subclass type
    // these will be moved to subclass as they are created
    func isVector() -> Bool {
        return attributeClass == AttrClass.Vector.rawValue
    }
    
    func attributeUIType() -> AttrUIType {
        // assumes these types do not overlap
        // isGradientCorner must be checked before isPointUI: PGLGradientCornerAttribute
        // is built with CIAttributeTypePosition, so isPointUI() would otherwise also answer true
        // and this method would never report gradientCornerUI.
        if isGradientCorner() { return AttrUIType.gradientCornerUI}
        if isPointUI() { return AttrUIType.pointUI}
        // isBooleanUI must be checked before isSliderUI: boolean attributes have
        // attributeClass == NSNumber, which isSliderUI() also matches on.
        if isBooleanUI() { return AttrUIType.booleanUI}

        if isSliderUI() {  return AttrUIType.sliderUI}
        if isImageUI() {  return AttrUIType.imagePickUI}
        if isRectUI()  { return AttrUIType.rectUI}
        if isTextInputUI() {return AttrUIType.textInputUI}
        if isFontUI() { return  AttrUIType.fontUI}
        // else
        return AttrUIType.filterPickUI
    }
    func isRectUI()->Bool {

        return false // subclass PGLFilterAttributeRectangle answers true
        // where attributeType= "CIAttributeTypeRectangle"
        //  & attributeClass= AttrClass.Vector.rawValue
    }

    func isSliderUI()-> Bool {
         let isNumberScalar = ( attributeType == AttrType.Scalar.rawValue  )
         let isNumberDistance = ( attributeType == AttrType.Distance.rawValue  )
         let isNumberAngle = ( attributeType == AttrType.Angle.rawValue )
         let hasSliderValue = ( sliderMinValue != nil ) && (sliderMaxValue != nil)
         let isColorSlider = (attributeClass == AttrClass.Color.rawValue)  // and should be a PGLFilterAttributeColor instance
         let isTransform = (attributeType == AttrType.Transform.rawValue)
        let isNumberClass = (attributeClass == AttrClass.Number.rawValue)
         let answer = ( isNumberScalar || isNumberDistance || isNumberAngle  || hasSliderValue || isColorSlider  || isTransform || isNumberClass )
//            NSLog("attribute \(attributeName) isSliderUI = \(answer)")
        return answer
    }

    func isBooleanUI() -> Bool {
        // CICoreMLModelFilter, CICameraCalibrationLensCorrection, CINinePartStretched,
        // CINinePartTiled, CIPerspectiveCorrection, TiltShift, CIPaletteCentroid, CIPalettize
        return attributeType == AttrType.Boolean.rawValue
    }

    func isPointUI() -> Bool {
        let isVectorPosition = (attributeClass == AttrClass.Vector.rawValue )
        if attributeType != nil {
            // who needs this additional check on attributeType?
            return ((attributeType == AttrType.Position.rawValue) || (attributeType == AttrType.Position3.rawValue) || (attributeType == AttrType.Offset.rawValue ) )
        }
        else { return isVectorPosition }
            // where attributeType is not defined then use the attributeClass only
    }

    func isGradientCorner() -> Bool {
        return ( self is PGLGradientCornerAttribute )

    }

    func isTextInputUI() -> Bool {
        // CIAttributedTextImageGenerator inputText,
        // CIAztecCodeGenerator inputMessage
        // CICode128BarcodeGenerator  inputMessage
        // CIPDF417BarcodeGenerator  inputMessage
        // CIQRCodeGenerator  inputMessage inputCorrectionLevel
        // CITextImageGenerator inputText inputFontName

        if attributeName == "inputFontName" {
            return false}
        if attributeClass == AttrClass.String.rawValue {
            return true }
        if (attributeName == "inputText") || (attributeName == "inputMessage")
            { return true }

        return false // default value
    }
    func isFontUI() -> Bool {
        // attribute will use UIFontPickerViewController
        return (attributeName == "inputFontName")
    }

    func isImageUI() -> Bool {
        let isImage = (attributeClass ==  AttrClass.Image.rawValue  )
//            && attributeType == "CIAttributeTypeImage" )
        return isImage
    }

    // MARK: controlImageView






}











