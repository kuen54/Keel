import Foundation
import Testing
@testable import KeelCore

@Suite("Pila v3.6 · ceramic dial")
struct PilaV36DialTests {
    @Test(arguments: [118.0, 128, 134, 144])
    func opticalBoundsAndWeights(diameter: Double) throws {
        let scale = diameter / 128
        for value in [0, 1, 5, 8, 11, 36, 78, 88, 99, 100] {
            let dial = PilaDotRingDialLayout.build(remainingFraction: Double(value) / 100)
            let stamp = dial.numeralLayout(dialDiameter: diameter)
            let bare = PilaDotStampFont.numeralLayout(for: value, dialDiameter: diameter, includePercent: false)
            let shift = stamp.digitMinX - bare.digitMinX
            #expect(shift < 0)
            #expect(stamp.digitDots == bare.digitDots.map {
                PilaDotNumeralDot(x: $0.x + shift, y: $0.y, diameter: $0.diameter)
            })
            #expect(bare.percentDots.isEmpty)
            #expect(stamp.geometryDigest != bare.geometryDigest)
            #expect(stamp.trimmedLeadingColumns == (String(value).hasPrefix("1") ? 1 : 0))
            let left = try #require(stamp.digitDots.map { $0.x - $0.diameter / 2 }.min())
            let right = try #require(stamp.digitDots.map { $0.x + $0.diameter / 2 }.max())
            #expect(abs(left - stamp.digitMinX) < 1e-9)
            #expect(abs(right - stamp.digitMaxX) < 1e-9)
            for layout in [stamp, bare] {
                let minX = try #require(layout.allDots.map { $0.x - $0.diameter / 2 }.min())
                let maxX = try #require(layout.allDots.map { $0.x + $0.diameter / 2 }.max())
                #expect(abs(minX - layout.totalMinX) < 1e-9)
                #expect(abs(maxX - layout.totalMaxX) < 1e-9)
                #expect(abs((minX + maxX) / 2 - diameter / 2) < 1e-9, "Value \(value)")
            }
            #expect(abs((bare.digitMinX + bare.digitMaxX) / 2 - diameter / 2) < 1e-9)
            #expect(stamp.digitPitch == (value < 100 ? 4.5 : 3.5) * scale)
            #expect(stamp.digitDotDiameter == (value < 100 ? 2.5 : 2.0) * scale)
            #expect(stamp.percentPitch == (value < 100 ? 3.0 : 2.5) * scale)
            #expect(stamp.percentDotDiameter == 1.5 * scale)
            #expect(stamp.digitDots.allSatisfy { $0.diameter == stamp.digitDotDiameter })
            #expect(stamp.percentDots.allSatisfy { $0.diameter == stamp.percentDotDiameter })
            let suffix = try #require(stamp.percentDots.map(\.x).min())
            #expect(abs(suffix - right - stamp.percentPitch - 0.75 * scale) < 1e-9)
            #expect(stamp.percentDots.map(\.y).max() == stamp.digitDots.map(\.y).max())
            #expect(stamp.minRingClearance >= 3.7 * scale)
        }
    }

    @Test(arguments: [true, false])
    func entirePercentRange(includePercent: Bool) throws {
        for value in 0...100 {
            let stamp = PilaDotNumeralLayout.build(value: value, includePercent: includePercent)
            #expect(abs((stamp.totalMinX + stamp.totalMaxX) / 2 - 64) < 1e-9, "Value \(value)")
            let radius = try #require(stamp.allDots.map { hypot($0.x - 64, $0.y - 64) + $0.diameter / 2 }.max())
            #expect(abs(stamp.minRingClearance - (128 * 0.39 - 1.75 - radius)) < 1e-9)
            #expect(stamp.minRingClearance >= 3.7, "Value \(value)")
            #expect(stamp == PilaDotStampFont.numeralLayout(for: value, includePercent: includePercent))
        }
    }

    @Test func invalidNumeralInputs() {
        #expect(PilaDotNumeralLayout.build(value: -1) == .build(value: 0))
        #expect(PilaDotNumeralLayout.build(value: 101) == .build(value: 100))
        #expect(PilaDotNumeralLayout.build(value: 78, dialDiameter: .nan).minRingClearance == 0)
    }

    @Test func endpointAndRamp() throws {
        let empty = PilaDotRingDialLayout.build(remainingFraction: 0)
        #expect(empty.lastFilledDotIndex == nil)
        #expect(empty.urgentGlowPoint == nil)
        for (fraction, index) in [(0.001, 0), (0.08, 3), (0.36, 14), (0.78, 31), (1.0, 39)] {
            let dial = PilaDotRingDialLayout.build(remainingFraction: fraction)
            #expect(dial.lastFilledDotIndex == index)
            let point = try #require(dial.urgentGlowPoint)
            #expect(abs(hypot(point.x - 0.5, point.y - 0.5) - 54.0 / 128) < 1e-12)
            let angle = (130 + 280 * Double(index) / 39) * .pi / 180
            #expect(abs(point.x - 0.5 - cos(angle) * 54 / 128) < 1e-12)
            #expect(abs(point.y - 0.5 - sin(angle) * 54 / 128) < 1e-12)
        }
        let ramp = (0...39).map { PilaDotRingDialLayout.ceramicMixFactor(index: $0, endIndex: 39) }
        #expect(ramp.first == 0 && ramp.last == 1)
        #expect(ramp == ramp.sorted())
        #expect(abs(ramp[37] - (0.77 * 37 / 39 + 0.115)) < 1e-12)
        #expect(PilaDotRingDialLayout.ceramicMixFactor(index: 0, endIndex: 0) == 0.23)
    }
}

