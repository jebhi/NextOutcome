import Foundation
import Observation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(BackgroundTasks) && os(iOS)
import BackgroundTasks
#endif
#if canImport(ImageIO)
import ImageIO
#endif
import SharedDomain
import DesignSystem
import MarketsDomain
import OrderbookDomain
import OrderbookPresentation
import LiveStatsDomain
import TradingDomain
import TradingPresentation
import LiveActivityDomain
import LiveActivityData

/// Coordinates Dynamic Island and Lock Screen Live Activities across Sports/Esports,
/// recurring Crypto Up/Down windows, and Binary/Multi-Outcome prediction events.
@MainActor
@Observable
public final class LiveActivityCoordinator {
    public static let autoTrackTradesKey = "liveActivity.autoTrackTrades"
    public static let backgroundRefreshTaskID = "com.SokPich.NextOutcome.liveActivityRefresh"

    /// Non-nil when ActivityKit refuses or disables a user-initiated tracking request.
    public var alertMessage: String?

    private let controller: MarketActivityController
    private let fetchEvent: FetchEventUseCase
    private let fetchLiveWindow: FetchLiveWindowUseCase
    private let fetchGameResults: FetchGameResultsUseCase
    private let sportsStreamer: any SportsStateStreaming
    private let probabilityStream: any ProbabilityStreaming
    private let sportsTeamDirectory: SportsTeamDirectoryProvider
    private let btcLiveFactory: BTCLiveViewModelFactory

    @ObservationIgnored private var driverTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var refreshHandlers: [String: () -> Void] = [:]
    @ObservationIgnored private var wakeHandlers: [String: () -> Void] = [:]
    @ObservationIgnored private weak var paperAccount: PaperAccountModel?
    @ObservationIgnored private var latestSnapshot: PaperAccountSnapshot?
    @ObservationIgnored private var hasSeededFills = false
    @ObservationIgnored private var seenFillIDs: Set<UUID> = []
    @ObservationIgnored private var hasRestored = false
    @ObservationIgnored private var switchGeneration = 0
    @ObservationIgnored private var hasRegisteredBackgroundTask = false
    #if canImport(UIKit) && os(iOS)
    @ObservationIgnored private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    #endif

    public init(
        controller: MarketActivityController? = nil,
        fetchEvent: FetchEventUseCase,
        fetchLiveWindow: FetchLiveWindowUseCase,
        fetchGameResults: FetchGameResultsUseCase,
        sportsStreamer: any SportsStateStreaming,
        probabilityStream: any ProbabilityStreaming,
        sportsTeamDirectory: SportsTeamDirectoryProvider,
        btcLiveFactory: BTCLiveViewModelFactory
    ) {
        self.controller = controller ?? MarketActivityController()
        self.fetchEvent = fetchEvent
        self.fetchLiveWindow = fetchLiveWindow
        self.fetchGameResults = fetchGameResults
        self.sportsStreamer = sportsStreamer
        self.probabilityStream = probabilityStream
        self.sportsTeamDirectory = sportsTeamDirectory
        self.btcLiveFactory = btcLiveFactory
    }

    // MARK: - Tracking Identity & Queries

    public static func trackingID(for upDownTarget: CryptoUpDownNavigationTarget) -> String {
        if let series = upDownTarget.series {
            return "updown:\(series.slugPrefix):\(series.windowSeconds)"
        }
        let key = upDownTarget.market.eventSlug ?? upDownTarget.eventID
        return "updown:\(key)"
    }

    public static func trackingID(for event: Event) -> String {
        if let upDown = CryptoUpDownNavigationTarget(event: event) {
            return trackingID(for: upDown)
        }
        return "event:\(event.slug)"
    }

    public func isTracking(upDownTarget: CryptoUpDownNavigationTarget) -> Bool {
        controller.isTracking(Self.trackingID(for: upDownTarget))
    }

    public func isTracking(event: Event, isEsportsOverride: Bool = false) -> Bool {
        _ = isEsportsOverride
        return controller.isTracking(Self.trackingID(for: event))
    }

    public func isTracking(market: Market, parentEvent: Event?, eventIDHint: String? = nil) -> Bool {
        if let parentEvent {
            return isTracking(event: parentEvent)
        }
        if let slug = market.eventSlug, !slug.isEmpty {
            if let series = ClockGriddedSeries(windowSlug: market.slug, windowSeconds: Int(market.cryptoMarketConfig?.duration ?? 300)),
               controller.isTracking("updown:\(series.slugPrefix):\(series.windowSeconds)") {
                return true
            }
            if controller.isTracking("event:\(slug)") || controller.isTracking("updown:\(slug)") {
                return true
            }
        }
        let fallbackKey = market.slug.isEmpty ? (eventIDHint ?? market.id) : market.slug
        return controller.isTracking("market:\(fallbackKey)")
    }

    // MARK: - Manual Toggle Entry Points

    public func toggle(upDownTarget: CryptoUpDownNavigationTarget) {
        let id = Self.trackingID(for: upDownTarget)
        if controller.isTracking(id) {
            stopTracking(trackingID: id)
        } else {
            Task {
                await startUpDown(target: upDownTarget, userInitiated: true)
            }
        }
    }

    public func toggle(event: Event, focusMarket: Market? = nil, isEsportsOverride: Bool = false) {
        if let upDown = CryptoUpDownNavigationTarget(event: event) {
            toggle(upDownTarget: upDown)
            return
        }
        let id = Self.trackingID(for: event)
        if controller.isTracking(id) {
            stopTracking(trackingID: id)
        } else {
            Task {
                await startEventOrSports(
                    event: event,
                    focusMarket: focusMarket,
                    isEsportsOverride: isEsportsOverride,
                    userInitiated: true
                )
            }
        }
    }

    public func toggle(market: Market, parentEvent: Event?, eventIDHint: String? = nil) {
        if let parentEvent {
            toggle(event: parentEvent, focusMarket: market)
            return
        }
        if isTracking(market: market, parentEvent: nil, eventIDHint: eventIDHint) {
            if let slug = market.eventSlug, !slug.isEmpty {
                if let series = ClockGriddedSeries(windowSlug: market.slug, windowSeconds: Int(market.cryptoMarketConfig?.duration ?? 300)),
                   controller.isTracking("updown:\(series.slugPrefix):\(series.windowSeconds)") {
                    stopTracking(trackingID: "updown:\(series.slugPrefix):\(series.windowSeconds)")
                    return
                }
                if controller.isTracking("event:\(slug)") {
                    stopTracking(trackingID: "event:\(slug)")
                    return
                }
                if controller.isTracking("updown:\(slug)") {
                    stopTracking(trackingID: "updown:\(slug)")
                    return
                }
            }
            let fallbackKey = market.slug.isEmpty ? (eventIDHint ?? market.id) : market.slug
            stopTracking(trackingID: "market:\(fallbackKey)")
            return
        }
        Task {
            if let slug = market.eventSlug, !slug.isEmpty,
               let fetched = try? await fetchEvent.execute(slug: slug) {
                await startEventOrSports(event: fetched, focusMarket: market, isEsportsOverride: false, userInitiated: true)
                return
            }
            let fallbackSlug = market.eventSlug?.nonEmpty ?? market.slug.nonEmpty ?? market.id
            let synthetic = Event(
                id: eventIDHint ?? market.id,
                title: market.question,
                slug: fallbackSlug,
                markets: [market],
                volume: market.volume,
                imageURL: market.imageURL,
                endDate: market.endDate
            )
            let customID = market.eventSlug?.nonEmpty != nil ? "event:\(fallbackSlug)" : "market:\(fallbackSlug)"
            await startStandardEvent(
                trackingID: customID,
                event: synthetic,
                focusMarket: market,
                trackedSince: Date(),
                userInitiated: true,
                canRefetchEvent: market.eventSlug?.nonEmpty != nil
            )
        }
    }

    public func stopTracking(trackingID: String) {
        switchGeneration += 1
        driverTasks.removeValue(forKey: trackingID)?.cancel()
        refreshHandlers.removeValue(forKey: trackingID)
        wakeHandlers.removeValue(forKey: trackingID)
        Task { await controller.end(trackingID: trackingID) }
    }

    /// Ends any other tracked Live Activities before starting `targetID` so tracking a new
    /// market immediately switches the Dynamic Island to it instead of staying on the old one.
    private func prepareSingleActivitySlot(for targetID: String) async -> Int {
        switchGeneration += 1
        let generation = switchGeneration
        for id in Array(driverTasks.keys) where id != targetID {
            driverTasks.removeValue(forKey: id)?.cancel()
            refreshHandlers.removeValue(forKey: id)
            wakeHandlers.removeValue(forKey: id)
        }
        await controller.endAll(except: targetID)
        return generation
    }

