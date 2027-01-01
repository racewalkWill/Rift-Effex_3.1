//
//  PGLLinearGradientFilterTests.swift
//  RiftEffectsTests
//
//  Created by Claude on 12/31/26.
//  Copyright © 2026 Will Loew-Blosser. All rights reserved.
//

import Testing
import CoreGraphics
import CoreImage
import CoreData

@testable import RiftEffects

@MainActor
@Suite struct PGLLinearGradientFilterTests {

    let tolerance: CGFloat = 0.01

    func makeFilter(_ ciFilterName: String = "CILinearGradient") throws -> PGLLinearGradientFilter {
        let descriptor = try #require(PGLFilterDescriptor(ciFilterName, PGLLinearGradientFilter.self))
        return try #require(descriptor.pglSourceFilter() as? PGLLinearGradientFilter)
    }

    /// angle difference on the circle - 0 and 2pi are the same angle
    func angleDistance(_ first: CGFloat, _ second: CGFloat) -> CGFloat {
        let difference = abs(PGLLinearGradientFilter.normalizedAngle(first) - PGLLinearGradientFilter.normalizedAngle(second))
        return min(difference, 2 * CGFloat.pi - difference)
    }

    // MARK: geometry

    @Test(arguments: [0.0, 0.3, CGFloat.pi / 2, 2.5, CGFloat.pi, 4.0, 3 * CGFloat.pi / 2, 6.2])
    func pointsRoundTripToUIValues(angle: CGFloat) throws {
        let center = CGPoint(x: 412.5, y: 233.25)
        let width: CGFloat = 137.0
        let points = PGLLinearGradientFilter.points(center: center, angle: angle, width: width)
        let derived = PGLLinearGradientFilter.uiValues(point0: points.point0, point1: points.point1)

        #expect(abs(derived.center.x - center.x) < tolerance)
        #expect(abs(derived.center.y - center.y) < tolerance)
        #expect(abs(derived.width - width) < tolerance)
        let derivedAngle = try #require(derived.angle)
        #expect(angleDistance(derivedAngle, angle) < 0.0001)
    }

    @Test func angleZeroIsHorizontalWithColor0Below() {
        // CoreImage LLO - y up. color0 is at point0
        let points = PGLLinearGradientFilter.points(center: CGPoint(x: 100, y: 100), angle: 0, width: 50)
        #expect(abs(points.point0.x - points.point1.x) < tolerance) // normal is vertical, so the line is horizontal
        #expect(points.point0.y < points.point1.y)
    }

    @Test func angleIncreasesCounterclockwise() {
        // a quarter turn counterclockwise moves the color1 side from up to the left
        let points = PGLLinearGradientFilter.points(center: CGPoint(x: 100, y: 100), angle: CGFloat.pi / 2, width: 50)
        #expect(abs(points.point0.y - points.point1.y) < tolerance)
        #expect(points.point1.x < points.point0.x)
    }

    @Test func coincidentPointsKeepTheCurrentAngle() throws {
        let filter = try makeFilter()
        filter.setNumberValue(newValue: 1.25, keyName: kCIInputAngleKey)
        // move point0 onto point1 - the points then give no angle
        let samePoint = filter.canvasPoints().point1
        filter.setCanvasPoint(samePoint, keyName: kCIInputPoint0Key)
        #expect(abs(filter.gradientAngle - 1.25) < 0.0001)
        #expect(filter.gradientWidth < tolerance)
    }

    @Test func angleWrapsIntoOneTurn() throws {
        let filter = try makeFilter()
        filter.setNumberValue(newValue: NSNumber(value: Double(2 * CGFloat.pi + 0.5)), keyName: kCIInputAngleKey)
        #expect(abs(filter.gradientAngle - 0.5) < 0.0001)
        filter.setNumberValue(newValue: -0.5, keyName: kCIInputAngleKey)
        #expect(abs(filter.gradientAngle - (2 * CGFloat.pi - 0.5)) < 0.0001)
    }

    // MARK: interface

