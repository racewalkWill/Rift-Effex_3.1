//
//  PGLAnimationStepTests.swift
//  RiftEffectsTests
//
//  Created by Claude on 12/9/26.
//  Copyright © 2026 Will Loew-Blosser. All rights reserved.
//

import Testing
import CoreImage
import UIKit

@testable import RiftEffects

/// The pause jog dial steps the animation backward - each backward step is the
/// inverse of the forward step.
/// Serialized - PGLAnimationClock.shared is global state.
@MainActor
@Suite(.serialized) struct PGLAnimationStepTests {

    /// transient picker assets - the list positions step without the Photos library
    func makeList(count: Int) -> PGLImageList {
        let assets = (0 ..< count).map { _ in PGLAsset(pickerItemProvider: NSItemProvider()) }
        return PGLImageList(localPGLAssets: assets)
    }

    // MARK: Clock

    @Test func jogRateRunsFromHalfSecondToNormalSpeed() {
        #expect(PGLAnimationClock.stepsPerSecond(rate: 0.0) == 0.0)
        #expect(PGLAnimationClock.stepsPerSecond(rate: PGLAnimationClock.jogDeadZone / 2) == 0.0)
        #expect(abs(PGLAnimationClock.stepsPerSecond(rate: PGLAnimationClock.jogDeadZone) - 2.0) < 0.001)
        #expect(abs(PGLAnimationClock.stepsPerSecond(rate: 1.0) - 60.0) < 0.001)
        #expect(abs(PGLAnimationClock.stepsPerSecond(rate: -1.0) - 60.0) < 0.001)
        #expect(PGLAnimationClock.stepsPerSecond(rate: 0.5) < PGLAnimationClock.stepsPerSecond(rate: 0.8))
    }

    @Test func pausedHoldsAndJogStepsOnlyInsideAFrame() {
        let clock = PGLAnimationClock.shared
        defer { clock.mode = .running }

        clock.mode = .running
        #expect(clock.stepDirection == .forward)

        clock.mode = .paused
        #expect(clock.stepDirection == .hold)
        #expect(!clock.beginFrame(now: 10.0))

        // slowest jog - a step as the dial turns, then one every 0.5 seconds
        clock.mode = .jog(rate: -PGLAnimationClock.jogDeadZone)
        var frameTime = 20.0
        #expect(clock.beginFrame(now: frameTime))
        clock.endFrame()
        var framesToStep = 0
        var stepped = false
        while !stepped && framesToStep < 100 {
            frameTime += 1.0 / 60.0
            framesToStep += 1
            stepped = clock.beginFrame(now: frameTime)
            if !stepped { clock.endFrame() }
        }
        #expect(stepped)
        #expect((29...31).contains(framesToStep))
        #expect(clock.stepDirection == .backward)
        clock.endFrame()
        #expect(clock.stepDirection == .hold)  // outside a frame nothing steps
    }

    @Test func singleStepWhilePaused() {
        let clock = PGLAnimationClock.shared
        defer { clock.mode = .running }
        clock.mode = .paused
        _ = clock.beginFrame(now: 30.0)
        clock.requestSingleStep(.backward)
        #expect(clock.beginFrame(now: 30.02))
        #expect(clock.stepDirection == .backward)
        clock.endFrame()
        #expect(!clock.beginFrame(now: 30.04))  // only one step
    }

    @Test func fastJogUsesSeekToleranceOnlyAtHighRates() {
        let clock = PGLAnimationClock.shared
        defer { clock.mode = .running }
        clock.mode = .jog(rate: -1.0)
        #expect(clock.isFastJog)
        clock.mode = .jog(rate: 0.2)
        #expect(!clock.isFastJog)
        clock.mode = .paused
        #expect(!clock.isFastJog)
    }

    @Test func noVideoDoesNotBlockStepBackward() {
        let videoMgr = PGLVideoMgr()
        #expect(videoMgr.canStepBackward())
        videoMgr.setAnimationHeld(true)  // no videos - nothing to hold
        #expect(videoMgr.isAnimationHeld)
        videoMgr.jogStep(.backward, fast: false)
        videoMgr.setAnimationHeld(false)
        #expect(!videoMgr.isAnimationHeld)
    }

    // MARK: Image list

