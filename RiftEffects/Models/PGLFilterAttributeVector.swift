//
//  PGLFilterAttributeVector.swift
//  RiftEffects
//
//  Created by Will on 1/24/25.
//  Copyright © 2025 Will Loew-Blosser. All rights reserved.
//

import UIKit

class PGLFilterAttributeVector: PGLFilterAttribute {
    // value of the vector attribute is the current point of the filter
    // three vars must be set to do vector panning
    // animationTime, startPoint & endPoint
    var vectorLength:Float = 0.0
    var vectorAngle:Float = 0.0  //radians
    var vectorSin: Float = 0.0
    var vectorCos: Float = 0.0
    var xSign: Float = 1.0
    var xDelta: Float = 0.0
    var incrementDirection = 1 // changes sign on end of variation range 1 or -1

    //MARK: vary from to
    var startPoint: CIVector?
    var endPoint: CIVector? {
        didSet {  // setting the endpoint implies that startPoint is the current position
            if let newPoint = endPoint {

            let xSqr = pow((newPoint.x - startPoint!.x), 2.0)
            let ySqr = pow ((newPoint.y - startPoint!.y), 2.0)
            vectorLength =  sqrtf( Float(xSqr + ySqr) )
            vectorAngle = asin(Float((newPoint.y - startPoint!.y))/vectorLength )
            vectorCos = cos(vectorAngle)
            vectorSin = sin(vectorAngle)
            xDelta = Float(newPoint.x - startPoint!.x)
            if xDelta < 0.0 {
                xSign = -1.0 } // avoid NAN error from sign function if xDelta is zero
            } else  {
                xSign = 1.0
                    // startPoint = nil  ?? why is this !!
                }

            // reset the attributeValueDelta for the vectorLength
            // other classes use attributeValueDelta based on range of the slider
            // which does not apply here
            if (varyTotalFrames > 0 ) // check for zero division nan

            {
                attributeValueDelta = vectorLength / Float(varyTotalFrames)
            }
        }
    }
    /// Authoritative value, in FilterCanvasSize-relative coordinates - independent of the
    /// live view/drawable size, navigation history, or which view resized last.
    var canvasVector: CIVector?
    /// The mapping this attribute's CIFilter value was last pushed with; used by
    /// `applyMapping(_:)` to avoid redundant pushes.
    var appliedMapping: PGLParmMapping?

    //MARK: center link
    /// Linked kCIInputCenterKey parms - see PGLFilterAttribute MARK: Parm Link.
    /// Targets follow every master set(_:), including the per-frame Vary steps.
    private var isPropagatingLink = false

    required init?(pglFilter: PGLSourceFilter, attributeDict: [String:Any], inputKey: String ) {
        super.init(pglFilter: pglFilter, attributeDict: attributeDict, inputKey: inputKey)
        if defaultValue == nil {

            var cornerPoint: CGPoint?
//            NSLog("PGLFilterAttributeVector does not have default")
            let insetRect = CGRect(x: 30, y: 30, width: FilterCanvasSize.width, height: FilterCanvasSize.height).insetBy(dx: 100.0, dy: 100.0)
            // assuming LLO here... Lower Left Origin coordinates
            switch attributeName {
                case "inputTopLeft":
                  cornerPoint = CGPoint(x: insetRect.origin.x, y: insetRect.maxY)  //LLO

                case "inputTopRight" :
                   cornerPoint = CGPoint(x: insetRect.maxX, y: insetRect.maxY)  //LLO

                case "inputBottomLeft":
                    cornerPoint = insetRect.origin //LLO

                case "inputBottomRight":
                    cornerPoint = CGPoint(x: insetRect.maxX, y: insetRect.origin.y) //LLO 

                default:
                    if !shouldSetDefaultVectorValue() {
                        // do not set cornerPoint default for PGLAttributeVectorExpand
                        // used by Tone Curve 
                        break
                    }
                    // set the cornerPoint to
                    // the midPoint offset of the insetRect

                    cornerPoint = CGPoint(x: insetRect.midX, y: insetRect.midY)
                        /// don't let multiple points land on top of each other
                    let adjustConstant = insetRect.height / 5.0
                    let offSet = adjustConstant * CGFloat(pglFilter.attributes.count)
                        // this assumes that this attibute has not been added yet
                        // so the count of the existing number of attributes can be the
                        // offset multiple
                    // adjust down and left from the center of the insetRect
                    cornerPoint?.x -= offSet
                    cornerPoint?.y -= offSet
//                    NSLog ("\( String(describing: self) + "-" + #function)" + " vector default is cornerPoint = \(cornerPoint)")

            }
            if cornerPoint != nil {
                set(CIVector(cgPoint: cornerPoint!))
            }
        }


    }

