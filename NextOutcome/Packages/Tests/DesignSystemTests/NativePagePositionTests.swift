import XCTest
@testable import DesignSystem
#if canImport(UIKit)
import UIKit
#endif

final class NativePagePositionTests: XCTestCase {
    func testReturningToHomeUpdatesOnlyTheSettledCategoryAndItsNeighbours() {
        XCTAssertEqual(NativePagePosition.hostIndices(count: 12, selected: 0, viewport: nil, previouslyActive: 0), [0, 1])
        XCTAssertEqual(NativePagePosition.hostIndices(count: 120, selected: 8, viewport: nil, previouslyActive: 8), [7, 8, 9])
        XCTAssertEqual(NativePagePosition.hostIndices(count: 0, selected: nil, viewport: nil, previouslyActive: 1), [])
    }

    func testFarJumpCoversViewportAndTargetWhileDeactivatingPreviousPage() {
        XCTAssertEqual(NativePagePosition.hostIndices(count: 12, selected: 11, viewport: 5, previouslyActive: 1),
                       [1, 4, 5, 6, 10, 11])
        XCTAssertEqual(NativePagePosition.hostIndices(count: 12, selected: 11, viewport: 10, previouslyActive: nil),
                       [9, 10, 11])
    }

    func testRawProgressPreservesOverscrollAndAbsolutePageCoordinate() {
        XCTAssertEqual(NativePagePosition.progress(offset: -78, width: 390), -0.2)
        XCTAssertEqual(NativePagePosition.progress(offset: 975, width: 390), 2.5)
        XCTAssertEqual(NativePagePosition.progress(offset: 390, width: .infinity), 0)
        XCTAssertNil(NativePagePosition.progress(offset: 390, width: 0))
        XCTAssertNil(NativePagePosition.progress(offset: 390, width: -.infinity))
        XCTAssertNil(NativePagePosition.progress(offset: 390, width: .nan))
        XCTAssertTrue(NativePagePosition.progress(offset: .nan, width: 390)!.isNaN)
        XCTAssertEqual(NativePagePosition.progress(offset: .infinity, width: 390), .infinity)
    }

    func testPageSelectionRoundsHalvesAwayFromZeroAndRejectsInvalidIntegers() {
        XCTAssertEqual(NativePagePosition.pageIndex(progress: 0.5), 1)
        XCTAssertEqual(NativePagePosition.pageIndex(progress: -0.5), -1)
        XCTAssertEqual(NativePagePosition.pageIndex(progress: 1.49), 1)
        XCTAssertEqual(NativePagePosition.pageIndex(progress: 1.5), 2)
        XCTAssertNil(NativePagePosition.pageIndex(progress: .infinity))
        XCTAssertNil(NativePagePosition.pageIndex(progress: .nan))
        XCTAssertNil(NativePagePosition.pageIndex(progress: Double(Int.max)))
    }

    func testContinuousPageProgressClampsOnlyOverscroll() {
        XCTAssertEqual(NativePagePosition.logicalPosition(offset: 195, width: 390, count: 3, rightToLeft: false), 0.5)
        XCTAssertEqual(NativePagePosition.logicalPosition(offset: -80, width: 390, count: 3, rightToLeft: false), 0)
        XCTAssertEqual(NativePagePosition.logicalPosition(offset: 1000, width: 390, count: 3, rightToLeft: false), 2)
    }

    func testRailGetsIntermediateReversedAndCancelledPageSamples() {
        let offsets: [Double] = [0, 0.25, 0.75, 0.5, 0, -0.1, 2.5]
        let spans = offsets.compactMap { NativePagePosition.span($0, count: 3) }
        XCTAssertEqual(spans.map { $0.lower }, [0, 0, 0, 0, 0, 0, 2])
        XCTAssertEqual(spans.map { $0.upper }, [1, 1, 1, 1, 1, 1, 2])
        XCTAssertEqual(spans.map { $0.fraction }, [0, 0.25, 0.75, 0.5, 0, 0, 0])
        XCTAssertNil(NativePagePosition.span(.nan, count: 2))
        XCTAssertNil(NativePagePosition.span(0, count: 0))
    }

    func testRightToLeftRoundTripAndFraction() {
        for index in 0..<4 {
            let physical = NativePagePosition.physicalIndex(index, count: 4, rightToLeft: true)
            XCTAssertEqual(NativePagePosition.logicalPosition(offset: physical * 430, width: 430, count: 4, rightToLeft: true), Double(index))
        }
        XCTAssertEqual(NativePagePosition.logicalPosition(offset: 645, width: 430, count: 4, rightToLeft: true), 1.5)
    }

