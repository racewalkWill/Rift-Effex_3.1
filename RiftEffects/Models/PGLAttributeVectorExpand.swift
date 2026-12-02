//
//  PGLAttributeVectorExpand.swift
//  RiftEffects
//
//  Created by Will on 12/14/22.
//  Copyright © 2022 Will Loew-Blosser. All rights reserved.
//

import Foundation

import UIKit
import Photos
import CoreImage

class PGLAttributeVectorExpand: PGLFilterAttributeVector {

    // Scales the filter's raw 0...1 CIToneCurve coordinates up to FilterCanvasSize-relative
    // coordinates, so getVectorValue()/set(_:) answer the same canonical space every other
    // vector-based attribute uses - markers stay correctly placed regardless of view size.
    var upScaler = CGAffineTransform(scaleX: FilterCanvasSize.width, y: FilterCanvasSize.height)

    override func shouldSetDefaultVectorValue() -> Bool {
        return false
    }

    override func usesCanvasCoordinates() -> Bool {
        // this attribute's canonical value is already pushed via set()/getVectorValue()
        // above (unit <-> canvas scaling), so it does not need the applyRenderSize hook
        return false
    }

    override func set(_ value: Any) {
        // divide by the scaler
        if attributeName != nil {
            if let newVectorValue = value as? CIVector {

                let scaledVectorValue = scaleVector(inputVector: newVectorValue, scaleBy: upScaler, invertScale: true)

                aSourceFilter?.setVectorValue(newValue: PGLAttributeVectorExpand.clampedUnit(scaledVectorValue), keyName: attributeName!)
                parmInputState = .inputValueSet
            }
        }
    }

    override func getVectorValue() -> CIVector? {
        // multiply by the scaler..
        // make the graphic point easier to drag with enlarged scale
       guard let filterValue = getValue() as? CIVector
        else { return CIVector.init(cgPoint: CGPoint.zero)}

        let scaledVectorValue = scaleVector(inputVector: filterValue, scaleBy: upScaler, invertScale: false)

        return scaledVectorValue
    }

    // MARK: unit range

    /// Tone curve points are input/output levels - keep both in 0...1
    static func clampedUnit(_ vector: CIVector) -> CIVector {
        return CIVector(x: min(max(vector.x, 0.0), 1.0),
                        y: min(max(vector.y, 0.0), 1.0))
    }

    // MARK: marker mapping

    /// Half the position marker size in PGLImageController #addPositionControl.
    /// Markers are inset by this so the 0 and 1 points sit fully on the image.
    static let markerInset: CGFloat = 30.0

    /// The image area in view points (ULO), inset by the marker radius.
    /// 0...1 tone curve points map onto this rect so every point stays on the image.
    func markerRect(viewSize: CGSize) -> CGRect {
        let canvasRect = CGRect(origin: .zero, size: FilterCanvasSize)
        let imageRect = currentParmMapping().viewRect(for: canvasRect, viewSize: viewSize)
        // keep some travel on small images
        let insetX = min(PGLAttributeVectorExpand.markerInset, imageRect.width / 4.0)
        let insetY = min(PGLAttributeVectorExpand.markerInset, imageRect.height / 4.0)
        return imageRect.insetBy(dx: insetX, dy: insetY)
    }

    override func mapVector2Point(vector: CIVector, viewSize: CGSize) -> CGPoint {
        let unitPoint = PGLAttributeVectorExpand.clampedUnit(scaleVector(inputVector: vector, scaleBy: upScaler, invertScale: true))
        let rect = markerRect(viewSize: viewSize)
        // view is ULO - y = 1 is the top of the image
        return CGPoint(x: rect.minX + (unitPoint.x * rect.width),
                       y: rect.maxY - (unitPoint.y * rect.height))
    }

    override func mapPoint2Vector(point: CGPoint, viewSize: CGSize) -> CIVector {
        let rect = markerRect(viewSize: viewSize)
        guard rect.width > 0, rect.height > 0
            else { return getVectorValue() ?? CIVector(cgPoint: .zero) }
        let unitPoint = PGLAttributeVectorExpand.clampedUnit(CIVector(x: (point.x - rect.minX) / rect.width,
                                                                      y: (rect.maxY - point.y) / rect.height))
        return scaleVector(inputVector: unitPoint, scaleBy: upScaler, invertScale: false)
    }

    // MARK: persistence

    /// Release 4.1 (R262) shipped 2026-09-28. Stacks last saved before it stored
    /// tone curve points as unit x 1000; from 4.1 to R305 as unit x the render size at save.
    static let release41Date: Date = {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.year = 2026
        components.month = 9
        components.day = 28
        return components.date ?? Date.distantPast
    }()

    /// Saves the raw 0...1 filter values (no render size scaling)
    override func storedVector(fromCanvas canvasVector: CIVector) -> CIVector {
        return scaleVector(inputVector: canvasVector, scaleBy: upScaler, invertScale: true)
    }

    /// Decodes the three saved formats to a canvas value for set(_:).
    ///     values <= 2 are the current unit format
    ///     stack modified before release 4.1 - unit x 1000
    ///     otherwise unit x the stack's saved render size (globalSizeWidth/Height)
    override func canvasValue(fromStored storedVector: CIVector) -> CIVector {
        var unitVector: CIVector
        if max(abs(storedVector.x), abs(storedVector.y)) <= 2.0 {
            unitVector = storedVector
        } else {
            let cdStack = storedParmValue?.storedFilter?.stack
            if let modified = cdStack?.modified, modified < PGLAttributeVectorExpand.release41Date {
                unitVector = CIVector(x: storedVector.x / 1000.0, y: storedVector.y / 1000.0)
            } else if let cdStack, cdStack.globalSizeWidth > 0, cdStack.globalSizeHeight > 0 {
                unitVector = CIVector(x: storedVector.x / CGFloat(cdStack.globalSizeWidth),
                                      y: storedVector.y / CGFloat(cdStack.globalSizeHeight))
            } else {
                unitVector = scaleVector(inputVector: storedVector, scaleBy: upScaler, invertScale: true)
            }
        }
        return scaleVector(inputVector: PGLAttributeVectorExpand.clampedUnit(unitVector), scaleBy: upScaler, invertScale: false)
    }

}
