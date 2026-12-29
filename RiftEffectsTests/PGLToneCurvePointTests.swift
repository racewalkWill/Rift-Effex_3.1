//
//  PGLToneCurvePointTests.swift
//  RiftEffectsTests
//
//  Created by Claude on 12/2/26.
//  Copyright © 2026 Will Loew-Blosser. All rights reserved.
//

import Testing
import CoreGraphics
import CoreImage
import CoreData
import UIKit

@testable import RiftEffects

/// CIToneCurve points (PGLAttributeVectorExpand) are raw 0...1 levels.
/// Saved stacks hold one of three formats - see PGLAttributeVectorExpand #canvasValue(fromStored:)
@MainActor
@Suite struct PGLToneCurvePointTests {

    /// the filter is returned too - the attribute's aSourceFilter is weak
    func makeToneCurvePoint(_ pointName: String = "inputPoint3") throws -> (PGLSourceFilter, PGLAttributeVectorExpand) {
        let descriptor = try #require(PGLFilterDescriptor("CIToneCurve", PGLVectorBasedFilter.self))
        let filter = try #require(descriptor.pglSourceFilter())
        let attribute = try #require(filter.attribute(nameKey: pointName) as? PGLAttributeVectorExpand)
        return (filter, attribute)
    }

    func rawValue(_ attribute: PGLAttributeVectorExpand) throws -> CIVector {
        return try #require(attribute.getValue() as? CIVector)
    }

    /// a CDAttributeVector attached to a stack with the given modified date and saved size
    func makeStoredPoint(moContext: NSManagedObjectContext, x: CGFloat, y: CGFloat,
                         modified: Date, savedSize: CGSize) -> CDAttributeVector {
        let cdStack = NSEntityDescription.insertNewObject(forEntityName: "CDFilterStack", into: moContext) as! CDFilterStack
        cdStack.modified = modified
        cdStack.globalSizeWidth = Double(savedSize.width)
        cdStack.globalSizeHeight = Double(savedSize.height)
        let cdFilter = NSEntityDescription.insertNewObject(forEntityName: "CDStoredFilter", into: moContext) as! CDStoredFilter
        cdFilter.stack = cdStack
        let cdVector = NSEntityDescription.insertNewObject(forEntityName: "CDAttributeVector", into: moContext) as! CDAttributeVector
        cdVector.storedFilter = cdFilter
        cdVector.vectorX = x as NSNumber
        cdVector.vectorY = y as NSNumber
        return cdVector
    }

    @Test func legacyThousandScaleBeforeRelease41() throws {
        // 'night prowlers' - saved 12/28/25 with the old fixed 1000 scaler
        let container = try PGLInMemoryStore.makeContainer(name: "PGLToneCurvePointTests")
        let stored = makeStoredPoint(moContext: container.viewContext, x: 400, y: 600,
                                     modified: Date(timeIntervalSince1970: 1766966400), // 2025-12-29
                                     savedSize: CGSize(width: 1179, height: 1674))
        let (filter, attribute) = try makeToneCurvePoint()
        defer { withExtendedLifetime(filter) {} }
        attribute.setStoredValueToAttribute(stored)
        attribute.resizeFrom(savedSize: CGSize(width: 1179, height: 1674))

        let raw = try rawValue(attribute)
        #expect(abs(raw.x - 0.4) < 0.001)
        #expect(abs(raw.y - 0.6) < 0.001)
    }

    @Test func renderSizeScaleFromRelease41() throws {
        // 4.1 to R305 saved unit x the render size at save (globalSizeWidth/Height)
        let savedSize = CGSize(width: 1179, height: 1674)
        let container = try PGLInMemoryStore.makeContainer(name: "PGLToneCurvePointTests")
        let stored = makeStoredPoint(moContext: container.viewContext,
                                     x: 0.35 * savedSize.width, y: 0.25 * savedSize.height,
                                     modified: PGLAttributeVectorExpand.release41Date.addingTimeInterval(86400),
                                     savedSize: savedSize)
        let (filter, attribute) = try makeToneCurvePoint()
        defer { withExtendedLifetime(filter) {} }
        attribute.setStoredValueToAttribute(stored)
        attribute.resizeFrom(savedSize: savedSize)

        let raw = try rawValue(attribute)
        #expect(abs(raw.x - 0.35) < 0.001)
        #expect(abs(raw.y - 0.25) < 0.001)
    }