    func testEmptyAndUnmeasuredViewportsStayFinite() {
        XCTAssertEqual(NativePagePosition.logicalPosition(offset: 10, width: 0, count: 0, rightToLeft: true), 0)
        XCTAssertEqual(NativePagePosition.logicalPosition(offset: .nan, width: 390, count: 2, rightToLeft: false), 0)
        XCTAssertEqual(NativePagePosition.physicalIndex(9, count: 2, rightToLeft: false), 1)
        XCTAssertEqual(NativePagePosition.physicalIndex(-9, count: 2, rightToLeft: true), 1)
    }

    func testResizingRetainsTheFractionalDragPosition() {
        let fraction = NativePagePosition.logicalPosition(offset: 585, width: 390, count: 4, rightToLeft: false)
        XCTAssertEqual(NativePagePosition.logicalPosition(offset: fraction * 844, width: 844, count: 4, rightToLeft: false), fraction)
    }

    func testRemovingIncomingPagePreservesInstalledContentThroughReverseCancellation() throws {
        var catalog = NativePageCatalog<String, String?>()
        let original = ["A", "B", "C"]
        catalog.update(ids: original) { original.contains($0) ? "original-\($0)" : nil }
        XCTAssertTrue(catalog.reconcile())
        let installedRevision = catalog.contentRevision
        let dragOffset = 156.0
        let initialPosition = NativePagePosition.logicalPosition(offset: dragOffset, width: 390, count: catalog.ids.count, rightToLeft: false)
        XCTAssertEqual(initialPosition, 0.4, accuracy: 0.0001)

        // A is committed while the finger reveals 40% of B. The refreshed directory removes B.
        let replacement = ["A", "C"]
        catalog.update(ids: replacement) { replacement.contains($0) ? "replacement-\($0)" : nil }
        XCTAssertEqual(catalog.ids, original)
        XCTAssertGreaterThan(catalog.contentRevision, installedRevision)

        for offset in [dragOffset, 78.0, 0.0] {
            let position = NativePagePosition.logicalPosition(offset: offset, width: 390, count: catalog.ids.count, rightToLeft: false)
            let span = try XCTUnwrap(NativePagePosition.span(position, count: catalog.ids.count))
            XCTAssertEqual(catalog.ids[span.lower], "A")
            XCTAssertEqual(catalog.ids[span.upper], "B")
            XCTAssertEqual(span.fraction, offset / 390, accuracy: 0.0001)
            let hosted = NativePagePosition.hostIndices(count: catalog.ids.count, selected: 0,
                                                        viewport: NativePagePosition.pageIndex(progress: position), previouslyActive: nil)
            XCTAssertEqual(hosted.map { catalog.ids[$0] }, ["A", "B"])
            let content = try XCTUnwrap(catalog.content)
            XCTAssertEqual(content("B"), "original-B")
        }

        XCTAssertEqual(catalog.settledSelection(preferred: "A", current: "A"), "A")
        XCTAssertTrue(catalog.reconcile())
        XCTAssertEqual(catalog.ids, replacement)
        let content = try XCTUnwrap(catalog.content)
        XCTAssertNil(content("B"))
        XCTAssertEqual(content("C"), "replacement-C")
        let hosted = NativePagePosition.hostIndices(count: catalog.ids.count, selected: 0, viewport: nil, previouslyActive: nil)
        XCTAssertEqual(hosted.map { catalog.ids[$0] }, ["A", "C"])
    }

    func testRemovedSettledDestinationRetainsAStillValidCurrentSelection() {
        var catalog = NativePageCatalog<String, String>()
        catalog.update(ids: ["X", "A", "B", "C"]) { $0 }
        catalog.reconcile()
        catalog.update(ids: ["X", "A", "C"]) { $0 }
        XCTAssertEqual(catalog.settledSelection(preferred: "B", current: "A"), "A")
        XCTAssertEqual(catalog.settledSelection(preferred: "C", current: "A"), "C")
        XCTAssertEqual(catalog.settledSelection(preferred: "B", current: "missing"), "X")
    }

