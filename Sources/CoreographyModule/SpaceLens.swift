import AppKit
import SwiftUI
import MurtenCore
import CoreographyServices

/// The startup volume's used space as a rope of folders. Clicking it opens
/// the space lens, where the rope comes apart into its strands.
///
/// ```text
/// rest:   [Library|Apps|Home|..|////rest////|      free      ]
/// lens:    Library    ━━━━━━━━━━━━━━━━  48 GB
///          Applications ━━━━━━━━━       31 GB
///          macOS and the rest › ////    22 GB
/// inside:  macOS        ━━━━━━━━        13 GB
///          Swap         ━━               2 GB
///          Not identified ////           7 GB
/// ```
struct SpaceRope: View {
    static let height: CGFloat = 8
    /// Red is for bad states only; this matches the startup-disk alert's 10 % free.
    static let nearlyFull = 0.9
    let volume: CapturedVolume
    let space: SpaceSurveyor
    /// The volume's kind, path and purgeable note, as the plain bars say it.
    let detail: String
    @State private var lensShown = false
    @State private var hovered = false
    @State private var feedback: InteractionFeedback

    /// - Parameter preferences: holds the braid-sounds switch, which the
    ///   lens's sounds follow too.
    init(volume: CapturedVolume, space: SpaceSurveyor, detail: String, preferences: UserDefaults) {
        self.volume = volume
        self.space = space
        self.detail = detail
        _feedback = State(initialValue: InteractionFeedback(defaults: preferences))
    }

    var body: some View {
        let braid = space.braid(for: volume)
        let palette = SpacePalette(braid: braid, full: volume.usedFraction > Self.nearlyFull)
        Button { lensShown.toggle() } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(volume.name) · \(MetricText.bytes(Double(volume.availableBytes))) free")
                    .font(.caption)
                    .lineLimit(1)
                SpaceRopeShape(braid: braid, palette: palette, lifted: hovered || lensShown)
                    .frame(height: Self.height)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.12)) { hovered = inside }
        }
        .help(String(localized: "\(detail). Click to see what takes up the space."))
        .accessibilityLabel(SpaceText.volumeSummary(braid))
        .accessibilityHint(String(localized: "Shows what takes up the space"))
        .popover(isPresented: $lensShown, arrowEdge: .trailing) {
            SpaceLens(volume: volume, space: space, feedback: feedback)
        }
    }
}

/// The rope itself: one stretch per strand, seams between them, the
/// unexplained rest hatched and free space as the bare track.
struct SpaceRopeShape: View {
    private static let hatchSpacing: CGFloat = 4
    let braid: SpaceBraid
    let palette: SpacePalette
    /// Hover and an open lens raise the rope's fibres with a highlight.
    let lifted: Bool

    var body: some View {
        Canvas { context, size in
            let track = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2)
            context.fill(track, with: .color(.secondary.opacity(0.14)))
            context.clip(to: track)

            for (index, span) in braid.spans.enumerated() where !span.isEmpty {
                let rect = CGRect(x: span.lowerBound * size.width, y: 0, width: (span.upperBound - span.lowerBound) * size.width,
                                  height: size.height)
                let stretch = Path(rect)
                context.fill(stretch, with: .color(palette.rest[index]))
                if palette.hatched[index] { hatch(stretch, in: context) }
                if lifted {
                    let shine = Path(CGRect(x: rect.minX, y: 0, width: rect.width, height: size.height * 0.35))
                    context.fill(shine, with: .color(.white.opacity(0.22)))
                }
                guard index > 0 else { continue }
                var seam = Path()
                seam.move(to: CGPoint(x: rect.minX, y: 0))
                seam.addLine(to: CGPoint(x: rect.minX, y: size.height))
                context.stroke(seam, with: .color(.white.opacity(0.55)), lineWidth: 0.5)
            }
        }
        .accessibilityHidden(true)
    }

    private func hatch(_ path: Path, in context: GraphicsContext) {
        var hatched = context
        hatched.clip(to: path)
        let bounds = path.boundingRect
        var lines = Path()
        var x = bounds.minX - bounds.height
        while x < bounds.maxX {
            lines.move(to: CGPoint(x: x, y: bounds.maxY))
            lines.addLine(to: CGPoint(x: x + bounds.height, y: bounds.minY))
            x += Self.hatchSpacing
        }
        hatched.stroke(lines, with: .color(.secondary.opacity(0.3)), lineWidth: 0.75)
    }
}

