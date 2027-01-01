//
//  PGLLinearGradientFilter.swift
//  RiftEffects
//
//  Created by Will on 12/31/26.
//  Copyright © 2026 Will Loew-Blosser. All rights reserved.
//

import Foundation
import CoreImage
import UIKit
import os

/// CILinearGradient and CISmoothLinearGradient with a Center, Angle and Width interface.
///
/// The UI parms are the canonical state (canvas space, like PGLTriangleGradientFilter's corners):
///  - centerPoint: the middle of the transition band
///  - gradientAngle: rotation of the transition line in radians, 0 = horizontal,
///    increasing counterclockwise through a full 2pi. At 0 inputColor0 is below the line.
///  - gradientWidth: width of the transition band
///
/// #recomputeRenderPoints maps them to the CIFilter inputPoint0/inputPoint1 on every frame.
/// Only inputPoint0/inputPoint1 hold the position in Core Data - the same rows a plain
/// CILinearGradient saves, so older stacks open in this interface. The Center, Angle and
/// Width rows only carry their Vary settings and the Center link (see PGLLinearGradientAttributes).
class PGLLinearGradientFilter: PGLSourceFilter, PGLCenterPoint, PGLGradientWidthOwner {

    var centerPoint: CGPoint = CGPoint(x: FilterCanvasSize.width/2, y: FilterCanvasSize.height/2)
    var gradientAngle: CGFloat = 0.0
    var gradientWidth: CGFloat = 200.0

    /// inputPoint0 & inputPoint1 - persistence only, not shown in the parm list
    var pointAttributes = [PGLLinearGradientPointAttribute]()

    required init?(filter: String, position: PGLFilterCategoryIndex) {
        super.init(filter: filter, position: position)

        // the CIFilter points become hidden persistence attributes - see #parmClass
        pointAttributes = attributes.compactMap { $0 as? PGLLinearGradientPointAttribute }
        attributes.removeAll { $0 is PGLLinearGradientPointAttribute }

        attributes.insert(contentsOf: [centerPointAttribute(), angleAttribute(), gradientWidthAttribute()], at: 0)
    }

    override func parmClass(parmDict: [String : Any ]) -> PGLFilterAttribute.Type  {
        // the only vector parms of CILinearGradient & CISmoothLinearGradient are inputPoint0 & inputPoint1
        if (parmDict[kCIAttributeClass] as? String) == AttrClass.Vector.rawValue {
            return PGLLinearGradientPointAttribute.self
        }
        return super.parmClass(parmDict: parmDict)
    }

    // MARK: Attribute construction

    func centerPointAttribute() -> PGLLinearGradientCenterAttribute {
        let inputDict: [String:Any] = [
            "CIAttributeIdentity" : [Double(centerPoint.x), Double(centerPoint.y)],
            "CIAttributeDefault" : [Double(centerPoint.x), Double(centerPoint.y)],
            "CIAttributeType" : kCIAttributeTypePosition,
            "CIAttributeDisplayName" : "Center" ,
            "kCIAttributeDescription": "Center of the gradient transition",
            "CIAttributeClass":  "CIVector"
        ]
        return PGLLinearGradientCenterAttribute(pglFilter: self, attributeDict: inputDict, inputKey: kCIInputCenterKey)!
    }

    func angleAttribute() -> PGLLinearGradientAngleAttribute {
        let inputDict: [String:Any] = [
            "CIAttributeIdentity" : Float(0.0),
            "CIAttributeDefault" : Float(gradientAngle),
            "CIAttributeSliderMin" : Float(0.0),
            "CIAttributeSliderMax" : Float(2 * Double.pi),
            "CIAttributeType" : kCIAttributeTypeAngle,
            "CIAttributeDisplayName" : "Angle",
            "kCIAttributeDescription": "Rotation of the gradient line",
            "CIAttributeClass":  "NSNumber"
        ]
        return PGLLinearGradientAngleAttribute(pglFilter: self, attributeDict: inputDict, inputKey: kCIInputAngleKey)!
    }