    @Test(arguments: [NextElement.each, NextElement.odd, NextElement.even], [5, 6])
    func decrementUndoesIncrement(nextType: NextElement, count: Int) {
        let list = makeList(count: count)
        list.nextType = nextType
        list.position = list.firstImageIndex()
        var positions = [list.position]
        for _ in 0 ..< 13 {
            _ = list.increment()
            positions.append(list.position)
        }
        for expectedPosition in positions.reversed().dropFirst() {
            _ = list.decrement()
            #expect(list.position == expectedPosition)
        }
    }

    // MARK: Vary

    @Test func numberVaryStepsBackToItsStart() throws {
        let blur = try #require(PGLSourceFilter(filter: "CIGaussianBlur"))
        let radius = try #require(blur.attribute(nameKey: kCIInputRadiusKey) as? PGLFilterAttributeNumber)
        radius.setAnimationTimerDt(lengthSeconds: 1.0)  // 60 frames across the slider range
        let minValue = radius.sliderMinValue ?? 0.0
        let maxValue = radius.sliderMaxValue ?? 100.0
        // a quarter up the range - 40 steps stay clear of the min/max clamps
        radius.set(NSNumber(value: minValue + (maxValue - minValue) * 0.25))
        radius.varyStepCounter = 0
        let startValue = try #require(radius.getNumberValue()).doubleValue

        for _ in 0 ..< 40 { radius.addAnimationStepTime(direction: .forward) }
        #expect(try #require(radius.getNumberValue()).doubleValue > startValue)
        for _ in 0 ..< 40 { radius.addAnimationStepTime(direction: .backward) }

        #expect(abs(try #require(radius.getNumberValue()).doubleValue - startValue) < 0.0001)
        #expect(radius.varyStepCounter == 0)
    }

    @Test func secondVaryKeepsTheFirstRunning() throws {
        let bump = try #require(PGLSourceFilter(filter: "CIBumpDistortion"))
        let radius = try #require(bump.attribute(nameKey: kCIInputRadiusKey))
        let scale = try #require(bump.attribute(nameKey: kCIInputScaleKey))
        defer {
            radius.performActionOff()
            scale.performActionOff()
        }

        radius.performAction(nil)
        scale.performAction(nil)
        #expect(radius.hasAnimation())
        #expect(scale.hasAnimation())
        #expect(bump.animationAttributes.count == 2)

        scale.performAction(nil)  // a second Vary on the same parm turns only it off
        #expect(radius.hasAnimation())
        #expect(!scale.hasAnimation())
    }

    @Test func numberVaryHoldDoesNotChange() throws {
        let blur = try #require(PGLSourceFilter(filter: "CIGaussianBlur"))
        let radius = try #require(blur.attribute(nameKey: kCIInputRadiusKey) as? PGLFilterAttributeNumber)
        radius.setAnimationTimerDt(lengthSeconds: 1.0)
        radius.set(NSNumber(value: 10.0))
        let heldValue = try #require(radius.getNumberValue()).doubleValue
        for _ in 0 ..< 10 { radius.addAnimationStepTime(direction: .hold) }
        #expect(try #require(radius.getNumberValue()).doubleValue == heldValue)
    }

    /// a center Vary with a 0.5 second (30 frame) leg
    func makeVaryingCenter() throws -> PGLFilterAttributeVector {
        let vortex = try #require(PGLSourceFilter(filter: "CIVortexDistortion"))
        let center = try #require(vortex.attribute(nameKey: kCIInputCenterKey) as? PGLFilterAttributeVector)
        center.set(CIVector(x: 500, y: 400))
        center.setVectorStartPoint()
        center.setRandomVectorEndPoint()
        center.setAnimationTimerDt(lengthSeconds: 0.5)
        center.attributeValueDelta = 1.0  // hasAnimation()
        center.incrementDirection = 1
        center.varyStepCounter = 0
        return center
    }