/// Rope colours at rest (shades of one hue by size) and each area's own
/// colour, revealed as the lens opens.
struct SpacePalette {
    let rest: [Color]
    let identity: [Color]
    let hatched: [Bool]

    private static let restOpacities: [Double] = [0.66, 0.56, 0.48, 0.41, 0.35, 0.3, 0.26]
    private static let identitySaturation = 0.5
    /// Light appearance only (the suite never draws dark), so one brightness.
    private static let identityBrightness = 0.72
    /// Each area's starting hue (0 to 1 round the wheel), nudged apart in strand order.
    private static let seedHues: [CapturedSpaceArea: Double] = [
        .applications: 0.6, .library: 0.72, .otherHome: 0.5, .documents: 0.14, .downloads: 0.33, .desktop: 0.45,
        .pictures: 0.1, .movies: 0.82, .music: 0.88, .appData: 0.25, .cloud: 0.55,
        .symbolCache: 0.55, .macOS: 0.6, .macOSDownloads: 0.5, .simulators: 0.72, .temporary: 0.12, .logs: 0.4, .sharedLibrary: 0.82,
        .commandLineTools: 0.3, .swap: 0.9, .otherVolumes: 0.2, .sharedFolder: 0.65, .otherFolders: 0.45
    ]

    /// Before anything is measured the rope is one plain stretch, as the
    /// volume bar always was; a nearly full volume is red.
    init(braid: SpaceBraid, full: Bool) {
        let base: Color = full ? .red : .blue
        let measured = braid.strands.count > 1
        let areas = braid.strands.map { strand -> Double in
            guard case .area(let area) = strand.kind else { return 0.6 }
            return Self.seedHues[area] ?? 0.6
        }
        let hues = BraidLens.separatedHues(areas)
        var rest: [Color] = []
        var identity: [Color] = []
        var hatched: [Bool] = []
        for (index, strand) in braid.strands.enumerated() {
            switch strand.kind {
            case .area:
                rest.append(base.opacity(Self.restOpacities[min(index, Self.restOpacities.count - 1)]))
                identity.append(Color(hue: hues[index], saturation: Self.identitySaturation, brightness: Self.identityBrightness))
                hatched.append(false)
            case .rest where measured, .unidentified where measured, .snapshots:
                rest.append(Color.secondary.opacity(0.16))
                identity.append(Color.secondary.opacity(0.3))
                hatched.append(true)
            case .rest, .unidentified:
                rest.append(base.opacity(Self.restOpacities[0]))
                identity.append(base.opacity(Self.restOpacities[0]))
                hatched.append(false)
            }
        }
        self.rest = rest
        self.identity = identity
        self.hatched = hatched
    }
}

/// The opened rope. "macOS and the rest" is a rope of its own, which opens
/// in the same place and closes back into its row.
private struct SpaceLens: View {
    let volume: CapturedVolume
    let space: SpaceSurveyor
    let feedback: InteractionFeedback
    @State private var level = SpaceLevel.volume
    /// Leaving the rest puts the focus back on its row.
    @State private var focus: SpaceStrand.Kind?

    var body: some View {
        VStack(spacing: 0) {
            SpaceStrandList(level: level, volume: volume, space: space, feedback: feedback, initialFocus: focus, show: show)
                .id(level)
        }
        .onAppear {
            space.refreshIfStale()
            feedback.play(.open)
        }
        .onDisappear { feedback.play(.fold) }
    }

    private func show(_ next: SpaceLevel) {
        focus = next == .volume ? .rest : nil
        level = next
        feedback.play(next == .rest ? .open : .fold)
        if next == .rest { space.refreshRestIfStale() }
    }
}

private enum SpaceLevel { case volume, rest }

