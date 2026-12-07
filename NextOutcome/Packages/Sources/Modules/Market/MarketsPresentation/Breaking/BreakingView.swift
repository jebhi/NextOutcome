//
//  BreakingView.swift
//  NextOutcome
//
//  Created by Sok Pich on 05/07/2026.
//

import SwiftUI
import MarketsDomain
import DesignSystem

/// The Breaking feed: a row of category capsules, a dated hero banner, and a numbered list
/// of the biggest 24h market movers. Rows open the shared event detail.
public struct BreakingView: View {
    /// The view model driving the movers feed.
    @State private var viewModel: BreakingViewModel
    @Environment(\.scenePhase) private var scenePhase
    private let isRootActive: Bool

    /// Creates the view.
    /// - Parameter viewModel: The Breaking feed view model.
    public init(viewModel: BreakingViewModel, isRootActive: Bool = true) {
        self._viewModel = State(initialValue: viewModel)
        self.isRootActive = isRootActive
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: DSLayout.spacing) {
                // The capsule row scrolls edge to edge and insets its own content.
                BreakingCategoryCapsuleRail(selected: viewModel.category) { category in
                    if viewModel.setCategorySelection(category) {
                        Task { await viewModel.reload() }
                    }
                }
                Group {
                    BreakingHeroBanner()
                    moversContent
                }
                .padding(.horizontal, DSLayout.margin)
            }
            .padding(.vertical, DSLayout.spacing)
        }
        .owningRootScroll("breaking.feed")
        .accessibilityIdentifier("root.scroll.breaking")
        .background(DSColor.background)
        .homeNavigationDestination(for: Mover.self) { mover in
            BreakingEventDestination(mover: mover)
        }
        .task(id: isRootActive && scenePhase == .active) {
            guard isRootActive, scenePhase == .active else { return }
            await viewModel.loadIfNeeded()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(90)) } catch { return }
                await viewModel.reload()
            }
        }
        .rootRefreshable { await viewModel.reload() }
    }

    /// The movers list, or a loading/empty/error placeholder for the current state.
    @ViewBuilder
    private var moversContent: some View {
        switch viewModel.state {
        case .idle, .loading:
            SkeletonView(.row, count: 6, placement: .inline)
        case .empty:
            StateView(.empty).frame(height: 320)
        case .failed(let message):
            StateView(.error(message)).frame(height: 320)
        case .loaded(let movers):
            ForEach(Array(movers.enumerated()), id: \.element.id) { index, mover in
                MoverRow(rank: index + 1, mover: mover)
                if index < movers.count - 1 {
                    Divider().overlay(DSColor.separator)
                }
            }
        }
    }
}

struct BreakingEventDestination: View {
    let mover: Mover
    @Environment(\.eventDetailLoader) private var loader
    @Environment(\.esportsMatchDetailFactory) private var esportsFactory
    @State private var event: Event?
    @State private var failed = false
    @State private var retry = 0
    var body: some View {
        Group {
            if let event {
                if EsportsCatalog.isEsportsMatch(event), EventSportsIdentity.isMatch(event), let esportsFactory {
                    EsportsMatchDetailView(viewModel: esportsFactory(event, nil))
                } else { EventDetailView(event: event) }
            } else {
                VStack(spacing: 16) {
                    if failed {
                        StateView(.error("Couldn't load this market. Check your connection and try again."))
                        Button("Retry") { retry += 1 }.buttonStyle(.glass)
                    } else { ProgressView() }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(DSColor.background)
        .hidesTabBar()
        .task(id: "\(mover.eventSlug)-\(retry)") {
            guard event == nil else { return }
            failed = false
            guard let loader else { failed = true; return }
            do {
                let loaded = try await loader.execute(slug: mover.eventSlug)
                guard !Task.isCancelled else { return }
                event = loaded
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
        }
    }
}

struct HotMoversCarousel: View {
    let movers: [Mover]
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 164
    @ScaledMetric(relativeTo: .body) private var accessibleHeight: CGFloat = 188
    @State private var selection: Mover.ID?
    @Environment(\.previewPurchase) private var purchase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("24hr Volume").font(.caption).foregroundStyle(DSColor.textSecondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityLabel(Text("Hot breaking markets") + Text(", ") + Text("24hr Volume"))
            MarketCarouselRail(items: movers, height: dynamicTypeSize.isAccessibilitySize ? accessibleHeight : height, selection: $selection) { mover in
                card(mover)
            }
            if movers.count > 1 {
                HStack(spacing: 5) {
                    ForEach(movers) { mover in
                        let selected = mover.id == (selection ?? movers.first?.id)
                        Capsule().fill(selected ? DSColor.accent : DSColor.textSecondary.opacity(0.3))
                            .frame(width: selected ? 16 : 5, height: 5)
                    }
                }
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 10)
    }

    private func card(_ mover: Mover) -> some View {
        LiveMoverContent(mover: mover) { row, price in
            cardContent(mover, row: row, price: price)
        }
    }

    private func cardContent(_ mover: Mover, row: EventQuotePreviewRow?, price: Decimal?) -> some View {
        let probability = PredictionProbabilityQuote(price: price).probability
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout())
        return VStack(alignment: .leading, spacing: 10) {
            HostedNavigationLink(value: mover) {
                HStack(spacing: 10) {
                    CardIcon(url: mover.imageURL, size: 36)
                    Text(mover.question).font(.subheadline.bold()).lineLimit(3)
                }
            }.buttonStyle(.plain)
            VStack(spacing: 6) {
                layout {
                    Text("Probability").font(.subheadline.bold())
                    if !dynamicTypeSize.isAccessibilitySize { Spacer() }
                    ProbabilityQuoteColumns(price: price, onSelect: moverPurchaseAction(mover: mover, row: row, purchase: purchase))
                        .disabled(purchase == nil || row?.canPurchase == false)
                        .accessibilityIdentifier("preview.buy.hotMover.\(mover.id)")
                }
                PreviewProbabilityBar(fraction: probability)
            }
            Spacer(minLength: 0)
            Text("\(MarketFormatting.compactUSD(mover.volume24h)) Vol")
                .font(.caption).foregroundStyle(DSColor.textSecondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
    }
}