    func testUnchangedDirectoryRefreshesContentAndCanCancelAPendingRemoval() throws {
        var catalog = NativePageCatalog<String, String?>()
        let original = ["A", "B", "C"]
        catalog.update(ids: original) { original.contains($0) ? "original-\($0)" : nil }
        catalog.reconcile()
        let installedRevision = catalog.contentRevision
        catalog.update(ids: ["A", "C"]) { $0 == "B" ? nil : "pending-\($0)" }
        catalog.update(ids: original) { original.contains($0) ? "latest-\($0)" : nil }
        XCTAssertFalse(catalog.reconcile())
        XCTAssertEqual(catalog.ids, original)
        XCTAssertGreaterThan(catalog.contentRevision, installedRevision)
        let content = try XCTUnwrap(catalog.content)
        XCTAssertEqual(content("B"), "latest-B")
    }

    #if canImport(UIKit)
    @MainActor
    func testRailWidthsTrackPartialSwipeAndReturnWithSelectionUncommitted() throws {
        let strip = CategoryStrip()
        let progress = HomeRailProgress()
        strip.frame = CGRect(x: 0, y: 0, width: 320, height: 44)
        strip.configure(tabs: [.all, .politics, .sports], selected: "all", size: 15,
                        locale: Locale(identifier: "en"), rightToLeft: false, progress: progress)
        strip.layoutIfNeeded()
        let scroll = try XCTUnwrap(strip.subviews.compactMap { $0 as? UIScrollView }.first)
        let all = try XCTUnwrap(scroll.subviews.first { $0.accessibilityIdentifier == "home.category.all" })
        let politics = try XCTUnwrap(scroll.subviews.first { $0.accessibilityIdentifier == "home.category.politics" })
        let initial = (all.bounds.width, politics.bounds.width)
        progress.update(lower: "all", upper: "politics", fraction: 0.5, moving: true)
        XCTAssertEqual(all.bounds.width, initial.0, accuracy: 0.01)
        XCTAssertEqual(politics.bounds.width, initial.1 + 12.5, accuracy: 0.01)
        XCTAssertTrue(all.accessibilityTraits.contains(.selected))
        progress.update(lower: "all", upper: "politics", fraction: 0, moving: false)
        XCTAssertEqual(all.bounds.width, initial.0, accuracy: 0.01)
        XCTAssertEqual(politics.bounds.width, initial.1, accuracy: 0.01)
    }

    @MainActor
    func testHomeRailUsesTextOnlySelectionAndTwentyPointInsetsAndGaps() throws {
        let strip = CategoryStrip()
        strip.frame = CGRect(x: 0, y: 0, width: 402, height: 44)
        strip.configure(tabs: [.home, .sports, .politics], selected: "all", size: 15,
                        locale: Locale(identifier: "en"), rightToLeft: false, progress: nil)
        strip.layoutIfNeeded()
        let scroll = try XCTUnwrap(strip.subviews.compactMap { $0 as? UIScrollView }.first)
        let home = try XCTUnwrap(scroll.subviews.first { $0.accessibilityIdentifier == "home.category.all" })
        let sports = try XCTUnwrap(scroll.subviews.first { $0.accessibilityIdentifier == "home.category.sports" })
        let label = try XCTUnwrap(home.subviews.compactMap { $0 as? UILabel }.first)
        let icon = try XCTUnwrap(home.subviews.compactMap { $0 as? UIImageView }.first)
        XCTAssertNil(icon.image)
        XCTAssertEqual(icon.frame.width, 0)
        XCTAssertEqual(home.frame.minX, 20)
        XCTAssertEqual(home.frame.width, label.frame.width)
        XCTAssertEqual(label.frame.minX, 0)
        XCTAssertEqual(sports.frame.minX - home.frame.maxX, 20)
        XCTAssertEqual(scroll.accessibilityValue, "text all selected")
        XCTAssertTrue(home.accessibilityTraits.contains(.selected))
    }

    @MainActor
    func testManualRailPositionSurvivesRefreshAndCondensedHeaderMovement() throws {
        let strip = CategoryStrip()
        let progress = HomeRailProgress()
        let tabs = HubTab.fallbackNav
        strip.frame = CGRect(x: 0, y: 44, width: 320, height: 44)
        strip.configure(tabs: tabs, selected: "all", size: 15,
                        locale: Locale(identifier: "en"), rightToLeft: false, progress: progress)
        strip.layoutIfNeeded()
        let scroll = try XCTUnwrap(strip.subviews.compactMap { $0 as? UIScrollView }.first)
        progress.update(lower: "all", upper: "breaking", fraction: 0, moving: false)
        scroll.setContentOffset(CGPoint(x: 120, y: 0), animated: false)
        strip.frame.origin.y = 0
        strip.configure(tabs: tabs, selected: "all", size: 15,
                        locale: Locale(identifier: "en"), rightToLeft: false, progress: progress)
        strip.layoutIfNeeded()
        progress.update(lower: "all", upper: "breaking", fraction: 0, moving: false)
        XCTAssertEqual(scroll.contentOffset.x, 120, accuracy: 0.01)
        XCTAssertEqual(scroll.frame, strip.bounds)
        XCTAssertEqual(scroll.accessibilityValue, "text all selected")
        let home = try XCTUnwrap(scroll.subviews.first { $0.accessibilityIdentifier == "home.category.all" })
        XCTAssertTrue(home.accessibilityTraits.contains(.selected))
    }

