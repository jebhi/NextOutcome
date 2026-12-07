import SwiftUI
import PortfolioDomain
import DesignSystem

public enum PublicProfileStyle: Sendable, Equatable {
    case page
    case sheet
}

/// Shared owner and visitor public profile screen. The caller selects page or sheet
/// presentation while the profile layout and state rendering stay the same.
public struct PublicProfileView: View {
    private enum Subject {
        case owner(OwnerPublicProfile)
        case visitor(WalletAddress, PublicProfileAccess)
    }

    private let subject: Subject
    private let style: PublicProfileStyle
    @Environment(\.publicProfileRepository) private var repository
    @Environment(\.ownerPublicProfileRefresh) private var refreshOwner
    @State private var requests = PublicProfileRequests()
    @State private var ownerSort: PublicProfilePositionSort = .mostRecent
    @State private var nameBottom: CGFloat?
    @State private var navigationBottom: CGFloat?
    @State private var scrollDistance: CGFloat = 0
    @State private var isOnScreen = false

    /// Displays the local simulated account owner. It contains no wallet address or
    /// externally visible social counts.
    public init(owner: OwnerPublicProfile, style: PublicProfileStyle = .page) {
        subject = .owner(owner)
        self.style = style
    }

    /// Displays a recognized public Polymarket wallet. Position loading is skipped when
    /// the caller has an explicit hidden or blocked decision.
    public init(wallet: WalletAddress, access: PublicProfileAccess = .visible,
                style: PublicProfileStyle = .page) {
        subject = .visitor(wallet, access)
        self.style = style
    }

    public var body: some View {
        Group {
            if style == .page {
                profileScreen
                    .toolbarBackground(DSColor.background, for: .navigationBar)
                    .toolbarBackground(.visible, for: .navigationBar)
                    .hidesTabBar()
            } else {
                profileScreen
            }
        }
    }

    private var profileScreen: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if presentedAccess == .visible, visitor != nil,
                   !visitorSessionMatches || (requests.identityLoading && presentedIdentity == nil) {
                    identitySkeleton
                } else {
                    identityHeader(presentedIdentity ?? fallbackIdentity)
                }

                if visitorSessionMatches, requests.identityFailed {
                    inlineMessage("profile.identity_error", retry: requests.reloadIdentity)
                        .padding(.horizontal, 20)
                }

