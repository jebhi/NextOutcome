/// The intro and the first content request settle independently. Neither can block forever.
public enum LaunchLoadOutcome: Equatable, Sendable { case ready, empty, failed }

public enum LaunchIntro: Int, CaseIterable, Sendable {
    case helmet, footballThrow, basketball, brandOnly

    /// One uniform draw per process, shared by SwiftUI root reconstructions.
    public static let coldStart = allCases.randomElement() ?? .brandOnly
}

public struct LaunchReadiness: Equatable, Sendable {
    public static let introDeadline: Double = 3
    public enum Phase: Equatable, Sendable { case intro, loading, slow, failed, dismissed }
    public private(set) var phase: Phase
    public let intro: LaunchIntro
    public private(set) var sportFinished: Bool
    private var brandFinished: Bool
    public var introFinished: Bool { brandFinished && sportFinished }
    public private(set) var outcome: LaunchLoadOutcome?
    public private(set) var retryCount = 0
    public private(set) var timedOut = false
    public var isPresented: Bool { phase != .dismissed }

    public init(skip: Bool = false, intro: LaunchIntro = .brandOnly) {
        self.intro = intro
        phase = skip ? .dismissed : .intro
        sportFinished = skip || intro == .brandOnly
        brandFinished = skip
    }
    public mutating func finishBrandIntro() {
        guard isPresented, !brandFinished else { return }
        brandFinished = true
        settle()
    }
    public mutating func finishSportIntro() {
        guard isPresented, !sportFinished else { return }
        sportFinished = true
        settle()
    }
    public mutating func finishIntro() {
        finishBrandIntro()
        finishSportIntro()
    }
    public mutating func receive(_ outcome: LaunchLoadOutcome) {
        guard isPresented else { return }
        self.outcome = outcome
        settle()
    }
    public mutating func elapsed(_ seconds: Double) {
        guard isPresented, seconds.isFinite, seconds >= 0 else { return }
        if seconds >= Self.introDeadline { finishIntro() }
        guard isPresented, introFinished else { return }
        if seconds >= 15 { timedOut = true; phase = .dismissed }
        else if seconds >= 5, outcome == nil { phase = .slow }
    }
    public mutating func retry() {
        guard isPresented else { return }
        outcome = nil
        retryCount += 1
        phase = introFinished ? .loading : .intro
    }
    public mutating func continueBrowsing() { phase = .dismissed }
    private mutating func settle() {
        guard introFinished else { return }
        switch outcome {
        case .ready?, .empty?: phase = .dismissed
        case .failed?: phase = .failed
        case nil: phase = .loading
        }
    }
}
