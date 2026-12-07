import SwiftUI
import TradingDomain
import DesignSystem

public enum PaperAccountPositionsSort: String, CaseIterable, Identifiable {
    case endingSoon, mostRecent, largestReturn, value
    public var id: String { rawValue }
}

public enum PaperAccountPositionsFilter: String, CaseIterable, Identifiable {
    case all, combos, singles
    public var id: String { rawValue }
}

/// Public event information for display, separate from the persisted simulated ledger.
public struct PaperAccountPositionMetadata: Equatable {
    public let eventTitle: String
    public let outcome: String
    public let symbolName: String
    public let artworkURL: URL?
    public let startDate: Date?
    public let endDate: Date?
    public let score: String?
    public let phase: String?
    public let isLive: Bool
    public let isEnded: Bool
    public let fetchedAt: Date

    public init(eventTitle: String, outcome: String, symbolName: String,
                artworkURL: URL?, startDate: Date?, endDate: Date?,
                score: String? = nil, phase: String? = nil,
                isLive: Bool = false, isEnded: Bool = false, fetchedAt: Date = .now) {
        self.eventTitle = eventTitle
        self.outcome = outcome
        self.symbolName = symbolName
        self.artworkURL = artworkURL
        self.startDate = startDate
        self.endDate = endDate
        self.score = score
        self.phase = phase
        self.isLive = isLive
        self.isEnded = isEnded
        self.fetchedAt = fetchedAt
    }
}

public struct PaperAccountPositionPreviewItem: Identifiable, Equatable {
    public let id: String
    public let position: PaperPosition
    public let mark: Decimal?
    public let lastActivity: Date?
    public let comboID: String?
    public let comboTitle: String?
    public let artworkURL: URL?
    public let endDate: Date?
    public let metadata: PaperAccountPositionMetadata?

    public init(position: PaperPosition, mark: Decimal? = nil, lastActivity: Date? = nil,
                comboID: String? = nil, comboTitle: String? = nil, artworkURL: URL? = nil,
                endDate: Date? = nil, metadata: PaperAccountPositionMetadata? = nil) {
        id = position.id
        self.position = position
        self.mark = mark
        self.lastActivity = lastActivity
        self.comboID = comboID
        self.comboTitle = comboTitle
        self.artworkURL = artworkURL ?? metadata?.artworkURL
        self.endDate = endDate ?? metadata?.endDate
        self.metadata = metadata
    }
}

public struct PaperAccountPositionsList: View {
    public var onBuyMore: ((PaperPosition) -> Void)?
    public var previewItems: [PaperAccountPositionPreviewItem]?
    public var previewFooter: PaperAccountListStatus?
    public var metadata: [String: PaperAccountPositionMetadata]
    @Environment(\.paperAccount) private var model
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var sort: PaperAccountPositionsSort = .mostRecent
    @State private var filter: PaperAccountPositionsFilter = .all
    @State private var closingPositionID: String?
    @State private var actionError: String?
    @State private var showsSortFilter = false

    public init(previewItems: [PaperAccountPositionPreviewItem]? = nil,
                previewFooter: PaperAccountListStatus? = nil,
                metadata: [String: PaperAccountPositionMetadata] = [:],
                onBuyMore: ((PaperPosition) -> Void)? = nil) {
        self.previewItems = previewItems
        self.previewFooter = previewFooter
        self.metadata = metadata
        self.onBuyMore = onBuyMore
    }

    private var strings: PaperAccountListStrings { PaperAccountListStrings(locale) }

    private var positions: [PaperAccountPositionPreviewItem] {
        if let previewItems { return previewItems }
        guard let account = model?.account else { return [] }
        var latestByPosition: [String: Date] = [:]
        for fill in account.fills {
            let id = fill.instrument.id
            latestByPosition[id] = max(latestByPosition[id] ?? .distantPast, fill.date)
        }
        return account.positions.map { position in
            return PaperAccountPositionPreviewItem(position: position,
                mark: model?.currentMark(position.id), lastActivity: latestByPosition[position.id],
                metadata: metadata[position.id])
        }
    }

    private var filteredPositions: [PaperAccountPositionPreviewItem] {
        positions.filter { item in
            switch filter {
            case .all: true
            case .combos: item.comboID != nil
            case .singles: item.comboID == nil
            }
        }
    }

