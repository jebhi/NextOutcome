import Foundation

/// Keep the scrolling viewport constant while the header moves within its fixed space.
public enum RootHeaderLayout {
    public static let brandHeight: Double = 44
    public static func translation(progress: Double) -> Double {
        -brandHeight * min(1, max(0, progress.isFinite ? progress : 0))
    }
}

/// Actual owning vertical-scroll geometry, in the scroll view's native coordinates.
/// RootHeaderCollapseCoordinator (0x103f1b988) normalizes with offsetY + adjustedTop.
public struct RootScrollSample: Equatable, Sendable {
    public var offsetY: Double
    public var adjustedTopInset: Double
    public var bottomInset: Double
    public var contentHeight: Double
    public var viewportHeight: Double

    public init(offsetY: Double, adjustedTopInset: Double, bottomInset: Double,
                contentHeight: Double, viewportHeight: Double) {
        self.offsetY = offsetY
        self.adjustedTopInset = adjustedTopInset
        self.bottomInset = bottomInset
        self.contentHeight = contentHeight
        self.viewportHeight = viewportHeight
    }

    public var normalizedOffset: Double { offsetY + adjustedTopInset }
    public var maximumOffset: Double {
        max(0, contentHeight + adjustedTopInset + bottomInset - viewportHeight)
    }
    public var isFinite: Bool {
        [offsetY, adjustedTopInset, bottomInset, contentHeight, viewportHeight].allSatisfy(\.isFinite)
            && contentHeight >= 0 && viewportHeight > 0
    }
}

public enum RootScrollInteraction: Equatable, Sendable {
    case idle, tracking, dragging, decelerating, animating
    var drivesHeader: Bool { self == .dragging || self == .decelerating }
}

/// Geometry replayed after a page resumes must come from its last active layout.
struct RootScrollSampleCache: Sendable {
    private(set) var sample: RootScrollSample?

    @discardableResult
    mutating func record(_ sample: RootScrollSample, isActive: Bool) -> Bool {
        guard isActive, sample.isFinite else { return false }
        self.sample = sample
        return true
    }
}

/// The owning scroll offset continuously controls the shared brand/rail height.
/// Cached pages retain their independent progress while inactive geometry is ignored.
public struct RootHeaderScrollPolicy: Sendable {
    public struct Configuration: Equatable, Sendable {
        public var collapseDistance: Double = 64
        public init() {}
    }

    private struct Scope: Sendable {
        var selectedOwner: String?
        var progressByOwner: [String: Double] = [:]
    }

    public let configuration: Configuration
    public private(set) var activeScopeID: String?
    private var scopes: [String: Scope] = [:]

    public var collapseProgress: Double {
        guard let activeScopeID else { return 0 }
        return collapseProgress(for: activeScopeID)
    }

    func collapseProgress(for id: String) -> Double {
        guard let scope = scopes[id], let owner = scope.selectedOwner else { return 0 }
        return scope.progressByOwner[owner] ?? 0
    }
    public var isBrandVisible: Bool { collapseProgress < 1 }

    public init(configuration: Configuration = Configuration()) { self.configuration = configuration }

    public mutating func setActiveScope(_ id: String?) { activeScopeID = id }

    @discardableResult
    public mutating func record(_ sample: RootScrollSample, scopeID: String, ownerID: String,
                                isActive: Bool, interaction: RootScrollInteraction) -> Bool {
        guard isActive, activeScopeID == scopeID, sample.isFinite else { return isBrandVisible }
        let available = sample.maximumOffset
        let offset = min(available, max(0, sample.normalizedOffset))
        let distance = max(1, configuration.collapseDistance)
        let progress = available <= 4 ? 0 : min(1, offset / distance)
        var scope = scopes[scopeID] ?? Scope()
        scope.selectedOwner = ownerID
        scope.progressByOwner[ownerID] = progress
        scopes[scopeID] = scope
        return isBrandVisible
    }
}