@Suite("Pila v3.6 · bilateral aperture")
struct PilaV36ApertureTests {
    private func day(_ d: Int, _ value: Double, missing: Bool = false, future: Bool = false,
                     today: Bool = false) -> PilaCalendarBarInput {
        .init(dayKey: String(format: "2026-12-%02d", d), dayOfMonth: d, value: value,
              isMissing: missing, isFuture: future, isToday: today)
    }

    @Test func statesAndGeometry() throws {
        let inputs = [day(1, 0), day(2, 20), day(3, 100, missing: true), day(4, 10, today: true),
                      day(5, 200, future: true)]
        let chart = PilaBilateralApertureLayout.build(slots: inputs.reversed(), availableWidth: 100)
        #expect(chart.slots.map(\.state) == [.zero, .value, .missing, .value, .future])
        #expect(chart.slots.map(\.openingFraction) == [0, 1, 0, 0.5, 0])
        #expect(chart.peakSlot?.index == 1 && chart.todaySlot?.index == 3)
        #expect(chart.keyLabelIndices == [0, 1, 3, 4])
        #expect(chart.activeSpanMaxX == 80 && chart.maxValue == 20)
        #expect(chart.activeAverageValue == 15 && chart.activeAverageOpeningFraction == 0.75)
        let mean = try #require(chart.averageBounds(midY: 31, maxHalfHeight: 28))
        #expect(mean.upperY == 10 && mean.lowerY == 52)
        for slot in chart.slots {
            let bounds = chart.openingBounds(for: slot, midY: 31, maxHalfHeight: 28)
            #expect(31 - bounds.topY == bounds.bottomY - 31)
            #expect(bounds.bottomY - 31 == 28 * slot.openingFraction)
            #expect(chart.innerShutterBounds(for: slot, midY: 31, maxHalfHeight: 28) == nil)
        }
        let tied = PilaBilateralApertureLayout.build(slots: [day(1, 20, today: true), day(2, 20)], availableWidth: 30)
        #expect(tied.slots.filter(\.isPeak).map(\.index) == [0])
        #expect(tied.keyLabelIndices == [0, 1])
        let zero = PilaBilateralApertureLayout.build(slots: [day(1, .nan), day(2, -1)], availableWidth: 60)
        #expect(zero.peakSlot == nil && zero.activeAverageValue == 0)
        #expect(zero.averageBounds(midY: 31, maxHalfHeight: 28) == nil)
    }

