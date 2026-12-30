import Foundation
import Observation
import CoreographyKit

/// Measures where the startup volume's space goes. Walking a home folder
/// reads hundreds of thousands of files, so a survey starts only when the
/// person looks; once started it finishes even if the lens closes, as it
/// does when a macOS privacy prompt takes the focus. What the rest is made
/// of is measured only once the person opens it.
@MainActor
@Observable
public final class SpaceSurveyor {
    /// Remembers that the person let macOS ask, so later surveys include
    /// the protected folders without asking again here.
    public nonisolated static let accessKey = "spaceAccess"
    /// A survey this recent is shown as is; older ones walk again on open.
    public nonisolated static let freshness: TimeInterval = 10 * 60

    public private(set) var sizes: [CapturedSpaceArea: CapturedSpaceSize] = [:]
    public private(set) var measuring: CapturedSpaceArea?
    public private(set) var measuredAt: Date?
    /// When the rest was last taken apart completely.
    public private(set) var restMeasuredAt: Date?
    /// Local snapshots on the startup disk; nil until they could be counted.
    public private(set) var snapshots: Int?
    /// macOS did not say how much space its own volumes take.
    public private(set) var volumesUnreadable = false
    public var isMeasuring: Bool { task != nil }

    @ObservationIgnored private let survey: SpaceSurvey?
    @ObservationIgnored private let defaults: UserDefaults
    private var task: Task<Void, Never>?
    /// The running survey covers the home folder, not only the rest.
    @ObservationIgnored private var coversHome = false
    /// The person opened the rest and it has not been measured since.
    @ObservationIgnored private var restWanted = false

    /// - Parameter defaults: where the widened access is remembered; the
    ///   suite passes the module's own store.
    public convenience init(defaults: UserDefaults = .standard) { self.init(survey: SpaceSurvey(), defaults: defaults) }

    /// A nil survey never measures: tests and platforms without a home.
    init(survey: SpaceSurvey?, defaults: UserDefaults) {
        self.survey = survey
        self.defaults = defaults
    }

    public var access: CapturedSpaceAccess {
        defaults.string(forKey: Self.accessKey).flatMap(SpaceAccess.init(rawValue:)) ?? .withoutPrompts
    }

    /// Areas the current access leaves out.
    public var unmeasured: [CapturedSpaceArea] {
        guard access == .withoutPrompts else { return [] }
        return SpaceSurvey.order.filter(\.asksMacOS)
    }

    public func braid(for volume: CapturedVolume) -> SpaceBraid {
        SpaceBraid(volume: volume, sizes: sizes, unmeasured: unmeasured, measuring: measuring)
    }

    /// "macOS and the rest" taken apart.
    public func restBraid(for volume: CapturedVolume) -> SpaceBraid {
        SpaceBraid(restOf: braid(for: volume), sizes: sizes, snapshots: snapshots,
                   isComplete: restMeasuredAt != nil && !volumesUnreadable)
    }

    /// Walks again when the last survey is missing or stale.
    public func refreshIfStale(now: Date = Date()) {
        if let measuredAt, now.timeIntervalSince(measuredAt) < Self.freshness { return }
        measure()
    }

    /// Takes the rest apart when that was not done yet or is stale.
    public func refreshRestIfStale(now: Date = Date()) {
        if let restMeasuredAt, now.timeIntervalSince(restMeasuredAt) < Self.freshness { return }
        measureRest()
    }

    /// Walks every area the access allows; widening the access is
    /// remembered. Sizes from the last survey stay until each is replaced.
    /// A survey of the rest alone starts over after the home folder.
    public func measure(_ widened: CapturedSpaceAccess? = nil) {
        if let widened { defaults.set(widened.rawValue, forKey: Self.accessKey) }
        guard task == nil || !coversHome || widened != nil else { return }
        start(SpaceSurvey.order.filter { access == .askingMacOS || !$0.asksMacOS })
    }

    /// Takes the rest apart. A survey already running goes on to it when it
    /// is done with the home folder.
    public func measureRest() {
        restWanted = true
        guard task == nil else { return }
        start([])
    }

    /// - Parameter home: the areas to walk before the rest, if any.
    private func start(_ home: [CapturedSpaceArea]) {
        guard let survey else { return }
        task?.cancel()
        coversHome = !home.isEmpty
        task = Task { [weak self] in
            guard await Self.walk(home, with: survey, for: { self }) else { return }
            if !home.isEmpty { self?.measuredAt = Date() }

            if self?.restWanted == true {
                // APFS knows its volumes' sizes, so they show at once.
                self?.measuring = .macOS
                let volumes = await survey.measureVolumes()
                let snapshots = await survey.snapshotCount()
                guard !Task.isCancelled, self?.show(volumes, snapshots: snapshots) != nil,
                      await Self.walk(SpaceSurvey.restOrder, with: survey, for: { self }) else { return }
                self?.restWanted = false
                self?.restMeasuredAt = Date()
            }
            self?.measuring = nil
            self?.task = nil
        }
    }

    /// Measures areas one after another. False when the survey was cancelled
    /// or nobody holds the surveyor any more, which a walk must not prolong.
    private static func walk(
        _ areas: [CapturedSpaceArea], with survey: SpaceSurvey, for surveyor: () -> SpaceSurveyor?
    ) async -> Bool {
        for area in areas {
            guard !Task.isCancelled else { return false }
            surveyor()?.measuring = area
            let size = await survey.measure(area)
            guard !Task.isCancelled, let surveyor = surveyor() else { return false }
            surveyor.sizes[area] = size
        }
        return !Task.isCancelled
    }

    private func show(_ volumes: [CapturedSpaceSize]?, snapshots: Int?) {
        self.snapshots = snapshots
        volumesUnreadable = volumes == nil
        guard let volumes else { return }
        // A volume the person removed since the last survey leaves no size behind.
        for area in SpaceSurvey.volumeOrder { sizes[area] = volumes.first { $0.area == area } }
    }
}
