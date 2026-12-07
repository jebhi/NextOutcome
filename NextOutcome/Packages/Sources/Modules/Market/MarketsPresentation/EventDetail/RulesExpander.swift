import SwiftUI
import DesignSystem
import MarketsDomain

/// Collapsible "Rules" block: event-level description plus each market's resolution
/// criteria. Collapsed by default, matching the live site's "Show more" pattern.
public struct RulesExpander: View {
    public enum Presentation {
        case card
        case inline
    }

    /// One market's resolution-criteria entry within the rules block.
    public struct MarketRule: Identifiable {
        /// Stable identity (usually the market id).
        public let id: String
        /// The rule's heading (e.g. the market/outcome name).
        public let title: String
        /// The resolution-criteria text.
        public let text: String

        /// Creates a market rule entry.
        public init(id: String, title: String, text: String) {
            self.id = id
            self.title = title
            self.text = text
        }
    }

    /// The event-level description shown at the top when expanded.
    private let eventDescription: String?
    /// The per-market rules listed below the description.
    private let marketRules: [MarketRule]
    private let presentation: Presentation
    /// Whether the block is expanded.
    @State private var isExpanded: Bool
    @State private var showsContext = false
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var marketContext: MarketContext?

    /// Creates the rules expander.
    /// - Parameters:
    ///   - eventDescription: The event-level description, if any.
    ///   - marketRules: The per-market resolution rules.
    ///   - startsExpanded: Whether the block starts expanded. Defaults to `false` (the
    ///     inline collapsed-by-default look); pass `true` when hosting this in a sheet
    ///     whose whole purpose is showing the rules.
    public init(eventDescription: String?, marketRules: [MarketRule], startsExpanded: Bool = false,
                presentation: Presentation = .card) {
        self.eventDescription = eventDescription
        self.marketRules = marketRules
        self.presentation = presentation
        self._isExpanded = State(initialValue: startsExpanded)
    }

    init(eventDescription: String?, marketRules: [MarketRule], startsExpanded: Bool = false, marketContext: MarketContext?,
         presentation: Presentation = .card) {
        self.init(eventDescription: eventDescription, marketRules: marketRules, startsExpanded: startsExpanded, presentation: presentation)
        self.marketContext = marketContext
    }

    /// Whether there's any content to show (otherwise the block renders nothing).
    private var hasContent: Bool {
        marketContext != nil || (eventDescription?.isEmpty == false) || !marketRules.isEmpty
    }

    public var body: some View {
        if hasContent {
            if presentation == .inline {
                expanderContent
            } else {
                DSCard { expanderContent }
            }
        }
    }

    private var heading: LocalizedStringKey {
        LocalizedStringKey(presentation == .inline || marketContext == nil ? "Rules" : "Market information")
    }

    private var expanderContent: some View {
        VStack(alignment: .leading, spacing: DSLayout.spacing) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 12) {
                    Text(heading).font(DSFont.subheadline.weight(.semibold))
                        .foregroundStyle(DSColor.textPrimary)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(DSColor.textSecondary)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(heading))
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("market.rules.toggle")

            if isExpanded {
                VStack(alignment: .leading, spacing: DSLayout.spacing) {
                    if let marketContext {
                        Picker("Market information", selection: $showsContext) {
                            Text("Rules").tag(false)
                            Text("Market Context").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .simultaneousGesture(TapGesture().onEnded { AppHaptics.emit(.selection) })
                        if showsContext { marketContext }
                    }

                    if !showsContext {
                        rulesContent
                    }
                }
                .transition(.opacity)
            }
        }
    }

    private var rulesContent: some View {
        VStack(alignment: .leading, spacing: DSLayout.spacingMedium) {
            if let eventDescription, !eventDescription.isEmpty {
                translatedRule(eventDescription)
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textSecondary)
            }
            if eventDescription?.isEmpty != false, marketRules.isEmpty {
                Text("Rules are unavailable for this market.")
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textSecondary)
            }
            ForEach(marketRules) { rule in
                VStack(alignment: .leading, spacing: DSLayout.spacingXSmall) {
                    Text(rule.title)
                        .font(DSFont.caption.bold())
                        .foregroundStyle(DSColor.textPrimary)
                    translatedRule(rule.text)
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textSecondary)
                }
            }
        }
    }

    private func translatedRule(_ text: String) -> some View {
        RuleBodyText(original: text, usesChinese: locale.language.languageCode?.identifier == "zh")
    }
}

private struct RuleBodyText: View {
    let original: String
    let usesChinese: Bool
    private var display: String { usesChinese ? MarketRuleLanguage.simplifiedChinese(original) : original }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: display)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if usesChinese, display != original {
                DisclosureGroup("Original rules") {
                    Text(verbatim: original)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .font(.caption)
            }
        }
    }
}

struct MarketContext: View {
    @Environment(\.locale) private var locale
    private let summary: String?
    private let volume: Decimal
    private let liquidity: Decimal
    private let created: Date?
    private let closes: Date?
    private let source: String?

    init(event: Event) {
        summary = event.description
        volume = event.volume
        liquidity = event.liquidity
        created = event.creationDate
        closes = event.endDate ?? event.markets.compactMap(\.endDate).max()
        source = event.resolutionSource
    }

    init(market: Market) {
        summary = market.rules
        volume = market.volume
        liquidity = market.liquidity
        created = nil
        closes = market.endDate
        source = market.resolutionSource
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DSLayout.spacingSmall) {
            if let summary, !summary.isEmpty {
                RuleBodyText(original: summary, usesChinese: locale.language.languageCode?.identifier == "zh")
            }
            LabeledContent("Volume", value: MarketFormatting.compactUSD(volume))
            LabeledContent("Liquidity", value: MarketFormatting.compactUSD(liquidity))
            if let created {
                LabeledContent("Created", value: created.formatted(date: .abbreviated, time: .shortened))
            }
            if let closes {
                LabeledContent("Closes", value: closes.formatted(date: .abbreviated, time: .shortened))
            }
            if let source, !source.isEmpty {
                if let url = URL(string: source), url.scheme == "https", let host = url.host {
                    LabeledContent("Resolution source") {
                        Link(host, destination: url)
                    }
                } else {
                    LabeledContent("Resolution source", value: source)
                }
            }
        }
        .font(DSFont.subheadline)
        .foregroundStyle(DSColor.textSecondary)
    }
}

#if DEBUG
#Preview("Rules expander") {
    ScrollView {
        RulesExpander(
            eventDescription: "This event resolves based on the official FIFA World Cup bracket.",
            marketRules: [
                RulesExpander.MarketRule(id: "1", title: "Argentina",
                                          text: "If Argentina wins, this market resolves \"Yes\". Otherwise \"No\".")
            ]
        )
        .padding()
    }
    .background(DSColor.background)
}
#endif
