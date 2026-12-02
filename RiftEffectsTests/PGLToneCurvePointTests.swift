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

    @Test func pointsClampToUnitRange() throws {
        let (filter, attribute) = try makeToneCurvePoint()
        defer { withExtendedLifetime(filter) {} }
        attribute.set(CIVector(x: -50, y: 1.3 * FilterCanvasSize.height))
        let raw = try rawValue(attribute)
        #expect(raw.x == 0.0)
        #expect(raw.y == 1.0)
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