    @MainActor
    func testRightToLeftHomeRailKeepsTextOnlySelectionAtTheTrailingInset() throws {
        let strip = CategoryStrip()
        strip.frame = CGRect(x: 0, y: 0, width: 320, height: 44)
        strip.configure(tabs: [.home, .sports, .politics], selected: "all", size: 15,
                        locale: Locale(identifier: "en"), rightToLeft: true, progress: nil)
        strip.layoutIfNeeded()
        let scroll = try XCTUnwrap(strip.subviews.compactMap { $0 as? UIScrollView }.first)
        let home = try XCTUnwrap(scroll.subviews.first { $0.accessibilityIdentifier == "home.category.all" })
        let sports = try XCTUnwrap(scroll.subviews.first { $0.accessibilityIdentifier == "home.category.sports" })
        let label = try XCTUnwrap(home.subviews.compactMap { $0 as? UILabel }.first)
        XCTAssertEqual(scroll.contentSize.width - home.frame.maxX, 20, accuracy: 0.01)
        XCTAssertEqual(home.frame.minX - sports.frame.maxX, 20, accuracy: 0.01)
        XCTAssertEqual(home.frame.width, label.frame.width)
        XCTAssertEqual(label.frame.minX, 0)
    }

    @MainActor
    func testSharedPageProgressUpdatesBothRailsBeforeSelectionCommits() throws {
        let progress = HomeRailProgress()
        let first = try makeProgressRail(progress)
        let second = try makeProgressRail(progress)
        let home = try XCTUnwrap(first.scroll.subviews.first { $0.accessibilityIdentifier == "home.category.all" })
        let breaking = try XCTUnwrap(first.scroll.subviews.first { $0.accessibilityIdentifier == "home.category.breaking" })
        for fraction in [CGFloat(0.1), 0.45, 0.8, 0.35, 0] {
            progress.update(lower: "all", upper: "breaking", fraction: fraction, moving: true)
            XCTAssertEqual(first.indicator.frame, second.indicator.frame)
            XCTAssertEqual(first.indicator.frame.minX,
                           home.frame.minX + (breaking.frame.minX - home.frame.minX) * fraction, accuracy: 0.01)
            XCTAssertTrue(home.accessibilityTraits.contains(.selected))
        }
    }

    @MainActor
    func testReversedAndCancelledPageDragRestoresTheManualRailOffset() throws {
        let progress = HomeRailProgress()
        let rail = try makeProgressRail(progress)
        progress.update(lower: "all", upper: "breaking", fraction: 0, moving: false)
        rail.scroll.setContentOffset(CGPoint(x: 120, y: 0), animated: false)
        let origin = rail.indicator.frame
        for fraction in [CGFloat(0.25), 0.75, 0.4, 0] {
            progress.update(lower: "all", upper: "breaking", fraction: fraction, moving: true)
            let centered = min(rail.scroll.contentSize.width - rail.scroll.bounds.width,
                               max(0, rail.indicator.frame.midX - rail.scroll.bounds.width / 2))
            XCTAssertEqual(rail.scroll.contentOffset.x, centered + 120 * (1 - fraction), accuracy: 0.01)
        }
        progress.update(lower: "all", upper: "breaking", fraction: 0, moving: false)
        XCTAssertEqual(rail.indicator.frame, origin)
        XCTAssertEqual(rail.scroll.contentOffset.x, 120, accuracy: 0.01)
    }