                positionsSection
                Color.clear.frame(height: style == .sheet ? 80 : 32)
            }
        }
        .scrollBounceBehavior(.always, axes: .vertical)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { _, distance in
            scrollDistance = distance
        }
        .overlay {
            if style == .page { navigationEdge }
        }
        .coordinateSpace(name: ProfileCoordinateSpace.root)
        .onPreferenceChange(ProfileNameBottomKey.self) { nameBottom = $0 }
        .background(style == .page ? DSColor.background : Color.clear)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(displayName(presentedIdentity ?? fallbackIdentity))
                    .font(.system(size: 16, weight: .semibold))
                    .lineLimit(1)
                    .opacity(showsCompactTitle ? 1 : 0)
                    .accessibilityHidden(!showsCompactTitle)
                    .animation(style == .page && isOnScreen ? .easeInOut(duration: 0.25) : nil,
                               value: showsCompactTitle)
            }
        }
        .onAppear {
            isOnScreen = true
            requests.start(visitor, repository: repository)
        }
        .onChange(of: visitor) { _, visitor in
            if isOnScreen { requests.start(visitor, repository: repository) }
        }
        .onDisappear {
            isOnScreen = false
            requests.stop()
        }
    }

    private var showsCompactTitle: Bool {
        guard scrollDistance > 0 else { return false }
        if style == .sheet { return nameBottom.map { $0 <= 0 } ?? true }
        return nameBottom.map { $0 <= (navigationBottom ?? 0) } ?? true
    }

    private var navigationEdge: some View {
        GeometryReader { geometry in
            let safeTop = geometry.safeAreaInsets.top
            Rectangle()
                .fill(DSColor.background)
                .frame(height: 1)
                .shadow(color: .black.opacity(0.08 * Double(min(max(scrollDistance / 16, 0), 1))),
                        radius: 8, x: 0, y: 4)
                .offset(y: safeTop)
                .preference(key: ProfileNavigationBottomKey.self,
                            value: geometry.frame(in: .named(ProfileCoordinateSpace.root)).minY + safeTop)
        }
        .onPreferenceChange(ProfileNavigationBottomKey.self) { navigationBottom = $0 }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var identitySkeleton: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    skeleton(width: 150, height: 28)
                    skeleton(width: 178, height: 16)
                }
                Spacer(minLength: 0)
                skeleton(width: 56, height: 56, circular: true)
            }
            HStack(spacing: 10) {
                identitySkeletonStat(captionWidth: 56, valueWidth: 86)
                identitySkeletonStat(captionWidth: 48, valueWidth: 72)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 12)
        .accessibilityLabel("profile.loading")
    }

    private func identitySkeletonStat(captionWidth: CGFloat, valueWidth: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            skeleton(width: captionWidth, height: 13)
                .frame(height: 16)
            skeleton(width: valueWidth, height: 16)
                .frame(height: 22)
        }
    }

    private func identityHeader(_ profile: PublicProfileIdentity) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 3) {
                        Text(displayName(profile))
                            .font(.system(size: 28, weight: .semibold))
                            .lineSpacing(-4)
                            .foregroundStyle(DSColor.textPrimary)
                            .lineLimit(1)
                            .layoutPriority(1)
                            .background {
                                GeometryReader { geometry in
                                    Color.clear.preference(
                                        key: ProfileNameBottomKey.self,
                                        value: geometry.frame(in: .named(ProfileCoordinateSpace.root)).maxY
                                    )
                                }
                            }
                        if profile.isVerified {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(DSColor.accent)
                                .frame(width: 24, height: 24)
                                .accessibilityLabel("profile.verified")
                        }
                    }
                    let handle = profile.name == nil || profile.pseudonym == profile.name
                        ? nil : profile.pseudonym
                    if handle != nil || profile.joinedAt != nil {
                        HStack(spacing: 10) {
                            if let pseudonym = handle {
                                Text(pseudonym.hasPrefix("@") ? pseudonym : "@\(pseudonym)")
                                    .lineLimit(1)
                            }
                            if let joinedAt = profile.joinedAt {
                                Text(joinedAt, format: .dateTime.month(.abbreviated).year())
                                    .lineLimit(1)
                            }
                        }
                        .font(.system(size: 13))
                        .foregroundStyle(DSColor.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 56, alignment: .topLeading)
                ProfileAvatar(url: profile.avatarURL, size: 56)
            }

            if let bio = profile.bio {
                Text(bio)
                    .font(.system(size: 15))
                    .lineSpacing(1)
                    .foregroundStyle(DSColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ownerFigures
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private var ownerFigures: some View {
        if case .owner(let owner) = subject {
            let figures: [(String, Decimal)] = [
                owner.realizedPnL.map { ("profile.simulated_pnl", $0) },
                owner.simulatedVolume.map { ("profile.simulated_volume", $0) },
            ].compactMap { $0 }
            if !figures.isEmpty {
                HStack(alignment: .top, spacing: 24) {
                    ForEach(Array(figures.enumerated()), id: \.offset) { _, figure in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(LocalizedStringKey(figure.0))
                                .font(.system(size: 13))
                                .foregroundStyle(DSColor.textSecondary)
                            Text(usd(figure.1))
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(figure.1 < 0 ? DSColor.negative : DSColor.textPrimary)
                        }
                    }
                }
            }
        }
    }

    private var positionsSection: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("profile.positions")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(DSColor.textPrimary)
                if let count = visibleCount {
                    Text("\(count)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DSColor.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(DSColor.surfaceElevated, in: Capsule())
                }
                Spacer()
                if presentedAccess == .visible {
                    Menu {
                        Picker("profile.sort", selection: sortSelection) {
                            Text("profile.most_recent").tag(PublicProfilePositionSort.mostRecent)
                            Text("profile.largest_return").tag(PublicProfilePositionSort.largestReturn)
                        }
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(DSColor.textPrimary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("profile.sort")
                }
            }
            .frame(height: 64)
            .padding(.horizontal, 20)

            positionsContent
        }
    }

    @ViewBuilder
    private var positionsContent: some View {
        switch presentedAccess {
        case .hidden:
            stateMessage("profile.positions_hidden")
        case .blocked:
            stateMessage("profile.positions_blocked")
        case .visible:
            switch presentedPositions {
            case .loading:
                VStack(spacing: 16) {
                    positionSkeleton
                    positionSkeleton
                }
                .padding(.horizontal, 16)
            case .failed:
                stateMessage("profile.positions_error", action: retryPositions)
            case .loaded(let positions, _) where positions.isEmpty && visibleCursor == nil:
                stateMessage("profile.no_positions")
            case .loaded(let positions, let paging):
                LazyVStack(spacing: 16) {
                    ForEach(positions) { position in
                        positionCard(position)
                            .onAppear {
                                if visitor != nil { requests.loadNextPage(after: position.id) }
                            }
                    }
                    switch paging {
                    case .failed:
                        inlineMessage("profile.load_more_error") { requests.loadNextPage() }
                    case .loading:
                        ProgressView().tint(DSColor.accent).padding(.vertical, 12)
                    case .idle:
                        if visibleCursor != nil {
                            Button("profile.load_more") { requests.loadNextPage() }
                                .padding(.vertical, 12)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func positionCard(_ position: PublicProfilePosition) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                avatar(position.imageURL, size: 42, rounded: true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(position.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(DSColor.textPrimary)
                        .lineLimit(2)
                    if let outcome = position.outcome, !outcome.isEmpty {
                        Text(outcome)
                            .font(.system(size: 13))
                            .foregroundStyle(DSColor.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }

            Rectangle().fill(DSColor.separator).frame(height: 1)

            HStack(alignment: .top, spacing: 8) {
                if let value = position.currentValue {
                    figure("profile.value", usd(value), alignment: .leading)
                }
                Spacer(minLength: 8)
                if let quantity = position.quantity {
                    figure("profile.shares", quantity.formatted(.number.precision(.fractionLength(0...1))),
                           alignment: .center)
                }
                Spacer(minLength: 8)
                if let pnl = position.unrealizedPnL {
                    figure("profile.unrealized_pnl", signedUSD(pnl), alignment: .trailing,
                           tint: pnl < 0 ? DSColor.negative : DSColor.positive)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 160, alignment: .topLeading)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private func figure(_ label: LocalizedStringKey, _ value: String,
                        alignment: HorizontalAlignment, tint: Color = DSColor.textPrimary) -> some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(label).font(.system(size: 12)).foregroundStyle(DSColor.textSecondary)
            Text(value).font(.system(size: 13, weight: .semibold)).foregroundStyle(tint).lineLimit(1)
        }
    }

    private var positionSkeleton: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                skeleton(width: 42, height: 42, circular: false)
                VStack(alignment: .leading, spacing: 8) {
                    skeleton(width: 216, height: 16)
                    skeleton(width: 104, height: 13)
                }
            }
            skeleton(width: 170, height: 30)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 136, alignment: .leading)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: 18))
        .accessibilityHidden(true)
    }

    private func stateMessage(_ key: LocalizedStringKey, action: (() -> Void)? = nil) -> some View {
        VStack(spacing: 16) {
            Text(key)
                .font(.system(size: 15))
                .foregroundStyle(DSColor.textSecondary)
                .multilineTextAlignment(.center)
            if let action {
                Button("profile.retry", action: action)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(DSColor.accent)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 140)
        .padding(24)
    }

    private func inlineMessage(_ key: LocalizedStringKey, retry: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(key).font(.system(size: 13)).foregroundStyle(DSColor.textSecondary)
            Spacer()
            Button("profile.retry", action: retry)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DSColor.accent)
        }
        .padding(.vertical, 12)
    }

    private func avatar(_ url: URL?, size: CGFloat, rounded: Bool = false) -> some View {
        Group {
            if let url {
                CachedRemoteImage(url: url, maxPointSize: size) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    avatarPlaceholder
                }
            } else {
                avatarPlaceholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(rounded ? AnyShape(RoundedRectangle(cornerRadius: 12)) : AnyShape(Circle()))
    }

    private var avatarPlaceholder: some View {
        Circle().fill(DSColor.surfaceElevated)
            .overlay {
                Image(systemName: "person.fill")
                    .font(.system(size: 21))
                    .foregroundStyle(DSColor.textSecondary.opacity(0.55))
            }
    }

    private func skeleton(width: CGFloat, height: CGFloat, circular: Bool = false) -> some View {
        RoundedRectangle(cornerRadius: circular ? height / 2 : 6)
            .fill(DSColor.surfaceElevated)
            .frame(width: width, height: height)
    }

    private var visitor: PublicProfileRequests.Subject? {
        guard case .visitor(let wallet, let access) = subject else { return nil }
        return .init(wallet: wallet, access: access)
    }

    private var visitorSessionMatches: Bool {
        visitor.map(requests.matches) ?? false
    }

    private var presentedIdentity: PublicProfileIdentity? {
        if case .owner(let owner) = subject { return owner.identity }
        return visitorSessionMatches ? requests.identity : nil
    }

    private var presentedPositions: PublicProfileRequests.Positions {
        guard case .owner(let owner) = subject else {
            return visitorSessionMatches ? requests.positions : .loading
        }
        switch owner.positions {
        case .loading: return .loading
        case .failed: return .failed
        case .loaded(let positions): return .loaded(ownerSort.ordered(positions), .idle)
        }
    }

    private var sortSelection: Binding<PublicProfilePositionSort> {
        if visitor != nil {
            return Binding(get: { requests.sort }, set: { requests.selectSort($0) })
        }
        return $ownerSort
    }

    private var presentedAccess: PublicProfileAccess {
        switch subject {
        case .owner(let owner): owner.access
        case .visitor(_, let access): access
        }
    }

    private var visibleCount: Int? {
        guard presentedAccess == .visible, case .loaded(let positions, _) = presentedPositions else { return nil }
        return positions.count
    }

    private var visibleCursor: String? { visitorSessionMatches ? requests.nextCursor : nil }

    private var fallbackIdentity: PublicProfileIdentity {
        switch subject {
        case .owner: PublicProfileIdentity(name: String(localized: "profile.owner"))
        case .visitor(let wallet, _):
            PublicProfileIdentity(pseudonym: "\(wallet.value.prefix(6))…\(wallet.value.suffix(4))")
        }
    }

    private func displayName(_ profile: PublicProfileIdentity) -> String {
        guard let name = profile.name ?? profile.pseudonym else {
            return visitor == nil ? String(localized: "profile.owner")
                : fallbackIdentity.pseudonym ?? String(localized: "profile.unknown_user")
        }
        return name
    }

    private func retryPositions() {
        switch subject {
        case .owner:
            Task { await refreshOwner?() }
        case .visitor:
            requests.reloadPositions()
        }
    }

    private func usd(_ value: Decimal) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(2)))
    }

    private func signedUSD(_ value: Decimal) -> String {
        let sign = value < 0 ? "−" : "+"
        return sign + usd(abs(value))
    }
}