    // MARK: - Lock Screen / Background Execution Support

    private static weak var sharedBackgroundHandler: LiveActivityCoordinator?
    private static var hasRegisteredLaunchHandler = false

    /// Must be invoked before application finishes launching (e.g. from `NextOutcomeApp.init()`).
    public static func registerBackgroundRefreshAtLaunch() {
        #if canImport(BackgroundTasks) && os(iOS)
        guard !hasRegisteredLaunchHandler else { return }
        hasRegisteredLaunchHandler = true
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.backgroundRefreshTaskID, using: nil) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in
                guard let coordinator = Self.sharedBackgroundHandler else {
                    refreshTask.setTaskCompleted(success: false)
                    return
                }
                coordinator.handleBackgroundRefreshTask(refreshTask)
            }
        }
        #endif
    }

    public func registerBackgroundRefresh() {
        Self.sharedBackgroundHandler = self
        hasRegisteredBackgroundTask = true
    }

    #if canImport(BackgroundTasks) && os(iOS)
    private func handleBackgroundRefreshTask(_ refreshTask: BGAppRefreshTask) {
        var finished = false
        let completeOnce: @MainActor (Bool) -> Void = { success in
            guard !finished else { return }
            finished = true
            refreshTask.setTaskCompleted(success: success)
        }
        let worker = Task { @MainActor in
            let ok = await self.performBackgroundRefresh()
            completeOnce(ok)
        }
        refreshTask.expirationHandler = {
            worker.cancel()
            Task { @MainActor in completeOnce(false) }
        }
    }
    #endif

    public func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .active:
            endBackgroundAssertion()
            for wake in wakeHandlers.values { wake() }
            for refresh in refreshHandlers.values { refresh() }
            controller.flushAllImmediately()
        case .inactive:
            for refresh in refreshHandlers.values { refresh() }
            controller.flushAllImmediately()
        case .background:
            guard controller.hasActiveActivities else { return }
            for refresh in refreshHandlers.values { refresh() }
            controller.flushAllImmediately()
            beginBackgroundAssertion()
            scheduleBackgroundRefresh()
        @unknown default:
            break
        }
    }

    private func beginBackgroundAssertion() {
        #if canImport(UIKit) && os(iOS)
        guard backgroundTaskID == .invalid else { return }
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "LiveActivityBackgroundRefresh") { [weak self] in
            // iOS requires endBackgroundTask to be called synchronously on the main thread before returning.
            MainActor.assumeIsolated {
                self?.endBackgroundAssertion()
            }
        }
        #endif
    }

    private func endBackgroundAssertion() {
        #if canImport(UIKit) && os(iOS)
        guard backgroundTaskID != .invalid else { return }
        let id = backgroundTaskID
        backgroundTaskID = .invalid
        UIApplication.shared.endBackgroundTask(id)
        #endif
    }

    private func scheduleBackgroundRefresh() {
        #if canImport(BackgroundTasks) && os(iOS)
        guard controller.hasActiveActivities else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.backgroundRefreshTaskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: LowDataPolicy.backgroundRefreshInterval)
        try? BGTaskScheduler.shared.submit(request)
        #endif
    }

    private func performBackgroundRefresh() async -> Bool {
        guard controller.hasActiveActivities else { return true }
        scheduleBackgroundRefresh()
        for wake in wakeHandlers.values { wake() }
        // Give active drivers a brief window to fetch fresh REST/WS prices and push them to ActivityKit.
        do {
            try await Task.sleep(for: .seconds(4))
        } catch {
            return false
        }
        guard !Task.isCancelled else { return false }
        for refresh in refreshHandlers.values { refresh() }
        controller.flushAllImmediately()
        return true
    }

    // MARK: - Paper Account Integration & Restore

    public func bind(paperAccount: PaperAccountModel) {
        self.paperAccount = paperAccount
        if let snapshot = paperAccount.account {
            handleAccountSnapshot(snapshot)
        }
    }

    public func restoreIfNeeded() {
        guard !hasRestored else { return }
        hasRestored = true
        let restored = controller.restore()
        guard !restored.isEmpty else { return }
        for attributes in restored {
            guard driverTasks[attributes.trackingID] == nil else { continue }
            Task { await resumeRestored(attributes) }
        }
    }

    public func handleAccountSnapshot(_ snapshot: PaperAccountSnapshot?) {
        latestSnapshot = snapshot
        for refresh in refreshHandlers.values {
            refresh()
        }
        guard let snapshot else { return }
        if !hasSeededFills {
            hasSeededFills = true
            seenFillIDs = Set(snapshot.fills.map(\.id))
            return
        }
        let newFills = snapshot.fills.filter { seenFillIDs.insert($0.id).inserted }
        guard Self.isAutoTrackTradesEnabled else { return }
        let candidateBuys = newFills.filter {
            $0.action == .buy && !$0.settlement && $0.instrument.kind == .prediction
        }
        guard let latestBuy = candidateBuys.first,
              let slug = latestBuy.instrument.eventSlug?.nonEmpty else { return }
        Task {
            guard let event = try? await fetchEvent.execute(slug: slug) else { return }
            let id = Self.trackingID(for: event)
            guard !controller.isTracking(id) else { return }
            let focus = event.markets.first { $0.id == latestBuy.instrument.marketID }
            if let upDown = CryptoUpDownNavigationTarget(event: event) {
                await startUpDown(target: upDown, userInitiated: false)
            } else {
                await startEventOrSports(event: event, focusMarket: focus, isEsportsOverride: false, userInitiated: false)
            }
        }
    }

    private static var isAutoTrackTradesEnabled: Bool {
        if UserDefaults.standard.object(forKey: autoTrackTradesKey) == nil { return true }
        return UserDefaults.standard.bool(forKey: autoTrackTradesKey)
    }

    private static var currentActivityLanguage: ActivityLanguage {
        switch UserDefaults.standard.string(forKey: "app.language") {
        case "english":
            return .english
        case "simplifiedChinese":
            return .simplifiedChinese
        default:
            let preferred = Locale.preferredLanguages.first ?? Locale.current.identifier
            return ActivityLanguage(localeIdentifier: preferred)
        }
    }

    private func handleStartError(_ error: Error, userInitiated: Bool) {
        guard userInitiated else { return }
        let language = Self.currentActivityLanguage
        if let startError = error as? MarketActivityController.StartError {
            switch startError {
            case .disabled:
                alertMessage = language.text(
                    "Live Activities are turned off for NextOutcome. Enable them in Settings > Apps > NextOutcome > Live Activities.",
                    "灵动岛与实时活动权限已关闭，前往系统「设置 > App > NextOutcome > 实时活动」开启后即可追踪。"
                )
            case .unsupported:
                alertMessage = language.text(
                    "Live Activities are not supported on this device.",
                    "当前设备不支持实时活动。"
                )
            case .rejected(let detail):
                #if DEBUG
                alertMessage = language.text(
                    "Couldn't start Live Activity: \(detail)",
                    "无法开启实时活动：\(detail)"
                )
                #else
                _ = detail
                alertMessage = language.text(
                    "Couldn't start Live Activity. You may have reached the system limit for active Live Activities.",
                    "无法开启实时活动，可能已达到系统同时显示的实时活动数量上限。"
                )
                #endif
            }
        } else {
            alertMessage = language.text(
                "Couldn't start Live Activity right now.",
                "当前无法开启实时活动。"
            )
        }
    }

    // MARK: - Restored Activities

    private func resumeRestored(_ attributes: MarketActivityAttributes) async {
        let id = attributes.trackingID
        switch attributes.kind {
        case .upDown:
            let cadence = attributes.upDown?.cadenceSeconds ?? 300
            if let series = Self.parseUpDownSeries(fromTrackingID: id, fallbackSlug: attributes.eventSlug, cadenceSeconds: cadence),
               let liveEvent = await fetchLiveWindow.execute(series: series, now: Date()),
               let target = CryptoUpDownNavigationTarget(event: liveEvent) {
                runUpDownDriver(trackingID: id, initialTarget: target, language: attributes.language)
                return
            }
            if let event = try? await fetchEvent.execute(slug: attributes.eventSlug),
               let target = CryptoUpDownNavigationTarget(event: event) {
                runUpDownDriver(trackingID: id, initialTarget: target, language: attributes.language)
                return
            }
            controller.update(trackingID: id, state: MarketActivityState(phase: .unavailable, updatedAt: Date()))

        case .sports:
            guard let event = try? await fetchEvent.execute(slug: attributes.eventSlug),
                  let sportsAttributes = attributes.sports else {
                controller.update(trackingID: id, state: MarketActivityState(phase: .unavailable, updatedAt: Date()))
                return
            }
            let directory = (try? await sportsTeamDirectory.teams(for: event)) ?? []
            runSportsDriver(
                trackingID: id,
                initialEvent: event,
                sportsAttributes: sportsAttributes,
                directoryTeams: directory,
                language: attributes.language
            )

        case .event:
            guard let event = try? await fetchEvent.execute(slug: attributes.eventSlug) else {
                controller.update(trackingID: id, state: MarketActivityState(phase: .unavailable, updatedAt: Date()))
                return
            }
            let since = attributes.event?.trackedSince ?? Date()
            runStandardEventDriver(
                trackingID: id,
                initialEvent: event,
                focusMarketID: nil,
                isMultiOutcome: attributes.event?.isMultiOutcome ?? (event.markets.count > 1),
                trackedSince: since,
                language: attributes.language,
                canRefetchEvent: true
            )
        }
    }

    private static func parseUpDownSeries(fromTrackingID trackingID: String, fallbackSlug: String, cadenceSeconds: Int) -> ClockGriddedSeries? {
        let parts = trackingID.split(separator: ":")
        if parts.count == 3, parts[0] == "updown", let seconds = Int(parts[2]), seconds > 0 {
            return ClockGriddedSeries(slugPrefix: String(parts[1]), windowSeconds: seconds)
        }
        return ClockGriddedSeries(windowSlug: fallbackSlug, windowSeconds: cadenceSeconds)
    }

    // MARK: - 1. Crypto Up/Down Driver (with automatic 5m round rollover)

    private func startUpDown(target: CryptoUpDownNavigationTarget, userInitiated: Bool) async {
        let id = Self.trackingID(for: target)
        guard !controller.isTracking(id) else { return }
        let generation = await prepareSingleActivitySlot(for: id)
        guard generation == switchGeneration, !controller.isTracking(id) else { return }
        let language = Self.currentActivityLanguage
        let cadence = max(1, Int(target.windowInterval.rounded()))
        let slug = target.market.eventSlug?.nonEmpty ?? target.market.slug.nonEmpty ?? target.eventID
        let attributes = MarketActivityAttributes(
            kind: .upDown,
            trackingID: id,
            eventID: target.eventID,
            eventSlug: slug,
            title: target.title,
            language: language,
            upDown: UpDownAttributes(symbol: target.symbol, cadenceSeconds: cadence)
        )
        let initialUpChance = Self.initialUpChance(for: target)
        let positionInfo = upDownPosition(for: target.market, upChance: initialUpChance, settlement: nil, language: language)
        let initialState = MarketActivityState(
            phase: Date() < target.windowEnd.addingTimeInterval(-target.windowInterval) ? .upcoming : .live,
            updatedAt: Date(),
            upDown: UpDownActivityState(
                windowStart: target.windowEnd.addingTimeInterval(-target.windowInterval),
                windowEnd: target.windowEnd,
                priceToBeat: nil,
                currentPrice: nil,
                upChance: initialUpChance,
                settlement: nil,
                previousResult: nil,
                priceSamples: [],
                focus: positionInfo.focus
            ),
            position: positionInfo.position
        )
        do {
            try controller.start(attributes: attributes, state: initialState)
            runUpDownDriver(trackingID: id, initialTarget: target, language: language)
        } catch {
            handleStartError(error, userInitiated: userInitiated)
        }
    }

    private func runUpDownDriver(trackingID: String, initialTarget: CryptoUpDownNavigationTarget, language: ActivityLanguage) {
        driverTasks[trackingID]?.cancel()
        driverTasks[trackingID] = Task { [weak self] in
            guard let self else { return }
            var currentTarget = initialTarget
            var previousResult: UpDownDirection?
            var vm = self.btcLiveFactory(currentTarget.liveContext) { _, _ in }
            vm.start()
            defer {
                vm.stop()
                self.refreshHandlers.removeValue(forKey: trackingID)
                self.wakeHandlers.removeValue(forKey: trackingID)
                self.driverTasks.removeValue(forKey: trackingID)
            }

            let sendSnapshot: () -> Void = { [weak self] in
                guard let self, self.controller.isTracking(trackingID) else { return }
                let state = self.makeUpDownState(
                    vm: vm,
                    target: currentTarget,
                    previousResult: previousResult,
                    language: language
                )
                self.controller.update(trackingID: trackingID, state: state)
            }
            self.refreshHandlers[trackingID] = sendSnapshot
            self.wakeHandlers[trackingID] = {
                Task { @MainActor in
                    await vm.retry()
                    sendSnapshot()
                }
            }

            var closedAt: Date?
            var lastRollAttempt: Date = .distantPast

            while !Task.isCancelled && self.controller.isTracking(trackingID) {
                sendSnapshot()

                let isClosed = vm.hasWindowClosed || Date() >= currentTarget.windowEnd
                if isClosed {
                    let now = Date()
                    if closedAt == nil { closedAt = now }
                    let confirmed = Self.upDownSettlement(from: vm.confirmedSettlement)
                    if let series = currentTarget.series {
                        let waitedEnough = confirmed != nil || now.timeIntervalSince(closedAt ?? now) >= 5
                        if waitedEnough, now.timeIntervalSince(lastRollAttempt) >= 2.0 {
                            lastRollAttempt = now
                            let queryTime = max(Date(), currentTarget.windowEnd.addingTimeInterval(1))
                            if let nextEvent = await self.fetchLiveWindow.execute(series: series, now: queryTime),
                               !Task.isCancelled,
                               nextEvent.id != currentTarget.eventID,
                               let nextTarget = CryptoUpDownNavigationTarget(event: nextEvent) {
                                if let confirmed {
                                    previousResult = confirmed
                                }
                                vm.stop()
                                currentTarget = nextTarget
                                closedAt = nil
                                vm = self.btcLiveFactory(nextTarget.liveContext) { _, _ in }
                                vm.start()
                                sendSnapshot()
                            }
                        }
                    } else if let confirmed {
                        let finalState = self.makeUpDownState(
                            vm: vm,
                            target: currentTarget,
                            previousResult: previousResult,
                            language: language,
                            forcedSettlement: confirmed
                        )
                        await self.controller.end(trackingID: trackingID, finalState: finalState)
                        return
                    }
                } else {
                    closedAt = nil
                }

                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func makeUpDownState(
        vm: BTCLiveViewModel,
        target: CryptoUpDownNavigationTarget,
        previousResult: UpDownDirection?,
        language: ActivityLanguage,
        forcedSettlement: UpDownDirection? = nil
    ) -> MarketActivityState {
        let now = vm.estimatedServerTime ?? Date()
        let settlement = forcedSettlement ?? Self.upDownSettlement(from: vm.confirmedSettlement)
        let phase: MarketActivityState.Phase
        if settlement != nil {
            phase = .resolved
        } else if vm.hasWindowClosed {
            phase = .awaitingResult
        } else if vm.isPending {
            phase = .upcoming
        } else {
            phase = .live
        }

        let upChance = vm.upProbability.flatMap(Self.validProbability) ?? Self.initialUpChance(for: target)
        let targetPrice = vm.priceToBeat.map(Self.double)
        let currentPrice = vm.currentPrice.map(Self.double)
        let samples = Self.sampleSpotSeries(
            points: vm.displayedSpotPoints,
            windowStart: vm.windowStart,
            windowEnd: vm.windowEnd,
            now: now,
            priceToBeat: targetPrice,
            currentPrice: currentPrice
        )
        let positionInfo = upDownPosition(for: target.market, upChance: upChance, settlement: settlement, language: language)
        return MarketActivityState(
            phase: phase,
            updatedAt: Date(),
            upDown: UpDownActivityState(
                windowStart: vm.windowStart,
                windowEnd: vm.windowEnd,
                priceToBeat: targetPrice,
                currentPrice: currentPrice,
                upChance: upChance,
                settlement: settlement,
                previousResult: previousResult,
                priceSamples: samples,
                focus: positionInfo.focus
            ),
            position: positionInfo.position
        )
    }

    private static func initialUpChance(for target: CryptoUpDownNavigationTarget) -> Double? {
        guard let up = target.market.outcomes.first(where: { $0.title.lowercased() == "up" }) else { return nil }
        return validProbability(up.price)
    }

    private static func upDownSettlement(from settlement: BTCLiveViewModel.Settlement?) -> UpDownDirection? {
        switch settlement {
        case .up: return .up
        case .down: return .down
        case .undetermined, .none: return nil
        }
    }

    private static func sampleSpotSeries(
        points: [CryptoSpotPricePoint],
        windowStart: Date,
        windowEnd: Date,
        now: Date,
        priceToBeat: Double?,
        currentPrice: Double?
    ) -> [Double] {
        let upperBound = min(windowEnd, max(windowStart, now.addingTimeInterval(2)))
        let filtered = points
            .filter { $0.date >= windowStart.addingTimeInterval(-2) && $0.date <= upperBound }
            .sorted { $0.date < $1.date }
        var raw = filtered.map { double($0.price) }.filter(\.isFinite)
        if raw.isEmpty {
            if let priceToBeat, priceToBeat.isFinite { raw.append(priceToBeat) }
            if let currentPrice, currentPrice.isFinite, raw.last != currentPrice { raw.append(currentPrice) }
        } else {
            if let currentPrice, currentPrice.isFinite, now >= windowStart, raw.last != currentPrice {
                raw.append(currentPrice)
            }
            if raw.count == 1, let priceToBeat, priceToBeat.isFinite, raw[0] != priceToBeat {
                raw.insert(priceToBeat, at: 0)
            }
        }
        let limit = UpDownActivityState.maxPriceSamples
        guard raw.count > limit else { return raw }
        let step = Double(raw.count - 1) / Double(limit - 1)
        return (0..<limit).map { index in
            let sourceIndex = min(raw.count - 1, Int((Double(index) * step).rounded()))
            return raw[sourceIndex]
        }
    }

    private func upDownPosition(
        for market: Market,
        upChance: Double?,
        settlement: UpDownDirection?,
        language: ActivityLanguage
    ) -> (position: ActivityPosition?, focus: UpDownDirection?) {
        guard let snapshot = latestSnapshot else { return (nil, nil) }
        let matching = snapshot.positions.filter {
            $0.instrument.kind == .prediction && $0.quantity > 0 && $0.instrument.marketID == market.id
        }
        guard let primary = matching.max(by: { $0.costUSD < $1.costUSD }) else { return (nil, nil) }
        let upTokenID = market.outcomes.first { $0.title.lowercased() == "up" }?.id
        let downTokenID = market.outcomes.first { $0.title.lowercased() == "down" }?.id

        let direction: UpDownDirection?
        if primary.instrument.assetID == upTokenID || primary.instrument.outcome.lowercased() == "up" {
            direction = .up
        } else if primary.instrument.assetID == downTokenID || primary.instrument.outcome.lowercased() == "down" {
            direction = .down
        } else {
            direction = nil
        }

        var totalCost = Decimal.zero
        var totalValue: Decimal? = .zero
        for pos in matching {
            totalCost += pos.costUSD
            let mark: Decimal?
            if let settlement {
                let won = (settlement == .up && pos.instrument.assetID == upTokenID)
                    || (settlement == .down && pos.instrument.assetID == downTokenID)
                mark = won ? 1 : 0
            } else if pos.instrument.assetID == upTokenID, let upChance {
                mark = Decimal(upChance)
            } else if pos.instrument.assetID == downTokenID, let upChance {
                mark = Decimal(max(0, 1 - upChance))
            } else {
                mark = paperAccount?.currentMark(pos.id)
            }
            if let mark, let accumulated = totalValue {
                totalValue = accumulated + pos.equity(at: mark)
            } else {
                totalValue = nil
            }
        }
        let label: String
        switch direction {
        case .up: label = language.text("Up", "看涨")
        case .down: label = language.text("Down", "看跌")
        case .none: label = primary.instrument.outcome
        }
        let summary = ActivityPosition(
            sideLabel: label,
            costUSD: Self.double(totalCost),
            valueUSD: totalValue.map(Self.double)
        )
        return (summary, direction)
    }

    // MARK: - 2. Sports & Esports Driver

    private func startEventOrSports(
        event: Event,
        focusMarket: Market?,
        isEsportsOverride: Bool,
        userInitiated: Bool
    ) async {
        let id = Self.trackingID(for: event)
        guard !controller.isTracking(id) else { return }
        let isEsports = isEsportsOverride || EsportsCatalog.isEsportsMatch(event) || EventSportsIdentity.kind(for: event).isEsports
        if isEsports || EventSportsIdentity.isMatch(event) {
            let identified = SportsMatchParticipants.identifiedTeams(for: event)
            if let home = identified.first(where: { $0.ordering == "home" }),
               let away = identified.first(where: { $0.ordering == "away" }) {
                await startSports(
                    trackingID: id,
                    event: event,
                    home: home,
                    away: away,
                    directoryTeams: [],
                    isEsports: isEsports,
                    userInitiated: userInitiated
                )
                return
            }
        }
        await startStandardEvent(
            trackingID: id,
            event: event,
            focusMarket: focusMarket,
            trackedSince: Date(),
            userInitiated: userInitiated,
            canRefetchEvent: true
        )
    }

    private func fetchDirectoryTeamsQuickly(for event: Event) async -> [GameTeam] {
        let provider = sportsTeamDirectory
        return await withTaskGroup(of: [GameTeam]?.self) { group in
            group.addTask { try? await provider.teams(for: event) }
            group.addTask {
                try? await Task.sleep(for: .milliseconds(1200))
                return nil
            }
            for await result in group {
                if let teams = result {
                    group.cancelAll()
                    return teams
                }
                group.cancelAll()
                return []
            }
            return []
        }
    }

    private func startSports(
        trackingID: String,
        event: Event,
        home: GameTeam,
        away: GameTeam,
        directoryTeams: [GameTeam],
        isEsports: Bool,
        userInitiated: Bool
    ) async {
        guard !controller.isTracking(trackingID) else { return }
        let generation = await prepareSingleActivitySlot(for: trackingID)
        guard generation == switchGeneration, !controller.isTracking(trackingID) else { return }
        let language = Self.currentActivityLanguage
        let homeMeta = SportsTeamMatcher.match(label: home.abbreviation ?? home.name, id: home.id, league: home.league, teams: directoryTeams)
        let awayMeta = SportsTeamMatcher.match(label: away.abbreviation ?? away.name, id: away.id, league: away.league, teams: directoryTeams)

        let homeAbbr = Self.teamAbbreviation(primary: home.abbreviation ?? homeMeta?.abbreviation, fallbackName: home.name)
        let awayAbbr = Self.teamAbbreviation(primary: away.abbreviation ?? awayMeta?.abbreviation, fallbackName: away.name)

        // Omit inline logo bytes so Activity.request starts immediately in foreground
        // and the combined attributes + state payload stays well below ActivityKit's 4 KB cap.
        let homeTeam = SportsAttributes.Team(
            abbreviation: homeAbbr,
            name: String(home.name.prefix(40)),
            colorHex: home.colorHex ?? homeMeta?.colorHex,
            logoData: nil
        )
        let awayTeam = SportsAttributes.Team(
            abbreviation: awayAbbr,
            name: String(away.name.prefix(40)),
            colorHex: away.colorHex ?? awayMeta?.colorHex,
            logoData: nil
        )
        let homeOnLeft = Self.isHomeListedFirst(in: event.title, home: home, away: away)
        let sportKind = EventSportsIdentity.kind(for: event)
        let leagueLabel = Self.leagueDisplayLabel(event: event, home: home, away: away, kind: sportKind, isEsports: isEsports)
        let moneyline = SportsMoneylineMapping(event: event, home: home, away: away)

        let sportsAttrs = SportsAttributes(
            home: homeTeam,
            away: awayTeam,
            homeOnLeft: homeOnLeft,
            league: leagueLabel,
            hasDraw: moneyline.drawOutcomeID != nil,
            isEsports: isEsports
        )
        var attributes = MarketActivityAttributes(
            kind: .sports,
            trackingID: trackingID,
            eventID: event.id,
            eventSlug: event.slug,
            title: String(event.title.prefix(80)),
            language: language,
            sports: sportsAttrs
        )

        let seedMatch = SportsMatchSnapshot.initial(event.initialResult, gameID: event.gameID ?? event.id)
        let baseline = moneyline.chances(quotes: [:])
        let initialState = buildSportsState(
            event: event,
            result: event.initialResult,
            match: seedMatch,
            sportsAttributes: sportsAttrs,
            moneyline: moneyline,
            quotes: [:],
            baseline: baseline,
            sportKind: sportKind,
            language: language
        )
        // Guard ActivityKit's combined 4 KB budget (attributes + initialState).
        let encoder = JSONEncoder()
        let attrsBytes = (try? encoder.encode(attributes))?.count ?? 0
        let stateBytes = (try? encoder.encode(initialState))?.count ?? 0
        if attrsBytes + stateBytes > 3600 {
            attributes = MarketActivityAttributes(
                kind: .sports,
                trackingID: trackingID,
                eventID: event.id,
                eventSlug: event.slug,
                title: "\(homeAbbr) vs \(awayAbbr)",
                language: language,
                sports: sportsAttrs
            )
        }
        do {
            try controller.start(attributes: attributes, state: initialState)
            runSportsDriver(
                trackingID: trackingID,
                initialEvent: event,
                sportsAttributes: sportsAttrs,
                directoryTeams: directoryTeams,
                language: language,
                initialBaseline: baseline
            )
        } catch {
            handleStartError(error, userInitiated: userInitiated)
        }
    }

    private func runSportsDriver(
        trackingID: String,
        initialEvent: Event,
        sportsAttributes: SportsAttributes,
        directoryTeams: [GameTeam],
        language: ActivityLanguage,
        initialBaseline: SportsChances? = nil
    ) {
        _ = directoryTeams
        driverTasks[trackingID]?.cancel()
        driverTasks[trackingID] = Task { [weak self] in
            guard let self else { return }
            var currentEvent = initialEvent
            var currentResult = initialEvent.initialResult
            var currentMatch = SportsMatchSnapshot.initial(currentResult, gameID: currentEvent.gameID ?? currentEvent.id)
            var quotes: [String: Decimal] = [:]

            let identified = SportsMatchParticipants.identifiedTeams(for: currentEvent, result: currentResult)
            let home = identified.first { $0.ordering == "home" } ?? GameTeam(name: sportsAttributes.home.name, abbreviation: sportsAttributes.home.abbreviation, logoURL: nil, colorHex: sportsAttributes.home.colorHex, ordering: "home")
            let away = identified.first { $0.ordering == "away" } ?? GameTeam(name: sportsAttributes.away.name, abbreviation: sportsAttributes.away.abbreviation, logoURL: nil, colorHex: sportsAttributes.away.colorHex, ordering: "away")
            var moneyline = SportsMoneylineMapping(event: currentEvent, home: home, away: away)
            let baseline = initialBaseline ?? moneyline.chances(quotes: [:])
            let sportKind = EventSportsIdentity.kind(for: currentEvent)

            var subTasks: [Task<Void, Never>] = []
            defer {
                subTasks.forEach { $0.cancel() }
                self.refreshHandlers.removeValue(forKey: trackingID)
                self.wakeHandlers.removeValue(forKey: trackingID)
                self.driverTasks.removeValue(forKey: trackingID)
            }

            let publish: () -> Void = { [weak self] in
                guard let self, self.controller.isTracking(trackingID) else { return }
                let state = self.buildSportsState(
                    event: currentEvent,
                    result: currentResult,
                    match: currentMatch,
                    sportsAttributes: sportsAttributes,
                    moneyline: moneyline,
                    quotes: quotes,
                    baseline: baseline,
                    sportKind: sportKind,
                    language: language
                )
                if state.phase == .resolved {
                    Task { await self.controller.end(trackingID: trackingID, finalState: state) }
                } else {
                    self.controller.update(trackingID: trackingID, state: state)
                }
            }
            self.refreshHandlers[trackingID] = publish
            self.wakeHandlers[trackingID] = { [weak self] in
                guard let self else { return }
                Task { @MainActor in
                    if let results = try? await self.fetchGameResults.execute(eventIDs: [currentEvent.id]),
                       let fetchedResult = results[currentEvent.id] {
                        currentResult = fetchedResult
                        if currentMatch == nil, let seeded = SportsMatchSnapshot.initial(fetchedResult, gameID: currentEvent.gameID ?? currentEvent.id) {
                            currentMatch = seeded
                        }
                    }
                    if let refreshed = try? await self.fetchEvent.execute(slug: currentEvent.slug) {
                        currentEvent = refreshed
                        moneyline = SportsMoneylineMapping(event: refreshed, home: home, away: away)
                    }
                    publish()
                }
            }

            for assetID in moneyline.trackedAssetIDs {
                let stream = self.probabilityStream
                subTasks.append(Task { @MainActor in
                    for await price in stream.prices(assetID: assetID) {
                        guard !Task.isCancelled else { return }
                        quotes[assetID] = price
                        publish()
                    }
                })
            }

            if let gameID = currentEvent.gameID, !gameID.isEmpty {
                let streamer = self.sportsStreamer
                subTasks.append(Task { @MainActor in
                    while !Task.isCancelled {
                        do {
                            for try await incoming in streamer.states(gameID: gameID) {
                                guard !Task.isCancelled else { return }
                                let merged = SportsMatchSnapshot.merge(incoming, previous: currentMatch)
                                currentMatch = merged
                                currentResult = SportsMatchSnapshot.result(eventID: currentEvent.id, seed: currentResult, live: merged)
                                publish()
                            }
                        } catch {
                            if Task.isCancelled { return }
                        }
                        try? await Task.sleep(for: .seconds(5))
                    }
                })
            }

            publish()
            while !Task.isCancelled && self.controller.isTracking(trackingID) {
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled && self.controller.isTracking(trackingID) else { return }
                if let results = try? await self.fetchGameResults.execute(eventIDs: [currentEvent.id]),
                   let fetchedResult = results[currentEvent.id] {
                    currentResult = fetchedResult
                    if currentMatch == nil, let seeded = SportsMatchSnapshot.initial(fetchedResult, gameID: currentEvent.gameID ?? currentEvent.id) {
                        currentMatch = seeded
                    }
                }
                if let refreshed = try? await self.fetchEvent.execute(slug: currentEvent.slug) {
                    currentEvent = refreshed
                    moneyline = SportsMoneylineMapping(event: refreshed, home: home, away: away)
                }
                publish()
            }
        }
    }

    private func buildSportsState(
        event: Event,
        result: GameResult?,
        match: MatchState?,
        sportsAttributes: SportsAttributes,
        moneyline: SportsMoneylineMapping,
        quotes: [String: Decimal],
        baseline: SportsChances,
        sportKind: SportKind,
        language: ActivityLanguage
    ) -> MarketActivityState {
        let winner = moneyline.confirmedWinner()
        let isLive = (match?.isLive == true && match?.ended != true) || (result?.live == true && result?.ended != true)
        let hasEnded = match?.ended == true || result?.ended == true || event.isEnded

        let phase: MarketActivityState.Phase
        if winner != nil || event.isResolved {
            phase = .resolved
        } else if hasEnded {
            phase = .awaitingResult
        } else if isLive {
            phase = .live
        } else {
            phase = .upcoming
        }

        let hasStartedScore = isLive || hasEnded
        let scores = Self.parseSportsScores(match: match, result: result, hasStarted: hasStartedScore)
        let chances = moneyline.chances(quotes: quotes)
        let timing = Self.sportsTimingLabels(match: match, result: result, isLive: isLive, hasEnded: hasEnded, kind: sportKind, isEsports: sportsAttributes.isEsports, language: language)
        let positionInfo = sportsPosition(
            event: event,
            sportsAttributes: sportsAttributes,
            moneyline: moneyline,
            chances: chances,
            winner: winner,
            language: language
        )
        let defaultFocus: ActivitySide = {
            let left = sportsAttributes.leftSide
            let right = sportsAttributes.rightSide
            guard let lChance = chances[left], let rChance = chances[right] else { return left }
            return rChance > lChance ? right : left
        }()

        return MarketActivityState(
            phase: phase,
            updatedAt: Date(),
            sports: SportsActivityState(
                homeScore: scores?.home,
                awayScore: scores?.away,
                chances: chances,
                baseline: baseline,
                periodText: timing.period,
                clockText: timing.clock,
                statusText: timing.status,
                startDate: event.gameStartTime,
                winner: winner,
                focus: positionInfo.focus ?? defaultFocus
            ),
            position: positionInfo.position
        )
    }

    private func sportsPosition(
        event: Event,
        sportsAttributes: SportsAttributes,
        moneyline: SportsMoneylineMapping,
        chances: SportsChances,
        winner: ActivitySide?,
        language: ActivityLanguage
    ) -> (position: ActivityPosition?, focus: ActivitySide?) {
        guard let snapshot = latestSnapshot else { return (nil, nil) }
        let marketIDs = Set(event.markets.map(\.id))
        let matching = snapshot.positions.filter {
            $0.instrument.kind == .prediction && $0.quantity > 0
                && ($0.instrument.eventSlug == event.slug || marketIDs.contains($0.instrument.marketID))
        }
        guard let primary = matching.max(by: { $0.costUSD < $1.costUSD }) else { return (nil, nil) }

        let focusSide = moneyline.side(forAssetID: primary.instrument.assetID)
        let sideLabel: String
        switch focusSide {
        case .home: sideLabel = sportsAttributes.home.abbreviation
        case .away: sideLabel = sportsAttributes.away.abbreviation
        case .draw: sideLabel = language.text("Draw", "平局")
        case .none: sideLabel = primary.instrument.outcome
        }

        var totalCost = Decimal.zero
        var totalValue: Decimal? = .zero
        for pos in matching {
            totalCost += pos.costUSD
            let side = moneyline.side(forAssetID: pos.instrument.assetID)
            let mark: Decimal?
            if let winner, let side {
                mark = (winner == side) ? 1 : 0
            } else if let side, let sideChance = chances[side] {
                mark = Decimal(sideChance)
            } else {
                mark = paperAccount?.currentMark(pos.id)
            }
            if let mark, let accumulated = totalValue {
                totalValue = accumulated + pos.equity(at: mark)
            } else {
                totalValue = nil
            }
        }
        let summary = ActivityPosition(
            sideLabel: sideLabel,
            costUSD: Self.double(totalCost),
            valueUSD: totalValue.map(Self.double)
        )
        return (summary, focusSide)
    }

    // MARK: - 3. Standard Binary & Multi-Outcome Event Driver

    private func startStandardEvent(
        trackingID: String,
        event: Event,
        focusMarket: Market?,
        trackedSince: Date,
        userInitiated: Bool,
        canRefetchEvent: Bool
    ) async {
        guard !controller.isTracking(trackingID) else { return }
        let generation = await prepareSingleActivitySlot(for: trackingID)
        guard generation == switchGeneration, !controller.isTracking(trackingID) else { return }
        let language = Self.currentActivityLanguage
        let isMultiOutcome = event.markets.count > 1
        let attributes = MarketActivityAttributes(
            kind: .event,
            trackingID: trackingID,
            eventID: event.id,
            eventSlug: event.slug,
            title: event.title,
            language: language,
            event: EventAttributes(isMultiOutcome: isMultiOutcome, trackedSince: trackedSince)
        )

        var baselines: [String: Double] = [:]
        var history: [Double] = []
        let initialState = buildStandardEventState(
            event: event,
            focusMarketID: focusMarket?.id,
            isMultiOutcome: isMultiOutcome,
            quotes: [:],
            baselines: &baselines,
            history: &history,
            lastSampleAt: nil,
            language: language
        ).state

        do {
            try controller.start(attributes: attributes, state: initialState)
            runStandardEventDriver(
                trackingID: trackingID,
                initialEvent: event,
                focusMarketID: focusMarket?.id,
                isMultiOutcome: isMultiOutcome,
                trackedSince: trackedSince,
                language: language,
                canRefetchEvent: canRefetchEvent,
                initialBaselines: baselines,
                initialHistory: history
            )
        } catch {
            handleStartError(error, userInitiated: userInitiated)
        }
    }

    private func runStandardEventDriver(
        trackingID: String,
        initialEvent: Event,
        focusMarketID: String?,
        isMultiOutcome: Bool,
        trackedSince: Date,
        language: ActivityLanguage,
        canRefetchEvent: Bool,
        initialBaselines: [String: Double] = [:],
        initialHistory: [Double] = []
    ) {
        _ = trackedSince
        driverTasks[trackingID]?.cancel()
        driverTasks[trackingID] = Task { [weak self] in
            guard let self else { return }
            var currentEvent = initialEvent
            var quotes: [String: Decimal] = [:]
            var baselines = initialBaselines
            var history = initialHistory
            var lastSampleAt: Date? = history.isEmpty ? nil : Date()
            let titleScrollEnd = false
            var streamTasks: [String: Task<Void, Never>] = [:]

            var publish: (() -> Void)?
            defer {
                streamTasks.values.forEach { $0.cancel() }
                publish = nil
                self.refreshHandlers.removeValue(forKey: trackingID)
                self.wakeHandlers.removeValue(forKey: trackingID)
                self.driverTasks.removeValue(forKey: trackingID)
            }

            publish = { [weak self] in
                guard let self, self.controller.isTracking(trackingID) else { return }
                let built = self.buildStandardEventState(
                    event: currentEvent,
                    focusMarketID: focusMarketID,
                    isMultiOutcome: isMultiOutcome,
                    quotes: quotes,
                    baselines: &baselines,
                    history: &history,
                    lastSampleAt: lastSampleAt,
                    titleScrollEnd: titleScrollEnd,
                    language: language
                )
                lastSampleAt = built.lastSampleAt

                let desiredAssets = built.watchedAssetIDs
                for existingID in Array(streamTasks.keys) where !desiredAssets.contains(existingID) {
                    streamTasks.removeValue(forKey: existingID)?.cancel()
                }
                for assetID in desiredAssets where streamTasks[assetID] == nil && !assetID.isEmpty {
                    let stream = self.probabilityStream
                    streamTasks[assetID] = Task { @MainActor in
                        for await price in stream.prices(assetID: assetID) {
                            guard !Task.isCancelled else { return }
                            quotes[assetID] = price
                            publish?()
                        }
                    }
                }

                if built.state.phase == .resolved {
                    Task { await self.controller.end(trackingID: trackingID, finalState: built.state) }
                } else {
                    self.controller.update(trackingID: trackingID, state: built.state)
                }
            }
            self.refreshHandlers[trackingID] = { publish?() }
            self.wakeHandlers[trackingID] = { [weak self] in
                guard let self, canRefetchEvent else {
                    publish?()
                    return
                }
                Task { @MainActor in
                    if let refreshed = try? await self.fetchEvent.execute(slug: currentEvent.slug) {
                        currentEvent = refreshed
                    }
                    publish?()
                }
            }

            publish?()
            while !Task.isCancelled && self.controller.isTracking(trackingID) {
                try? await Task.sleep(for: LowDataPolicy.eventActivityPoll)
                guard !Task.isCancelled && self.controller.isTracking(trackingID) else { return }
                if canRefetchEvent, let refreshed = try? await self.fetchEvent.execute(slug: currentEvent.slug) {
                    currentEvent = refreshed
                    publish?()
                }
            }
        }
    }

    private func buildStandardEventState(
        event: Event,
        focusMarketID: String?,
        isMultiOutcome: Bool,
        quotes: [String: Decimal],
        baselines: inout [String: Double],
        history: inout [Double],
        lastSampleAt: Date?,
        titleScrollEnd: Bool = false,
        language: ActivityLanguage
    ) -> (state: MarketActivityState, watchedAssetIDs: Set<String>, lastSampleAt: Date?) {
        let repricedEvent = event.repriced(quotes)
        let heldPositions = matchingPositions(for: repricedEvent)
        let primaryHeld = heldPositions.max { $0.costUSD < $1.costUSD }

        var lines: [EventOutcomeLine] = []
        var watchedAssets = Set<String>()
        var winnerLabel: String?

        if !isMultiOutcome, let market = repricedEvent.markets.first {
            let heldOutcome = primaryHeld.flatMap { held in
                market.outcomes.first { $0.id == held.instrument.assetID }
            }
            let targetOutcome = heldOutcome ?? market.yesOutcome ?? market.primaryOutcome
            if let targetOutcome {
                watchedAssets.insert(targetOutcome.id)
                let chance = Self.validProbability(targetOutcome.price)
                if let chance, baselines[targetOutcome.id] == nil {
                    baselines[targetOutcome.id] = chance
                }
                let rawTitle = targetOutcome.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let localizedTitle: String
                switch rawTitle.lowercased() {
                case "yes": localizedTitle = language.text("Yes", "是")
                case "no": localizedTitle = language.text("No", "否")
                default: localizedTitle = rawTitle
                }
                lines = [
                    EventOutcomeLine(
                        id: targetOutcome.id,
                        label: localizedTitle,
                        chance: chance,
                        baseline: baselines[targetOutcome.id],
                        isFocus: true
                    )
                ]
            }
            if let confirmed = market.confirmedWinningOutcome {
                winnerLabel = confirmed.title
            }
        } else {
            let openCandidates = repricedEvent.isResolved
                ? []
                : repricedEvent.markets.filter { !$0.outcomes.isEmpty && $0.isOpenForTrading }
            let activeCandidates = repricedEvent.markets.filter { !$0.outcomes.isEmpty && ($0.isActive || $0.isResolved) }
            let pool = !openCandidates.isEmpty
                ? openCandidates
                : (!activeCandidates.isEmpty ? activeCandidates : repricedEvent.markets)
            let heldMarketID = primaryHeld?.instrument.marketID
            let resolvedFocusMarketID = heldMarketID ?? focusMarketID

            let scored: [(market: Market, outcome: Outcome, chance: Double?)] = pool.compactMap { market in
                guard let outcome = market.yesOutcome ?? market.primaryOutcome else { return nil }
                return (market, outcome, Self.validProbability(outcome.price))
            }
            let sorted = scored.sorted { lhs, rhs in
                let lc = lhs.chance ?? -1
                let rc = rhs.chance ?? -1
                if lc != rc { return lc > rc }
                if lhs.market.volume != rhs.market.volume { return lhs.market.volume > rhs.market.volume }
                return lhs.market.id < rhs.market.id
            }
            // Watch top candidates so surging lower-ranked outcomes can overtake Top 4 in real time.
            for item in sorted.prefix(LowDataPolicy.eventActivityWatchedAssetsLimit) {
                watchedAssets.insert(item.outcome.id)
            }
            var selected = Array(sorted.prefix(EventActivityState.maxOutcomes))
            if let heldMarketID,
               !selected.contains(where: { $0.market.id == heldMarketID }),
               let heldEntry = sorted.first(where: { $0.market.id == heldMarketID }) {
                if selected.count >= EventActivityState.maxOutcomes {
                    selected[EventActivityState.maxOutcomes - 1] = heldEntry
                } else {
                    selected.append(heldEntry)
                }
                selected.sort { lhs, rhs in
                    let lc = lhs.chance ?? -1
                    let rc = rhs.chance ?? -1
                    if lc != rc { return lc > rc }
                    if lhs.market.volume != rhs.market.volume { return lhs.market.volume > rhs.market.volume }
                    return lhs.market.id < rhs.market.id
                }
            }
            let effectiveFocusID: String?
            if let resolvedFocusMarketID, selected.contains(where: { $0.market.id == resolvedFocusMarketID }) {
                effectiveFocusID = resolvedFocusMarketID
            } else {
                effectiveFocusID = selected.first?.market.id
            }
            for item in selected {
                watchedAssets.insert(item.outcome.id)
                if let chance = item.chance, baselines[item.market.id] == nil {
                    baselines[item.market.id] = chance
                }
                let rawLabel = (item.market.groupItemTitle?.nonEmpty ?? item.market.question)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let label = String(rawLabel.prefix(48))
                lines.append(
                    EventOutcomeLine(
                        id: item.market.id,
                        label: label,
                        chance: item.chance,
                        baseline: baselines[item.market.id],
                        isFocus: item.market.id == effectiveFocusID
                    )
                )
            }
            if repricedEvent.isResolved,
               let winningMarket = pool.first(where: { market in
                   guard let yes = market.yesOutcome else { return false }
                   return market.confirmedWinningOutcome?.id == yes.id
               }) {
                winnerLabel = winningMarket.groupItemTitle?.nonEmpty ?? winningMarket.question
            }
        }

        let now = Date()
        var updatedSampleDate = lastSampleAt
        if let focusChance = (lines.first(where: \.isFocus) ?? lines.first)?.chance {
            let shouldAppend: Bool
            if history.isEmpty {
                shouldAppend = true
            } else if let prevDate = lastSampleAt, now.timeIntervalSince(prevDate) >= 10 {
                shouldAppend = true
            } else if let prevValue = history.last, abs(focusChance - prevValue) >= 0.005 {
                shouldAppend = true
            } else {
                shouldAppend = false
            }
            if shouldAppend {
                history.append(focusChance)
                if history.count > EventActivityState.maxHistory {
                    history.removeFirst(history.count - EventActivityState.maxHistory)
                }
                updatedSampleDate = now
            }
        }

        let phase: MarketActivityState.Phase
        if winnerLabel != nil || repricedEvent.isResolved {
            phase = .resolved
        } else if repricedEvent.isEnded || !repricedEvent.hasOpenTrading {
            phase = .awaitingResult
        } else if lines.isEmpty {
            phase = .unavailable
        } else {
            phase = .live
        }

        let positionSummary = standardEventPosition(
            event: repricedEvent,
            positions: heldPositions,
            isMultiOutcome: isMultiOutcome,
            language: language
        )
        let endDate = repricedEvent.endDate ?? repricedEvent.markets.compactMap(\.endDate).min()
        let activityState = MarketActivityState(
            phase: phase,
            updatedAt: now,
            event: EventActivityState(
                outcomes: lines,
                endDate: endDate,
                winnerLabel: winnerLabel,
                history: [],
                titleScrollEnd: titleScrollEnd
            ),
            position: positionSummary
        )
        return (activityState, watchedAssets, updatedSampleDate)
    }

    private func matchingPositions(for event: Event) -> [PaperPosition] {
        guard let snapshot = latestSnapshot else { return [] }
        let marketIDs = Set(event.markets.map(\.id))
        return snapshot.positions.filter {
            $0.instrument.kind == .prediction && $0.quantity > 0
                && ($0.instrument.eventSlug == event.slug || marketIDs.contains($0.instrument.marketID))
        }
    }

    private func standardEventPosition(
        event: Event,
        positions: [PaperPosition],
        isMultiOutcome: Bool,
        language: ActivityLanguage
    ) -> ActivityPosition? {
        guard let primary = positions.max(by: { $0.costUSD < $1.costUSD }) else { return nil }
        var totalCost = Decimal.zero
        var totalValue: Decimal? = .zero
        for pos in positions {
            totalCost += pos.costUSD
            let market = event.markets.first { $0.id == pos.instrument.marketID }
            let outcome = market?.outcomes.first { $0.id == pos.instrument.assetID }
            let mark: Decimal?
            if let confirmed = market?.confirmedWinningOutcome {
                mark = (confirmed.id == pos.instrument.assetID) ? 1 : 0
            } else if let outcome, Self.validProbability(outcome.price) != nil {
                mark = outcome.price
            } else {
                mark = paperAccount?.currentMark(pos.id)
            }
            if let mark, let accumulated = totalValue {
                totalValue = accumulated + pos.equity(at: mark)
            } else {
                totalValue = nil
            }
        }
        let primaryMarket = event.markets.first { $0.id == primary.instrument.marketID }
        let sideLabel: String
        if isMultiOutcome, let candidateTitle = primaryMarket?.groupItemTitle?.nonEmpty {
            let side = primary.instrument.outcome.lowercased()
            if side == "no" {
                sideLabel = "\(candidateTitle) · \(language.text("No", "否"))"
            } else {
                sideLabel = candidateTitle
            }
        } else {
            switch primary.instrument.outcome.lowercased() {
            case "yes": sideLabel = language.text("Yes", "是")
            case "no": sideLabel = language.text("No", "否")
            default: sideLabel = primary.instrument.outcome
            }
        }
        return ActivityPosition(
            sideLabel: sideLabel,
            costUSD: Self.double(totalCost),
            valueUSD: totalValue.map(Self.double)
        )
    }

    // MARK: - Formatting & Sports Helpers

    private nonisolated static func double(_ value: Decimal) -> Double {
        NSDecimalNumber(decimal: value).doubleValue
    }

    private nonisolated static func validProbability(_ value: Decimal) -> Double? {
        let number = double(value)
        guard number.isFinite, (0...1).contains(number) else { return nil }
        return number
    }

    private static func fetchCompressedTeamLogo(url: URL?) async -> Data? {
        guard let url else { return nil }
        #if canImport(UIKit) && canImport(ImageIO)
        return await withTaskGroup(of: Data?.self) { group in
            group.addTask {
                guard let raw = await RemoteImageDiskCache.shared.cachedData(for: url),
                      let image = UIImage(data: raw) else { return nil }
                return Self.encodeCompactLogo(image, maxBytes: 900)
            }
            group.addTask {
                try? await Task.sleep(for: .milliseconds(1200))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        #else
        return nil
        #endif
    }

    #if canImport(UIKit) && canImport(ImageIO)
    private nonisolated static func encodeCompactLogo(_ image: UIImage, maxBytes: Int) -> Data? {
        let attempts: [(size: CGFloat, type: CFString, quality: CGFloat)] = [
            (44, "public.heic" as CFString, 0.65),
            (40, "public.heic" as CFString, 0.48),
            (32, "public.heic" as CFString, 0.42),
            (28, "public.png" as CFString, 1.0),
            (22, "public.png" as CFString, 1.0),
        ]
        for attempt in attempts {
            guard let cgImage = renderSquareCGImage(image, side: attempt.size),
                  let data = encodeCGImage(cgImage, uti: attempt.type, quality: attempt.quality),
                  data.count <= maxBytes else { continue }
            return data
        }
        return nil
    }

    private nonisolated static func renderSquareCGImage(_ image: UIImage, side: CGFloat) -> CGImage? {
        let targetSize = CGSize(width: side, height: side)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let rendered = renderer.image { _ in
            let src = image.size
            guard src.width > 0, src.height > 0 else { return }
            let scale = min(side / src.width, side / src.height)
            let w = src.width * scale
            let h = src.height * scale
            image.draw(in: CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
        }
        return rendered.cgImage
    }

    private nonisolated static func encodeCGImage(_ cgImage: CGImage, uti: CFString, quality: CGFloat) -> Data? {
        let mutable = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutable, uti, 1, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(dest, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return mutable as Data
    }
    #endif

    private static func teamAbbreviation(primary: String?, fallbackName: String) -> String {
        if let primary = primary?.trimmingCharacters(in: .whitespacesAndNewlines), !primary.isEmpty {
            return String(primary.prefix(4)).uppercased()
        }
        let letters = fallbackName.split(whereSeparator: \.isWhitespace)
        if letters.count >= 2 {
            let initials = letters.prefix(3).compactMap { $0.first.map(String.init) }.joined().uppercased()
            if initials.count >= 2 { return initials }
        }
        return String(fallbackName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(3)).uppercased()
    }

    private static func isHomeListedFirst(in title: String, home: GameTeam, away: GameTeam) -> Bool {
        let lowered = title.lowercased()
        let homeCandidates = [home.name, home.abbreviation, home.alias].compactMap { $0?.lowercased().nonEmpty }
        let awayCandidates = [away.name, away.abbreviation, away.alias].compactMap { $0?.lowercased().nonEmpty }
        let homeLower = homeCandidates.compactMap { lowered.range(of: $0)?.lowerBound }.min()
        let awayLower = awayCandidates.compactMap { lowered.range(of: $0)?.lowerBound }.min()
        if let homeLower, let awayLower, homeLower != awayLower {
            return homeLower < awayLower
        }
        if title.contains(" @ ") { return false }
        return true
    }

    private static func leagueDisplayLabel(
        event: Event,
        home: GameTeam,
        away: GameTeam,
        kind: SportKind,
        isEsports: Bool
    ) -> String? {
        if let raw = (home.league ?? away.league ?? event.initialResult?.teams.compactMap(\.league).first)?.nonEmpty {
            return raw.uppercased()
        }
        switch kind {
        case .basketball: return "NBA"
        case .football: return "NFL"
        case .baseball: return "MLB"
        case .hockey: return "NHL"
        case .soccer: return "SOCCER"
        case .leagueOfLegends: return "LOL"
        case .counterStrike: return "CS2"
        case .valorant: return "VAL"
        case .dota: return "DOTA 2"
        case .combat: return "MMA"
        case .tennis: return "TENNIS"
        case .cricket: return "CRICKET"
        case .unknown:
            return isEsports ? "ESPORTS" : nil
        }
    }

    private static func parseSportsScores(match: MatchState?, result: GameResult?, hasStarted: Bool) -> (home: Int, away: Int)? {
        guard hasStarted else { return nil }
        if let raw = match?.rawScore, raw.contains("|"), let series = EsportsSeriesScore.parse(raw)?.seriesScore {
            return (series.home, series.away)
        }
        if let pair = MatchState.parseScore(match?.rawScore) {
            return (pair.home, pair.away)
        }
        if let series = EsportsSeriesScore.parse(result: result)?.seriesScore {
            return (series.home, series.away)
        }
        if let home = result?.homeScore, let away = result?.awayScore {
            return (home, away)
        }
        return nil
    }

    private static func sportsTimingLabels(
        match: MatchState?,
        result: GameResult?,
        isLive: Bool,
        hasEnded: Bool,
        kind: SportKind,
        isEsports: Bool,
        language: ActivityLanguage
    ) -> (period: String?, clock: String?, status: String?) {
        let rawPeriod = match?.period?.nonEmpty ?? result?.period?.nonEmpty
        let rawElapsed = match?.elapsed?.nonEmpty ?? result?.elapsed?.nonEmpty
        let rawStatus = match?.status?.nonEmpty ?? result?.status?.nonEmpty

        if isLive {
            let periodLabel: String?
            if let progress = EsportsMatchProgress.parse(rawPeriod) {
                periodLabel = language.text(
                    "Map \(progress.currentMap)/\(progress.totalMaps)",
                    "第\(progress.currentMap)/\(progress.totalMaps)局"
                )
            } else if let rawPeriod {
                periodLabel = kind.periodTitle(rawPeriod)
            } else if isEsports, let format = EsportsSeriesScore.parse(result: result)?.format {
                periodLabel = format.uppercased()
            } else {
                periodLabel = nil
            }
            return (periodLabel, rawElapsed, nil)
        }
        if hasEnded {
            return (nil, nil, language.text("Final", "完场"))
        }
        return (nil, nil, rawStatus)
    }
}

// MARK: - Moneyline Mapping Helper

private struct SportsMoneylineMapping {
    let homeOutcomeID: String?
    let awayOutcomeID: String?
    let drawOutcomeID: String?
    private let markets: [Market]
    private let homeMarketID: String?
    private let awayMarketID: String?
    private let drawMarketID: String?

    var trackedAssetIDs: [String] {
        [homeOutcomeID, awayOutcomeID, drawOutcomeID].compactMap { $0 }.filter { !$0.isEmpty }
    }

    init(event: Event, home: GameTeam, away: GameTeam) {
        let fullGame = event.markets.filter { market in
            let descriptor = SportsMarketDescriptor(market: market)
            return descriptor.group == .moneyline && descriptor.period == .fullGame
        }
        let candidates: [Market]
        if !fullGame.isEmpty {
            candidates = fullGame
        } else if let classified = MarketGroupClassifier.groups(for: event.markets).first(where: { $0.group == .moneyline })?.markets, !classified.isEmpty {
            candidates = classified
        } else if event.markets.count == 1 {
            candidates = event.markets
        } else {
            candidates = []
        }
        self.markets = candidates

        var homeID: String?
        var awayID: String?
        var drawID: String?
        var hMarketID: String?
        var aMarketID: String?
        var dMarketID: String?

        for market in candidates {
            if let outcome = SportsMatchParticipants.outcome(for: home, in: market) {
                homeID = homeID ?? outcome.id
                hMarketID = hMarketID ?? market.id
            } else if SportsTeamMatcher.match(label: market.groupItemTitle ?? "", teams: [home]) != nil,
                      let yes = market.yesOutcome {
                homeID = homeID ?? yes.id
                hMarketID = hMarketID ?? market.id
            }

            if let outcome = SportsMatchParticipants.outcome(for: away, in: market) {
                awayID = awayID ?? outcome.id
                aMarketID = aMarketID ?? market.id
            } else if SportsTeamMatcher.match(label: market.groupItemTitle ?? "", teams: [away]) != nil,
                      let yes = market.yesOutcome {
                awayID = awayID ?? yes.id
                aMarketID = aMarketID ?? market.id
            }

            if let drawOutcome = market.outcomes.first(where: { Self.isDrawLabel($0.title) }) {
                drawID = drawID ?? drawOutcome.id
                dMarketID = dMarketID ?? market.id
            } else if Self.isDrawLabel(market.groupItemTitle ?? ""), let yes = market.yesOutcome {
                drawID = drawID ?? yes.id
                dMarketID = dMarketID ?? market.id
            }
        }

        self.homeOutcomeID = homeID
        self.awayOutcomeID = awayID
        self.drawOutcomeID = drawID
        self.homeMarketID = hMarketID
        self.awayMarketID = aMarketID
        self.drawMarketID = dMarketID
    }

    func chances(quotes: [String: Decimal]) -> SportsChances {
        SportsChances(
            home: price(for: homeOutcomeID, quotes: quotes),
            away: price(for: awayOutcomeID, quotes: quotes),
            draw: price(for: drawOutcomeID, quotes: quotes)
        )
    }

    func side(forAssetID assetID: String) -> ActivitySide? {
        if assetID == homeOutcomeID { return .home }
        if assetID == awayOutcomeID { return .away }
        if assetID == drawOutcomeID { return .draw }
        return nil
    }

    func confirmedWinner() -> ActivitySide? {
        for market in markets {
            guard let confirmed = market.confirmedWinningOutcome else { continue }
            if confirmed.id == homeOutcomeID { return .home }
            if confirmed.id == awayOutcomeID { return .away }
            if confirmed.id == drawOutcomeID { return .draw }
            if market.id == homeMarketID, confirmed.id == market.yesOutcome?.id { return .home }
            if market.id == awayMarketID, confirmed.id == market.yesOutcome?.id { return .away }
            if market.id == drawMarketID, confirmed.id == market.yesOutcome?.id { return .draw }
        }
        return nil
    }

    private func price(for assetID: String?, quotes: [String: Decimal]) -> Double? {
        guard let assetID else { return nil }
        if let live = quotes[assetID] {
            let value = NSDecimalNumber(decimal: live).doubleValue
            return (value.isFinite && (0...1).contains(value)) ? value : nil
        }
        for market in markets {
            if let outcome = market.outcomes.first(where: { $0.id == assetID }) {
                let value = NSDecimalNumber(decimal: outcome.price).doubleValue
                return (value.isFinite && (0...1).contains(value)) ? value : nil
            }
        }
        return nil
    }

    private static func isDrawLabel(_ text: String) -> Bool {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized == "draw" || normalized == "tie"
    }
}

private extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - SwiftUI Environment

private struct LiveActivityCoordinatorKey: EnvironmentKey {
    static let defaultValue: LiveActivityCoordinator? = nil
}

public extension EnvironmentValues {
    var liveActivityCoordinator: LiveActivityCoordinator? {
        get { self[LiveActivityCoordinatorKey.self] }
        set { self[LiveActivityCoordinatorKey.self] = newValue }
    }
}
