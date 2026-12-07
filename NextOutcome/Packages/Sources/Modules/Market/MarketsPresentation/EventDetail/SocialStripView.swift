import SwiftUI
import MarketsDomain
import SharedDomain
import DesignSystem

private struct DiscussionProfileDestinationKey: EnvironmentKey {
    static let defaultValue: (@MainActor (String) -> AnyView?)? = nil
}

public extension EnvironmentValues {
    var discussionProfileDestination: (@MainActor (String) -> AnyView?)? {
        get { self[DiscussionProfileDestinationKey.self] }
        set { self[DiscussionProfileDestinationKey.self] = newValue }
    }
}

/// The Comments · Top Holders · Positions · Activity strip below an event's rules.
public struct SocialStripView: View {
    /// The view model driving the tabs and their lazy loading.
    private let viewModel: SocialStripViewModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isHomeFeedActive) private var isActive
    @State private var activeModel: SocialStripViewModel?

    /// Creates the view.
    /// - Parameter viewModel: The social-strip view model.
    public init(viewModel: SocialStripViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DSLayout.spacing) {
            tabStrip
            filterRow
            content
        }
        .task(id: "\(ObjectIdentifier(viewModel)):\(viewModel.selectedTab.rawValue):\(scenePhase == .active):\(isActive)") {
            if let activeModel, activeModel !== viewModel {
                activeModel.stopActivityPolling()
                activeModel.cancelCommentRequests()
                self.activeModel = nil
            }
            guard scenePhase == .active, isActive else {
                activeModel?.stopActivityPolling()
                activeModel?.cancelCommentRequests()
                return
            }
            activeModel = viewModel
            let selectedTab = viewModel.selectedTab
            if selectedTab != .comments { viewModel.cancelCommentRequests() }
            if selectedTab != .activity { viewModel.stopActivityPolling() }
            await viewModel.loadIfNeeded(selectedTab)
            guard !Task.isCancelled, scenePhase == .active, isActive,
                  viewModel.selectedTab == selectedTab else { return }
            if selectedTab == .activity {
                viewModel.startActivityPolling()
            }
        }
        .onDisappear {
            activeModel?.stopActivityPolling()
            activeModel?.cancelCommentRequests()
        }
    }

    /// The chip row of tab titles.
    private var tabStrip: some View {
        ChipRow(items: SocialTab.allCases.map(\.title), selection: selectionBinding)
    }

    /// Bridges the chip row's `Int` selection to the view model's `SocialTab`.
    private var selectionBinding: Binding<Int> {
        Binding(
            get: { SocialTab.allCases.firstIndex(of: viewModel.selectedTab) ?? 0 },
            set: { index in
                guard SocialTab.allCases.indices.contains(index) else { return }
                viewModel.selectedTab = SocialTab.allCases[index]
            }
        )
    }

    /// The per-tab filter controls shown above the tab's content.
    private var filterRow: some View {
        SocialFilterDropdownRow(viewModel: viewModel)
    }

    /// The body for the selected tab (comments/holders/positions/activity).
    @ViewBuilder
    private var content: some View {
        switch viewModel.selectedTab {
        case .comments:
            DiscussionComments(viewModel: viewModel)
        case .holders:
            HoldersTabContent(state: viewModel.holdersState) { await viewModel.retry(.holders) }
        case .positions:
            MarketPositionsView(viewModel: viewModel)
        case .activity:
            ActivityTabContent(trades: viewModel.visibleActivityTrades, state: viewModel.activityState) { await viewModel.retry(.activity) }
        }
    }
}

// MARK: - Social Strip Bottom Sheet

/// Enhanced bottom sheet for Comments · Top Holders · Positions · Activity.
/// Keeps the sheet header, tab switcher, and filter controls pinned at the top while the content area scrolls smoothly underneath.
public struct SocialStripSheet: View {
    @State private var viewModel: SocialStripViewModel
    @Environment(\.scenePhase) private var scenePhase
    private let title: String?