/// AccountView can push this destination without importing TradingPresentation.
public struct AccountOwnerProfileView: View {
    @Environment(\.ownerPublicProfileProvider) private var profileProvider
    @Environment(\.ownerPublicProfileRefresh) private var refreshOwner
    private let style: PublicProfileStyle

    public init(style: PublicProfileStyle = .page) { self.style = style }

    public var body: some View {
        PublicProfileView(owner: profileProvider?() ?? .init(), style: style)
            .task { await refreshOwner?() }
    }
}

private enum ProfileCoordinateSpace: Hashable {
    case root
}

private struct ProfileNameBottomKey: PreferenceKey {
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        value = nextValue() ?? value
    }
}

private struct ProfileNavigationBottomKey: PreferenceKey {
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        value = nextValue() ?? value
    }
}

#if DEBUG
/// A switchable state gallery that works in CrossCode, where the `#Preview` macro is
/// unavailable. Fixtures are explicitly identified and contain no social-count claims.
public struct PublicProfileStatePreview: View {
    public enum PreviewState: String, CaseIterable, Identifiable, Sendable {
        case owner, visitor, empty, loading, error, identityError, hidden, blocked, paginated, pageError
        public var id: String { rawValue }

        var localizationKey: LocalizedStringKey {
            switch self {
            case .identityError: return "profile.preview.identity_error"
            case .pageError: return "profile.preview.page_error"
            default: return LocalizedStringKey("profile.preview.\(rawValue)")
            }
        }
    }

