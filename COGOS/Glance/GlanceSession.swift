import Foundation
import Observation

/// A snapshot, not a provider. Publishing a card never turns on the lenses.
struct GlanceCard: Identifiable, Equatable, Sendable {
    enum Attention: Int, Sendable { case ambient, contextual, urgent }
    let id: String
    let pages: [String]
    let expiresAt: Date
    var attention: Attention = .ambient
    var board: ContextBoard?

    func available(at now: Date) -> Bool {
        expiresAt > now && !pages.isEmpty && pages.allSatisfy {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.utf8.count <= 480
        }
    }
}

struct GlancePolicy {
    var quiet: Bool
    var conservingPower: Bool

    /// Applies only to unsolicited presentation. Requested information is
    /// always browsable, including ambient cards and suppressed interruptions.
    func mayInterrupt(_ card: GlanceCard, over current: GlanceCard?) -> Bool {
        guard !quiet, card.attention != .ambient else { return false }
        if card.attention == .contextual { return !conservingPower && current == nil }
        return current?.attention != .urgent
    }

    var visibleSeconds: TimeInterval { conservingPower ? 5 : 10 }
}

@MainActor
protocol GlanceDisplay: AnyObject {
    var canShowGlance: Bool { get }
    var policy: GlancePolicy { get }
    func showGlance(_ text: String, board: ContextBoard?) async -> Bool
    func clearGlance() async
}

/// All controllers navigate a single snapshot. A provider refresh cannot move
/// the user's selection, approve an action, or extend an active card's lifetime.
@MainActor
@Observable
final class GlanceSession {
    struct Result {
        let success: Bool
        let message: String
    }

    struct Selection: Equatable {
        let card: GlanceCard
        let index: Int
        var text: String { card.pages[index] }
    }

    private let display: GlanceDisplay
    private let preferences: UserDefaults
    private let headphones = HeadphoneGestures()
    private var deck: [GlanceCard] = []
    private var context: [GlanceCard] = []
    var loadContext: (@MainActor () async -> [GlanceCard])?
    private var loading: Task<[GlanceCard], Never>?
    private var writing: Task<Bool, Never>?
    private var expiry: Task<Void, Never>?
    private var headDown: Task<Void, Never>?
    private var closing = false
    private var deadline: ContinuousClock.Instant?
    private var lastInterruption: [String: GlanceCard] = [:]
    private(set) var selection: Selection?
    private(set) var status = "Ready"
    var isOpen: Bool { loading != nil || writing != nil || selection != nil || closing }
    var customBoards: Bool {
        didSet { preferences.set(customBoards, forKey: "glance.customBoards") }
    }
    var tiltEnabled: Bool {
        didSet { preferences.set(tiltEnabled, forKey: "glance.tilt") }
    }
    var gesturesEnabled: Bool {
        didSet {
            preferences.set(gesturesEnabled, forKey: "glance.gestures")
            if !gesturesEnabled { headphones.stop() }
        }
    }

    init(display: GlanceDisplay, preferences: UserDefaults = .standard) {
        self.display = display
        self.preferences = preferences
        customBoards = preferences.bool(forKey: "glance.customBoards")
        tiltEnabled = preferences.bool(forKey: "glance.tilt")
        gesturesEnabled = preferences.bool(forKey: "glance.gestures")
    }

    func publish(_ card: GlanceCard) {
        let now = Date()
        deck.removeAll { !$0.available(at: now) }
        lastInterruption = lastInterruption.filter { $0.value.available(at: now) }
        if let index = deck.firstIndex(where: { $0.id == card.id }) {
            deck.remove(at: index)
            if card.available(at: now) { deck.insert(card, at: index) }
        } else if card.available(at: now) {
            deck.append(card)
        }
    }

    @discardableResult
    func offer(_ card: GlanceCard) async -> Result {
        await reconcileDeadline()
        publish(card)
        guard card.available(at: Date()), lastInterruption[card.id]?.pages != card.pages,
              display.policy.mayInterrupt(card, over: selection?.card) else {
            return Result(success: false, message: "Suppressed")
        }
        let result = await present(Selection(card: card, index: 0))
        if result.success { lastInterruption[card.id] = card }
        return result
    }