    private func sortedPositions(_ filtered: [PaperAccountPositionPreviewItem],
                                 by effectiveSort: PaperAccountPositionsSort) -> [PaperAccountPositionPreviewItem] {
        switch effectiveSort {
        case .endingSoon:
            return filtered.enumerated().sorted {
                let lhs = $0.element.endDate ?? .distantFuture
                let rhs = $1.element.endDate ?? .distantFuture
                return lhs == rhs ? $0.offset < $1.offset : lhs < rhs
            }.map(\.element)
        case .mostRecent:
            return filtered.enumerated().sorted {
                let lhs = $0.element.lastActivity ?? .distantPast
                let rhs = $1.element.lastActivity ?? .distantPast
                return lhs == rhs ? $0.offset < $1.offset : lhs > rhs
            }.map(\.element)
        case .largestReturn:
            return filtered.enumerated().sorted {
                let lhsItem = $0.element
                let rhsItem = $1.element
                let lhsReturn = lhsItem.mark.map { lhsItem.position.unrealizedPnL(at: $0) }
                let rhsReturn = rhsItem.mark.map { rhsItem.position.unrealizedPnL(at: $0) }
                guard let lhsReturn else { return false }
                guard let rhsReturn else { return true }
                return lhsReturn == rhsReturn ? $0.offset < $1.offset : lhsReturn > rhsReturn
            }.map(\.element)
        case .value:
            return filtered.enumerated().sorted {
                let lhsItem = $0.element
                let rhsItem = $1.element
                let lhsValue = lhsItem.mark.map { lhsItem.position.equity(at: $0) }
                let rhsValue = rhsItem.mark.map { rhsItem.position.equity(at: $0) }
                guard let lhsValue else { return false }
                guard let rhsValue else { return true }
                return lhsValue == rhsValue ? $0.offset < $1.offset : lhsValue > rhsValue
            }.map(\.element)
        }
    }