    @Test func parmListShowsCenterAngleWidthNotPoints() throws {
        let filter = try makeFilter()
        let names = filter.attributes.compactMap { $0.attributeName }
        #expect(Array(names.prefix(3)) == [kCIInputCenterKey, kCIInputAngleKey, kGradientWidthKey])
        #expect(!names.contains(kCIInputPoint0Key))
        #expect(!names.contains(kCIInputPoint1Key))
        // the Core Data load still finds the points by name
        #expect(filter.attribute(nameKey: kCIInputPoint0Key) is PGLLinearGradientPointAttribute)
        #expect(filter.attribute(nameKey: kCIInputPoint1Key) is PGLLinearGradientPointAttribute)
    }

    @Test(arguments: ["CILinearGradient", "CISmoothLinearGradient"])
    func bothGradientsUseTheNewClass(ciFilterName: String) throws {
        let descriptor = try #require(PGLFilterCategory.getFilterDescriptor(aFilterName: ciFilterName, cdFilterClass: PGLLinearGradientFilter.classStringName()))
        #expect(descriptor.pglSourceFilter() is PGLLinearGradientFilter)
    }

    @Test func renderPointsFollowTheUIValues() throws {
        let filter = try makeFilter()
        filter.setVectorValue(newValue: CIVector(x: 520, y: 384), keyName: kCIInputCenterKey)
        filter.setNumberValue(newValue: 0, keyName: kCIInputAngleKey)
        filter.setNumberValue(newValue: 100, keyName: kGradientWidthKey)
        let mapping = PGLParmMapping(referenceRect: nil, renderSize: FilterCanvasSize, aspectFill: false)
        filter.recomputeRenderPoints(mapping: mapping)

        let point0 = try #require(filter.localFilter.value(forKey: kCIInputPoint0Key) as? CIVector)
        let point1 = try #require(filter.localFilter.value(forKey: kCIInputPoint1Key) as? CIVector)
        let renderCenter = CGPoint(x: 520, y: 384).applying(mapping.canvasToRender())
        let renderHalfWidth = mapping.toRender(distance: 100) / 2
        #expect(abs(point0.x - renderCenter.x) < tolerance)
        #expect(abs(point0.y - (renderCenter.y - renderHalfWidth)) < tolerance)
        #expect(abs(point1.y - (renderCenter.y + renderHalfWidth)) < tolerance)
    }

    // MARK: Core Data

    @Test func saveAndLoadRestoresUIValuesAndVary() throws {
        let container = try PGLInMemoryStore.makeContainer(name: "PGLLinearGradientFilterTests")
        let moContext = container.viewContext
        let savedRenderSize = CGSize(width: 2080, height: 1536)
        RenderTargetSize = savedRenderSize

        let filter = try makeFilter()
        filter.setVectorValue(newValue: CIVector(x: 610.0, y: 290.0), keyName: kCIInputCenterKey)
        filter.setNumberValue(newValue: 2.2, keyName: kCIInputAngleKey)
        filter.setNumberValue(newValue: 175.0, keyName: kGradientWidthKey)
        let angleAttribute = try #require(filter.attribute(nameKey: kCIInputAngleKey))
        angleAttribute.attributeValueDelta = 0.02
        angleAttribute.varyTotalFrames = 120

        _ = filter.createCDFilterObject(moContext: moContext, stackPosition: 0)
        filter.writeFilter(moContext: moContext)
        let cdFilter = try #require(filter.storedFilter)

        let rowNames = Set(((cdFilter.values?.allObjects as? [CDParmValue]) ?? []).map { $0.attributeName })
        #expect(rowNames.isSuperset(of: [kCIInputPoint0Key, kCIInputPoint1Key, kCIInputCenterKey, kCIInputAngleKey, kGradientWidthKey]))

        let loaded = try #require(PGLSourceFilter.readPGLFilter(myCDFilter: cdFilter, savedSize: savedRenderSize) as? PGLLinearGradientFilter)
        #expect(abs(loaded.centerPoint.x - 610.0) < tolerance)
        #expect(abs(loaded.centerPoint.y - 290.0) < tolerance)
        #expect(angleDistance(loaded.gradientAngle, 2.2) < 0.0001)
        #expect(abs(loaded.gradientWidth - 175.0) < tolerance)

        let loadedAngleAttribute = try #require(loaded.attribute(nameKey: kCIInputAngleKey))
        #expect(loadedAngleAttribute.hasAnimation())
        #expect(loadedAngleAttribute.varyTotalFrames == 120)
        #expect(!(loaded.attribute(nameKey: kCIInputPoint0Key)?.hasAnimation() ?? true))
    }

