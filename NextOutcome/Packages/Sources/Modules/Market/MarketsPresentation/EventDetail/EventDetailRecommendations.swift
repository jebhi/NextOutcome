import SwiftUI
import MarketsDomain
import DesignSystem

private struct EventRecommendationsLoaderKey: EnvironmentKey {
    static let defaultValue: FetchEventRecommendationsUseCase? = nil
}

public extension EnvironmentValues {
    var eventRecommendationsLoader: FetchEventRecommendationsUseCase? {
        get { self[EventRecommendationsLoaderKey.self] }
        set { self[EventRecommendationsLoaderKey.self] = newValue }
    }
}

/// Recommendations load independently from the current event's chart and market rows.
struct EventDetailRecommendations: View {
    let event: Event
    var refreshGeneration = 0
    @Environment(\.eventRecommendationsLoader) private var loader
    @State private var recommendations: [Event] = []
    @State private var loadedRequest: String?

    private var request: String {
        [event.id, event.seriesID ?? "", event.tags.map(\.id).joined(separator: ","), String(refreshGeneration)]
            .joined(separator: "|")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if loadedRequest == request, !recommendations.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("More markets").font(.headline).foregroundStyle(DSColor.textPrimary)
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(recommendations) { recommendation in
                                HostedNavigationLink(value: recommendation) {
                                    EventDetailRecommendationCard(event: recommendation)
                                        .containerRelativeFrame(.horizontal, count: 2, spacing: 12)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollIndicators(.hidden)
                    .scrollTargetBehavior(.viewAligned)
                }
                .padding(.top, 24)
                .accessibilityIdentifier("eventDetail.recommendations")
            }
        }
        .task(id: request) {
            let captured = request
            guard loadedRequest != captured, let loader else { return }
            do {
                let related = try await loader.execute(event: event)
                guard !Task.isCancelled, captured == request else { return }
                recommendations = related
                loadedRequest = captured
            } catch {
                guard !Task.isCancelled, captured == request else { return }
                recommendations = []
                loadedRequest = captured
            }
        }
    }
}

private struct EventDetailRecommendationCard: View {
    let event: Event
    @ScaledMetric(relativeTo: .subheadline) private var cardHeight = 176.0

    private var market: Market? {
        let active = event.markets.filter { $0.isActive && !$0.isResolved }
        let moneyline = MarketGroupClassifier.groups(for: active).first { $0.group == .moneyline }?.markets
        return moneyline?.first { SportsMarketDescriptor(market: $0).period == .fullGame }
            ?? moneyline?.first
            ?? active.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                if let imageURL = event.imageURL { CardIcon(url: imageURL, size: 30) }
                Text(verbatim: event.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(DSColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let market {
                VStack(spacing: 7) {
                    ForEach(Array(market.outcomes.prefix(2))) { outcome in
                        HStack(spacing: 6) {
                            Text(outcome.title).lineLimit(1)
                            Spacer(minLength: 0)
                            Text(verbatim: PredictionProbabilityQuote(price: outcome.price).percentText)
                                .fontWeight(.semibold).monospacedDigit()
                        }
                        .font(.caption)
                        .foregroundStyle(DSColor.textPrimary)
                    }
                }
            }
            Spacer(minLength: 0)
            Text("\(MarketFormatting.compactUSD(event.volume)) Vol.")
                .font(.caption2).foregroundStyle(DSColor.textSecondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: cardHeight, alignment: .topLeading)
        .background(DSColor.background, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(DSColor.separator, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}
