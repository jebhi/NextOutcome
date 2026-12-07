import SwiftUI
import DesignSystem
import TradingDomain
import TradingPresentation
import PortfolioPresentation
import MarketsDomain
import MarketsPresentation

/// Pages pushed from the Portfolio header. The header and lists are hosted in separate
/// controllers inside `AccountPager`, so their links route back through `hostedNavigation`.
enum AccountRoute: Hashable {
    case profile, settings
}

struct AccountView: View {
    let isActive: Bool
    let leaderboardViewModel: LeaderboardViewModel
    let onOpenGlobe: () -> Void
    @Environment(\.paperAccount) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.eventDetailLoader) private var eventDetailLoader
    @State private var showsBalance = false
    @State private var route: AccountRoute?
    @State private var positionMetadata: [String: PaperAccountPositionMetadata] = [:]

    private struct PositionMetadataRequest: Hashable {
        let active: Bool
        let instruments: [PaperInstrument]
    }

    private var metadataRequest: PositionMetadataRequest {
        PositionMetadataRequest(active: isActive && scenePhase == .active,
            instruments: (model?.account?.positions ?? []).map(\.instrument)
                .filter { $0.kind == .prediction && $0.eventSlug?.isEmpty == false })
    }

    var body: some View {
        AccountPager(sections: AccountSection.allCases, header: AccountHeader(showsBalance: $showsBalance), refresh: {
            await model?.reload()
            await model?.refreshMarks()
        }) { section in
            switch section {
            case .positions: PaperAccountPositionsList(metadata: positionMetadata)
            case .orders: PaperAccountOrdersList()
            case .history: PaperAccountHistoryList()
            }
        }
        .environment(\.hostedNavigation, HostedNavigationAction { value in
            if let next = value.base as? AccountRoute { route = next }
        })
        .background(DSColor.background)
        // The header row scrolls with the summary, so the root page has no navigation bar.
        // The title still names the back button of pushed pages.
        .navigationTitle("Portfolio")
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $route) { route in
            switch route {
            case .profile: AccountOwnerProfileView()
            case .settings: AppSettingsView(leaderboardViewModel: leaderboardViewModel, onOpenGlobe: onOpenGlobe)
            }
        }
        .sheet(isPresented: $showsBalance) { AccountBalanceDetails().presentationDetents([.medium]) }
        .task(id: metadataRequest) {
            let request = metadataRequest
            let ids = Set(request.instruments.map(\.id))
            positionMetadata = positionMetadata.filter { ids.contains($0.key) }
            guard request.active else { return }
            await refreshPositionMetadata(for: request.instruments)
        }
        .task(id: isActive && scenePhase == .active) {
            guard isActive, scenePhase == .active, let model else { return }
            await model.reload()
            while !Task.isCancelled {
                await model.refreshMarks()
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
    }

    @MainActor private func refreshPositionMetadata(for instruments: [PaperInstrument]) async {
        guard let eventDetailLoader, !instruments.isEmpty else { return }
        let slugs = Set(instruments.compactMap(\.eventSlug)).sorted()
        while !Task.isCancelled {
            for slug in slugs {
                guard !Task.isCancelled else { return }
                // An optional event request can fail while the ledger and quotes remain usable.
                guard let event = try? await eventDetailLoader.execute(slug: slug) else { continue }
                guard !Task.isCancelled else { return }
                let fetchedAt = Date.now
                let result = event.initialResult
                let ended = event.isEnded || result?.ended == true
                let phase = [result?.period, result?.elapsed].compactMap { $0 }
                    .filter { !$0.isEmpty }.joined(separator: " ")
                let symbols = event.tags.map { TopicSymbol.name(for: $0.slug) }
                let symbol = symbols.first { $0 != "tag" && $0 != "sportscourt" }
                    ?? symbols.first { $0 != "tag" } ?? "chart.xyaxis.line"
                for instrument in instruments where instrument.eventSlug == slug {
                    // The CLOB outcome id identifies the held side, including non-binary markets.
                    guard let market = event.markets.first(where: {
                        $0.outcomes.contains { $0.id == instrument.assetID }
                    }), let outcome = market.outcomes.first(where: { $0.id == instrument.assetID }) else { continue }
                    positionMetadata[instrument.id] = PaperAccountPositionMetadata(
                        eventTitle: event.title, outcome: outcome.title, symbolName: symbol,
                        artworkURL: market.iconURL ?? market.imageURL ?? event.imageURL,
                        startDate: event.gameStartTime ?? market.eventStartTime,
                        endDate: market.endDate ?? event.endDate,
                        score: result?.score,
                        phase: phase.isEmpty ? nil : phase,
                        isLive: !ended && (result?.live == true || event.isLive), isEnded: ended,
                        fetchedAt: fetchedAt)
                }
            }
            do { try await Task.sleep(for: .seconds(120)) } catch { return }
        }
    }
}

/// The scrolling Portfolio header: profile and settings row, then the funds summary.
/// Deposit, withdraw and promotions are left out because the account is simulated.
private struct AccountHeader: View {
    @Binding var showsBalance: Bool
    @Environment(\.paperAccount) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AccountTopBar()
            AccountSummaryContent(equity: model?.equityUSD, basis: model?.account?.depositedUSD,
                                  cash: model?.account?.cashUSD, message: model?.errorMessage ?? model?.riskMonitoringMessage,
                                  showBalance: { showsBalance = true })
        }
    }
}

/// Avatar, page title and a circular settings button in a 52 pt row.
private struct AccountTopBar: View {
    @ScaledMetric(relativeTo: .title3) private var titleSize: CGFloat = 20