    func gradientWidthAttribute() -> PGLLinearGradientWidthAttribute {
        let inputDict: [String:Any] = [
            "CIAttributeIdentity" : Float(gradientWidth),
            "CIAttributeDefault" : Float(gradientWidth),
            "CIAttributeSliderMin" : Float(1.0),
            "CIAttributeSliderMax" : Float(1000.0),
            "CIAttributeType" : kCIAttributeTypeScalar,
            "CIAttributeDisplayName" : "Width",
            "kCIAttributeDescription": "Width of the gradient transition",
            "CIAttributeClass":  "NSNumber"
        ]
        return PGLLinearGradientWidthAttribute(pglFilter: self, attributeDict: inputDict, inputKey: kGradientWidthKey)!
    }

    // MARK: Geometry mapping layer

    /// unit normal to the transition line - the direction from inputColor0 to inputColor1.
    /// angle 0 is (0, 1): the line is horizontal and color0 is below it (CoreImage LLO, y up)
    static func lineNormal(angle: CGFloat) -> CGVector {
        return CGVector(dx: -sin(angle), dy: cos(angle))
    }

    /// wrap an angle into 0 ..< 2pi
    static func normalizedAngle(_ angle: CGFloat) -> CGFloat {
        let fullCircle = 2 * CGFloat.pi
        let wrapped = angle.truncatingRemainder(dividingBy: fullCircle)
        return wrapped < 0 ? wrapped + fullCircle : wrapped
    }

    /// center, angle, width -> inputPoint0, inputPoint1 (any one space)
    static func points(center: CGPoint, angle: CGFloat, width: CGFloat) -> (point0: CGPoint, point1: CGPoint) {
        let normal = lineNormal(angle: angle)
        let halfWidth = width / 2
        let point0 = CGPoint(x: center.x - normal.dx * halfWidth, y: center.y - normal.dy * halfWidth)
        let point1 = CGPoint(x: center.x + normal.dx * halfWidth, y: center.y + normal.dy * halfWidth)
        return (point0, point1)
    }

    /// inputPoint0, inputPoint1 -> center, angle, width. The inverse of #points.
    /// angle is nil when the points are the same - the angle is then undefined
    static func uiValues(point0: CGPoint, point1: CGPoint) -> (center: CGPoint, angle: CGFloat?, width: CGFloat) {
        let center = CGPoint(x: (point0.x + point1.x) / 2, y: (point0.y + point1.y) / 2)
        let dx = point1.x - point0.x
        let dy = point1.y - point0.y
        let width = sqrt(dx * dx + dy * dy)
        guard width > 0.000_001 else { return (center, nil, width) }
        // the normal is the line direction rotated +90 degrees
        let angle = normalizedAngle(atan2(dy, dx) - CGFloat.pi / 2)
        return (center, angle, width)
    }

    /// the canvas space points saved to Core Data
    func canvasPoints() -> (point0: CGPoint, point1: CGPoint) {
        return PGLLinearGradientFilter.points(center: centerPoint, angle: gradientAngle, width: gradientWidth)
    }

    func canvasPoint(keyName: String) -> CGPoint? {
        let currentPoints = canvasPoints()
        switch keyName {
            case kCIInputPoint0Key: return currentPoints.point0
            case kCIInputPoint1Key: return currentPoints.point1
            default: return nil
        }
    }

    /// a saved (canvas space) point was loaded - derive the UI values from it and the other point
    func setCanvasPoint(_ newPoint: CGPoint, keyName: String) {
        var (point0, point1) = canvasPoints()
        switch keyName {
            case kCIInputPoint0Key: point0 = newPoint
            case kCIInputPoint1Key: point1 = newPoint
            default: return
        }
        let derived = PGLLinearGradientFilter.uiValues(point0: point0, point1: point1)
        centerPoint = derived.center
        gradientWidth = derived.width
        if let derivedAngle = derived.angle {
            gradientAngle = derivedAngle
        }
    }