    func shouldSetDefaultVectorValue() -> Bool {
        return true
    }

//MARK: Vary vector start end
    func setVectorEndPoint() {
        if startPoint != nil
           {endPoint = getVectorValue() }
    }
    func setVectorStartPoint(){
        clearVaryHistory()  // a new Vary - nothing to step back to
        startPoint = getVectorValue()
    }

    /// the user dragged this point - a running Vary continues from the new position
    /// instead of returning to its old path
    func rebaseVary() {
        guard hasAnimation(), startPoint != nil
            else { return }
        setVectorStartPoint()
        setRandomVectorEndPoint()
        incrementDirection = 1
    }

    // MARK: Vary step backward
    /// one leg of the Vary - the point moves start to end and back, then a new random
    /// segment starts. The random points are kept for the pause jog dial step backward.
    struct VarySegment {
        let startPoint: CIVector
        let endPoint: CIVector
    }

    /// prior segments - the step backward goes back at most two starting points
    var varyHistory = [VarySegment]()
    /// segments stepped back through - stepping forward again retraces them
    /// before new random segments are made
    var varyRedo = [VarySegment]()
    static let maxVaryHistory = 2

    func clearVaryHistory() {
        varyHistory.removeAll()
        varyRedo.removeAll()
    }

    func currentVarySegment() -> VarySegment? {
        guard let start = startPoint, let end = endPoint
            else { return nil }
        return VarySegment(startPoint: start, endPoint: end)
    }

    func restoreVary(segment: VarySegment) {
        startPoint = segment.startPoint
        endPoint = segment.endPoint
            // endPoint didSet recomputes vectorLength and the angle
    }

    /// forward step at the end of a segment - keep it for the step backward then
    /// retrace a segment stepped back through or make a new random one
    func nextVarySegment() {
        if let finishedSegment = currentVarySegment() {
            varyHistory.append(finishedSegment)
            if varyHistory.count > PGLFilterAttributeVector.maxVaryHistory {
                varyHistory.removeFirst()
            }
        }
        if let redoSegment = varyRedo.popLast() {
            restoreVary(segment: redoSegment)
        } else {
            setRandomVectorStartPoint()
            setRandomVectorEndPoint()
        }
        varyStepCounter = 0
    }

    /// the pause jog dial step backward - the inverse of the forward addAnimationStepTime(direction:)
    override func reverseAnimationStepTime() {
        if incrementDirection > 0 && varyStepCounter <= 1 {
            // the first step of this segment - the forward step came from the
            // end of the prior segment (counter -(varyTotalFrames + 1))
            if let currentSegment = currentVarySegment(),
               let priorSegment = varyHistory.popLast() {
                varyRedo.append(currentSegment)
                restoreVary(segment: priorSegment)
                varyStepCounter = -(varyTotalFrames + 1)
                incrementDirection = -1
                incrementValueDelta()
                return
            }
            // the oldest start point - back to it and hold there
            if varyStepCounter == 1 {
                varyStepCounter = 0
                incrementValueDelta()
            }
            return
        }
        varyStepCounter -= incrementDirection
        if abs(varyStepCounter) > varyTotalFrames {
            // the forward step flipped the direction here
            incrementDirection = incrementDirection * -1
            if attributeValueDelta != nil
                { attributeValueDelta = attributeValueDelta! * -1 }
        }
        incrementValueDelta()
    }
    // Vary action on UI.. set the vector move start point

    func endVectorPan() {
        startPoint = nil
        endPoint = nil
        clearVaryHistory()
    }

    func setRandomVectorEndPoint() {
        guard let startPoint = startPoint else { return }

        let startPointX = startPoint.x
        let startPointY = startPoint.y

        // Valid range is inset 20% from FilterCanvasSize edges
        let insetFraction: CGFloat = 0.2
        let minX = FilterCanvasSize.width * insetFraction
        let maxX = FilterCanvasSize.width * (1.0 - insetFraction)
        let minY = FilterCanvasSize.height * insetFraction
        let maxY = FilterCanvasSize.height * (1.0 - insetFraction)

        // Maximum change is 50% of the dimension from startPoint
        let maxChangeX = FilterCanvasSize.width * 0.8
        let maxChangeY = FilterCanvasSize.height * 0.8

        // Intersect both constraints to get safe bounds
        let lowerX = max(minX, startPointX - maxChangeX)
        let upperX = min(maxX, startPointX + maxChangeX)
        let lowerY = max(minY, startPointY - maxChangeY)
        let upperY = min(maxY, startPointY + maxChangeY)

        let newX: CGFloat = lowerX < upperX ? CGFloat.random(in: lowerX...upperX) : lowerX
        let newY: CGFloat = lowerY < upperY ? CGFloat.random(in: lowerY...upperY) : lowerY

//        NSLog("\(String(describing:self)) setRandomVectorEndPoint old value \(String(describing: endPoint))")

        endPoint = CIVector(x: newX, y: newY)
        varyStepCounter = 0 // reset for new endPoint

        NSLog("\(String(describing:self)) setRandomVectorEndPoint new value \(String(describing: endPoint))")
    }