    @MainActor
    func testCompletedPageDragCentersTheDestinationAfterReversingDirection() throws {
        let progress = HomeRailProgress()
        let rail = try makeProgressRail(progress, selected: "politics")
        progress.update(lower: "politics", upper: "sports", fraction: 0, moving: false)
        rail.scroll.setContentOffset(CGPoint(x: 120, y: 0), animated: false)
        for fraction in [CGFloat(0.2), 0.75, 0.35, 1] {
            progress.update(lower: "politics", upper: "sports", fraction: fraction, moving: true)
        }
        progress.update(lower: "sports", upper: "crypto", fraction: 0, moving: false)
        let sports = try XCTUnwrap(rail.scroll.subviews.first { $0.accessibilityIdentifier == "home.category.sports" })
        let expected = min(rail.scroll.contentSize.width - rail.scroll.bounds.width,
                           max(0, sports.frame.midX - rail.scroll.bounds.width / 2))
        XCTAssertEqual(rail.indicator.frame.minX, sports.frame.minX, accuracy: 0.01)
        XCTAssertEqual(rail.indicator.frame.width, sports.frame.width, accuracy: 0.01)
        XCTAssertEqual(rail.scroll.contentOffset.x, expected, accuracy: 0.01)
        rail.strip.configure(tabs: HubTab.fallbackNav, selected: "sports", size: 15,
                             locale: Locale(identifier: "en"), rightToLeft: false, progress: progress)
        rail.strip.layoutIfNeeded()
        XCTAssertEqual(rail.scroll.contentOffset.x, expected, accuracy: 0.01)
        XCTAssertTrue(sports.accessibilityTraits.contains(.selected))
    }

    @MainActor
    func testChangingProgressSourceReplaysTheLatestSampleAndDisconnectsTheOldSource() throws {
        let old = HomeRailProgress()
        let current = HomeRailProgress()
        let rail = try makeProgressRail(old)
        rail.scroll.setContentOffset(CGPoint(x: 120, y: 0), animated: false)
        old.update(lower: "all", upper: "breaking", fraction: 0.2, moving: true)
        current.update(lower: "all", upper: "breaking", fraction: 0.75, moving: true)
        rail.strip.configure(tabs: HubTab.fallbackNav, selected: "all", size: 15,
                             locale: Locale(identifier: "en"), rightToLeft: false, progress: current)
        rail.strip.layoutIfNeeded()
        let latest = rail.indicator.frame
        let expected = min(rail.scroll.contentSize.width - rail.scroll.bounds.width,
                           max(0, latest.midX - rail.scroll.bounds.width / 2))
        XCTAssertEqual(rail.scroll.contentOffset.x, expected, accuracy: 0.01)
        old.update(lower: "all", upper: "breaking", fraction: 0.1, moving: true)
        XCTAssertEqual(rail.indicator.frame, latest)
        current.update(lower: "all", upper: "breaking", fraction: 0.5, moving: true)
        XCTAssertLessThan(rail.indicator.frame.minX, latest.minX)
    }

    @MainActor
    func testCategoryRailOwnsHorizontalDragsAndCancelsButtonTouches() throws {
        let progress = HomeRailProgress()
        let rail = try makeProgressRail(progress)
        let button = try XCTUnwrap(rail.scroll.subviews.compactMap { $0 as? UIControl }.first)
        XCTAssertTrue(rail.scroll is NativePageGesturePriority)
        XCTAssertTrue(rail.scroll.canCancelContentTouches)
        XCTAssertFalse(rail.scroll.delaysContentTouches)
        XCTAssertTrue(rail.scroll.isDirectionalLockEnabled)
        XCTAssertTrue(rail.scroll.touchesShouldCancel(in: button))
    }

    @MainActor
    func testPageProgressKeepsOnlyWeakRailSubscriptions() {
        let progress = HomeRailProgress()
        weak var released: CategoryStrip?
        autoreleasepool {
            let strip = CategoryStrip()
            strip.configure(tabs: HubTab.fallbackNav, selected: "all", size: 15,
                            locale: Locale(identifier: "en"), rightToLeft: false, progress: progress)
            released = strip
        }
        XCTAssertNil(released)
    }

    @MainActor
    private func makeProgressRail(_ progress: HomeRailProgress, selected: String = "all") throws
        -> (strip: CategoryStrip, scroll: UIScrollView, indicator: UIView) {
        let strip = CategoryStrip()
        strip.frame = CGRect(x: 0, y: 0, width: 320, height: 44)
        strip.configure(tabs: HubTab.fallbackNav, selected: selected, size: 15,
                        locale: Locale(identifier: "en"), rightToLeft: false, progress: progress)
        strip.layoutIfNeeded()
        let scroll = try XCTUnwrap(strip.subviews.compactMap { $0 as? UIScrollView }.first)
        let indicator = try XCTUnwrap(scroll.subviews.first { $0.accessibilityIdentifier == "home.categoryIndicator" })
        return (strip, scroll, indicator)
    }
    #endif
}