    public var body: some View {
        let filtered = filteredPositions
        let offersEndingSoon = filtered.contains { $0.endDate != nil }
        let availableSort = sort == .endingSoon && !offersEndingSoon ? .mostRecent : sort
        let rows = sortedPositions(filtered, by: availableSort)
        VStack(alignment: .leading, spacing: 0) {
            positionsHeader(count: rows.count)
            if !rows.isEmpty {
                VStack(spacing: 15) {
                    ForEach(rows) { item in
                        PaperAccountPositionRow(item: item, strings: strings,
                            onBuyMore: onBuyMore.map { action in { action(item.position) } },
                            onCashOut: { closingPositionID = item.id })
                    }
                }
                .padding(.horizontal, 20)
            }
            positionsFooter(hasRows: !rows.isEmpty)
        }
        .foregroundStyle(DSColor.textPrimary)
        .onChange(of: offersEndingSoon) { _, available in
            if !available, sort == .endingSoon { sort = .mostRecent }
        }
        .sheet(isPresented: $showsSortFilter) {
            PaperAccountPositionsSortFilterSheet(sort: $sort, filter: $filter,
                offersEndingSoon: offersEndingSoon, strings: strings)
                .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [
                    .height(PaperAccountPositionsSortFilterSheet.height(offersEndingSoon: offersEndingSoon))
                ])
                .presentationDragIndicator(.visible)
        }
        .confirmationDialog(strings["positions.cashOut.confirm"],
            isPresented: Binding(get: { closingPositionID != nil }, set: { if !$0 { closingPositionID = nil } }),
            titleVisibility: .visible, presenting: closingPositionID) { id in
                Button(strings["positions.cashOut"], role: .destructive) {
                    closingPositionID = nil
                    guard let model else { return }
                    Task {
                        actionError = nil
                        do {
                            _ = try await model.sell(id)
                        } catch {
                            actionError = error.localizedDescription
                        }
                    }
                }
            } message: { _ in Text(strings["positions.cashOut.detail"]) }
    }

    private func positionsHeader(count: Int) -> some View {
        HStack(alignment: .center, spacing: 4) {
            Text(strings["positions.current"])
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text("\(count)")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(DSColor.surfaceElevated, in: Capsule())
            Spacer(minLength: 4)
            let hasCustomFilter = sort != .mostRecent || filter != .all
            Button {
                showsSortFilter = true
            } label: {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(hasCustomFilter ? DSColor.accent : DSColor.textPrimary)
                    .frame(width: 36, height: 36)
                    .background(DSColor.surface, in: Circle())
                    .overlay { Circle().strokeBorder(hasCustomFilter ? DSColor.accent.opacity(0.45) : DSColor.separator, lineWidth: 0.75) }
                    .overlay(alignment: .topTrailing) {
                        if hasCustomFilter {
                            Circle()
                                .fill(DSColor.accent)
                                .frame(width: 7, height: 7)
                                .offset(x: -1, y: 1)
                        }
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(strings["positions.sortFilter"])
            .accessibilityIdentifier("account.positions.sort-filter")
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .frame(minHeight: 60)
    }

    @ViewBuilder private func positionsFooter(hasRows: Bool) -> some View {
        let status = previewFooter ?? PaperAccountListStatus(model: model, hasRows: hasRows)
        switch status {
        case .none:
            EmptyView()
        case .loading:
            VStack(spacing: 0) {
                PaperAccountListSkeleton(inset: 20, iconSize: 44, rowHeight: 64, showsTrailing: false)
                PaperAccountListSkeleton(inset: 20, iconSize: 44, rowHeight: 64, showsTrailing: false)
                PaperAccountListSkeleton(inset: 20, iconSize: 44, rowHeight: 64, showsTrailing: false)
            }
            .padding(.top, 4)
            .frame(height: 200, alignment: .top)
        case .error(let message):
            PaperAccountListMessage(text: strings.message(message), color: DSColor.negative, top: 50, bottom: 0)
                .frame(height: 200, alignment: .top)
        case .empty:
            if filter == .combos, !positions.isEmpty {
                PaperAccountListMessage(text: strings["positions.combos.unavailable"], top: 50, bottom: 0)
                    .frame(height: 200, alignment: .top)
            } else {
                PaperAccountListMessage(text: strings["positions.empty"], top: 50, bottom: 0)
                    .frame(height: 200, alignment: .top)
            }
        case .retained(let message), .retainedEmpty(let message):
            PaperAccountListMessage(text: message, top: 50, bottom: 0)
                .frame(height: 200, alignment: .top)
        }
        if let actionError, !actionError.isEmpty {
            PaperAccountListMessage(text: strings.message(actionError), color: DSColor.negative, top: 8, bottom: 8)
        }
    }
}

private struct PaperAccountPositionRow: View {
    let item: PaperAccountPositionPreviewItem
    let strings: PaperAccountListStrings
    let onBuyMore: (() -> Void)?
    let onCashOut: () -> Void
    @Environment(\.paperAccount) private var model
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) private var titleSize: CGFloat = 15
    @ScaledMetric(relativeTo: .subheadline) private var detailSize: CGFloat = 14
    @ScaledMetric(relativeTo: .footnote) private var captionSize: CGFloat = 13
    @ScaledMetric(relativeTo: .body) private var amountSize: CGFloat = 16

    private var position: PaperPosition { item.position }
    private var mark: Decimal? { item.mark }
    private var value: Decimal? { mark.map { position.equity(at: $0) } }
    private var pnl: Decimal? { mark.map(position.unrealizedPnL(at:)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            eventHeader
                .padding(.horizontal, 12)
                .padding(.top, 12)
            HStack(alignment: .center, spacing: 12) {
                PaperAccountListArtwork(size: 42, symbol: "chart.xyaxis.line", url: item.artworkURL)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: item.comboTitle ?? position.instrument.title)
                        .font(.system(size: titleSize, weight: .semibold))
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    Text(verbatim: subtitle)
                        .font(.system(size: detailSize))
                        .foregroundStyle(DSColor.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 14)
            GeometryReader { geometry in
                Path { path in
                    path.move(to: .zero)
                    path.addLine(to: CGPoint(x: geometry.size.width, y: 0))
                }
                .stroke(DSColor.separator, style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            }
            .frame(height: 1)
            .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 16) {
                    costMetric
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minWidth: 70, alignment: .leading)
                    currentMetric.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    cashOutButton.fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 12) {
                    costMetric
                    currentMetric
                    cashOutButton.frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            if let onBuyMore {
                Button(action: onBuyMore) {
                    Text(strings["positions.buyMore"])
                        .font(.system(size: detailSize, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
            }
        }
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private var eventHeader: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: item.metadata?.symbolName ?? "chart.xyaxis.line")
                .accessibilityHidden(true)
            Text(verbatim: item.metadata?.eventTitle ?? strings[position.instrument.kind == .perpetual
                ? "positions.perpetual" : "positions.prediction"])
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            Spacer(minLength: 4)
            if let metadata = item.metadata {
                TimelineView(.periodic(from: .now, by: 15)) { context in
                    eventStatus(metadata, at: context.date)
                }
            }
        }
        .font(.system(size: captionSize))
        .foregroundStyle(DSColor.textSecondary)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func eventStatus(_ metadata: PaperAccountPositionMetadata, at now: Date) -> some View {
        // A failed refresh must not leave an old in-play score presented as live.
        if metadata.isEnded || (metadata.isLive && now.timeIntervalSince(metadata.fetchedAt) <= 60) {
            HStack(spacing: 4) {
                if metadata.isLive {
                    Circle().fill(DSColor.positive).frame(width: 4, height: 4).accessibilityHidden(true)
                }
                if metadata.isEnded { Text(strings["positions.final"]) }
                else if let phase = metadata.phase { Text(verbatim: phase) }
                else { Text(strings["positions.live"]) }
                if let score = metadata.score { Text(verbatim: score).monospacedDigit() }
            }
            .lineLimit(1)
            .accessibilityLabel([metadata.isEnded ? strings["positions.final"] : strings["positions.live"],
                                 metadata.phase, metadata.score].compactMap { $0 }.joined(separator: ", "))
        } else if !metadata.isLive, let date = metadata.startDate ?? metadata.endDate, date > now {
            Text(date, format: .dateTime.month(.abbreviated).day().hour().minute().locale(strings.locale))
                .lineLimit(1)
        }
    }

    private var costMetric: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(strings["positions.cost"])
                .font(.system(size: captionSize)).foregroundStyle(DSColor.textSecondary)
            Text(strings.money(position.costUSD))
                .font(.system(size: amountSize, weight: .medium)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private var currentMetric: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(currentLabel)
                .font(.system(size: captionSize)).foregroundStyle(DSColor.textSecondary)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    currentValue
                    currentPnL
                }
                VStack(alignment: .leading, spacing: 4) {
                    currentValue
                    currentPnL
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var currentValue: some View {
        Text(value.map { strings.money($0) } ?? "—")
            .font(.system(size: amountSize, weight: .medium)).monospacedDigit()
    }

    private var currentPnL: some View {
        Text(pnl.map { strings.money($0, signed: true) } ?? strings["positions.waitingQuote"])
            .font(.system(size: detailSize)).monospacedDigit().foregroundStyle(DSColor.textSecondary)
    }

    private var cashOutButton: some View {
        Button(action: onCashOut) {
            Text(strings["positions.cashOut"])
                .font(.system(size: detailSize, weight: .medium))
                .padding(.horizontal, 14)
                .frame(minHeight: 40)
                .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(DSColor.separator, lineWidth: 1) }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model?.isBusy == true || model?.account == nil)
        .accessibilityLabel(strings.format("positions.cashOut.label", position.instrument.title))
    }

    private var currentLabel: String {
        guard position.instrument.kind == .prediction, let mark else { return strings["positions.value.current"] }
        return strings.format("positions.value.probability", probability(mark))
    }

    private var subtitle: String {
        let outcome = strings.message(item.metadata?.outcome ?? position.instrument.outcome)
        if position.instrument.kind == .perpetual {
            let direction = position.perpetual.map {
                strings.format("history.perpetual", outcome, $0.leverage)
            } ?? outcome
            return "\(direction) · \(strings.money(position.averagePrice))"
        }
        return strings.format("positions.prediction.detail", outcome, probability(position.averagePrice), strings.money(position.quantity))
    }

    private func probability(_ price: Decimal) -> String {
        let style = Decimal.FormatStyle.Percent(locale: strings.locale).precision(.fractionLength(0...1))
        let lower = Decimal(1) / 1_000
        let upper = 1 - lower
        if price > 0, price < lower { return "<" + lower.formatted(style) }
        if price < 1, price > upper { return ">" + upper.formatted(style) }
        return price.formatted(style)
    }
}

private struct PaperAccountPositionsSortFilterSheet: View {
    private static let headerBarHeight: CGFloat = 62
    private static let sectionTitleHeight: CGFloat = 28
    private static let rowHeight: CGFloat = 52
    private static let filterCardHeight: CGFloat = 68

    @Binding var sort: PaperAccountPositionsSort
    @Binding var filter: PaperAccountPositionsFilter
    let offersEndingSoon: Bool
    let strings: PaperAccountListStrings
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .subheadline) private var headingSize: CGFloat = 13
    @ScaledMetric(relativeTo: .body) private var rowSize: CGFloat = 15

    static func height(offersEndingSoon: Bool) -> CGFloat {
        let sortRows = offersEndingSoon ? PaperAccountPositionsSort.allCases.count : PaperAccountPositionsSort.allCases.count - 1
        return headerBarHeight + (2 * sectionTitleHeight) + CGFloat(sortRows) * rowHeight + filterCardHeight + 56
    }

    private var hasCustomSelection: Bool {
        sort != .mostRecent || filter != .all
    }

    private var sortOptions: [PaperAccountPositionsSort] {
        PaperAccountPositionsSort.allCases.filter { $0 != .endingSoon || offersEndingSoon }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(strings["positions.sortFilter"])
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(DSColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if hasCustomSelection {
                    Button {
                        sort = .mostRecent
                        filter = .all
                    } label: {
                        Text(strings["positions.reset"])
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(DSColor.accent)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(DSColor.surface, in: Capsule())
                            .overlay { Capsule().strokeBorder(DSColor.separator, lineWidth: 0.75) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("account.positions.sort-filter.reset")
                }
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DSColor.textSecondary)
                        .frame(width: 32, height: 32)
                        .background(DSColor.surface, in: Circle())
                        .overlay { Circle().strokeBorder(DSColor.separator, lineWidth: 0.75) }
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(strings["positions.done"])
                .accessibilityIdentifier("account.positions.sort-filter.close")
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 6)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(strings["positions.filter"])
                            .font(.system(size: headingSize, weight: .semibold))
                            .foregroundStyle(DSColor.textSecondary)
                            .padding(.horizontal, 4)
                            .accessibilityAddTraits(.isHeader)
                        HStack(spacing: 8) {
                            ForEach(PaperAccountPositionsFilter.allCases) { option in
                                let selected = filter == option
                                Button {
                                    filter = option
                                } label: {
                                    Text(strings["positions.filter.\(option.rawValue)"])
                                        .font(.system(size: 14, weight: selected ? .semibold : .medium))
                                        .foregroundStyle(selected ? .white : DSColor.textPrimary)
                                        .frame(maxWidth: .infinity)
                                        .frame(minHeight: 40)
                                        .background(selected ? DSColor.accent : DSColor.surfaceElevated, in: Capsule())
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                            }
                        }
                        .padding(8)
                        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(DSColor.separator, lineWidth: 0.75) }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text(strings["positions.sort"])
                            .font(.system(size: headingSize, weight: .semibold))
                            .foregroundStyle(DSColor.textSecondary)
                            .padding(.horizontal, 4)
                            .accessibilityAddTraits(.isHeader)
                        VStack(spacing: 0) {
                            ForEach(Array(sortOptions.enumerated()), id: \.element.id) { index, option in
                                let selected = sort == option
                                Button {
                                    sort = option
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: sortSymbol(for: option))
                                            .font(.system(size: 15, weight: .medium))
                                            .foregroundStyle(selected ? DSColor.accent : DSColor.textSecondary)
                                            .frame(width: 24)
                                        Text(strings["positions.sort.\(option.rawValue)"])
                                            .font(.system(size: rowSize, weight: selected ? .semibold : .regular))
                                            .foregroundStyle(DSColor.textPrimary)
                                        Spacer()
                                        if selected {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.system(size: 18, weight: .semibold))
                                                .foregroundStyle(DSColor.accent)
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: Self.rowHeight)
                                    .background(selected ? DSColor.accent.opacity(0.08) : Color.clear)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                                if index < sortOptions.count - 1 {
                                    PaperAccountListLine().padding(.horizontal, 16)
                                }
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(DSColor.separator, lineWidth: 0.75) }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 6)
                .padding(.bottom, 24)
            }
        }
        .background(DSColor.background)
    }

    private func sortSymbol(for option: PaperAccountPositionsSort) -> String {
        switch option {
        case .endingSoon: return "clock"
        case .mostRecent: return "arrow.clockwise"
        case .largestReturn: return "chart.line.uptrend.xyaxis"
        case .value: return "dollarsign.circle"
        }
    }
}