    @Test(arguments: [28, 29, 30, 31])
    func hitIntervals(count: Int) {
        let inputs = (1...count).map { day($0, Double($0), future: $0 > 16) }
        for width in [0.1, 137.3, 368.0] {
            let chart = PilaBilateralApertureLayout.build(slots: inputs, availableWidth: width)
            #expect(chart.slots.count == count)
            #expect(chart.activeSpanMaxX == chart.slotPitch * 16)
            #expect(chart.hitTest(x: 0) == chart.slots.first)
            #expect(chart.hitTest(x: width) == chart.slots.last)
            for slot in chart.slots {
                #expect(slot.channelWidth == min(6, max(2, chart.slotPitch * 0.56)))
                #expect(chart.slot(dayKey: slot.dayKey) == slot)
                #expect(chart.hitTest(x: slot.hitMinX) == slot)
                #expect(chart.hitTest(x: slot.centerX) == slot)
                #expect(chart.hitTest(x: slot.hitMaxX.nextDown) == slot)
                #expect(chart.hitTest(x: slot.hitMaxX)?.index == min(count - 1, slot.index + 1))
            }
            for x in [-1, width.nextUp, .nan, .infinity] { #expect(chart.hitTest(x: x) == nil) }
        }
        for width in [0.0, -1, .infinity, .nan] {
            let chart = PilaBilateralApertureLayout.build(slots: inputs, availableWidth: width)
            #expect(chart.hitTest(x: 0) == nil && chart.keyLabelIndices.isEmpty)
        }
    }

    @Test func sparseModelFocus() throws {
        let inputs = [day(5, 20), day(1, 8), day(4, 10), day(3, 6)]
        let base = PilaBilateralApertureLayout.build(slots: inputs, availableWidth: 300)
        let sparse = PilaBilateralApertureLayout.build(slots: inputs, availableWidth: 300, fillInternalDayGaps: false)
        #expect(base.slots[1].state == .missing && sparse.slots.count == 4)
        #expect(base.geometryDigest != sparse.geometryDigest)
        let focus = base.focusing(["2026-12-01": 9, "2026-12-02": 1, "2026-12-03": -2,
                                   "2026-12-04": .nan, "2026-12-05": 7])
        #expect(focus == .build(slots: inputs, availableWidth: 300, focusedValues: [7, 9, .nan, -2]))
        #expect(focus.geometryDigest == base.geometryDigest)
        #expect(focus.focusDigest != base.focusDigest && focus.focusDigest != focus.focusing([:]).focusDigest)
        #expect(!base.hasFocusedOverlay && focus.hasFocusedOverlay)
        #expect(focus.slots.map(\.focusedOpeningFraction) == [0.4, 0, 0, 0, 0.35])
        #expect(focus.peakSlot?.focusedValue == 7)
        for slot in focus.slots {
            #expect(slot.focusedOpeningFraction >= 0 && slot.focusedOpeningFraction <= slot.openingFraction)
            let inner = focus.innerShutterBounds(for: slot, midY: 31, maxHalfHeight: 20)
            if slot.focusedValue > 0 {
                let bounds = try #require(inner)
                #expect(31 - bounds.upperY == bounds.lowerY - 31)
                #expect(bounds.lowerY - 31 == slot.focusedValue)
            } else {
                #expect(inner == nil)
            }
        }
    }
}

@Suite("Pila v3.6 · chromatic halftone mist")
struct PilaV36MistTests {
    private func snapshot(_ samples: [Double], current: Double = 95, working: Bool = true,
                          thinking: Bool = false) -> LiveTPSSnapshot {
        .init(currentTPS: current, peakTPS: 999, perSessionTPS: [:], sparkline: samples,
              isWorking: working, shouldShowInNotch: !thinking, thinkingSessionCount: thinking ? 1 : 0)
    }

    @Test func shapePreservingCubic() {
        for samples in [[0.0, 120, 5, 180, 0, 95], [8, 4, 2, 2, 4, 8, 10], [3, 4],
                        [10, 10, 10], [0, 1e200, 1.5e200, 0]] {
            let mist = PilaLiveHalftoneMistLayout.build(snapshot: snapshot(samples))
            #expect(mist.isActive && !mist.isFlat)
            #expect(mist.slopes.first == 0 && mist.slopes.last == 0)
            #expect(mist.slopes.allSatisfy { $0.isFinite })
            #expect(mist.interpolatedRate(atSamplePosition: -1) == samples.first)
            #expect(mist.interpolatedRate(atSamplePosition: .infinity) == samples.last)
            for i in samples.indices {
                #expect(mist.interpolatedRate(atSamplePosition: Double(i)) == samples[i])
                guard i + 1 < samples.count else { continue }
                let lo = min(samples[i], samples[i + 1]), hi = max(samples[i], samples[i + 1])
                var previous = samples[i]
                for step in 1...100 {
                    let rate = mist.interpolatedRate(atSamplePosition: Double(i) + Double(step) / 100)
                    #expect(rate >= lo && rate <= hi)
                    #expect(samples[i] < samples[i + 1] ? rate >= previous : rate <= previous)
                    previous = rate
                }
            }
        }
        let rising = PilaLiveHalftoneMistLayout.build(snapshot: snapshot([0, 2, 6]))
        #expect(rising.slopes == [0, 8.0 / 3, 0])
        #expect(abs(rising.interpolatedRate(atSamplePosition: 0.5) - 2.0 / 3) < 1e-12)
    }

    @Test func quietGuard() {
        let rates = [50.0, 100, 60]
        let flat = PilaLiveHalftoneMistLayout.build(snapshot: .idle)
        let inputs = [snapshot(rates, working: false), snapshot(rates, thinking: true),
                      snapshot(rates, current: 0), snapshot(rates, current: .nan),
                      snapshot([]), snapshot([0, 0]), snapshot([.nan, -4, .infinity])]
        let stale = PilaLiveHalftoneMistLayout.build(snapshot: snapshot(rates), isStale: true)
        for mist in inputs.map({ PilaLiveHalftoneMistLayout.build(snapshot: $0) }) + [stale] {
            #expect(mist.isFlat && !mist.isActive)
            #expect(mist.geometryDigest == flat.geometryDigest)
            #expect(mist.interpolatedRate(atSamplePosition: 1) == 0)
            #expect(mist.normalizedCrest(atNormalizedX: 0.5) == 0)
            #expect(mist.frontierBeads.isEmpty && mist.mintSpillWeight(distancePt: 0) == 0)
            let weight = mist.frontierChromaticWeight(atSamplePosition: 1)
            #expect(weight.fade == 0 && weight.rampMix == 0)
            let grid = mist.sampleGrid(width: 224, height: 144)
            #expect(!grid.isEmpty)
            #expect(grid.allSatisfy { $0.chromaticOpacity == 0 && $0.mintSpillOpacity == 0 })
            #expect(grid == flat.sampleGrid(width: 224, height: 144))
        }
    }

