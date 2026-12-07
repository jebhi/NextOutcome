import SwiftUI
import UIKit
import DesignSystem

enum AccountSection: String, CaseIterable {
    case positions = "Positions", orders = "Orders", history = "History"
}

/// One vertical gesture drives the shared header and the current list. The horizontal
/// scroll view keeps the three list viewports alive, including their SwiftUI state.
struct AccountPager<Header: View, Rows: View>: UIViewControllerRepresentable {
    let sections: [AccountSection]
    let header: Header
    let refresh: @MainActor () async -> Void
    @ViewBuilder let rows: (AccountSection) -> Rows

    func makeUIViewController(context: Context) -> AccountPagerController { AccountPagerController() }

    func updateUIViewController(_ controller: AccountPagerController, context: Context) {
        let environment = context.environment
        func hosted<V: View>(_ view: V) -> AnyView {
            AnyView(view.frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true).environment(\.self, environment))
        }
        let language = Bundle.preferredLocalizations(from: Bundle.main.localizations,
                                                     forPreferences: [environment.locale.identifier]).first
        let strings = language.flatMap { Bundle.main.url(forResource: $0, withExtension: "lproj") }
            .flatMap(Bundle.init(url:)) ?? Bundle.main
        controller.refresh = refresh
        controller.update(header: hosted(header), pages: sections.map { section in
            (section, strings.localizedString(forKey: section.rawValue, value: nil, table: nil), hosted(rows(section)))
        }, rtl: environment.layoutDirection == .rightToLeft)
    }
}

private final class AccountListScroll: UIScrollView {
    var heightChanged: (() -> Void)?
    override var contentSize: CGSize {
        didSet { if oldValue.height != contentSize.height { heightChanged?() } }
    }
}

private final class AccountAxisScroll: UIScrollView {
    let horizontal: Bool
    init(horizontal: Bool) { self.horizontal = horizontal; super.init(frame: .zero) }
    required init?(coder: NSCoder) { nil }
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer {
            let velocity = panGestureRecognizer.velocity(in: self)
            if velocity != .zero, (abs(velocity.x) > abs(velocity.y)) != horizontal { return false }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}

/// The section strip keeps its 38 pt look but answers touches over a 44 pt band.
private final class AccountTabStrip: UIView {
    static let touchHeight: CGFloat = 44
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: 0, dy: -max(0, Self.touchHeight - bounds.height) / 2).contains(point)
    }
}

private final class AccountTabButton: UIButton {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: 0, dy: -max(0, AccountTabStrip.touchHeight - bounds.height) / 2).contains(point)
    }
}

@MainActor
final class AccountPagerController: UIViewController, UIScrollViewDelegate {
    var refresh: (@MainActor () async -> Void)?
    private struct Page {
        let section: AccountSection
        let host: UIHostingController<AnyView>
        let list: AccountListScroll
        let button: UIButton
        var savedOffset: CGFloat?
    }
    private let vertical = AccountAxisScroll(horizontal: false)
    private let horizontal = AccountAxisScroll(horizontal: true)
    private let strip = AccountTabStrip()
    private let underline = UIView()
    private let separator = UIView()
    private let headerHost = UIHostingController(rootView: AnyView(EmptyView()))
    private var pages: [Page] = []
    private var selected = 0
    private var rtl = false
    private var measuring = false
    private var previousWidth: CGFloat = 0
    private var headerHeight: CGFloat = 0
    private var navigationOverlap: CGFloat = 0
    private var collapseDistance: CGFloat { headerHeight - navigationOverlap }
    private var headerNeedsMeasure = true
    private var pageHeight: CGFloat = 0
    private var bottomInset: CGFloat = 0
    private var tabHeight: CGFloat { pages.isEmpty ? 0 : 38 }

    override func loadView() {
        view = UIView()
        view.backgroundColor = UIColor(DSColor.background)
        for scroll in [vertical, horizontal] {
            scroll.delegate = self
            scroll.contentInsetAdjustmentBehavior = .never
            scroll.showsHorizontalScrollIndicator = false
            scroll.showsVerticalScrollIndicator = false
            scroll.isDirectionalLockEnabled = true
        }
        vertical.accessibilityIdentifier = "root.scroll.account"
        vertical.alwaysBounceVertical = true
        let refreshControl = UIRefreshControl()
        refreshControl.addAction(UIAction { [weak self] _ in
            Task { [weak self] in
                await self?.refresh?()
                self?.vertical.refreshControl?.endRefreshing()
            }
        }, for: .valueChanged)
        vertical.refreshControl = refreshControl
        horizontal.isPagingEnabled = true
        horizontal.scrollsToTop = false
        view.addSubview(vertical)
        attach(headerHost, to: vertical)
        vertical.addSubview(horizontal)
        vertical.addSubview(strip)
        strip.backgroundColor = UIColor(DSColor.background)
        separator.backgroundColor = UIColor(DSColor.separator)
        underline.backgroundColor = UIColor(DSColor.textPrimary)
        strip.addSubview(separator)
        strip.addSubview(underline)
    }