    @discardableResult
    func handle(_ command: GlanceCommand) async -> Result {
        if command == .dismiss { return await dismiss() }
        await reconcileDeadline()
        guard loading == nil else { return Result(success: false, message: "Loading cards") }
        if command == .show, !isOpen, let loadContext {
            guard display.canShowGlance else { return fail("Wear connected glasses and clear lab surfaces") }
            status = "Loading cards"
            let task = Task { await loadContext() }
            loading = task
            let cards = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
            if loading == task { loading = nil }
            guard !task.isCancelled else { return Result(success: false, message: "Cancelled") }
            context = cards
        }
        let now = Date()
        let available = (deck + context).filter { $0.available(at: now) }
        guard let first = available.first else { return fail("No current cards") }
        if command == .show {
            return await present(Selection(card: first, index: 0))
        }
        guard let selection, selection.card.available(at: now) else { return fail("Show a card first") }
        let step = command == .next ? 1 : -1
        let page = selection.index + step
        if selection.card.pages.indices.contains(page) {
            return await present(Selection(card: selection.card, index: page))
        }
        let current = available.firstIndex { $0.id == selection.card.id } ?? 0
        let card = available[(current + step + available.count) % available.count]
        return await present(Selection(card: card, index: step > 0 ? 0 : card.pages.count - 1))
    }

    /// A sleep doesn't guarantee a background wake. Recheck on resume and
    /// before accepting another command so stale gestures can't revive a card.
    func reconcileDeadline() async {
        if let deadline, deadline <= .now || selection?.card.available(at: Date()) == false {
            _ = await dismiss()
        }
    }

    private func present(_ target: Selection) async -> Result {
        guard !closing, loading == nil, writing == nil else { return Result(success: false, message: "Busy") }
        guard display.canShowGlance else { return fail("Wear connected glasses and clear lab surfaces") }
        if selection?.card.id == target.card.id, selection?.index == target.index, selection?.text == target.text {
            return Result(success: true, message: status)
        }
        let board = customBoards && !display.policy.conservingPower ? target.card.board : nil
        let task = Task { await display.showGlance(target.text, board: board) }
        writing = task
        let sent = await task.value
        guard !task.isCancelled else { return Result(success: false, message: "Cancelled") }
        let seconds = min(display.policy.visibleSeconds, target.card.expiresAt.timeIntervalSinceNow)
        guard sent, seconds > 0, display.canShowGlance else {
            _ = await dismiss()
            return fail("Card expired or transfer failed")
        }
        writing = nil
        let opening = selection == nil
        selection = target
        status = "Page \(target.index + 1) of \(target.card.pages.count)"
        expiry?.cancel()
        let until = ContinuousClock.now.advanced(by: .seconds(seconds))
        deadline = until
        expiry = Task { [weak self] in
            do { try await Task.sleep(until: until, clock: .continuous) } catch { return }
            guard !Task.isCancelled else { return }
            self?.expiry = nil
            _ = await self?.dismiss()
        }
        if opening && gesturesEnabled && !display.policy.conservingPower {
            if !headphones.start({ [weak self] command in self?.submit(command) }) {
                status += " · Motion unavailable"
            }
        }
        return Result(success: true, message: status)
    }

    private func dismiss() async -> Result {
        guard isOpen, !closing else { return Result(success: false, message: "No open card") }
        closing = true
        expiry?.cancel()
        headDown?.cancel()
        headphones.stop()
        loading?.cancel()
        loading = nil
        context = []
        writing?.cancel()
        // Allow an already-dispatched BLE write to drain before sending the exit.
        _ = await writing?.value
        await Task { await display.clearGlance() }.value
        selection = nil
        writing = nil
        deadline = nil
        closing = false
        status = "Closed"
        return Result(success: true, message: status)
    }

    private func fail(_ message: String) -> Result {
        status = message
        return Result(success: false, message: message)
    }

    func receive(_ event: G1Event, dashboardSuppressed: Bool) {
        switch event {
        case .headUp:
            headDown?.cancel()
            guard tiltEnabled, dashboardSuppressed, !display.policy.quiet, !isOpen, display.canShowGlance else { return }
            submit(.show)
        case .headDown:
            guard isOpen else { return }
            headDown?.cancel()
            // Let a nod return above the threshold before treating it as head-down.
            headDown = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(900)) } catch { return }
                guard !Task.isCancelled else { return }
                self?.headDown = nil
                _ = await self?.dismiss()
            }
        case .singleTap(let arm):
            if selection != nil { submit(arm == .left ? .previous : .next) }
        case .doubleTapHostAction, .close, .notWorn, .inCaseLidOpen, .inCaseLidClosed, .silentModeEnabledOrThermalAlert:
            if isOpen { submit(.dismiss) }
        default: break
        }
    }

    func submit(_ command: GlanceCommand) {
        Task { await handle(command) }
    }
}