    func setRandomVectorStartPoint() {
       // guard let startPoint = startPoint else { return }

//        let startPointX = startPoint.x
//        let startPointY = startPoint.y

        // Valid range is inset 20% from FilterCanvasSize edges
        let insetFraction: CGFloat = 0.2
        let minX = FilterCanvasSize.width * insetFraction
        let maxX = FilterCanvasSize.width * (1.0 - insetFraction)
        let minY = FilterCanvasSize.height * insetFraction
        let maxY = FilterCanvasSize.height * (1.0 - insetFraction)

        // Maximum change is 50% of the dimension from startPoint
//        let maxChangeX = FilterCanvasSize.width * 0.5
//        let maxChangeY = FilterCanvasSize.height * 0.5


        let newX: CGFloat =  CGFloat.random(in: minX...maxX)
        let newY: CGFloat =  CGFloat.random(in: minY...maxY)

//        NSLog("\(String(describing:self)) setRandomVectorEndPoint old value \(String(describing: endPoint))")

        startPoint = CIVector(x: newX, y: newY)
        varyStepCounter = 0 // reset for new startPoint

        NSLog("\(String(describing:self)) setRandomVectorStartPoint new value \(String(describing: startPoint))")
    }

 // MARK: set
    override func set(_ value: Any) {
        if attributeName != nil {
            if let newVectorValue = value as? CIVector {
                parmInputState = .inputValueSet
                canvasVector = newVectorValue
                pushToFilter(mapping: currentParmMapping())
                propagateLink(newVectorValue)
            }
        }
    }

    // MARK: Center Link

    /// point parms may be linked - kCIInputCenterKey and every Position / Position3 vector
    /// whose value is a point in canvas coordinates.
    /// Offset vectors are displacements, not points, and are not linked.
    func isLinkablePoint() -> Bool {
        guard usesCanvasCoordinates()
            else { return false }
            // excludes Tone Curve expand, weights and affine UI vectors
        if (self is PGLGradientCornerAttribute) || (self is PGLGradientVectorAttribute) {
            // polygon corners and gradient points write the filter directly - no link propagation
            return false
        }
        if attributeName == kCIInputCenterKey {
            // some centers (PGLScaleFrame, PGLTriangleGradientFilter) carry no attributeType
            return true
        }
        return (attributeType == AttrType.Position.rawValue)
            || (attributeType == AttrType.Position3.rawValue)
    }

    override func isLinkable() -> Bool {
        return isLinkablePoint()
    }

    /// Link All skips the other points of the master's own filter -
    /// linking them would collapse the filter's points onto each other
    override func linkAllIncludes(_ candidate: PGLFilterAttribute) -> Bool {
        return candidate.aSourceFilter !== aSourceFilter
    }

    override func canLink(to target: PGLFilterAttribute) -> Bool {
        return target is PGLFilterAttributeVector
    }

    /// a target follows the master - stop its own Vary
    override func willBecomeLinkTarget() {
        if hasAnimation() {
            performActionOff()
        }
    }

    /// snap the new target to the current value of this master
    override func didLink(target: PGLFilterAttribute) {
        if let currentValue = getVectorValue() {
            target.set(CIVector(x: currentValue.x, y: currentValue.y))
                // x,y only - a 3D master (PGLFilterAttributeVector3) must not push z into a 2D target
        }
    }

    /// called at the end of set(_:) - copies the new value to the linked targets
    func propagateLink(_ newValue: CIVector) {
        guard isLinkMaster, !isPropagatingLink
            else { return }
        isPropagatingLink = true
        defer { isPropagatingLink = false }
        for aTarget in linkTargets {
            aTarget.set(newValue)
        }
    }

    /// linked targets follow the master - hide the position control so it is not dragged
    override func shouldHidePosition(userSelected: Bool) -> Bool {
        return isLinkTarget
    }

    override func getVectorValue() -> CIVector? {
        return canvasVector
    }