    /// Creates the social strip sheet.
    /// - Parameters:
    ///   - viewModel: The social strip view model.
    ///   - title: An optional title shown at the top of the sheet.
    public init(viewModel: SocialStripViewModel, title: String? = nil) {
        self._viewModel = State(initialValue: viewModel)
        self.title = title
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Sheet Header with Title
            HStack(spacing: DSLayout.spacingSmall) {
                Text(title ?? "Discussion & Activity")
                    .font(DSFont.headline)
                    .foregroundStyle(DSColor.textPrimary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, DSLayout.margin)
            .padding(.top, DSLayout.spacingLarge)
            .padding(.bottom, DSLayout.spacingSmall)

            // Pinned Tab Bar & Filter Controls
            VStack(alignment: .leading, spacing: DSLayout.spacingSmall) {
                tabStrip
                filterRow
            }
            .padding(.horizontal, DSLayout.margin)
            .padding(.bottom, DSLayout.spacingSmall)

            Divider().overlay(DSColor.separator)

            // Inner Scrollable Content Area
            ScrollView {
                content
                    .padding(DSLayout.margin)
            }
        }
        .background(DSColor.background.ignoresSafeArea())
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        .task(id: "\(viewModel.selectedTab.rawValue):\(scenePhase == .active)") {
            guard scenePhase == .active else { viewModel.stopActivityPolling(); viewModel.cancelCommentRequests(); return }
            if viewModel.selectedTab != .comments { viewModel.cancelCommentRequests() }
            await viewModel.loadIfNeeded(viewModel.selectedTab)
            guard !Task.isCancelled, scenePhase == .active else { return }
            if viewModel.selectedTab == .activity {
                viewModel.startActivityPolling()
            } else {
                viewModel.stopActivityPolling()
            }
        }
        .onDisappear { viewModel.stopActivityPolling(); viewModel.cancelCommentRequests() }
    }

    /// The chip row of tab titles.
    private var tabStrip: some View {
        ChipRow(items: SocialTab.allCases.map(\.title), selection: selectionBinding)
    }

    /// Bridges the chip row's `Int` selection to the view model's `SocialTab`.
    private var selectionBinding: Binding<Int> {
        Binding(
            get: { SocialTab.allCases.firstIndex(of: viewModel.selectedTab) ?? 0 },
            set: { index in
                guard SocialTab.allCases.indices.contains(index) else { return }
                viewModel.selectedTab = SocialTab.allCases[index]
            }
        )
    }

    /// The per-tab filter controls shown above the tab's content.
    private var filterRow: some View {
        SocialFilterDropdownRow(viewModel: viewModel)
    }

    /// The body for the selected tab inside the sheet.
    @ViewBuilder
    private var content: some View {
        switch viewModel.selectedTab {
        case .comments:
            DiscussionComments(viewModel: viewModel)
        case .holders:
            HoldersTabContent(state: viewModel.holdersState) { await viewModel.retry(.holders) }
        case .positions:
            MarketPositionsView(viewModel: viewModel)
        case .activity:
            ActivityTabContent(trades: viewModel.visibleActivityTrades, state: viewModel.activityState) { await viewModel.retry(.activity) }
        }
    }
}

private struct SocialFilterDropdownRow: View {
    @Bindable var viewModel: SocialStripViewModel
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                switch viewModel.selectedTab {
                case .comments:
                    SocialCommentFilterControls(viewModel: viewModel)
                case .holders:
                    if !viewModel.candidates.isEmpty {
                        FilterDropdown("Market", options: viewModel.candidates.map { .init(id: $0.id, title: $0.title) },
                                       selected: Set([viewModel.selectedCandidateID ?? viewModel.candidates.first?.id].compactMap { $0 })) { viewModel.selectedCandidateID = $0 }
                    }
                case .positions:
                    EmptyView()
                case .activity:
                    if !viewModel.candidates.isEmpty {
                        FilterDropdown("Market", options: [.init(id: nil as String?, title: "All")] + viewModel.candidates.map { .init(id: Optional($0.id), title: $0.title) },
                                       selected: Set([viewModel.selectedActivityCandidateID])) { viewModel.selectedActivityCandidateID = $0 }
                    }
                    FilterDropdown("Min amount", options: ActivityMinAmount.allCases.map { .init(id: $0.title, title: $0.title) },
                                   selected: Set([viewModel.activityMinAmount.title])) { title in
                        if let value = ActivityMinAmount.allCases.first(where: { $0.title == title }) { viewModel.activityMinAmount = value }
                    }
                    Label("Live", systemImage: "circle.fill").font(.caption).foregroundStyle(DSColor.negative)
                }
            }
        }
    }
}