    @State private var selected: PreviewState = .owner
    @State private var presentsSheet = false
    private let wallet = WalletAddress("0x821dab0565ebf5b327f51db06223fdcfe01acf16")!

    public init() {}

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Picker("profile.preview_state", selection: $selected) {
                        ForEach(PreviewState.allCases) { state in
                            Text(state.localizationKey).tag(state)
                        }
                    }
                    .pickerStyle(.menu)
                    Spacer()
                    Button("profile.preview.open_sheet") { presentsSheet = true }
                }
                .padding(.horizontal, 16)
                .frame(height: 48)

                previewContent
            }
            .background(DSColor.background)
            .navigationTitle("profile.preview_data")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $presentsSheet) {
                NavigationStack {
                    selectedProfile(style: .sheet)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("profile.preview.close") { presentsSheet = false }
                            }
                        }
                }
                .environment(\.publicProfileRepository, PublicProfilePreviewRepository(state: selected))
            }
        }
    }

    @ViewBuilder
    private var previewContent: some View {
        switch selected {
        case .owner:
            selectedProfile(style: .page)
        case .visitor, .empty, .paginated, .identityError, .pageError:
            selectedProfile(style: .page)
                .environment(\.publicProfileRepository, PublicProfilePreviewRepository(state: selected))
        case .loading, .error:
            selectedProfile(style: .page)
        case .hidden, .blocked:
            selectedProfile(style: .page)
        }
    }

    @ViewBuilder
    private func selectedProfile(style: PublicProfileStyle) -> some View {
        switch selected {
        case .owner:
            PublicProfileView(owner: OwnerPublicProfile(
                identity: PublicProfileIdentity(name: String(localized: "profile.preview.owner")),
                realizedPnL: 0,
                simulatedVolume: 0,
                positions: .loaded([Self.samplePosition])
            ), style: style)
        case .visitor, .empty, .paginated, .identityError, .pageError:
            PublicProfileView(wallet: wallet, style: style)
        case .loading:
            PublicProfileView(owner: .init(positions: .loading), style: style)
        case .error:
            PublicProfileView(owner: .init(positions: .failed), style: style)
        case .hidden:
            PublicProfileView(wallet: wallet, access: .hidden, style: style)
        case .blocked:
            PublicProfileView(wallet: wallet, access: .blocked, style: style)
        }
    }

    private static let samplePosition = PublicProfilePosition(
        id: "preview-position-1",
        title: String(localized: "profile.preview.market"),
        outcome: String(localized: "profile.preview.outcome"),
        quantity: 0,
        currentValue: 0,
        unrealizedPnL: 0
    )
}

