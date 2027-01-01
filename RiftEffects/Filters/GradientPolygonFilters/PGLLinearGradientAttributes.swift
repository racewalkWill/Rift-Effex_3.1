//
//  PGLLinearGradientAttributes.swift
//  RiftEffects
//
//  Created by Will on 12/31/26.
//  Copyright © 2026 Will Loew-Blosser. All rights reserved.
//

import Foundation
import CoreImage
import CoreData

// Attributes of PGLLinearGradientFilter.
//
// Core Data rows of one linear gradient filter:
//   inputPoint0, inputPoint1  CDAttributeVector - the position. Authoritative on load.
//   inputCenter               CDAttributeVector - Center Vary and the Center link only
//   inputAngle                CDAttributeAngle  - Angle Vary only
//   inputGradientWidth        CDAttributeNumber - Width Vary only
// The Center, Angle and Width row values are written but ignored on load: the rows load in
// any order (CDStoredFilter.values is a set) and #resizeFrom(savedSize:) can change the
// angle and width the points describe.

// MARK: Center

/// Center of the gradient - the drag handle, Vary and Center link.
/// The value is held by the parent filter (PGLCenterPoint) - see PGLFilterAttributeVectorUI
class PGLLinearGradientCenterAttribute: PGLFilterAttributeVectorUI {

    override func resizeFrom(savedSize: CGSize?) {
        // the position comes from the point rows - only the restored Vary path is resized
        guard savedSize != nil else { return }
        let resizingTransform = resizeStoredTransform(savedSize, destination: FilterCanvasSize)
        if let savedStart = startPoint {
            startPoint = savedStart.applying(resizingTransform)
        }
        if let savedEnd = endPoint {
            endPoint = savedEnd.applying(resizingTransform)
                // endPoint didSet recomputes the vary length from the startPoint above
        }
    }
}

extension PGLLinearGradientCenterAttribute {
    @objc override func setStoredValueToAttribute(_ value: CDParmValue) {
        // Vary and link only - the center position comes from the inputPoint0/inputPoint1 rows
        storedParmValue = value
        setVaryRate()
        guard hasAnimation(),
              let storedValue = value as? CDAttributeVector,
              let vectorX = storedValue.vectorX,
              let vectorY = storedValue.vectorY
            else { return }
        startPoint = canvasValue(fromStored: CIVector(x: CGFloat(truncating: vectorX), y: CGFloat(truncating: vectorY)))
        if let vectorEndX = storedValue.vectorEndX, let vectorEndY = storedValue.vectorEndY {
            endPoint = canvasValue(fromStored: CIVector(x: CGFloat(truncating: vectorEndX), y: CGFloat(truncating: vectorEndY)))
        }
    }
}

// MARK: Angle

/// rotation of the gradient line - value held by the parent filter as gradientAngle
class PGLLinearGradientAngleAttribute: PGLFilterAttributeAngle {

    override func getValue() -> Any? {
        // the CIFilter has no inputAngle - do not read it
        if let myParent = self.aSourceFilter as? PGLLinearGradientFilter {
            return NSNumber(value: Double(myParent.gradientAngle))
        }
        else { return nil }
    }
}

extension PGLLinearGradientAngleAttribute {
    @objc override func setStoredValueToAttribute(_ value: CDParmValue) {
        // Vary only - the angle comes from the inputPoint0/inputPoint1 rows
        storedParmValue = value
        setVaryRate()
    }
}

// MARK: Width

/// width of the gradient transition - value held by the parent filter as gradientWidth
class PGLLinearGradientWidthAttribute: PGLGradientWidthAttribute {
}

extension PGLLinearGradientWidthAttribute {
    @objc override func setStoredValueToAttribute(_ value: CDParmValue) {
        // Vary only - the width comes from the inputPoint0/inputPoint1 rows
        storedParmValue = value
        setVaryRate()
    }
}

// MARK: Points

/// inputPoint0 / inputPoint1 of the CIFilter - persistence only.
/// Not in the filter's attributes, so not in the parm list, the parm mapping or links.
/// The value is the canvas space point derived from the parent's Center, Angle and Width.
class PGLLinearGradientPointAttribute: PGLFilterAttributeVector {

    override func shouldSetDefaultVectorValue() -> Bool {
        return false
    }

    override func getVectorValue() -> CIVector? {
        guard let myParent = self.aSourceFilter as? PGLLinearGradientFilter,
              let keyName = attributeName,
              let canvasPoint = myParent.canvasPoint(keyName: keyName)
            else { return nil }
        return CIVector(cgPoint: canvasPoint)
    }

    override func set(_ value: Any) {
        // a canvas point from Core Data - the parent derives Center, Angle and Width from it
        guard let keyName = attributeName,
              let newVectorValue = value as? CIVector
            else { return }
        parmInputState = .inputValueSet
        aSourceFilter?.setVectorValue(newValue: newVectorValue, keyName: keyName)
    }

    override func applyMapping(_ mapping: PGLParmMapping) {
        // the parent writes the render space points - PGLLinearGradientFilter #recomputeRenderPoints
    }

    override func isLinkable() -> Bool {
        return false
    }

    override func shouldHidePosition(userSelected: Bool) -> Bool {
        return true
    }
}

extension PGLLinearGradientPointAttribute {
    @objc override func setStoredValueToAttribute(_ value: CDParmValue) {
        // position only. A Vary saved on a point row (older stacks) is dropped:
        // attributeValueDelta stays nil so the next save clears it from the row
        storedParmValue = value
        guard let storedValue = value as? CDAttributeVector,
              let vectorX = storedValue.vectorX,
              let vectorY = storedValue.vectorY
            else { return }
        set(canvasValue(fromStored: CIVector(x: CGFloat(truncating: vectorX), y: CGFloat(truncating: vectorY))))
    }

    @objc override func storeParmValue(moContext: NSManagedObjectContext) {
        super.storeParmValue(moContext: moContext)
        // older stacks may hold a point Vary end point or a point link - neither is used now
        if let cdVector = storedParmValue as? CDAttributeVector {
            if cdVector.vectorEndX != nil { cdVector.vectorEndX = nil }
            if cdVector.vectorEndY != nil { cdVector.vectorEndY = nil }
        }
        storeLinkMaster(nil)
    }
}