struct SocialCommentFilterControls: View {
    @Bindable var viewModel: SocialStripViewModel

    var body: some View {
        HStack(spacing: 8) {
            FilterDropdown("Sort", options: [.init(id: "newest", title: "Newest"), .init(id: "liked", title: "Most liked")],
                           selected: Set([viewModel.commentSort == .newest ? "newest" : "liked"])) { id in
                viewModel.commentSort = id == "newest" ? .newest : .mostLiked
            }
            CheckboxFilters("Comments", items: [.init(id: "holders", title: "Holders")],
                            selected: viewModel.commentsHoldersOnly ? Set(["holders"]) : []) { _ in
                viewModel.commentsHoldersOnly.toggle()
            }
        }
    }
}


// MARK: - Comments

struct DiscussionComments: View {
    let viewModel: SocialStripViewModel
    private let emptyContent: AnyView?
    private let showsReplyThreads: Bool
    private var isLoading: Bool { if case .loading = viewModel.commentsState { return true }; return false }

    init(viewModel: SocialStripViewModel, emptyContent: AnyView? = nil, showsReplyThreads: Bool = false) {
        self.viewModel = viewModel
        self.emptyContent = emptyContent
        self.showsReplyThreads = showsReplyThreads
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DSLayout.spacing) {
            if !showsReplyThreads {
                HStack {
                    Label("Public discussion · read-only", systemImage: "bubble.left.and.bubble.right")
                        .font(.caption).foregroundStyle(DSColor.textSecondary)
                    Spacer()
                    Button {
                        Task { await viewModel.refreshComments() }
                    } label: { Image(systemName: "arrow.clockwise").frame(width: 44, height: 44) }
                        .buttonStyle(.plain).disabled(isLoading || viewModel.isLoadingMoreComments || viewModel.isRefreshingComments)
                        .accessibilityLabel("Refresh comments").accessibilityIdentifier("discussion.refresh")
                }
            }
            CommentsTabContent(state: viewModel.commentsState,
                               emptyContent: emptyContent,
                               showsReplyThreads: showsReplyThreads,
                               fetchHoldings: { await viewModel.commenterHoldings(proxyWallet: $0) },
                               candidateTitle: { viewModel.candidateTitle(for: $0) },
                               onRetry: { await viewModel.retry(.comments) })
            if let message = viewModel.commentsPageError {
                Text(LocalizedStringKey(message)).font(.caption).foregroundStyle(DSColor.textSecondary)
            }
            if viewModel.hasMoreComments {
                Button {
                    Task { await viewModel.loadMoreComments() }
                } label: {
                    HStack {
                        if viewModel.isLoadingMoreComments { ProgressView() }
                        Text("Load more comments")
                    }.frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(.glass).disabled(viewModel.isLoadingMoreComments || viewModel.isRefreshingComments)
                    .accessibilityIdentifier("discussion.loadMore")
            }
        }
    }
}

/// The comments tab body: renders loading/empty/error or a list of `CommentRow`s.
private struct CommentsTabContent: View {
    /// The comments load state to render.
    let state: LoadState<[Comment]>
    /// Optional screen-specific empty state. The standard comments surface keeps its compact row.
    let emptyContent: AnyView?
    /// Shows API child comments under their parent in the event Chat surface.
    let showsReplyThreads: Bool
    /// Loads a commenter's positions in this event, for the holder badge.
    let fetchHoldings: (String) async -> [CommentHolding]
    /// Resolves a holding to its candidate's display name.
    let candidateTitle: (CommentHolding) -> String
    /// Retry action for the error state.
    let onRetry: () async -> Void