    @Test func unitFormatRoundTrips() throws {
        let container = try PGLInMemoryStore.makeContainer(name: "PGLToneCurvePointTests")
        let (filter, attribute) = try makeToneCurvePoint()
        defer { withExtendedLifetime(filter) {} }
        attribute.set(CIVector(x: 0.3 * FilterCanvasSize.width, y: 0.8 * FilterCanvasSize.height))
        attribute.storeParmValue(moContext: container.viewContext)
        let stored = try #require(attribute.storedParmValue as? CDAttributeVector)

        // stored as the raw 0...1 values - no render size scaling
        #expect(abs(CGFloat(truncating: try #require(stored.vectorX)) - 0.3) < 0.001)
        #expect(abs(CGFloat(truncating: try #require(stored.vectorY)) - 0.8) < 0.001)

        RenderTargetSize = CGSize(width: 800, height: 1200)
        let (freshFilter, freshAttribute) = try makeToneCurvePoint()
        defer { withExtendedLifetime(freshFilter) {} }
        freshAttribute.setStoredValueToAttribute(stored)
        freshAttribute.resizeFrom(savedSize: CGSize(width: 2556, height: 1179))

        let raw = try rawValue(freshAttribute)
        #expect(abs(raw.x - 0.3) < 0.001)
        #expect(abs(raw.y - 0.8) < 0.001)
    }

    @Test func setKeepsPointsOutsideUnitRange() throws {
        // stacks saved before R306 depend on points outside 0...1 - only a marker drag clamps
        let (filter, attribute) = try makeToneCurvePoint()
        defer { withExtendedLifetime(filter) {} }
        attribute.set(CIVector(x: 1.25 * FilterCanvasSize.width, y: 1.98 * FilterCanvasSize.height))
        let raw = try rawValue(attribute)
        #expect(abs(raw.x - 1.25) < 0.001)
        #expect(abs(raw.y - 1.98) < 0.001)
    }

    /// 'The Boat x 3' - saved 2026-11-14 at 1738x1668 with points outside 0...1.
    /// R306 clamped P3 and P4 both to (1,1) and CIToneCurve rendered black.
    @Test func renderSizeFormatKeepsOutOfRangePoints() throws {
        let savedSize = CGSize(width: 1738, height: 1668)
        let container = try PGLInMemoryStore.makeContainer(name: "PGLToneCurvePointTests")
        let stored = makeStoredPoint(moContext: container.viewContext, x: 2187.253, y: 3307.545,
                                     modified: PGLAttributeVectorExpand.release41Date.addingTimeInterval(86400 * 47),
                                     savedSize: savedSize)
        let (filter, attribute) = try makeToneCurvePoint()
        defer { withExtendedLifetime(filter) {} }
        attribute.setStoredValueToAttribute(stored)
        attribute.resizeFrom(savedSize: savedSize)

        let raw = try rawValue(attribute)
        #expect(abs(raw.x - 1.2585) < 0.001)
        #expect(abs(raw.y - 1.9829) < 0.001)
    }

    /// Unit values above 2 (an old out of range point saved again) stay unit values -
    /// the format is decided from all the points of the curve, not from one point
    @Test func unitFormatAboveTwoRoundTrips() throws {
        let container = try PGLInMemoryStore.makeContainer(name: "PGLToneCurvePointTests")
        let (filter, attribute) = try makeToneCurvePoint()
        defer { withExtendedLifetime(filter) {} }
        attribute.set(CIVector(x: 1.818 * FilterCanvasSize.width, y: 2.357 * FilterCanvasSize.height))
        attribute.storeParmValue(moContext: container.viewContext)
        let stored = try #require(attribute.storedParmValue as? CDAttributeVector)
        let cdStack = NSEntityDescription.insertNewObject(forEntityName: "CDFilterStack", into: container.viewContext) as! CDFilterStack
        cdStack.modified = Date()
        cdStack.globalSizeWidth = 1738
        cdStack.globalSizeHeight = 1668
        let cdFilter = NSEntityDescription.insertNewObject(forEntityName: "CDStoredFilter", into: container.viewContext) as! CDStoredFilter
        cdFilter.stack = cdStack
        stored.storedFilter = cdFilter

        let (freshFilter, freshAttribute) = try makeToneCurvePoint()
        defer { withExtendedLifetime(freshFilter) {} }
        freshAttribute.setStoredValueToAttribute(stored)
        freshAttribute.resizeFrom(savedSize: CGSize(width: 1738, height: 1668))

        let raw = try rawValue(freshAttribute)
        #expect(abs(raw.x - 1.818) < 0.001)
        #expect(abs(raw.y - 2.357) < 0.001)
    }

