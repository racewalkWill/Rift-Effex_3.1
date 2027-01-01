//
//  PGLGradientWidthAttribute.swift
//  RiftEffects
//
//  Created by Will on 8/16/26.
//  Copyright © 2026 Will Loew-Blosser. All rights reserved.
//

import Foundation
import CoreImage

// get/set the shared edge width of the PGLTriangleGradientFilter polygon
// or the transition width of the PGLLinearGradientFilter
// value not held in the ciFilter attribute - it is held on the parent filter as gradientWidth

/// filters that hold the gradientWidth for a PGLGradientWidthAttribute
@MainActor
protocol PGLGradientWidthOwner: AnyObject {
    var gradientWidth: CGFloat { get }
}

class PGLGradientWidthAttribute: PGLFilterAttributeNumber {

    // PGLFilterAttributeNumber.valueString() force-casts getValue() as! Double,
    // so getValue() (not just getNumberValue()) must be overridden here.
    /// gradientWidth is already canvas-relative - PGLTriangleGradientFilter scales it with canvasFitScalar
    override func usesCanvasDistance() -> Bool {
        return false
    }

    override func getValue() -> Any? {
        if let myParent = self.aSourceFilter as? PGLGradientWidthOwner {
            return NSNumber(value: Double(myParent.gradientWidth))
        }
        else { return nil }
    }
}