    var body: some View {
        switch state {
        case .idle, .loading:
            // Skeleton rows rather than a spinner: each tab loads on first selection, and a
            // short centred spinner would collapse the strip's height and then expand again
            // once rows land — moving the whole detail page under the reader mid-scroll.
            SkeletonView(.row, count: 4, placement: .inline)
        case .empty:
            if let emptyContent {
                emptyContent
            } else {
                EmptyRow(text: "No comments yet.")
            }
        case .failed(let message):
            RetryRow(message: message, onRetry: onRetry)
        case .loaded(let comments):
            LazyVStack(alignment: .leading, spacing: DSLayout.spacing) {
                ForEach(CommentThreadLayout.entries(from: comments, includesReplies: showsReplyThreads)) { entry in
                    CommentRow(comment: entry.comment, parent: entry.parent, isChat: showsReplyThreads,
                               fetchHoldings: fetchHoldings, candidateTitle: candidateTitle)
                }
            }
        }
    }
}

private struct CommentThreadEntry: Identifiable {
    let comment: Comment
    let parent: Comment?

    var id: String { comment.id }
}

private enum CommentThreadLayout {
    static func entries(from comments: [Comment], includesReplies: Bool) -> [CommentThreadEntry] {
        guard includesReplies else {
            return comments.map { CommentThreadEntry(comment: $0, parent: nil) }
        }

        let commentsByID = Dictionary(comments.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        var repliesByParent: [String: [Comment]] = [:]
        var roots: [Comment] = []

        for comment in comments {
            guard let parentID = comment.parentCommentID,
                  parentID != comment.id,
                  commentsByID[parentID] != nil else {
                roots.append(comment)
                continue
            }
            repliesByParent[parentID, default: []].append(comment)
        }

        var entries: [CommentThreadEntry] = []
        var visited = Set<String>()

        func appendThread(from comment: Comment, parent: Comment?) {
            guard visited.insert(comment.id).inserted else { return }
            entries.append(CommentThreadEntry(comment: comment, parent: parent))
            for reply in repliesByParent[comment.id, default: []] {
                appendThread(from: reply, parent: comment)
            }
        }

        for root in roots {
            appendThread(from: root, parent: nil)
        }
        for comment in comments where !visited.contains(comment.id) {
            appendThread(from: comment, parent: nil)
        }

        return entries
    }
}

/// A single comment: avatar, author + relative time + holder badge, and the body text.
/// The badge is lazily loaded per-row (only commenters who hold a position get one) and,
/// when tapped, expands to list every position the commenter holds in this event.
private struct CommentRow: View {
    @Environment(\.discussionProfileDestination) private var profileDestination
    /// The comment to render.
    let comment: Comment
    let parent: Comment?
    let isChat: Bool
    /// Loads a commenter's positions in this event, for the holder badge.
    let fetchHoldings: (String) async -> [CommentHolding]
    /// Resolves a holding to its candidate's display name (e.g. "France").
    let candidateTitle: (CommentHolding) -> String

    /// The commenter's holdings, once loaded. `nil` before the lazy fetch completes.
    @State private var holdings: [CommentHolding]?
    /// Whether the full holdings list is expanded below the compact badge.
    @State private var isExpanded = false