    /// A small point of an old scaled save (near 0,0) is decoded with the curve's other points
    @Test func smallPointOfScaledCurveUsesCurveFormat() throws {
        let savedSize = CGSize(width: 1738, height: 1668)
        let container = try PGLInMemoryStore.makeContainer(name: "PGLToneCurvePointTests")
        let small = makeStoredPoint(moContext: container.viewContext, x: 8.69, y: 0,
                                    modified: PGLAttributeVectorExpand.release41Date.addingTimeInterval(86400),
                                    savedSize: savedSize)
        // the last point of the same filter - in the scaled format
        let last = NSEntityDescription.insertNewObject(forEntityName: "CDAttributeVector", into: container.viewContext) as! CDAttributeVector
        last.storedFilter = small.storedFilter
        last.vectorX = 1738 as NSNumber
        last.vectorY = 1668 as NSNumber

        let (filter, attribute) = try makeToneCurvePoint("inputPoint0")
        defer { withExtendedLifetime(filter) {} }
        attribute.setStoredValueToAttribute(small)
        attribute.resizeFrom(savedSize: savedSize)

        let raw = try rawValue(attribute)
        #expect(abs(raw.x - 0.005) < 0.001)
        #expect(abs(raw.y) < 0.001)
    }

    @Test func pointsAtTheSameXAreSeparatedForRender() {
        let points = [CIVector(x: 0.2455, y: 1), CIVector(x: 0.4292, y: 0.6828), CIVector(x: 0.8584, y: 1),
                      CIVector(x: 1, y: 1), CIVector(x: 1, y: 1)]
        let separated = PGLVectorBasedFilter.separatedPoints(points)
        #expect(separated?[4].x ?? 0 > 1.0)
        #expect(separated?[4].y == 1.0)
        #expect(separated?[3] == points[3])

        // points apart, or with a decreasing x (renders normally), are left as they are
        #expect(PGLVectorBasedFilter.separatedPoints([CIVector(x: 0, y: 0), CIVector(x: 0.5, y: 0.5), CIVector(x: 1, y: 1)]) == nil)
        #expect(PGLVectorBasedFilter.separatedPoints([CIVector(x: 0, y: 0), CIVector(x: 1, y: 0.9), CIVector(x: 0.8, y: 1)]) == nil)
    }

    @Test func toneCurveWithPointsAtTheSameXIsNotBlack() throws {
        let (filter, _) = try makeToneCurvePoint()
        let gray = CIImage(color: CIColor(red: 0.3, green: 0.35, blue: 0.38)).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))
        filter.localFilter.setValue(gray, forKey: kCIInputImageKey)
        filter.setInputImageParmState(newState: .inputPriorFilter)
        // the R306 clamped points of 'The Boat x 3' - rendered black on the iPad
        let userPoints = [CIVector(x: 0.2455, y: 1), CIVector(x: 0.4292, y: 0.6828), CIVector(x: 0.8584, y: 1),
                          CIVector(x: 1, y: 1), CIVector(x: 1, y: 1)]
        for (key, point) in zip(PGLVectorBasedFilter.toneCurvePointKeys, userPoints) {
            filter.localFilter.setValue(point, forKey: key)
        }
        let output = try #require(filter.outputImageBasic())
        let average = output.applyingFilter("CIAreaAverage", parameters: ["inputExtent": CIVector(cgRect: gray.extent)])
        var pixel = [Float](repeating: 0, count: 4)
        CIContext().render(average, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBAf, colorSpace: nil)
        #expect(pixel[0] + pixel[1] + pixel[2] > 0.3)

        // the user's points are kept in the filter - the separation is only for the render
        #expect(filter.localFilter.value(forKey: "inputPoint4") as? CIVector == CIVector(x: 1, y: 1))
    }

    @Test func markerStaysInsideViewAndRoundTrips() throws {
        let viewSize = CGSize(width: 393, height: 558)
        RenderTargetSize = CGSize(width: 1179, height: 1674)
        let (filter, attribute) = try makeToneCurvePoint()
        defer { withExtendedLifetime(filter) {} }
        let corners = [CIVector(x: 0, y: 0), CIVector(x: FilterCanvasSize.width, y: FilterCanvasSize.height)]
        for corner in corners {
            let point = attribute.mapVector2Point(vector: corner, viewSize: viewSize)
            // marker center is inset by the marker radius - the whole marker is on screen
            #expect(point.x >= PGLAttributeVectorExpand.markerInset - 0.001)
            #expect(point.x <= viewSize.width - PGLAttributeVectorExpand.markerInset + 0.001)
            #expect(point.y >= PGLAttributeVectorExpand.markerInset - 0.001)
            #expect(point.y <= viewSize.height - PGLAttributeVectorExpand.markerInset + 0.001)

            let backToCanvas = attribute.mapPoint2Vector(point: point, viewSize: viewSize)
            #expect(abs(backToCanvas.x - corner.x) < 0.01)
            #expect(abs(backToCanvas.y - corner.y) < 0.01)
        }
        // dragging past the image edge clamps to the edge
        let dragged = attribute.mapPoint2Vector(point: CGPoint(x: -100, y: -100), viewSize: viewSize)
        #expect(dragged.x == 0.0)
        #expect(abs(dragged.y - FilterCanvasSize.height) < 0.01)
    }
}