    /// Converts the canonical (FilterCanvasSize-relative) value through `mapping`
    /// and writes it into the actual CIFilter.
    func pushToFilter(mapping: PGLParmMapping) {
        guard let canvasVector, attributeName != nil else { return }
        let renderVector = (attributeType == AttrType.Offset.rawValue)
            ? mapping.toRender(offset: canvasVector)   // a delta - scale only, no reference origin
            : mapping.toRender(canvasVector)
        aSourceFilter?.setVectorValue(newValue: renderVector, keyName: attributeName!)
        appliedMapping = mapping
    }

    override func applyMapping(_ mapping: PGLParmMapping) {
        guard usesCanvasCoordinates() else { return }
        // pushes only when the reference rect, render size or aspect fill changed
        if appliedMapping != mapping {
            pushToFilter(mapping: mapping)
        }
    }

    override func resizeFrom(savedSize: CGSize?) {
        // assumes setStoredValueToAttribute has already called set(...) with the raw value
        // loaded from CoreData - which is in the OLD saved coordinate space, not yet
        // FilterCanvasSize-relative. Remap the canonical value now that savedSize is known.
        // Uses getVectorValue()/set() (polymorphic) rather than canvasVector directly, so
        // subclasses that override those to delegate elsewhere (PGLFilterAttributeVectorUI's
        // centerPoint, PGLGradientCornerAttribute's corners array) get resized correctly too -
        // they never populate canvasVector at all.
        if !usesCanvasCoordinates() {
            // not a vector that should move..
            return
        }
        guard savedSize != nil, let currentVector = getVectorValue() else { return }
        let resizingTransform = resizeStoredTransform(savedSize, destination: FilterCanvasSize)
        set(currentVector.applying(resizingTransform))
        if startPoint != nil {
            startPoint = startPoint!.applying(resizingTransform)
        }
        if endPoint != nil {
            endPoint = endPoint!.applying(resizingTransform)
        }
        NSLog("\(String(describing:self)) resizeFrom(savedSize:), resizingTransform: \(resizingTransform), startPoint: \(String(describing: startPoint)), endPoint: \(String(describing: endPoint))")
    }


    override func performActionOff() {
        super.performActionOff()
        endVectorPan()
        attributeValueDelta = nil
            // stops animation

         varyState = .Initial
    }

    override  func setUICellDescription(_ uiCell: UITableViewCell) {
      var content = uiCell.defaultContentConfiguration()
      let newDescriptionString = self.attributeDisplayName ?? ""
      content.text = newDescriptionString
      content.imageProperties.tintColor = .secondaryLabel
        content.image = UIImage(systemName: "plus.circle")

        applyLinkDescription(to: &content)

      uiCell.contentConfiguration = content

    }

    // MARK: Swipe actions Vector

    fileprivate func addCancelAction(_ allActions: inout [PGLTableCellAction]) {
        // point 1 &/or point 2 set so allow Cancel
        let cancelVaryAction = PGLTableCellAction(action: "Cancel", newAttribute: nil, canPerformAction: true, targetAttribute: self)
        allActions.append(cancelVaryAction)

    }

    override  func addAnimationStepTime(direction: PGLStepDirection) {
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

        if (abs(varyStepCounter) > varyTotalFrames) {
            // || (varyStepCounter < 0) {
            // the (varyStepCounter < 0) is the wrong condition
            // where is the varyStepCounter going to -1 ?
            // because varyTotalFrames is zero

            // attributeValueDelta is not used for the vector increment
            incrementDirection = incrementDirection * -1
            NSLog("\(String(describing:self)) addAnimationStepTime incrementDirection flipped \(String(describing: incrementDirection))")
//            NSLog("varyStepCounter \(String(describing: varyStepCounter))")
//            NSLog("varyTotalFrames \(String(describing: varyTotalFrames))")

            if incrementDirection >= 0 {
                // on the start point switch
//                NSLog("\(String(describing:self)) PGLFilterAttributeVector set startPoint & endPoint")
                nextVarySegment()
            }
            if attributeValueDelta != nil
                { attributeValueDelta = attributeValueDelta! * -1 }
        }
        // now add the step
        varyStepCounter += incrementDirection
            // variationSteo not nil see hasAnimation() guard above
        incrementValueDelta()
    }