    var body: some View {
        HStack(alignment: .top, spacing: DSLayout.spacing) {
            profileAvatar
            VStack(alignment: .leading, spacing: DSLayout.spacingXSmall) {
                HStack(spacing: DSLayout.spacingXSmall) {
                    Text(comment.authorName)
                        .font(DSFont.subheadline.bold())
                        .foregroundStyle(isChat ? DSColor.chartPrimary : DSColor.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    holderBadge
                    if let createdAt = comment.createdAt {
                        Text(createdAt.formatted(.relative(presentation: .numeric)))
                            .font(DSFont.caption2)
                            .foregroundStyle(DSColor.textSecondary)
                    }
                }
                if isExpanded, let holdings {
                    holdingsList(holdings)
                }
                if let parent {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(parent.authorName).font(.caption.bold()).lineLimit(1)
                        Text(parent.body).font(.caption).lineLimit(2)
                    }
                    .foregroundStyle(DSColor.textSecondary)
                    .padding(.leading, 8).padding(.vertical, 3)
                    .overlay(alignment: .leading) { Capsule().fill(DSColor.separator).frame(width: 2) }
                }
                Text(comment.body)
                    .textSelection(.enabled)
                    .font(DSFont.body)
                    .foregroundStyle(DSColor.textPrimary)
                if comment.likeCount > 0 {
                    Label("\(comment.likeCount)", systemImage: "heart")
                        .font(DSFont.caption2)
                        .foregroundStyle(DSColor.textSecondary)
                }
            }
        }
        .accessibilityIdentifier("discussion.comment.\(comment.id)")
        .task(id: comment.proxyWallet) {
            guard let proxyWallet = comment.proxyWallet else { return }
            holdings = await fetchHoldings(proxyWallet)
        }
    }

    /// The largest holding, by shares — what the compact badge summarizes.
    private var topHolding: CommentHolding? {
        holdings?.max { $0.size < $1.size }
    }

    /// The compact "1.7K France" badge, shown once holdings load and the commenter holds
    /// at least one position. Tapping toggles the full `holdingsList` below.
    @ViewBuilder
    private var holderBadge: some View {
        if let topHolding {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Text("\(MarketFormatting.compactShares(topHolding.size)) \(candidateTitle(topHolding))")
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                }
                .font(DSFont.caption2.bold())
                .foregroundStyle(DSColor.positive)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(DSColor.positiveTint)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    /// The commenter's full position list, one row per market held, shown when expanded.
    private func holdingsList(_ holdings: [CommentHolding]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(holdings.sorted { $0.size > $1.size }) { holding in
                HStack(spacing: 6) {
                    Text(candidateTitle(holding))
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textPrimary)
                    Spacer(minLength: DSLayout.spacing)
                    Text("\(MarketFormatting.compactShares(holding.size)) \(holding.outcome)")
                        .font(DSFont.caption.bold())
                        .foregroundStyle(DSColor.positive)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(DSColor.positiveTint)
                        .clipShape(Capsule())
                }
            }
        }
        .padding(DSLayout.spacingSmall)
        .background(DSColor.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: DSLayout.chipRadius))
    }

    /// Opens a public profile only when the comment has a validated wallet address.
    @ViewBuilder
    private var profileAvatar: some View {
        if let wallet = comment.proxyWallet, let destination = profileDestination?(wallet) {
            NavigationLink {
                destination
            } label: {
                avatar
            }
            .buttonStyle(.plain)
            .accessibilityLabel("profile.open_public")
        } else {
            avatar
        }
    }

    /// The commenter's circular avatar, or a placeholder circle when there's no image.
    @ViewBuilder
    private var avatar: some View {
        if let url = comment.avatarURL {
            CachedRemoteImage(url: url, maxPointSize: 32) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                DSColor.surfaceElevated
            }
            .frame(width: 32, height: 32)
            .clipShape(Circle())
        } else {
            Circle().fill(DSColor.surfaceElevated).frame(width: 32, height: 32)
        }
    }
}

// MARK: - Top Holders

/// The holders tab body uses the same public rows as market detail.
private struct HoldersTabContent: View {
    /// The holders load state to render.
    let state: LoadState<[Holder]>
    /// Retry action for the error state.
    let onRetry: () async -> Void