    private func attach(_ host: UIHostingController<AnyView>, to parent: UIView) {
        addChild(host)
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        parent.addSubview(host.view)
        host.didMove(toParent: self)
    }

    func update(header: AnyView, pages input: [(AccountSection, String, AnyView)], rtl: Bool) {
        loadViewIfNeeded()
        if self.rtl != rtl { previousWidth = 0; self.rtl = rtl }
        headerHost.rootView = AnyView(header.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [weak self] height in
            guard let self, abs(height - collapseDistance) > 1 else { return }
            headerNeedsMeasure = true
            view.setNeedsLayout()
        })
        headerNeedsMeasure = true
        if pages.map(\.section) != input.map({ $0.0 }) {
            let old = pages
            let selectedSection = old.indices.contains(selected) ? old[selected].section : nil
            pages = input.map { section, _, _ in old.first { $0.section == section } ?? makePage(section) }
            for page in old where !pages.contains(where: { $0.section == page.section }) {
                page.host.willMove(toParent: nil)
                page.host.view.removeFromSuperview()
                page.host.removeFromParent()
                page.list.removeFromSuperview()
                page.button.removeFromSuperview()
            }
            selected = pages.firstIndex { $0.section == selectedSection } ?? 0
            previousWidth = 0
        }
        for (page, item) in zip(pages, input) {
            page.host.rootView = item.2
            page.button.setTitle(item.1, for: .normal)
        }
        styleTabs()
        view.setNeedsLayout()
    }

    private func makePage(_ section: AccountSection) -> Page {
        let list = AccountListScroll()
        list.isScrollEnabled = false
        list.scrollsToTop = false
        list.contentInsetAdjustmentBehavior = .never
        list.showsVerticalScrollIndicator = false
        list.heightChanged = { [weak self] in self?.view.setNeedsLayout() }
        horizontal.addSubview(list)
        let host = UIHostingController(rootView: AnyView(EmptyView()))
        host.sizingOptions = [.intrinsicContentSize]
        attach(host, to: list)
        let content = host.view!
        content.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: list.contentLayoutGuide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: list.contentLayoutGuide.trailingAnchor),
            content.topAnchor.constraint(equalTo: list.contentLayoutGuide.topAnchor),
            content.bottomAnchor.constraint(equalTo: list.contentLayoutGuide.bottomAnchor),
            content.widthAnchor.constraint(equalTo: list.frameLayoutGuide.widthAnchor)
        ])
        let button = AccountTabButton(type: .system)
        button.accessibilityIdentifier = "account.tab.\(section.rawValue.lowercased())"
        button.addAction(UIAction { [weak self] _ in self?.go(to: section) }, for: .touchUpInside)
        strip.addSubview(button)
        return Page(section: section, host: host, list: list, button: button)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard !measuring, view.bounds.width > 0 else { return }
        measuring = true
        defer { measuring = false }
        let size = view.bounds.size
        let widthChanged = size.width != previousWidth
        let previousDistance = collapseDistance
        let oldY = vertical.contentOffset.y
        vertical.frame = view.bounds
        // The Portfolio header replaces the navigation bar. Pushed pages that show their own
        // bar must not shift this header, so only the local safe area offsets it.
        let newOverlap = min(size.height, max(0, view.safeAreaInsets.top))
        if headerNeedsMeasure || widthChanged || navigationOverlap != newOverlap {
            headerNeedsMeasure = false
            navigationOverlap = newOverlap
            headerHeight = navigationOverlap + ceil(headerHost.sizeThatFits(in: CGSize(width: size.width, height: .greatestFiniteMagnitude)).height)
        }
        headerHost.view.frame = CGRect(x: 0, y: navigationOverlap, width: size.width, height: collapseDistance)
        pageHeight = max(0, size.height - navigationOverlap - tabHeight)
        bottomInset = view.safeAreaInsets.bottom
        horizontal.bounds.size = CGSize(width: size.width, height: pageHeight)
        horizontal.contentSize = CGSize(width: size.width * CGFloat(pages.count), height: pageHeight)
        for (index, page) in pages.enumerated() {
            let column = physical(index)
            page.list.frame = CGRect(x: column * size.width, y: 0, width: size.width, height: pageHeight)
            page.list.contentInset.bottom = bottomInset
            page.button.frame = CGRect(x: tabLeading + column * tabWidth, y: 0, width: tabWidth, height: tabHeight)
        }
        separator.frame = CGRect(x: 0, y: tabHeight - 0.5, width: size.width, height: 0.5)
        if widthChanged {
            previousWidth = size.width
            horizontal.setContentOffset(CGPoint(x: physical(selected) * size.width, y: 0), animated: false)
        }
        updateExtent()
        if previousDistance > 0, previousDistance != collapseDistance, oldY >= previousDistance {
            setVerticalOffset(collapseDistance + oldY - previousDistance)
        } else if !vertical.isDragging, !vertical.isDecelerating,
                  oldY > vertical.contentSize.height - vertical.bounds.height {
            setVerticalOffset(oldY)
        }
        placeViewport()
        moveIndicator()
    }

    private func physical(_ index: Int) -> CGFloat { CGFloat(rtl ? max(0, pages.count - 1) - index : index) }

    private var tabLeading: CGFloat { 20 + view.safeAreaInsets.left }
    private var tabWidth: CGFloat {
        guard !pages.isEmpty else { return 0 }
        return max(0, view.bounds.width - tabLeading - 20 - view.safeAreaInsets.right) / CGFloat(pages.count)
    }

    private func maxDepth(_ page: Page) -> CGFloat { max(0, page.list.contentSize.height + bottomInset - pageHeight) }

    private func updateExtent() {
        let depth = pages.indices.contains(selected) ? maxDepth(pages[selected]) : 0
        vertical.contentSize = CGSize(width: view.bounds.width, height: view.bounds.height + collapseDistance + depth)
    }

    private func placeViewport() {
        let y = vertical.contentOffset.y
        let tabY = max(headerHeight, y + navigationOverlap)
        strip.frame = CGRect(x: 0, y: tabY, width: view.bounds.width, height: tabHeight)
        horizontal.frame = CGRect(x: 0, y: tabY + tabHeight, width: view.bounds.width, height: pageHeight)
        if pages.indices.contains(selected) {
            let depth = max(0, y - collapseDistance)
            if y < collapseDistance {
                for index in pages.indices {
                    pages[index].savedOffset = nil
                    let list = pages[index].list
                    if abs(list.contentOffset.y) > 0.25 { list.contentOffset.y = 0 }
                }
            } else {
                pages[selected].savedOffset = y
                let list = pages[selected].list
                if abs(list.contentOffset.y - depth) > 0.25 { list.contentOffset.y = depth }
            }
        }
    }

    private func go(to section: AccountSection) {
        guard let index = pages.firstIndex(where: { $0.section == section }) else { return }
        horizontal.setContentOffset(CGPoint(x: physical(index) * view.bounds.width, y: 0),
                                    animated: !UIAccessibility.isReduceMotionEnabled)
        if UIAccessibility.isReduceMotionEnabled { commitPage() }
    }

    private func setVerticalOffset(_ y: CGFloat) {
        let limit = max(0, vertical.contentSize.height - vertical.bounds.height)
        vertical.setContentOffset(CGPoint(x: 0, y: min(limit, max(0, y))), animated: false)
    }

    private func commitPage() {
        guard horizontal.bounds.width > 0, !pages.isEmpty else { return }
        let column = Int((horizontal.contentOffset.x / horizontal.bounds.width).rounded())
        let index = Int(physical(min(max(0, column), pages.count - 1)))
        guard index != selected else { return }
        let y = vertical.contentOffset.y
        let targetY = pages[index].savedOffset ?? min(y, collapseDistance)
        selected = index
        measuring = true
        updateExtent()
        setVerticalOffset(targetY)
        measuring = false
        placeViewport()
        styleTabs()
    }

    private func styleTabs() {
        for (index, page) in pages.enumerated() {
            page.button.titleLabel?.font = .systemFont(ofSize: 15, weight: index == selected ? .bold : .medium)
            page.button.setTitleColor(UIColor(index == selected ? DSColor.textPrimary : DSColor.textSecondary), for: .normal)
            page.button.accessibilityTraits = index == selected ? [.selected, .button] : [.button]
            page.list.accessibilityElementsHidden = index != selected
        }
    }

    private func moveIndicator() {
        guard !pages.isEmpty, horizontal.bounds.width > 0 else { underline.frame = .zero; return }
        let column = min(CGFloat(pages.count - 1), max(0, horizontal.contentOffset.x / horizontal.bounds.width))
        underline.frame = CGRect(x: tabLeading + column * tabWidth, y: max(0, tabHeight - 2), width: tabWidth, height: 2)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !measuring else { return }
        if scrollView === vertical { placeViewport() } else { moveIndicator() }
    }
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { if scrollView === horizontal { commitPage() } }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { if scrollView === horizontal { commitPage() } }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if scrollView === horizontal && !decelerate { commitPage() }
    }
}
