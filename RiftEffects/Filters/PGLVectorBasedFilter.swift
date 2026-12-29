//
//  PGLVectorBasedFilter.swift
//  RiftEffects
//
//  Created by Will on 12/15/22.
//  Copyright © 2022 Will Loew-Blosser. All rights reserved.
//

import Foundation
import CoreImage

class PGLVectorBasedFilter: PGLSourceFilter {
    override func parmClass(parmDict: [String : Any ]) -> PGLFilterAttribute.Type  {
           // override in PGLSourceFilter subclasses..
           // most will do a lookup in the class method

        if  (parmDict[kCIAttributeClass] as! String == AttrClass.Vector.rawValue)
        {
           return PGLAttributeVectorExpand.self }
        else {
                // not a vector parm... return a normal lookup.. usually the imageParm
            return PGLFilterAttribute.parmClass(parmDict: parmDict) }
       }

    // MARK: Tone curve points

    static let toneCurvePointKeys = ["inputPoint0", "inputPoint1", "inputPoint2", "inputPoint3", "inputPoint4"]

    /// Smallest x step between tone curve points pushed to CIToneCurve
    static let pointSeparation: CGFloat = 0.001

    /// CIToneCurve renders BLACK when two points have the same x - its spline has no slope there.
    /// Points at the same x (two markers dragged to the image edge, or out of range points of an
    /// older stack) are moved apart by `pointSeparation`. Points with a decreasing x render
    /// normally and are left as they are.
    /// Answers nil if the points are already apart.
    static func separatedPoints(_ points: [CIVector]) -> [CIVector]? {
        var answer = points
        var changed = false
        for index in answer.indices.dropFirst() {
            let priorX = answer[index - 1].x
            if abs(answer[index].x - priorX) < pointSeparation {
                answer[index] = CIVector(x: priorX + pointSeparation, y: answer[index].y)
                changed = true
            }
        }
        return changed ? answer : nil
    }

    /// Renders with the tone curve points moved apart where needed.
    /// The filter values are put back after the output image is made, so the parm values,
    /// the markers and the saved stack keep the user's points.
    override func outputImageBasic() -> CIImage? {
        let pointKeys = PGLVectorBasedFilter.toneCurvePointKeys.filter { localFilter.inputKeys.contains($0) }
        let userPoints = pointKeys.compactMap { localFilter.value(forKey: $0) as? CIVector }
        guard userPoints.count == pointKeys.count,
              let renderPoints = PGLVectorBasedFilter.separatedPoints(userPoints)
            else { return super.outputImageBasic() }

        for (key, point) in zip(pointKeys, renderPoints) {
            localFilter.setValue(point, forKey: key)
        }
        // the CIImage recipe holds the values at the time outputImage is read
        let output = super.outputImageBasic()
        for (index, key) in pointKeys.enumerated() {
            // a Vary animation step in super may have set a new value - keep that one
            if let currentPoint = localFilter.value(forKey: key) as? CIVector,
               currentPoint == renderPoints[index] {
                localFilter.setValue(userPoints[index], forKey: key)
            }
        }
        return output
    }

}