    var body: some View {
        // The 40 pt avatar sits in a 44 pt touch frame; 12 pt spacing keeps the title 16 pt from the avatar.
        HStack(spacing: 12) {
            HostedNavigationLink(value: AccountRoute.profile) {
                ProfileAvatar(url: nil, size: 40)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Public profile"))
            .accessibilityIdentifier("account.profile")
            Text("Portfolio")
                .font(.system(size: titleSize, weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            HostedNavigationLink(value: AccountRoute.settings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 44, height: 44)
                    .background(DSColor.surface, in: Circle())
                    .overlay { Circle().strokeBorder(DSColor.separator, lineWidth: 0.75) }
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Settings"))
            .accessibilityIdentifier("account.settings")
        }
        .foregroundStyle(DSColor.textPrimary)
        .padding(.horizontal, 20)
        .frame(minHeight: 52)
    }
}

private struct AccountSummaryContent: View {
    let equity: Decimal?
    let basis: Decimal?
    let cash: Decimal?
    let message: String?
    let showBalance: () -> Void
    @Environment(\.locale) private var locale
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize: CGFloat = 36
    @ScaledMetric(relativeTo: .largeTitle) private var amountLineHeight: CGFloat = 39
    @ScaledMetric(relativeTo: .subheadline) private var labelSize: CGFloat = 15

    var body: some View {
        let pnl = equity.flatMap { value in basis.map { value - $0 } }
        let rate = basis.flatMap { base in base > 0 ? pnl.map { $0 / base } : nil }
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(equity.map { $0.formatted(.currency(code: "USD").locale(locale)) } ?? "—")
                    .font(.system(size: amountSize, weight: .heavy).width(.condensed)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.55)
                    .contentTransition(.numericText()).frame(minHeight: amountLineHeight)
                    .accessibilityLabel("Estimated equity")
                    .accessibilityValue(equity.map { $0.formatted(.currency(code: "USD").locale(locale)) } ?? "—")
                if let pnl {
                    // Signed amount, then the unsigned share of the funded basis, e.g. "-$2.01 (10.3%)".
                    HStack(spacing: 4) {
                        Text(pnl.formatted(.currency(code: "USD").sign(strategy: .always()).locale(locale)))
                        if let rate { Text(verbatim: "(\(abs(rate).formatted(.percent.precision(.fractionLength(1)).locale(locale))))") }
                    }
                    .font(.system(size: labelSize, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(pnl >= 0 ? DSColor.accountGain : DSColor.accountLoss)
                    .contentTransition(.numericText()).frame(minHeight: 20)
                    .accessibilityElement(children: .combine)
                } else if cash != nil {
                    Text("Waiting for current quotes").font(.system(size: labelSize)).foregroundStyle(DSColor.textSecondary)
                } else if message == nil {
                    ProgressView().controlSize(.small).frame(minHeight: 20)
                }
            }
            .padding(.horizontal, 20)
            .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85), value: equity)

            Button(action: showBalance) {
                HStack(spacing: 8) {
                    Text("Available to trade").font(.system(size: labelSize)).foregroundStyle(DSColor.textSecondary)
                    Spacer(minLength: 4)
                    Text(cash?.formatted(.currency(code: "USD").locale(locale)) ?? "—")
                        .font(.system(size: labelSize, weight: .semibold)).monospacedDigit()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 15, weight: .medium)).foregroundStyle(DSColor.textSecondary)
                        .frame(width: 20, alignment: .trailing)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 20).padding(.horizontal, 20).padding(.vertical, 16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(cash == nil)
            .overlay(alignment: .top) { hairline }
            .overlay(alignment: .bottom) { hairline }
            if let message {
                Text(LocalizedStringKey(message)).font(.footnote).foregroundStyle(DSColor.negative).padding(.horizontal, 20)
            }
        }
        .foregroundStyle(DSColor.textPrimary)
        .padding(.top, 16)
        .padding(.bottom, 16)
    }

    private var hairline: some View {
        Rectangle().fill(DSColor.separator).frame(height: 1 / max(1, displayScale)).accessibilityHidden(true)
    }
}

#if DEBUG
private struct AccountSummaryPreviews: PreviewProvider {
    static var previews: some View {
        Group {
            AccountSummaryContent(equity: 10_086, basis: 10_000, cash: 9_400, message: nil, showBalance: {})
                .previewDisplayName("盈利")
            AccountSummaryContent(equity: 9_934, basis: 10_000, cash: 9_400, message: nil, showBalance: {})
                .previewDisplayName("亏损")
            AccountSummaryContent(equity: 0, basis: 10_000, cash: 0, message: nil, showBalance: {})
                .previewDisplayName("余额为零")
            AccountSummaryContent(equity: nil, basis: 10_000, cash: 9_400, message: nil, showBalance: {})
                .previewDisplayName("等待持仓报价")
            AccountSummaryContent(equity: nil, basis: nil, cash: nil, message: nil, showBalance: {})
                .previewDisplayName("读取账本")
        }
        .environment(\.locale, Locale(identifier: "zh-Hans"))
        .preferredColorScheme(.dark).background(DSColor.background).previewLayout(.sizeThatFits)
    }
}
#endif

private struct AccountBalanceDetails: View {
    @Environment(\.paperAccount) private var model
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                if let account = model?.account {
                    LabeledContent("Simulated cash") { Text(account.cashUSD, format: .currency(code: "USD")) }
                    LabeledContent("Realized P&L") { Text(account.realizedPnL, format: .currency(code: "USD")) }
                    LabeledContent("Unrealized P&L") {
                        if let pnl = model?.unrealizedPnLUSD { Text(pnl, format: .currency(code: "USD")) }
                        else { Text("Waiting for current quotes") }
                    }
                }
            }.navigationTitle("Balance details").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