    var body: some View {
        switch state {
        case .idle, .loading:
            // Skeleton rows rather than a spinner: each tab loads on first selection, and a
            // short centred spinner would collapse the strip's height and then expand again
            // once rows land — moving the whole detail page under the reader mid-scroll.
            SkeletonView(.row, count: 4, placement: .inline)
        case .empty:
            EmptyRow(text: "No public positions are reported for this market.")
        case .failed(let message):
            RetryRow(message: message, onRetry: onRetry)
        case .loaded(let holders):
            VStack(alignment: .leading, spacing: DSLayout.spacing) {
                ForEach(Array(holders.enumerated()), id: \.element.id) { index, holder in
                    PublicHolderRankRow(rank: index + 1, holder: holder)
                }
            }
        }
    }
}

// MARK: - Activity

/// The activity tab body: renders loading/empty/error or a list of `ActivityTradeRow`s.
private struct ActivityTabContent: View {
    /// The (already min-amount-filtered) trades to render.
    let trades: [ActivityTrade]
    /// The activity load state (drives loading/empty/error; `trades` supplies `.loaded` rows).
    let state: LoadState<[ActivityTrade]>
    /// Retry action for the error state.
    let onRetry: () async -> Void

    var body: some View {
        switch state {
        case .idle, .loading:
            // Skeleton rows rather than a spinner: each tab loads on first selection, and a
            // short centred spinner would collapse the strip's height and then expand again
            // once rows land — moving the whole detail page under the reader mid-scroll.
            SkeletonView(.row, count: 4, placement: .inline)
        case .empty:
            EmptyRow(text: "No activity yet.")
        case .failed(let message):
            RetryRow(message: message, onRetry: onRetry)
        case .loaded:
            if trades.isEmpty {
                EmptyRow(text: "No activity above this amount.")
            } else {
                VStack(alignment: .leading, spacing: DSLayout.spacing) {
                    ForEach(trades) { ActivityTradeRow(trade: $0) }
                }
            }
        }
    }
}

/// One activity trade row: side badge, actor + outcome, and size + relative time.
private struct ActivityTradeRow: View {
    /// The trade to render.
    let trade: ActivityTrade

    var body: some View {
        HStack(spacing: DSLayout.spacing) {
            StatusBadge(trade.side.label, color: sideColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(trade.actorName)
                    .font(DSFont.subheadline)
                    .foregroundStyle(DSColor.textPrimary)
                    .lineLimit(1)
                if !trade.outcome.isEmpty {
                    Text(trade.outcome)
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textSecondary)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(sizeText)
                    .font(DSFont.caption.bold())
                    .foregroundStyle(sideColor)
                Text(trade.timestamp.formatted(.relative(presentation: .numeric)))
                    .font(DSFont.caption2)
                    .foregroundStyle(DSColor.textSecondary)
            }
        }
    }

    /// Green for a buy, red for a sell.
    private var sideColor: Color {
        trade.side == .buy ? DSColor.positive : DSColor.negative
    }

    /// The trade size formatted compactly with K/M suffixes.
    private var sizeText: String {
        let value = NSDecimalNumber(decimal: trade.size).doubleValue
        switch value {
        case 1_000_000...: return String(format: "%.1fM", value / 1_000_000)
        case 1_000...: return String(format: "%.1fK", value / 1_000)
        default: return String(Int(value.rounded()))
        }
    }
}

// MARK: - Shared row helpers

/// A simple muted one-line empty-state row shared by the tabs.
private struct EmptyRow: View {
    /// The message to show.
    let text: String

    var body: some View {
        Text(text)
            .font(DSFont.caption)
            .foregroundStyle(DSColor.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, DSLayout.spacing)
    }
}

/// Inline retry row — every tab's `.failed` state renders this, never a blank section.
private struct RetryRow: View {
    /// The error message to show.
    let message: String
    /// The retry action.
    let onRetry: () async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DSLayout.spacingSmall) {
            Text(LocalizedStringKey(message))
                .font(DSFont.caption)
                .foregroundStyle(DSColor.textSecondary)
            Button("Retry") { Task { await onRetry() } }
                .font(DSFont.caption.bold())
                .foregroundStyle(DSColor.accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, DSLayout.spacing)
    }
}