    @Test func legacyPlainGradientOpensInNewInterfaceAndDropsPointVary() throws {
        let container = try PGLInMemoryStore.makeContainer(name: "PGLLinearGradientFilterTests")
        let moContext = container.viewContext
        let savedRenderSize = CGSize(width: 2080, height: 1536)
        RenderTargetSize = savedRenderSize

        // a stack saved before this interface - the plain class with two point parms
        let legacy = try #require(PGLSourceFilter(filter: "CILinearGradient"))
        let point0 = try #require(legacy.attribute(nameKey: kCIInputPoint0Key) as? PGLFilterAttributeVector)
        let point1 = try #require(legacy.attribute(nameKey: kCIInputPoint1Key) as? PGLFilterAttributeVector)
        point0.set(CIVector(x: 300, y: 200))
        point1.set(CIVector(x: 300, y: 500))
        point0.attributeValueDelta = 1.5
        point0.varyTotalFrames = 60

        _ = legacy.createCDFilterObject(moContext: moContext, stackPosition: 0)
        legacy.writeFilter(moContext: moContext)
        let cdFilter = try #require(legacy.storedFilter)
        #expect(cdFilter.pglSourceFilterClass == PGLSourceFilter.classStringName())

        let loaded = try #require(PGLSourceFilter.readPGLFilter(myCDFilter: cdFilter, savedSize: savedRenderSize) as? PGLLinearGradientFilter)
        #expect(abs(loaded.centerPoint.x - 300) < tolerance)
        #expect(abs(loaded.centerPoint.y - 350) < tolerance)
        #expect(abs(loaded.gradientWidth - 300) < tolerance)
        #expect(angleDistance(loaded.gradientAngle, 0) < 0.0001) // point1 straight above point0

        let loadedPoint0 = try #require(loaded.attribute(nameKey: kCIInputPoint0Key))
        #expect(!loadedPoint0.hasAnimation())
        #expect(!loaded.hasAnimation)

        // the next save clears the dropped point Vary from the row
        loaded.writeFilter(moContext: moContext)
        let point0Row = try #require(loadedPoint0.storedParmValue)
        #expect(point0Row.attributeValueDelta == nil)
    }

    @Test func saveAsMakesNewPointRowsAndKeepsTheOriginalRows() throws {
        let container = try PGLInMemoryStore.makeContainer(name: "PGLLinearGradientFilterTests")
        let moContext = container.viewContext
        RenderTargetSize = CGSize(width: 2080, height: 1536)

        let filter = try makeFilter()
        _ = filter.createCDFilterObject(moContext: moContext, stackPosition: 0)
        filter.writeFilter(moContext: moContext)
        let originalFilterRow = try #require(filter.storedFilter)
        let originalPoint0Row = try #require(filter.attribute(nameKey: kCIInputPoint0Key)?.storedParmValue)
        try moContext.save()
            // Save As starts from a saved stack - forceSaveToNewCDVars refreshes the old rows

        filter.forceSaveToNewCDVars(moContext: moContext)
        #expect(filter.attribute(nameKey: kCIInputPoint0Key)?.storedParmValue == nil)

        _ = filter.createCDFilterObject(moContext: moContext, stackPosition: 0)
        filter.writeFilter(moContext: moContext)
        let newPoint0Row = try #require(filter.attribute(nameKey: kCIInputPoint0Key)?.storedParmValue)
        #expect(newPoint0Row !== originalPoint0Row)
        #expect(originalPoint0Row.storedFilter === originalFilterRow)
        #expect(newPoint0Row.storedFilter === filter.storedFilter)
    }
}