    @Test func centerVaryGoesBackAtMostTwoStartPoints() throws {
        let center = try makeVaryingCenter()
        var startPoints = [try #require(center.startPoint)]
        for _ in 0 ..< 400 {
            center.addAnimationStepTime(direction: .forward)
            if let newStart = center.startPoint, newStart != startPoints.last {
                startPoints.append(newStart)
            }
        }
        try #require(startPoints.count >= 4, "the 400 steps should make several random segments")

        for _ in 0 ..< 800 { center.addAnimationStepTime(direction: .backward) }

        // held at the oldest kept start point - two segments before the current one
        let oldestKept = startPoints[startPoints.count - 3]
        #expect(center.startPoint == oldestKept)
        #expect(center.varyStepCounter == 0)
        let heldValue = try #require(center.getVectorValue())
        #expect(abs(heldValue.x - oldestKept.x) < 0.001 && abs(heldValue.y - oldestKept.y) < 0.001)
    }

    @Test func centerVaryForwardAgainRetracesTheSamePath() throws {
        let center = try makeVaryingCenter()
        var path = [CIVector]()
        for _ in 0 ..< 200 {
            center.addAnimationStepTime(direction: .forward)
            path.append(try #require(center.getVectorValue()))
        }
        for _ in 0 ..< 60 { center.addAnimationStepTime(direction: .backward) }
        for _ in 0 ..< 60 { center.addAnimationStepTime(direction: .forward) }

        // back and forward again across a segment change ends where it was - no new random points
        let endValue = try #require(center.getVectorValue())
        let pathEnd = try #require(path.last)
        #expect(abs(endValue.x - pathEnd.x) < 0.001 && abs(endValue.y - pathEnd.y) < 0.001)
    }

    // MARK: Transition

    @Test func transitionStepsBackToTheSameImages() throws {
        let clock = PGLAnimationClock.shared
        clock.mode = .running
        defer { clock.mode = .running }

        let dissolve = try #require(PGLFilterDescriptor("CIDissolveTransition", PGLTransitionFilter.self)?.pglSourceFilter() as? PGLTransitionFilter)
        let inputParm = try #require(dissolve.attribute(nameKey: kCIInputImageKey))
        inputParm.setImageCollectionInput(cycleStack: makeList(count: 6))
        let targetParm = try #require(dissolve.attribute(nameKey: kCIInputTargetImageKey))
        targetParm.setImageCollectionInput(cycleStack: makeList(count: 5))
        dissolve.setTimerDt(lengthSeconds: 0.5)  // 30 frames per dissolve

        // past the start up and into the middle of a dissolve
        for _ in 0 ..< 15 { dissolve.addFilterStepTime() }
        let startTime = dissolve.transitionFilterStepTime
        let startInput = try #require(inputParm.inputCollection).position
        let startTarget = try #require(targetParm.inputCollection).position

        for _ in 0 ..< 200 { dissolve.addFilterStepTime() }
        #expect(inputParm.inputCollection?.position != startInput || targetParm.inputCollection?.position != startTarget)

        for _ in 0 ..< 200 { dissolve.reverseFilterStepTime() }
        #expect(inputParm.inputCollection?.position == startInput)
        #expect(targetParm.inputCollection?.position == startTarget)
        // the forward bounce at 0 and 1 clamps away its overshoot, so the time may be
        // up to one frame per bounce from the forward path - the images are exact
        #expect((0.0 ... 1.0).contains(dissolve.transitionFilterStepTime))
        _ = startTime
    }

    // MARK: Ken Burns

    /// everything the frame shows - compared exactly after stepping back
    struct KenBurnsFrameState: Equatable {
        let kbFrame: Int
        let dissolveTime: Double
        let imageScale: Double
        let imageCenter: CGPoint
        let targetScale: Double
        let targetCenter: CGPoint
        let shots: [Int]
        let imagePositions: [Int]
    }

    func frameState(_ kenBurns: PGLKenBurnsFilter) -> KenBurnsFrameState {
        let showing = kenBurns.shotIndexes(atFrame: kenBurns.kbFrame)
        return KenBurnsFrameState(
            kbFrame: kenBurns.kbFrame,
            dissolveTime: kenBurns.transitionFilterStepTime,
            imageScale: (kenBurns.panImageFilter.valueFor(keyName: "inputScale") as? NSNumber)?.doubleValue ?? -1,
            imageCenter: kenBurns.panImageFilter.centerPoint,
            targetScale: (kenBurns.panTargetFilter.valueFor(keyName: "inputScale") as? NSNumber)?.doubleValue ?? -1,
            targetCenter: kenBurns.panTargetFilter.centerPoint,
            shots: [showing.image, showing.target],
            imagePositions: [kenBurns.shots[showing.image]?.imagePosition ?? -1,
                             kenBurns.shots[showing.target]?.imagePosition ?? -1])
    }

    func makeKenBurns() throws -> PGLKenBurnsFilter {
        let kenBurns = try #require(PGLFilterDescriptor("CIDissolveTransition", PGLKenBurnsFilter.self)?.pglSourceFilter() as? PGLKenBurnsFilter)
        let inputParm = try #require(kenBurns.attribute(nameKey: kCIInputImageKey))
        kenBurns.setTimerDt(lengthSeconds: 2.0)  // 120 frame cycles
        kenBurns.setUserPick(attribute: inputParm, imageList: makeList(count: 7))
        return kenBurns
    }

    @Test func kenBurnsStepsBackExactly() throws {
        let kenBurns = try makeKenBurns()
        var forwardStates = [frameState(kenBurns)]
        for _ in 0 ..< 1000 {
            kenBurns.stepTimeline(.forward)
            forwardStates.append(frameState(kenBurns))
        }
        #expect(kenBurns.newestShotIndex > 4)  // several images went by

        for expectedState in forwardStates.reversed().dropFirst() {
            kenBurns.stepTimeline(.backward)
            #expect(frameState(kenBurns) == expectedState)
            if frameState(kenBurns) != expectedState { break }  // one failure is enough
        }
        #expect(kenBurns.kbFrame == 0)
    }

    @Test func kenBurnsForwardAgainReusesTheShots() throws {
        let kenBurns = try makeKenBurns()
        for _ in 0 ..< 1000 { kenBurns.stepTimeline(.forward) }
        let stateAt1000 = frameState(kenBurns)
        for _ in 0 ..< 500 { kenBurns.stepTimeline(.backward) }
        for _ in 0 ..< 500 { kenBurns.stepTimeline(.forward) }
        #expect(frameState(kenBurns) == stateAt1000)
    }

    @Test func kenBurnsGoesBackAtMostTenShots() throws {
        let kenBurns = try makeKenBurns()
        for _ in 0 ..< 3000 { kenBurns.stepTimeline(.forward) }  // about 25 images
        let newestShot = kenBurns.newestShotIndex
        for _ in 0 ..< 5000 { kenBurns.stepTimeline(.backward) }

        #expect(kenBurns.kbFrame == kenBurns.minimumFrame())
        #expect(kenBurns.kbFrame > 0)  // held - the first shots are gone
        let showing = kenBurns.shotIndexes(atFrame: kenBurns.kbFrame)
        #expect(newestShot - max(showing.image, showing.target) == PGLKenBurnsFilter.maxShotHistory)
    }

    @Test func kenBurnsPausedHolds() throws {
        let clock = PGLAnimationClock.shared
        defer { clock.mode = .running }
        let kenBurns = try makeKenBurns()
        for _ in 0 ..< 100 { kenBurns.addFilterStepTime() }
        let heldState = frameState(kenBurns)
        clock.mode = .paused
        for _ in 0 ..< 100 { kenBurns.addFilterStepTime() }
        #expect(frameState(kenBurns) == heldState)
    }

    @Test func kenBurnsDissolveAlternates() throws {
        let kenBurns = try makeKenBurns()
        let cycle = kenBurns.cycleFrames()
        let dissolve = kenBurns.dissolveFrames
        #expect(kenBurns.dissolveTime(atFrame: 0) == 0.0)
        #expect(kenBurns.dissolveTime(atFrame: cycle + dissolve) == 1.0)       // shows the target
        #expect(kenBurns.dissolveTime(atFrame: 2 * cycle + dissolve) == 0.0)   // back to the input
        // the hidden pan zoom loads the next shot as each dissolve ends
        #expect(kenBurns.shotIndexes(atFrame: cycle + dissolve - 1).image == 0)
        #expect(kenBurns.shotIndexes(atFrame: cycle + dissolve).image == 2)
        #expect(kenBurns.shotIndexes(atFrame: 2 * cycle + dissolve).target == 3)
    }

    // MARK: Sequenced Filters

    struct SequenceFrameState: Equatable {
        let seqFrame: Int
        let dissolveTime: Double
        let activeFilterIndex: Int
        let offScreenIsInput: Bool
        let inputFilter: ObjectIdentifier?
        let targetFilter: ObjectIdentifier?
        let listPosition: Int
    }

    func sequenceState(_ sequence: PGLSequencedFilters) -> SequenceFrameState {
        let stack = sequence.sequenceStack!
        return SequenceFrameState(
            seqFrame: sequence.seqFrame,
            dissolveTime: sequence.stepTime,
            activeFilterIndex: stack.activeFilterIndex,
            offScreenIsInput: stack.offScreenFilter == .input,
            inputFilter: stack.inputFilter.map { ObjectIdentifier($0) },
            targetFilter: stack.targetFilter.map { ObjectIdentifier($0) },
            listPosition: stack.imageAttribute.inputCollection?.position ?? -1)
    }

    /// three child filters sharing the sequence image list - 240 frame cycles
    func makeSequence() throws -> PGLSequencedFilters {
        let sequence = try #require(PGLFilterDescriptor(kPSequencedFilter, PGLSequencedFilters.self)?.pglSourceFilter() as? PGLSequencedFilters)
        let stack = try #require(sequence.sequenceStack)
        stack.imageAttribute.setImageCollectionInput(cycleStack: makeList(count: 5))
        for aFilterName in ["CIColorInvert", "CIPhotoEffectNoir", "CISepiaTone"] {
            stack.appendFilter(try #require(PGLSourceFilter(filter: aFilterName)))
        }
        sequence.seqFrame = 0
        sequence.sequenceHistory.removeAll()
        return sequence
    }

    @Test func sequenceStepsBackExactly() throws {
        let sequence = try makeSequence()
        var forwardStates = [sequenceState(sequence)]
        for _ in 0 ..< 2000 {
            sequence.stepSequence(.forward)
            forwardStates.append(sequenceState(sequence))
        }
        #expect(sequence.filterChangeCount(atFrame: sequence.seqFrame) > 5)  // several filters went by

        for expectedState in forwardStates.reversed().dropFirst() {
            sequence.stepSequence(.backward)
            #expect(sequenceState(sequence) == expectedState)
            if sequenceState(sequence) != expectedState { break }  // one failure is enough
        }
        #expect(sequence.seqFrame == 0)
    }

    @Test func sequenceForwardAgainGivesTheSameFilters() throws {
        let sequence = try makeSequence()
        for _ in 0 ..< 2000 { sequence.stepSequence(.forward) }
        let stateAt2000 = sequenceState(sequence)
        for _ in 0 ..< 1000 { sequence.stepSequence(.backward) }
        for _ in 0 ..< 1000 { sequence.stepSequence(.forward) }
        #expect(sequenceState(sequence) == stateAt2000)
    }

    @Test func sequenceGoesBackAtMostTenFilterChanges() throws {
        let sequence = try makeSequence()
        for _ in 0 ..< 6000 { sequence.stepSequence(.forward) }  // about 25 filter changes
        let changes = sequence.filterChangeCount(atFrame: sequence.seqFrame)
        for _ in 0 ..< 8000 { sequence.stepSequence(.backward) }

        #expect(sequence.filterChangeCount(atFrame: sequence.seqFrame) == changes - PGLSequencedFilters.maxSequenceHistory)
        #expect(sequence.seqFrame % sequence.cycleFrames() == 0)  // held at the start of that cycle
    }

    @Test func sequenceEditClearsTheHistory() throws {
        let sequence = try makeSequence()
        for _ in 0 ..< 1000 { sequence.stepSequence(.forward) }
        let cycleStart = (sequence.seqFrame / sequence.cycleFrames()) * sequence.cycleFrames()
        sequence.sequenceStack.appendFilter(try #require(PGLSourceFilter(filter: "CIColorMonochrome")))
            // the edit starts the dissolve and clears the history
        #expect(sequence.sequenceHistory.isEmpty)
        for _ in 0 ..< 2000 { sequence.stepSequence(.backward) }
        #expect(sequence.seqFrame == cycleStart)  // held - no stepping back past the edit
    }

    @Test func sequenceDisplayTimeChangeKeepsTheCycle() throws {
        let sequence = try makeSequence()
        for _ in 0 ..< 1000 { sequence.stepSequence(.forward) }
        let changes = sequence.filterChangeCount(atFrame: sequence.seqFrame)
        sequence.setNumberValue(newValue: 90, keyName: kCIinputSingleFilterDisplayTime)
        #expect(sequence.filterChangeCount(atFrame: sequence.seqFrame) == changes)
    }

    @Test func pausedTransitionHolds() throws {
        let clock = PGLAnimationClock.shared
        defer { clock.mode = .running }

        let dissolve = try #require(PGLFilterDescriptor("CIDissolveTransition", PGLTransitionFilter.self)?.pglSourceFilter() as? PGLTransitionFilter)
        dissolve.setTimerDt(lengthSeconds: 0.5)
        for _ in 0 ..< 10 { dissolve.addFilterStepTime() }
        let heldTime = dissolve.transitionFilterStepTime

        clock.mode = .paused
        for _ in 0 ..< 10 { dissolve.addFilterStepTime() }
        #expect(dissolve.transitionFilterStepTime == heldTime)
    }
}