    @Test func samplingAndCapacity() {
        let input = snapshot([42, -5, .nan, .infinity, 8])
        let mist = PilaLiveHalftoneMistLayout.build(snapshot: input, capacity: 4)
        #expect(mist.samples == [0, 0, 0, 8] && mist.peakSampleTPS == 8)
        #expect(mist.normalizedCrest(atNormalizedX: 1) == 1)
        let single = PilaLiveHalftoneMistLayout.build(snapshot: input, capacity: 0)
        #expect(single.samples == [8] && single.isActive)
        #expect(single.interpolatedRate(atSamplePosition: 0.5) == 8)
        #expect(single.frontierBeads.count == 1 && single.frontierBeads.first?.xNorm == 1)
        for bad in [0.0, -1, .infinity, .nan, .leastNonzeroMagnitude] {
            #expect(mist.sampleGrid(width: 224, height: 144, pitch: bad).isEmpty)
        }
    }

    @Test func chromaticFrontier() {
        let input = snapshot((0...24).map(Double.init))
        let mist = PilaLiveHalftoneMistLayout.build(snapshot: input, capacity: 40)
        #expect(mist.samples.count == 20 && mist.samples.first == 5)
        #expect(mist.frontierStartIndex == 16 && mist.mintSpillRadiusPt == 16)
        #expect(mist.frontierBeads.map(\.sampleIndex) == [16, 17, 18, 19])
        #expect(mist.frontierBeads.map(\.isLatest) == [false, false, false, true])
        for bead in mist.frontierBeads {
            let index = Double(bead.sampleIndex)
            #expect(bead.rampMix == (index - 16) / 3)
            #expect(bead.xNorm == index / 19 && bead.valueNorm == (index + 5) / 24)
            let weight = mist.frontierChromaticWeight(atSamplePosition: index)
            #expect(weight.fade == 1 && weight.rampMix == bead.rampMix)
        }
        #expect(mist.frontierChromaticWeight(atSamplePosition: 15).fade == 0)
        #expect(abs(mist.frontierChromaticWeight(atSamplePosition: 15.475).fade - 0.5) < 1e-12)
        for (requested, expected) in [(0.0, 12.0), (14, 14), (20, 16)] {
            let layout = PilaLiveHalftoneMistLayout.build(snapshot: input, mintSpillRadiusPt: requested)
            #expect(layout.mintSpillRadiusPt == expected)
            let weights = (0...20).map { layout.mintSpillWeight(distancePt: Double($0)) }
            #expect(weights == weights.sorted(by: >))
            #expect(weights[0] == 1 && weights[Int(expected)] == 0 && weights[20] == 0)
            #expect(layout.mintSpillWeight(distancePt: expected - 3.5) == 0.5)
        }
        let short = PilaLiveHalftoneMistLayout.build(snapshot: input, frontierSampleCount: 2)
        #expect(short.frontierBeads.map(\.sampleIndex) == [18, 19])
        #expect(short.geometryDigest != mist.geometryDigest)
    }

    @Test func gaussianEnvelope() throws {
        let mist = PilaLiveHalftoneMistLayout.build(snapshot: snapshot(Array(repeating: 95, count: 20)))
        let grid = mist.sampleGrid(width: 224, height: 144)
        #expect(grid.count == 45 * 29)
        let crest = 144.0 * (0.91 - 0.77)
        for dot in grid {
            let dy = dot.y - crest
            let distance = dy / (dy < 0 ? 18 : 33)
            let density = exp(-0.5 * distance * distance)
            #expect(abs(dot.density - density) < 1e-12)
            #expect(abs(dot.diameter - (0.96 + 3.85 * density)) < 1e-12)
            let spill = min(1, max(0, (16 - hypot(dot.x - 212, dy)) / 7))
            #expect(abs(dot.mintSpillOpacity - 0.96 * spill) < 1e-12)
            if dot.x < 160 || dot.x > 213 { #expect(dot.chromaticOpacity == 0) }
        }
        let tip = try #require(grid.first { $0.x > 207 && $0.y > 20 })
        #expect(abs(tip.chromaticOpacity - exp(-pow((tip.y - crest) / 9, 2))) < 1e-12)
        #expect(tip.mintSpillOpacity == 0.96)
    }
}

@Suite("Pila v3.6 · live telemetry and drawing boundaries")
struct PilaV36BoundaryTests {
    @Test func sameStepStreamingRefreshesMistAndNotch() {
        var tracker = LiveTPSTracker()
        func tick(_ tokens: Int, _ now: Double) -> LiveTPSSnapshot {
            let sample = OutputTokenSample(stepIndex: 5, timestamp: 2000, outputTokens: tokens, durationSeconds: 10)
            return tracker.update(busySessionIds: ["sub"], samplesBySession: ["sub": [sample]], now: now)
        }
        #expect(tick(1000, 2010).currentTPS == 100)
        #expect(tick(1000, 2014).pilaPresentation == .idle)
        let live = tick(1500, 2016)
        #expect(!live.isStale && live.pilaPresentation.isWorking)
        let mist = PilaLiveHalftoneMistLayout.build(snapshot: live)
        #expect(mist.isActive && mist.currentTPS == 150)
        #expect(NotchLiveTelemetryWingResolver.resolvePresentation(activePresentation: nil,
            liveTPS: live.pilaPresentation) == .streaming(tps: 150))
    }