    override func incrementValueDelta() {
        // animation time range 0.0 to 1.0
        if !hasAnimation() {return }

        if (endPoint != nil)  && (startPoint != nil ){
//            let currentPoint = getVectorValue()
            // old animationTime is a value moving from -1 to +1
            let changeRatio: Float = Float(varyStepCounter) / Float(varyTotalFrames)
            let distanceOfIncrement = vectorLength * changeRatio
//            NSLog("\(String(describing: self)) incrementValueDelta \(Unmanaged.passUnretained(self).toOpaque()) attributeName: \(attributeName ?? "nil")")
//            NSLog("PGLFilterAttributeVector #incrementValueDelta changeRatio = \(String(describing: changeRatio) ) ")
//            NSLog("PGLFilterAttributeVector #incrementValueDelta vectorLength = \(String(describing: vectorLength) ) ")
//            NSLog("PGLFilterAttributeVector #incrementValueDelta distanceOfIncrement = \(String(describing: distanceOfIncrement) ) ")
//            NSLog("  ") // put in  a blank line

            let newX = Float(startPoint!.x) + (xSign * (vectorCos * distanceOfIncrement))
            let newY = Float(startPoint!.y) + (vectorSin * distanceOfIncrement)
            let newVector = CIVector(x: CGFloat(newX), y: CGFloat(newY))
//            NSLog("PGLFilterAttributeVector #incrementValueDelta currentVector = \(String(describing: getVectorValue()))")
//            NSLog("PGLFilterAttributeVector #incrementValueDelta \(attributeName) newVector = \(newVector)")
            set(newVector)

            postUIChange(attribute: self)
        }

    }
    override func setAnimationTimerDt(lengthSeconds: Float){
         // user has moved the rate of change control
         // value is 0...30
         // real step timing varies from min to max  from 0 sec to 30 sec
         // see #addStepTime() in #outputImage()
         // set the variationStep value
         // set the attributeValueDelta for change in each stop

         if vectorLength <=  0 { return } // end point for vectorlength must be set first

         let framesPerSec: Float = 60.0 // later read actual framerate from UI
         let oldTotalFrames = varyTotalFrames
         varyTotalFrames = Int(framesPerSec * lengthSeconds)
         rescaleVaryStepCounter(fromTotalFrames: oldTotalFrames)
            // vector position is varyStepCounter / varyTotalFrames - keep the point where it is
            // incrementDirection is not touched so the sweep direction continues


     }
   

    override func cellAction() -> [PGLTableCellAction] {
        if isLinkTarget {
            // a target follows the master - no Vary of its own
            return [linkAction("Unlink")]
        }
        var allActions = super.cellAction()
        if let centerLinkAction = linkCellAction() {
            allActions.append(centerLinkAction)
        }
        return allActions
    }

    override  func performAction(_ controller: PGLSelectParmController?) {

        switch varyState {
            case .Initial:
                    setVectorStartPoint()
                    setRandomVectorEndPoint()
                varyState = .VaryPt1Pt2 // move to next state for both from and to points set
                aSourceFilter?.startAnimation(attributeTarget: self)
//                NSLog("PGLFilterAttributeVector varyState .Initial")

            case .VaryPt1:
                // not used with the setRandomEndPoint
//                NSLog("PGLFilterAttributeVector varyState .VaryPt1")
                varyState = .Initial
            case .VaryPt1Pt2:
//                NSLog("PGLFilterAttributeVector varyState .VaryPt1Pt2")
                aSourceFilter?.stopAnimation(attributeTarget: self)
                 varyState = .Initial

            case .DissolveWrapper:
                removeWrapperFilter()
                varyState = .Initial
        }

    }

    override func performAction2(_ controller: PGLSelectParmController?) {

        // a new subUI cell was not added by the actionCells method
//        setVectorEndPoint()
        if varyState == .VaryPt1 {
            varyState = .VaryPt1Pt2 // move to next state for both from and to points set
            // set UI vary values
            setAnimationTimerDt(lengthSeconds: 5.0)

        }
    }

    func removeWrapperFilter() {
        aSourceFilter?.removeWrapperFilter()
    }

// MARK: Vector Scaling
    override func usesCanvasCoordinates() -> Bool {
        // only some PGLFilterAttributeVectors use canvas coordinates
        return true
    }

    func scaleVector(inputVector: CIVector, scaleBy: CGAffineTransform, invertScale: Bool) -> CIVector {
        var vectorFactor: CGAffineTransform!
        let newVectorPoint = inputVector.cgPointValue
//        NSLog(#function + "invertScale: \(invertScale) : newVectorPoint: \(newVectorPoint)")
        if invertScale {
            vectorFactor = scaleBy.inverted()
            // divide to smaller
        } else {
            vectorFactor = scaleBy
                // multiply to larger
        }
        let scaledPoint = newVectorPoint.applying(vectorFactor)
//        NSLog(#function + "scaledPoint: \(scaledPoint) ")
        let scaledVectorValue = CIVector.init(cgPoint: scaledPoint)
        return scaledVectorValue
    }


}