/// One opened rope: each strand drops from its place in the rope into a row
/// that names and sizes it. Clicking a row shows its folder in Finder, takes
/// it apart further, or goes to the tool that can clean it up.
private struct SpaceStrandList: View {
    private static let width: CGFloat = 330
    private static let rowHeight: CGFloat = 38
    private static let inset: CGFloat = 14
    private static let barHeight: CGFloat = 3
    private static let unbraidSeconds = 0.32
    private static let stagger = 0.03

    /// What clicking a strand does.
    private enum Action {
        case takeApart
        case reveal(String)
        case cleanUp(ModuleRoute)
    }

    let level: SpaceLevel
    let volume: CapturedVolume
    let space: SpaceSurveyor
    let feedback: InteractionFeedback
    let initialFocus: SpaceStrand.Kind?
    let show: (SpaceLevel) -> Void
    @Environment(\.openSuiteRoute) private var openSuiteRoute
    @Environment(\.dismiss) private var dismiss
    @State private var unbraided = false
    /// Kept by strand, not position: rows re-sort as areas finish measuring.
    @State private var focused: SpaceStrand.Kind?
    @FocusState private var keyboardFocus: Bool
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private var barWidth: CGFloat { Self.width - 2 * Self.inset }

    var body: some View {
        let braid = level == .volume ? space.braid(for: volume) : space.restBraid(for: volume)
        let palette = SpacePalette(braid: braid, full: volume.usedFraction > SpaceRope.nearlyFull)
        let spans = braid.spans
        VStack(alignment: .leading, spacing: 0) {
            header(braid)
            SpaceRopeShape(braid: braid, palette: palette, lifted: true)
                .frame(height: SpaceRope.height + 2)
                .padding(.horizontal, Self.inset)
                .padding(.bottom, 8)

            ForEach(Array(braid.strands.enumerated()), id: \.element.id) { index, strand in
                row(strand, of: braid, index: index, span: spans[index], palette: palette)
            }

            if level == .volume, !braid.unmeasured.isEmpty { unmeasuredRow(braid.unmeasured) }
            footer(braid)
        }
        .frame(width: Self.width, alignment: .leading)
        .focusable()
        .focusEffectDisabled()
        .focused($keyboardFocus)
        .onKeyPress(.downArrow) { step(1, in: braid.strands) }
        .onKeyPress(.upArrow) { step(-1, in: braid.strands) }
        .onKeyPress(.rightArrow) {
            guard level == .volume, focused == .rest else { return .ignored }
            show(.rest)
            return .handled
        }
        .onKeyPress(.leftArrow) {
            guard level == .rest else { return .ignored }
            show(.volume)
            return .handled
        }
        .onKeyPress(.return) {
            guard let strand = braid.strands.first(where: { $0.kind == focused }), let action = action(for: strand) else {
                return .ignored
            }
            perform(action, on: strand)
            return .handled
        }
        .onAppear {
            keyboardFocus = true
            focused = initialFocus
            withAnimation(reduceMotion ? nil : Animation.easeOut(duration: Self.unbraidSeconds)) { unbraided = true }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(level == .volume ? String(localized: "What takes up space on \(volume.name)")
                                             : String(localized: "What macOS and the rest is made of"))
    }

    private func header(_ braid: SpaceBraid) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if level == .rest {
                Button { show(.volume) } label: {
                    Label(volume.name, systemImage: "chevron.left")
                        .font(.caption)
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .help(String(localized: "Back to \(volume.name)"))
                .accessibilityLabel(String(localized: "Back to \(volume.name)"))
            }
            VStack(alignment: .leading, spacing: 2) {
                if level == .volume { Text(volume.name).font(.caption).foregroundStyle(.secondary) }
                Text(level == .volume ? SpaceText.used(braid) : SpaceText.restTitle(space.braid(for: volume)))
                    .font(.system(size: 15, weight: .semibold))
                    .monospacedDigit()
                if level == .volume, let purgeable = SpaceText.purgeable(volume) {
                    Text(purgeable).font(.caption2).foregroundStyle(.secondary).help(SpaceText.purgeableHelp)
                }
                HStack(spacing: 6) {
                    if space.isMeasuring { ProgressView().controlSize(.mini) }
                    Text(SpaceText.status(measuring: braid.measuring, measuredAt: level == .volume ? space.measuredAt : space.restMeasuredAt))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        }
        .padding(.horizontal, Self.inset)
        .padding(.top, level == .volume ? 12 : 7)
        .padding(.bottom, 8)
    }

    @ViewBuilder private func row(
        _ strand: SpaceStrand, of braid: SpaceBraid, index: Int, span: Range<Double>, palette: SpacePalette
    ) -> some View {
        // Before unbraiding, the bar sits where its stretch sits in the rope above.
        let ropeOffset = CGFloat(span.lowerBound) * barWidth
        let ropeWidth = CGFloat(span.upperBound - span.lowerBound) * barWidth
        // The rest is used space from end to end, so its bars keep their stretch's
        // length. That also holds when its folders overran and no share is known.
        let rowWidth = level == .rest ? ropeWidth : CGFloat(min(max(strand.share ?? 0, 0), 1)) * barWidth
        let rise = CGFloat(index + 1) * Self.rowHeight
        let action = action(for: strand)
        let content = HStack(spacing: 8) {
            SpaceIcon(strand: strand)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(SpaceText.name(strand.kind))
                        .font(.system(size: 13, weight: strand.kind == focused ? .semibold : .regular))
                        .lineLimit(1)
                    if case .takeApart = action {
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
                if case .cleanUp = action {
                    Text(SpaceText.cleanUp).font(.caption2).foregroundStyle(.tint).lineLimit(1)
                } else if let detail = SpaceText.detail(strand, of: braid) {
                    Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Text(SpaceText.size(strand))
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
        }
        .padding(.horizontal, Self.inset)
        .frame(height: Self.rowHeight)
        .opacity(unbraided ? 1 : 0)
        .background(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: Self.barHeight / 2)
                .fill(unbraided ? palette.identity[index] : palette.rest[index])
                .frame(width: max(unbraided ? rowWidth : ropeWidth, Self.barHeight), height: Self.barHeight)
                .offset(x: Self.inset + (unbraided ? 0 : ropeOffset), y: unbraided ? -1 : -rise)
        }
        .background(strand.kind == focused ? Color.primary.opacity(0.07) : .clear)
        .animation(reduceMotion ? nil : Animation.easeOut(duration: Self.unbraidSeconds).delay(Double(index) * Self.stagger), value: unbraided)
        .contentShape(Rectangle())
        .onHover { inside in focused = inside ? strand.kind : (focused == strand.kind ? nil : focused) }

        if let action {
            Button { perform(action, on: strand) } label: { content }
                .buttonStyle(.plain)
                .help(help(action, for: strand))
                .accessibilityLabel(SpaceText.spoken(strand, inRest: level == .rest))
                .accessibilityHint(hint(action))
        } else {
            content
                .help(SpaceText.explanation(strand.kind) ?? "")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(SpaceText.spoken(strand, inRest: level == .rest))
                .accessibilityHint(SpaceText.explanation(strand.kind) ?? "")
        }
    }

    private func unmeasuredRow(_ areas: [CapturedSpaceArea]) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "lock")
                .frame(width: SpaceIcon.side, height: SpaceIcon.side)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(areas.map { SpaceText.name(.area($0)) }.formatted(.list(type: .and)))
                    .font(.system(size: 12))
                Text(String(localized: "Not measured. macOS may ask before each."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            // Measure needs every name to be readable, so the popover grows instead.
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(String(localized: "Measure")) { space.measure(.askingMacOS) }
                .controlSize(.small)
                .help(String(localized: "Measure these too; macOS may ask for access before each"))
        }
        .padding(.horizontal, Self.inset)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private func footer(_ braid: SpaceBraid) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if level == .volume, !braid.refused.isEmpty { note(SpaceText.refused(braid.refused)) }
            if level == .rest, space.volumesUnreadable { note(SpaceText.volumesUnreadable) }
            if !braid.reconciles {
                Text(SpaceText.overrun)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            HStack {
                Text(String(localized: "Click a folder to show it in Finder"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
                Button(String(localized: "Measure Again")) {
                    if level == .volume { space.measure() } else { space.measureRest() }
                }
                .controlSize(.small)
                .disabled(space.isMeasuring)
            }
        }
        .padding(.horizontal, Self.inset)
        .padding(.vertical, 10)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func step(_ delta: Int, in strands: [SpaceStrand]) -> KeyPress.Result {
        guard !strands.isEmpty else { return .ignored }
        let current = strands.firstIndex { $0.kind == focused }
        let next = current.map { $0 + delta } ?? (delta > 0 ? 0 : strands.count - 1)
        focused = strands[min(max(next, 0), strands.count - 1)].kind
        return .handled
    }

    // MARK: - Actions

    private func action(for strand: SpaceStrand) -> Action? {
        if openSuiteRoute != nil, let route = CleanupRoutes.route(for: strand) { return .cleanUp(route) }
        return switch strand.kind {
        case .rest: .takeApart
        case .area: strand.size?.path.map(Action.reveal)
        case .snapshots, .unidentified: nil
        }
    }

    private func perform(_ action: Action, on strand: SpaceStrand) {
        switch action {
        case .takeApart:
            show(.rest)
        case .reveal(let path):
            if case .area(let area) = strand.kind { feedback.play(.scope(app: area.rawValue)) }
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        case .cleanUp(let route):
            // The other tool takes this pane's place; the lens must not outlive it.
            dismiss()
            openSuiteRoute?(route)
        }
    }

    private func help(_ action: Action, for strand: SpaceStrand) -> String {
        [SpaceText.explanation(strand.kind), hint(action, naming: SpaceText.name(strand.kind))].compactMap { $0 }.joined(separator: " ")
    }

    private func hint(_ action: Action, naming name: String? = nil) -> String {
        switch action {
        case .takeApart: String(localized: "Shows what it is made of.")
        case .reveal: name.map { String(localized: "Show \($0) in Finder.") } ?? String(localized: "Shows it in Finder.")
        case .cleanUp: String(localized: "Opens Developer Cleanup.")
        }
    }
}

/// The suite's tools that clean up what the lens finds. The lens only
/// measures; removing anything stays with the tool that owns the job and its
/// own confirmation.
enum CleanupRoutes {
    static let managedCleanup = ModuleRoute(moduleID: "repomen", action: "managed-cleanup")
    static let snapshots = ModuleRoute(moduleID: "repomen", action: "local-snapshots")

    /// Without any runtime Xcode still keeps a few megabytes of simulator
    /// files, for which Developer Cleanup lists nothing. A runtime takes gigabytes.
    private static let leastForSimulators: Int64 = 100_000_000

    static func route(for strand: SpaceStrand) -> ModuleRoute? {
        switch strand.kind {
        case .area(.simulators): (strand.bytes ?? 0) >= leastForSimulators ? managedCleanup : nil
        case .area(.symbolCache): managedCleanup
        case .snapshots: snapshots
        case .area, .rest, .unidentified: nil
        }
    }
}

/// Opens another of the suite's tools, as `openURL` opens a link.
struct OpenSuiteRouteAction {
    let open: @MainActor (ModuleRoute) -> Void

    @MainActor func callAsFunction(_ route: ModuleRoute) { open(route) }
}

extension EnvironmentValues {
    /// Nil outside the suite's window, where there is no other tool to open.
    @Entry var openSuiteRoute: OpenSuiteRouteAction? = nil
}

/// Finder's own icon for a folder a person knows; a symbol for the rest and what it is made of.
private struct SpaceIcon: View {
    static let side: CGFloat = 20
    let strand: SpaceStrand

    var body: some View {
        Group {
            if let symbol = SpaceText.symbol(strand.kind) {
                Image(systemName: symbol).foregroundStyle(.secondary)
            } else if let path = strand.size?.path {
                Image(nsImage: AppIcons.icon(path)).resizable()
            }
        }
        .frame(width: Self.side, height: Self.side)
        .accessibilityHidden(true)
    }
}

enum SpaceText {
    private static let shownItems = 2
    /// Below this the used and free figures still add up at a glance.
    private static let notablePurgeable: Int64 = 1_000_000_000
    static let cleanUp = String(localized: "Manage in Developer Cleanup")
    static let purgeableHelp = String(localized: "macOS removes purgeable files when something needs the room, so they also count as free.")
    static let volumesUnreadable = String(localized: "macOS did not report how much space its own volumes take.")
    static let overrun = String(localized: "The folders add up to more than the used space: APFS clones and shared files count once per copy.")

    static func refused(_ areas: [CapturedSpaceArea]) -> String {
        let names = areas.map { name(.area($0)) }.formatted(.list(type: .and))
        return String(localized: "macOS did not allow reading \(names). Privacy & Security in System Settings can allow it.")
    }

    static func name(_ kind: SpaceStrand.Kind) -> String {
        switch kind {
        case .rest: String(localized: "macOS and the rest")
        case .snapshots(let count): count == 1 ? String(localized: "1 local snapshot") : String(localized: "\(count) local snapshots")
        case .unidentified: String(localized: "Not identified")
        case .area(let area):
            switch area {
            case .applications: String(localized: "Applications")
            case .desktop: String(localized: "Desktop")
            case .documents: String(localized: "Documents")
            case .downloads: String(localized: "Downloads")
            case .movies: String(localized: "Movies")
            case .music: String(localized: "Music")
            case .pictures: String(localized: "Pictures")
            case .library: String(localized: "Library")
            case .appData: String(localized: "App data")
            case .cloud: String(localized: "Cloud drives")
            case .otherHome: String(localized: "Rest of home")
            case .macOS: String(localized: "macOS")
            case .swap: String(localized: "Swap")
            case .otherVolumes: String(localized: "Other volumes")
            case .symbolCache: String(localized: "Symbol cache")
            case .simulators: String(localized: "Xcode simulators")
            case .macOSDownloads: String(localized: "macOS downloads")
            case .temporary: String(localized: "Temporary files")
            case .logs: String(localized: "Logs and databases")
            case .sharedLibrary: String(localized: "Library for all users")
            case .sharedFolder: String(localized: "Shared folder")
            case .commandLineTools: String(localized: "Command-line tools")
            case .otherFolders: String(localized: "Other folders")
            }
        }
    }

    /// What a strand holds, for the ones whose name does not say it.
    static func explanation(_ kind: SpaceStrand.Kind) -> String? {
        switch kind {
        case .rest:
            String(localized: "Used space outside your home and Applications folders.")
        case .snapshots:
            String(localized: "Time Machine and backup apps keep these to restore files from. They hold on to deleted files; macOS does not report how much.")
        case .unidentified:
            String(localized: "What no row above explains: other accounts, Spotlight's index, items macOS keeps private, files only an administrator can read, space held by snapshots, and folders not measured.")
        case .area(let area):
            switch area {
            case .macOS: String(localized: "The system itself, the files it starts and updates from, and its recovery system.")
            case .swap: String(localized: "Memory moved to disk while apps need more than this Mac has. Restarting clears it.")
            case .otherVolumes: String(localized: "Volumes that share this disk's space.")
            case .symbolCache: String(localized: "Function names of programs, kept for crash reports, samples and Instruments. It grows with every build that is profiled or crashes.")
            case .simulators: String(localized: "Simulator systems Xcode downloaded, for every account.")
            case .macOSDownloads: String(localized: "Parts macOS downloads when it needs them, such as voices, dictionaries and developer tools. macOS manages them.")
            case .temporary: String(localized: "Working files and caches of apps and macOS. Deleting them while an app runs can make it lose work.")
            case .logs: String(localized: "macOS's own logs and databases. It removes old logs itself.")
            case .sharedLibrary: String(localized: "Support files apps installed for every account.")
            case .sharedFolder: String(localized: "Files every account on this Mac can use.")
            case .commandLineTools: String(localized: "Homebrew and other tools in /opt and /usr/local.")
            case .otherFolders: String(localized: "Folders at the top of the disk that belong to no other row.")
            case .applications, .desktop, .documents, .downloads, .movies, .music, .pictures, .library, .appData, .cloud,
                 .otherHome: nil
            }
        }
    }

    /// The symbol for a strand that is no folder a person would recognise by its icon.
    static func symbol(_ kind: SpaceStrand.Kind) -> String? {
        switch kind {
        case .rest: "internaldrive"
        case .snapshots: "clock.arrow.circlepath"
        case .unidentified: "questionmark.circle"
        case .area(let area):
            switch area {
            case .macOS: "apple.logo"
            case .swap: "memorychip"
            case .otherVolumes: "internaldrive"
            case .symbolCache: "function"
            case .simulators: "iphone"
            case .macOSDownloads: "arrow.down.circle"
            case .temporary: "hourglass"
            case .logs: "doc.text"
            case .sharedLibrary: "books.vertical"
            case .sharedFolder: "person.2"
            case .commandLineTools: "terminal"
            case .otherFolders: "folder"
            case .applications, .desktop, .documents, .downloads, .movies, .music, .pictures, .library, .appData, .cloud,
                 .otherHome: nil
            }
        }
    }

    /// The biggest items inside, then why the size is only "at least".
    static func detail(_ strand: SpaceStrand, of braid: SpaceBraid) -> String? {
        switch strand.kind {
        case .rest: return strand.isUpperBound ? String(localized: "not everything was measured") : nil
        case .snapshots: return nil
        case .unidentified:
            return braid.unmeasured.isEmpty ? String(localized: "other accounts, Spotlight and more")
                                            : String(localized: "includes folders not measured yet")
        case .area(.swap): return String(localized: "memory moved to disk")
        case .area: break
        }
        guard let size = strand.size else { return nil }

        var parts = size.largest.prefix(shownItems).map { "\($0.name) \(MetricText.bytes(Double($0.bytes)))" }
        switch size.completeness {
        case .complete: break
        case .unreadable:
            // Outside the home folder some items are always out of reach, and "≥" says so.
            if explanation(strand.kind) == nil { parts.append(String(localized: "some items macOS keeps private")) }
        case .timedOut: parts.append(String(localized: "still counting when time ran out"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func size(_ strand: SpaceStrand) -> String {
        if case .snapshots = strand.kind { return String(localized: "size unknown") }
        guard let bytes = strand.bytes else { return "–" }
        let text = MetricText.bytes(Double(bytes))
        if strand.isLowerBound { return String(localized: "≥ \(text)") }
        if strand.isUpperBound { return String(localized: "≤ \(text)") }
        return text
    }

    static func used(_ braid: SpaceBraid) -> String {
        let used = MetricText.bytes(Double(braid.usedBytes))
        let total = MetricText.bytes(Double(braid.volume.totalBytes))
        return String(localized: "\(used) used of \(total)")
    }

    /// Why the used and free figures add up to more than the disk; nil while they do not notably.
    static func purgeable(_ volume: CapturedVolume) -> String? {
        guard let bytes = volume.purgeableBytes, bytes >= notablePurgeable else { return nil }
        return String(localized: "\(MetricText.bytes(Double(bytes))) of it is purgeable")
    }

    /// "macOS and the rest: ≤ 181 GB", as its row on the volume's rope says it.
    static func restTitle(_ whole: SpaceBraid) -> String {
        guard let strand = whole.strands.last(where: { $0.kind == .rest }), strand.bytes != nil else { return name(.rest) }
        return String(localized: "\(name(.rest)): \(size(strand))")
    }

    static func status(measuring: CapturedSpaceArea?, measuredAt: Date?) -> String {
        if let measuring { return String(localized: "Measuring \(name(.area(measuring)))…") }
        guard let measuredAt else { return String(localized: "Not measured yet") }
        return String(localized: "Measured \(measuredAt.formatted(.relative(presentation: .named)))")
    }

    static func volumeSummary(_ braid: SpaceBraid) -> String {
        let free = MetricText.bytes(Double(braid.volume.availableBytes))
        return [String(localized: "\(braid.volume.name), \(free) free, \(used(braid))"), purgeable(braid.volume)]
            .compactMap { $0 }.joined(separator: ", ")
    }

    static func spoken(_ strand: SpaceStrand, inRest: Bool) -> String {
        guard let share = strand.share.map({ MetricText.percent($0 * MetricText.percentScale) }) else {
            return String(localized: "\(name(strand.kind)), \(size(strand))")
        }
        return inRest ? String(localized: "\(name(strand.kind)), \(size(strand)), \(share) of macOS and the rest")
                      : String(localized: "\(name(strand.kind)), \(size(strand)), \(share) of used space")
    }
}