private struct PublicProfilePreviewRepository: PublicProfileRepository {
    enum PreviewError: Error { case fixture }

    let state: PublicProfileStatePreview.PreviewState

    func publicIdentity(for wallet: WalletAddress) async throws -> PublicProfileIdentity? {
        if state == .identityError { throw PreviewError.fixture }
        return PublicProfileIdentity(name: String(localized: "profile.preview.visitor"),
                                     pseudonym: "@preview", bio: String(localized: "profile.preview.bio"))
    }

    func publicPositions(for wallet: WalletAddress, sort: PublicProfilePositionSort,
                         cursor: String?) async throws -> PublicProfilePositionsPage {
        if state == .pageError, cursor != nil { throw PreviewError.fixture }
        if state == .empty { return .init(positions: []) }
        let title = String(localized: "profile.preview.market")
        let outcome = String(localized: "profile.preview.outcome")
        let rows: [PublicProfilePosition] = (1...3).map { index in
            let currentValue = Decimal(index * 10)
            let unrealizedPnL = Decimal(index - 2)
            let lastActivity = Date(timeIntervalSince1970: TimeInterval(index))
            return PublicProfilePosition(
                id: "preview-visitor-\(index)",
                title: title,
                outcome: outcome,
                quantity: Decimal(index),
                currentValue: currentValue,
                unrealizedPnL: unrealizedPnL,
                lastActivity: lastActivity
            )
        }
        if state == .paginated, cursor == nil {
            return .init(positions: Array(rows.prefix(2)), nextCursor: "preview-next")
        }
        if state == .paginated, cursor == "preview-next" {
            return .init(positions: [rows[2]])
        }
        if state == .pageError, cursor == nil {
            return .init(positions: Array(rows.prefix(2)), nextCursor: "preview-error")
        }
        return .init(positions: rows)
    }
}
#endif