    @Test func hungStreamDoesNotPresentDecayingRate() {
        var tracker = LiveTPSTracker()
        let gen = LiveGeneratingStep(stepIndex: 2, startedAt: 100, streamStartedAt: 100,
                                     streamedBytes: 720, lastObservedActivityAt: 200)
        let baseline = OutputTokenSample(stepIndex: 1, timestamp: 90, outputTokens: 800, durationSeconds: 10)
        let current = tracker.update(busySessionIds: ["a"], samplesBySession: ["a": [baseline]],
                                     generatingBySession: ["a": gen], now: 700)
        #expect(!current.isStale && current.currentTPS == 80)
        #expect(PilaLiveHalftoneMistLayout.build(snapshot: current).isActive)
        let hung = tracker.update(busySessionIds: ["a"], samplesBySession: ["a": [baseline]],
                                  generatingBySession: ["a": gen], now: 702)
        #expect(hung.isWorking && hung.isStale && abs(hung.currentTPS - 70.4) < 1e-9)
        let mist = PilaLiveHalftoneMistLayout.build(snapshot: hung)
        #expect(mist.isFlat && mist.currentTPS == 0 && mist.frontierBeads.isEmpty)
        #expect(hung.pilaPresentation == .idle)
        #expect(NotchLiveTelemetryWingResolver.resolvePresentation(activePresentation: nil,
            liveTPS: hung.pilaPresentation) == .fallbackValue)
        let fresh = OutputTokenSample(stepIndex: 1, timestamp: 704, outputTokens: 100, durationSeconds: 2)
        let mixed = tracker.update(busySessionIds: ["a", "b"], samplesBySession: ["b": [fresh]],
                                   generatingBySession: ["a": gen], now: 704)
        #expect(!mixed.isStale && mixed.pilaPresentation.shouldShowInNotch)
        #expect(abs(mixed.currentTPS - 111.952) < 1e-9 && mixed.sparkline.last == mixed.currentTPS)
        #expect(mixed.perSessionTPS.count == 2 && mixed.peakTPS == mixed.currentTPS)
        let display = mixed.pilaPresentation
        #expect(display.currentTPS == 50 && display.perSessionTPS == ["b": 50])
        #expect(display.sparkline == [50] && display.peakTPS == 50)
        #expect(display.pilaPresentation == display)
        let mixedMist = PilaLiveHalftoneMistLayout.build(snapshot: mixed)
        #expect(mixedMist.isActive && mixedMist.currentTPS == 50)
        #expect(mixedMist.samples == [50] && mixedMist.peakSampleTPS == 50)
        #expect(mixedMist == PilaLiveHalftoneMistLayout.build(snapshot: display))
        #expect(PilaThroughputBarsLayout.build(snapshot: mixed).bars.map(\.tps) == [50])
        #expect(NotchLiveTelemetryWingResolver.resolvePresentation(activePresentation: nil,
            liveTPS: display) == .streaming(tps: 50))
        let quiet = tracker.update(busySessionIds: ["b"], samplesBySession: ["b": [fresh]], now: 717)
        #expect(quiet.isStale && quiet.currentTPS > 0 && quiet.pilaPresentation == .idle)
        let resumed = tracker.update(busySessionIds: ["a", "b"], samplesBySession: [:],
            generatingBySession: ["a": gen, "b": .init(stepIndex: 3, startedAt: 716, streamedBytes: 360)], now: 718)
        #expect(!resumed.isStale && resumed.activeGeneratingCount == 1)
    }

    @Test func quietTailDoesNotDrivePrefillOrFreshHysteresis() {
        var tracker = LiveTPSTracker(sparklineCapacity: 2)
        let old = OutputTokenSample(stepIndex: 1, timestamp: 100, outputTokens: 800, durationSeconds: 10)
        _ = tracker.update(busySessionIds: ["a"], samplesBySession: ["a": [old]], now: 112)
        let prefill = LiveGeneratingStep(stepIndex: 2, startedAt: 114)
        let thinking = tracker.update(busySessionIds: ["a"], samplesBySession: ["a": [old]],
                                      generatingBySession: ["a": prefill], now: 114)
        #expect(thinking.shouldShowInNotch && !thinking.isStale)
        #expect(thinking.pilaPresentation.isPrefillThinking && thinking.pilaPresentation.currentTPS == 0)
        #expect(NotchLiveTelemetryWingResolver.resolvePresentation(activePresentation: nil,
            liveTPS: thinking.pilaPresentation) == .thinking(count: 1))
        func tick(_ tokens: Int, _ now: Double) -> LiveTPSSnapshot {
            let live = OutputTokenSample(stepIndex: 1, timestamp: now, outputTokens: tokens, durationSeconds: 10)
            return tracker.update(busySessionIds: ["a", "b"], samplesBySession: ["a": [old], "b": [live]], now: now)
        }
        let low = tick(6, 116)
        #expect(low.shouldShowInNotch && !low.pilaPresentation.shouldShowInNotch)
        #expect(low.pilaPresentation.perSessionTPS == ["b": 0.6])
        #expect(tick(10, 118).pilaPresentation.shouldShowInNotch)
        let held = tick(6, 120).pilaPresentation
        #expect(held.shouldShowInNotch && held.sparkline == [1, 0.6])
        #expect(tick(5, 121).pilaPresentation.sparkline == [1, 0.5])
        tracker.reset()
        let reset = tick(6, 122).pilaPresentation
        #expect(!reset.shouldShowInNotch && reset.sparkline == [0.6])
    }

    @Test func exactTapeEdges() {
        let spans = [(0, 1), (2, 62), (63, 123), (130, 600), (86340, 86400)]
        let tape = PilaDayTimelineLayout.build(dayKey: "2026-12-16",
            intervals: spans.map { .init(startSec: $0.0, endSec: $0.1) })
        #expect(tape.segments.count == spans.count)
        var lastEnd = -1.0
        for (segment, span) in zip(tape.segments, spans) {
            let mark = segment.tapeMark(width: 368)
            #expect(mark.start == Double(span.0) / 86400 * 368)
            #expect(mark.end == Double(span.1) / 86400 * 368)
            #expect(mark.isTick == (span.1 - span.0 <= 60))
            #expect(mark.start > lastEnd)
            lastEnd = mark.end
        }
    }

    @Test func yearDotsKeepPositiveDaysDistinct() {
        let field = PilaYearHalftoneField.build(year: 2026,
            secondsByDay: ["2026-01-01": 1, "2026-01-02": 60, "2026-01-03": 86400])
        let cells = field.cells.filter(\.isInYear).sorted { $0.seconds < $1.seconds }
        let radii = cells.map { $0.dotRadius(maxRadius: 2.3) }
        #expect(radii == radii.sorted())
        #expect(radii.last == 2.3)
        #expect(zip(cells, radii).allSatisfy { $0.seconds > 0 ? $1 >= 1 : $1 <= 0.6 })
    }

    @Test func bladesStayInsideTinyOpenings() throws {
        let days = [100.0, 1, 0.01, 0.00001].enumerated().map { index, value in
            PilaCalendarBarInput(dayKey: "2026-12-0\(index + 1)", dayOfMonth: index + 1, value: value)
        }
        let chart = PilaBilateralApertureLayout.build(slots: days, availableWidth: 368,
                                                       focusedValues: [100, 0.5, 0.01, 0.000001])
        for day in chart.slots {
            let edge = chart.openingBounds(for: day, midY: 36, maxHalfHeight: 28)
            let blades = try #require(chart.innerBlades(for: day, midY: 36, maxHalfHeight: 28))
            #expect(blades.thickness > 0 && blades.top > edge.topY)
            #expect(blades.top + blades.thickness <= 36 && blades.bottom >= 36)
            #expect(blades.bottom + blades.thickness < edge.bottomY)
        }
    }
}