    /// Write inputPoint0/inputPoint1 of the CIFilter in render space.
    /// The center maps like any point parm; the angle is applied after the mapping so the line
    /// on screen matches the Angle slider even where the mapping stretches per axis.
    func recomputeRenderPoints(mapping: PGLParmMapping) {
        let renderCenter = centerPoint.applying(mapping.canvasToRender())
        let renderWidth = mapping.toRender(distance: gradientWidth)
        let renderPoints = PGLLinearGradientFilter.points(center: renderCenter, angle: gradientAngle, width: renderWidth)
        localFilter.setValue(CIVector(cgPoint: renderPoints.point0), forKey: kCIInputPoint0Key)
        localFilter.setValue(CIVector(cgPoint: renderPoints.point1), forKey: kCIInputPoint1Key)
    }

    // MARK: Render

    override func outputImageBasic() -> CIImage? {
        addFilterStepTime()  // if animation then move time forward - drives the Center/Angle/Width Vary

        // the UI values are canonical; refresh the render space points every frame since
        // RenderTargetSize and the parm mapping change (rotation, full screen) without a parm change
        let mapping = parmMapping()
        recomputeRenderPoints(mapping: mapping)
        if mapping != postedParmMapping {
            // the image controller moves the center position marker to the new mapping
            postedParmMapping = mapping
            NotificationCenter.default.post(name: PGLParmMappingChange, object: self)
        }
        return localFilter.outputImage
    }

    // MARK: Value routing

    override func attribute(nameKey: String) -> PGLFilterAttribute? {
        // the Core Data load finds the hidden point attributes by name
        if let pointAttribute = pointAttributes.first(where: { $0.attributeName == nameKey }) {
            return pointAttribute
        }
        return super.attribute(nameKey: nameKey)
    }

    override func setVectorValue(newValue: CIVector, keyName: String) {
        logParm(#function, newValue.debugDescription, keyName)
        switch keyName {
            case kCIInputCenterKey:
                centerPoint = CGPoint(x: newValue.x, y: newValue.y)
            case kCIInputPoint0Key, kCIInputPoint1Key:
                // from PGLLinearGradientPointAttribute - a canvas space point from Core Data
                setCanvasPoint(CGPoint(x: newValue.x, y: newValue.y), keyName: keyName)
            default:
                super.setVectorValue(newValue: newValue, keyName: keyName)
                return
        }
        postImageChange()
    }

    override func setNumberValue(newValue: NSNumber, keyName: String) {
        switch keyName {
            case kCIInputAngleKey:
                gradientAngle = PGLLinearGradientFilter.normalizedAngle(CGFloat(newValue.doubleValue))
            case kGradientWidthKey:
                gradientWidth = max(CGFloat(newValue.doubleValue), 0.0)
            default:
                super.setNumberValue(newValue: newValue, keyName: keyName)
                return
        }
        postImageChange()
    }

    override func valueFor( keyName: String) -> Any? {
        switch keyName {
            case kCIInputCenterKey:
                return centerPoint
            case kCIInputAngleKey:
                return NSNumber(value: Double(gradientAngle))
            case kGradientWidthKey:
                return NSNumber(value: Double(gradientWidth))
            case kCIInputPoint0Key, kCIInputPoint1Key:
                if let point = canvasPoint(keyName: keyName) {
                    return CIVector(cgPoint: point)
                }
                return nil
            default:
                return super.valueFor(keyName: keyName)
        }
    }

    // MARK: Persistence

    /// the colors, Center, Angle and Width rows plus the hidden inputPoint0/inputPoint1 rows
    override func persistedParms() -> [PGLFilterAttribute] {
        return super.persistedParms() + pointAttributes
    }
}