@Suite("Pila v3.6 · Plan presentation")
struct PilaV36PlanTests {
    let now = Date(timeIntervalSince1970: 1_800_500_000)

    func window(_ id: String, source: AgentSource = .codex, remaining: Int = 40,
                eta: Double? = nil, age: Double = 0, reset: Double = 7200) -> PlanWindowSummary {
        let sample = now.addingTimeInterval(-age)
        let burn = eta.map {
            QuotaBurnProjection(burnPctPerHour: 10, projectedExhaustionAt: sample.addingTimeInterval($0),
                                secondsToExhaustion: $0, willExhaustBeforeReset: true)
        }
        return PlanWindowSummary(id: id, source: source, poolKind: source == .codex ? .codexScoped : .agyGemini5h,
            poolId: id, slot: 0, trackKey: id, label: id, durationSeconds: 18000, durationTag: "5H",
            isMain: false, observation: .observed, usedPercent: 100 - remaining, remainingPercent: remaining,
            resetAt: now.addingTimeInterval(reset), sampledAt: sample, pace: nil, burnProjection: burn)
    }

    func summary(_ windows: [PlanWindowSummary]) -> PlanSourceSummary {
        PlanSourceSummary(source: windows[0].source, status: .ready, isRefreshing: false, isOfflineCached: false,
                          notice: .none, planTier: nil, updatedAt: windows[0].sampledAt,
                          activeWindows: windows, expiredWindows: [])
    }

    @Test func focusFollowsLivePrimaryDials() {
        let cached = window("cached", eta: 2000, age: 900)
        let live = window("live", source: .antigravity, eta: 1800, reset: 1860)
        let pools = summary([cached, window("second"), window("band", eta: 10),
                             window("4"), window("5"), window("6"), window("hidden", eta: 1)])
        let focus = PilaPlanFocus([pools, summary([live])], single: false)
        #expect(focus.winner(at: now) == live)
        #expect(focus.winner(at: now.addingTimeInterval(60)) == cached)
        #expect(focus.winner(at: now.addingTimeInterval(5200)) == nil)
        #expect(PilaPlanFocus([pools], single: true).winner(at: now) == cached)
        let promoted = summary(Array(pools.activeWindows.prefix(4)))
        #expect(PilaPlanFocus([promoted], single: true).winner(at: now)?.id == "band")
    }

    @Test func hiddenCriticalPoolHasNoETA() {
        let safe = (1...6).map { window(String($0)) }
        let hidden = window("hidden", remaining: 5)
        #expect(hidden.burnProjection == nil)
        let pools = PilaPlanWindows(summary(safe + [hidden]), isSingleSource: true)
        #expect(pools.presentationRisk(isOverflowExpanded: false)?.window == hidden)
        #expect(pools.presentationRisk(isOverflowExpanded: true) == nil)
        let safePools = PilaPlanWindows(summary(safe + [window("safe")]), isSingleSource: false)
        #expect(safePools.presentationRisk(isOverflowExpanded: false) == nil)
    }

    @Test func hiddenSeverityBeforeETAAndStableTies() {
        let safe = (1...6).map { window(String($0)) }
        let eight = window("eight", remaining: 8)
        let two = window("two", remaining: 2)
        let zero = window("zero", remaining: 0)
        let later = window("later", remaining: 2, eta: 2100)
        let earlier = window("earlier", remaining: 2, eta: 2200, age: 200)
        let tied = window("tied", remaining: 2, eta: 2000)
        func winner(_ hidden: [PlanWindowSummary]) -> PlanWindowSummary? {
            PilaPlanWindows(summary(safe + hidden), isSingleSource: false)
                .presentationRisk(isOverflowExpanded: false)?.window
        }
        #expect(winner([eight, two]) == two)
        #expect(winner([eight, two, zero]) == zero)
        #expect(winner([two, later]) == later)
        #expect(winner([two, later, earlier, tied]) == earlier)
        #expect(winner([tied, earlier]) == tied)
        #expect(winner([window("urgent", remaining: 8, eta: 60), two]) == two)
        #expect(winner([zero, window("also-empty", remaining: 0)]) == zero)
    }

    @Test func hiddenDepletionRanksRemainingBeforeETARegardlessOfAlertLevel() {
        let safe = (1...6).map { window(String($0)) }
        let lower = window("lower", remaining: 15, eta: 3600)
        let earlier = window("earlier", remaining: 40, eta: 2100)
        let urgent = window("urgent", remaining: 40, eta: 600)
        #expect(!lower.pilaCritical && !earlier.pilaCritical && urgent.pilaCritical)
        for other in [earlier, urgent] {
            for hidden in [[lower, other], [other, lower]] {
                let pools = PilaPlanWindows(summary(safe + hidden), isSingleSource: false)
                let collapsed = pools.presentationRisk(isOverflowExpanded: false)
                #expect(collapsed?.window == lower && collapsed?.kind == .hiddenUrgent)
                #expect(collapsed?.localizationKey == "pilaHiddenPoolUrgentRiskNote")
                let expanded = pools.presentationRisk(isOverflowExpanded: true)
                #expect(expanded?.window == other && expanded?.kind == .lowerEarlier)
            }
        }
    }

    @Test func hiddenCriticalPrecedesVisibleRiskOnlyWhileCollapsed() {
        let visible = window("visible", eta: 2100)
        let shown = [window("primary", eta: 3600), window("2"), visible, window("4"), window("5"), window("6")]
        for remaining in [0, 2, 8] {
            let low = window("low", remaining: remaining)
            let pools = PilaPlanWindows(summary(shown + [low]), isSingleSource: false)
            let collapsed = pools.presentationRisk(isOverflowExpanded: false)
            #expect(collapsed?.window == low && collapsed?.kind == .hiddenLow)
            #expect(collapsed?.localizationKey == "pilaHiddenPoolLowRiskNote")
            let expanded = pools.presentationRisk(isOverflowExpanded: true)
            #expect(expanded?.window == (remaining == 0 ? low : visible))
            #expect(expanded?.kind == .lowerEarlier && expanded?.localizationKey == "pilaOtherPoolRiskNote")
        }
        let visibleOnly = PilaPlanWindows(summary(shown + [window("safe")]), isSingleSource: false)
        #expect(visibleOnly.presentationRisk(isOverflowExpanded: false)?.kind == .lowerEarlier)
    }

    @Test func riskCopyAndLayoutFollowDisclosure() {
        let shown = [window("primary", eta: 3600)] + (2...6).map { window(String($0)) }
        let earlier = window("earlier", eta: 2100)
        let hiddenETA = PilaPlanWindows(summary(shown + [earlier]), isSingleSource: false)
        let collapsed = hiddenETA.presentationRisk(isOverflowExpanded: false)
        #expect(collapsed?.kind == .hiddenEarlier && collapsed?.localizationKey == "pilaHiddenPoolEarlierRiskNote")
        #expect(hiddenETA.presentationRisk(isOverflowExpanded: true)?.kind == .lowerEarlier)

        let urgent = summary([window("primary", eta: 300)] + shown.dropFirst() + [window("urgent", eta: 600)])
        let urgentPools = PilaPlanWindows(urgent, isSingleSource: false)
        #expect(urgentPools.presentationRisk(isOverflowExpanded: false)?.kind == .hiddenUrgent)
        #expect(urgentPools.presentationRisk(isOverflowExpanded: true) == nil)
        for single in [false, true] {
            for expanded in [false, true] {
                for extra in [earlier, window("safe"), window("low", remaining: 2), window("empty", remaining: 0)] {
                    let source = summary(shown + [extra])
                    let risk = PilaPlanWindows(source, isSingleSource: single).presentationRisk(isOverflowExpanded: expanded)
                    let layout = PlanSummaryBuilder.detailLayoutBucket(for: source, snapshot: nil, visualMode: .pila,
                        isOverflowExpanded: expanded, isSingleSource: single)
                    #expect((layout.extrasMask & (1 << 12) != 0) == (risk != nil))
                    if expanded { #expect(risk == nil || risk?.kind == .lowerEarlier) }
                }
            }
        }
    }

    @Test func claudeWeeklyRiskUsesTheSamePartitionAsTheDials() {
        let reset = now.addingTimeInterval(7200)
        let quota = PlanQuotaSnapshot(
            fiveHour: PlanQuotaWindowInput(label: "5h", utilization: 25, resetsAt: reset),
            sevenDay: PlanQuotaWindowInput(label: "7d", utilization: 100, resetsAt: reset),
            sevenDaySonnet: PlanQuotaWindowInput(label: "Sonnet", utilization: 15, resetsAt: reset))
        let source = PlanSummaryBuilder.buildSourceSummary(source: .claudeCode,
            phase: .ready(snapshot: quota, source: .live, updatedAt: now, notice: .none),
            burnProjector: QuotaBurnProjector(), now: now)
        let paired = PilaPlanWindows(source, isSingleSource: false)
        #expect(paired.primary.map(\.poolKind) == [.claudeAccount5h, .claudeSonnet7d])
        #expect(paired.presentationRisk(isOverflowExpanded: false)?.window.poolKind == .claudeAccount7d)
        let single = PilaPlanWindows(source, isSingleSource: true)
        #expect(single.primary == source.activeWindows && single.secondary.isEmpty)
        for solo in [false, true] {
            let layout = PlanSummaryBuilder.detailLayoutBucket(for: source, snapshot: quota, visualMode: .pila,
                                                                isSingleSource: solo)
            #expect((layout.extrasMask & (1 << 12) != 0) == !solo)
        }
    }

    @Test func paceMarkersShareReadoutTime() throws {
        let pool = window("pace")
        let start = try #require(pool.pilaPace(at: now))
        let next = try #require(pool.pilaPace(at: now.addingTimeInterval(1800)))
        #expect(start.pilaRingPoint != next.pilaRingPoint)
        #expect(abs(start.pilaTickX(width: 186) - next.pilaTickX(width: 186) - 18.2) < 1e-9)
        #expect(next.paceDeltaPercent == start.paceDeltaPercent - 10)
        #expect(next.pilaRingPoint == PilaDotRingDialLayout.markerPoint(next.expectedRemainingFraction))
        #expect(pool.pilaPace(at: now.addingTimeInterval(7200)) == nil)
    }
}
