import AppKit
import SwiftUI

/// The panel under the menu bar icon (0.19): **Now** (the speed, the model and the kind of job, the 30 s chart, the
/// compute grid), **Done** (today's jobs, AI tokens and checks, and the last jobs with their verdicts), **Mined** (this
/// Mac's seat, today and locked), one Start/Stop and the bar Wallet · Seats · Alerts · Settings. The website's hero shows
/// this same panel.
struct MenuView: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var updater = AppModel.shared.updater
    @ObservedObject private var hub = Hub.shared
    @State private var shown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let n = m.relinked {
                RelinkRow(notice: n).transition(.opacity.combined(with: .move(edge: .top)))
            }
            if m.phase == .ready {
                PanelSection("Now")
                LivePanel(live: m.live, model: modelLine, idleLine: idleLine, shown: shown)
                if m.yielding.until != nil {
                    YieldRow().transition(.opacity.combined(with: .move(edge: .top)))
                }
                // a click on the dots opens the explorer in the default browser (31 Oct 2026)
                ComputeGrid(counter: m.worker.live, live: m.live, shown: shown)
                    .contentShape(Rectangle())
                    .onTapGesture { NSWorkspace.shared.open(URL(string: "https://explorer.mlx.app")!) }
                    .onHover { inside in if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
                    .accessibilityAddTraits(.isLink)
                if let p = progress {
                    ProgressView(value: p).progressViewStyle(.linear).tint(BrandMark.orange)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                if let e = m.lastError {
                    Text(e).font(.callout).foregroundStyle(.red).lineLimit(3).transition(.opacity)
                }
                PanelSection("Done today")
                stats
                JobList(jobs: Array(m.recent.filter { $0.stop != "cancelled" }.prefix(JobList.rows)))
                PanelSection("Mined")
                MinedCard()
            } else {
                setup
            }
            if m.phase == .ready, let e = m.earning, EarnCard.shows(e) { EarnCard().transition(.opacity.combined(with: .move(edge: .top))) }
            if let v = updater.justUpdated, !updater.busy, !m.updateAvailable {
                UpdatedRow(version: v).transition(.opacity.combined(with: .move(edge: .top)))
            }
            if m.updateAvailable || updater.state != .idle, let v = updateVersion {
                UpdateCard(updater: updater, version: v, notes: m.latest?.notes ?? "")
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            Divider()
            actions
        }
        .padding(16)
        .onAppear { shown = true }
        .onDisappear { shown = false }
        .animation(.smooth(duration: 0.35), value: m.activity)
        .animation(.smooth(duration: 0.35), value: m.phase)
        .animation(.smooth(duration: 0.35), value: m.lastError)
        .animation(.smooth(duration: 0.35), value: m.yielding)
        .animation(.smooth(duration: 0.35), value: m.relinked)
        .animation(.smooth(duration: 0.35), value: m.updateAvailable)
        .animation(.smooth(duration: 0.35), value: updater.state)
        .animation(.smooth(duration: 0.35), value: updater.justUpdated)
        .animation(.smooth(duration: 0.4), value: m.recent)
    }

    /// "Qwen2.5 0.5B · 4-bit · Check job" while a job runs; the model alone otherwise.
    private var modelLine: String? {
        let model = m.currentModel ?? m.calibration.map { AppModel.display(id: $0.model) }
        guard case .working(let job, _) = m.activity else { return model }
        let kind = job.hasPrefix("paid-") ? String(localized: "Paid job") : String(localized: "Check job")
        return [model, kind].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: header

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Emblem(size: 24)
                // the MLX wordmark (X at 70%) and the product name, as the site's lockup (`Brand` suffix: semibold, muted)
                (Text(verbatim: "ML") + Text(verbatim: "X").foregroundColor(Color.primary.opacity(0.7))
                    + Text(verbatim: " Node").fontWeight(.semibold).foregroundColor(.secondary))
                    .font(.system(size: 15, weight: .bold))
                Spacer()
                CloseButton { m.closePanel?() }
            }
            HStack(spacing: 8) {
                Text(verbatim: "\(SystemInfo.name) · \(SystemInfo.chip) · \(SystemInfo.memoryGB) GB")
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                StatusPill(state: pill)
            }
        }
    }

    private var pill: StatusPill.Kind {
        if !m.online { return .offline }
        if m.limits.paused { return m.limits.manual ? .stopped : .paused }
        if m.isYielded { return .paused }
        if case .paused = m.activity { return .paused }
        if case .downloading = m.activity { return .working }
        return m.isWorking ? .working : .idle
    }

    /// What the panel says under the model when no tokens are flowing.
    private var idleLine: String {
        switch m.activity {
        case .working: return String(localized: "Starting")
        case .downloading(_, let p): return String(localized: "Getting the model, \(Int(p * 100))%")
        case .calibrating: return String(localized: "Measuring this Mac")
        // stepping aside for MLX Harness is always "Paused" (the line under the chart says why); the owner's own
        // pause reads "Stopped" in manual mode
        case .paused: return m.limits.paused && m.limits.manual ? String(localized: "Stopped") : String(localized: "Paused")
        // a free seat between its AI jobs is ready, not idle for want of work
        case .waiting(let r): return r == "Ready" ? (m.waitingForJob ? String(localized: "Waiting for the next AI job") : String(localized: "Waiting for work")) : AppModel.waitingLine(r)
        }
    }

    private var progress: Double? {
        switch m.activity {
        case .downloading(_, let p): return p
        case .calibrating(let p): return p
        default: return nil
        }
    }

    // MARK: done today

    private var stats: some View {
        let t = m.today.current()
        return HStack(spacing: 0) {
            stat("\(t.jobs)", "Jobs today")
            stat(compact(t.tokens), "AI tokens today")
            stat(t.passRate.map { "\(Int(($0 * 100).rounded()))%" } ?? "–", "Checks passed")
        }
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func stat(_ v: String, _ k: LocalizedStringKey) -> some View {
        VStack(spacing: 2) {
            Text(v)
                .font(.system(size: 15, weight: .semibold, design: .monospaced))
                .contentTransition(.numericText())
            Text(k).font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func compact(_ n: Int) -> String {
        switch n {
        case 1_000_000...: return String(format: "%.1fM", Double(n) / 1_000_000)
        case 10_000...: return "\(n / 1000)K"
        case 1000...: return String(format: "%.1fK", Double(n) / 1000)
        default: return "\(n)"
        }
    }

    // MARK: setup

    private var setup: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch m.phase {
            case .failed(let why):
                Text(why).foregroundStyle(.secondary)
            case .needsLink, .needsInvite:
                Text("Link this Mac to your MLX wallet to start.").foregroundStyle(.secondary)
            default:
                Text("Starting…").foregroundStyle(.secondary)
            }
            if !failed {
                Button("Finish setting up") { m.setupGo(.connect) }
                    .prominentStyle().tint(BrandMark.orange)
            }
        }
    }

    private var failed: Bool {
        if case .failed = m.phase { return true }
        return false
    }

    /// The version on the update card: the one installing while it works, otherwise the newest mlx.app offers.
    private var updateVersion: String? {
        updater.busy ? (updater.version ?? m.latest?.version) : (m.latest?.version ?? updater.version)
    }

    // MARK: actions

    /// Start/Stop on the left; Wallet, Seats, the bell and Settings as a row of buttons (0.19: no Apps). The bell counts
    /// what's unread. Quit lives in Settings → General (and ⌘Q).
    private var actions: some View {
        HStack(spacing: 4) {
            if m.phase == .ready {
                let paused = m.limits.paused
                Button { m.toggleRunning() } label: {
                    Label(m.limits.manual ? (paused ? "Start" : "Stop") : (paused ? "Resume" : "Pause"),
                          systemImage: paused ? "play.fill" : (m.limits.manual ? "stop.fill" : "pause.fill"))
                        .font(.body.weight(.semibold))
                        .frame(minWidth: 72)
                }
                .borderedOrGlass()
                .controlSize(.large)
                .contentTransition(.symbolEffect(.replace))
                Spacer(minLength: 6)
            }
            HStack(spacing: 0) {
                BarButton("Wallet", icon: "wallet.pass") { m.openWallet() }
                BarButton("Seats", icon: "square.stack.3d.up") { m.openNodes() }
                BarButton("Alerts", icon: "bell", count: hub.unread) { m.go(.inbox) }
                BarButton("Settings", icon: "gearshape") { m.go(.settings) }
            }
            .glassBar()
            Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q").opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
    }
}

/// "Paused for another app · resumes in 8 min" and Resume now, while MLX Node steps aside for an app running a model (mlx://yield).
/// Quiet on purpose: a small line under the chart, not a card. The minutes count down on their own.
struct YieldRow: View {
    @EnvironmentObject var m: AppModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { ctx in
            let left = max(1, m.yielding.minutesLeft(at: ctx.date))
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "pause.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.orange)
                (Text(AppModel.yieldLine).foregroundColor(.primary)
                    + Text(" · resumes in \(left) min").foregroundColor(.secondary))
                    .font(.callout)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.numericText())
                    .animation(.smooth(duration: 0.35), value: left)
                Spacer(minLength: 6)
                Button("Resume now") { m.endYield() }
                    .controlSize(.small)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

/// "Now linked to bob.mlx · 14:05", when the wallet this Mac works for changed without a connect started on this Mac, so
/// a takeover can't go unnoticed. Quiet like YieldRow; it stays until the owner dismisses it or connects again.
struct RelinkRow: View {
    @EnvironmentObject var m: AppModel
    let notice: Relink

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "link.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Now linked to \(Text(notice.account).foregroundColor(.primary).fontWeight(.semibold)) · \(when)")
                    .foregroundColor(.secondary)
                    .font(.callout)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Not your wallet? Connect this Mac again.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Button("Connect") { m.connect() }
                .controlSize(.small)
            Button { m.dismissRelink() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Dismiss")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// "14:05" today, else "26 Oct 2026 at 14:05" (the Mac's own format).
    private var when: String {
        notice.at.formatted(date: Calendar.current.isDateInToday(notice.at) ? .omitted : .abbreviated, time: .shortened)
    }
}

/// The small ✕ at the top right of the main page: closes the panel (it stays open on clicks elsewhere).
struct CloseButton: View {
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(hover ? .primary : .secondary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.primary.opacity(hover ? 0.14 : 0.08)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.smooth(duration: 0.18)) { hover = h } }
        .help(Text("Close"))
        .accessibilityLabel(Text("Close"))
        .keyboardShortcut(.cancelAction)
    }
}

/// Working / Idle / Paused / Offline, as a small coloured capsule.
struct StatusPill: View {
    enum Kind { case working, idle, paused, stopped, offline }
    let state: Kind
    /// Shown as a button (0.18.1): a small chevron that turns when today's numbers are open.
    var open: Bool? = nil
    @State private var hover = false

    private var color: Color {
        switch state {
        case .working: return .green
        case .idle: return .gray
        case .paused: return .orange
        case .stopped: return .gray
        case .offline: return .red
        }
    }

    private var label: LocalizedStringKey {
        switch state {
        case .working: return "Working"
        case .idle: return "Idle"
        case .paused: return "Paused"
        case .stopped: return "Stopped"
        case .offline: return "Offline"
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .shadow(color: color.opacity(state == .working ? 0.7 : 0), radius: 3)
            Text(label).contentTransition(.opacity)
            if let open {
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .rotationEffect(.degrees(open ? 180 : 0))
                    .opacity(0.8)
            }
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(state == .idle || state == .stopped ? Color.secondary : color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(hover && open != nil ? 0.24 : 0.14), in: Capsule())
        .contentShape(Capsule())
        .onHover { h in if open != nil { withAnimation(.easeOut(duration: 0.15)) { hover = h } } }
        .animation(.smooth(duration: 0.35), value: state)
        .animation(.smooth(duration: 0.35), value: open)
    }
}

extension View {
    /// The bottom bar's buttons on one Liquid Glass bar (macOS 26); as before on earlier macOS.
    @ViewBuilder func glassBar() -> some View {
        if #available(macOS 26.0, *) {
            self.padding(2).glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else {
            self
        }
    }

    /// A secondary button: the glass button on macOS 26, bordered before.
    @ViewBuilder func borderedOrGlass() -> some View {
        if #available(macOS 26.0, *) { self.buttonStyle(.glass) } else { self.buttonStyle(.bordered) }
    }
}

/// A button in the panel's bottom bar: an icon over a short name, 48 × 46 pt, with an optional dot or count.
struct BarButton: View {
    enum Dot { case red, blue }
    let title: LocalizedStringKey
    let icon: String
    var dot: Dot?
    var count = 0
    let action: () -> Void
    @State private var hover = false

    init(_ title: LocalizedStringKey, icon: String, dot: Dot? = nil, count: Int = 0, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.dot = dot
        self.count = count
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 17, weight: .regular))
                    .frame(height: 22)
                    .overlay(alignment: .topTrailing) { badge.offset(x: 9, y: -5) }
                Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(hover ? Color.primary : .secondary)
            .frame(width: 48, height: 46)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(hover ? Color.primary.opacity(0.07) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(count > 0 ? Text("\(Text(title)), \(count) new") : Text(title))
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
        .animation(.smooth(duration: 0.3), value: count)
        .animation(.smooth(duration: 0.3), value: dot)
    }

    @ViewBuilder private var badge: some View {
        let color: Color = dot == .red ? .red : .blue
        if count > 0 {
            Text(verbatim: count > 9 ? "9+" : "\(count)")
                .font(.system(size: 10, weight: .bold)).monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 4)
                .frame(minWidth: 16, minHeight: 16)
                .background(dot == nil ? Color.blue : color, in: Capsule())
                .transition(.scale.combined(with: .opacity))
        } else if dot != nil {
            Circle().fill(color).frame(width: 8, height: 8).transition(.scale.combined(with: .opacity))
        }
    }
}

struct MenuRow: View {
    let title: LocalizedStringKey
    let icon: String
    var detail: String?
    var chevron = false
    let action: () -> Void
    init(_ title: LocalizedStringKey, icon: String, detail: String? = nil, chevron: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.detail = detail
        self.chevron = chevron
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            HStack {
                Label(title, systemImage: icon)
                Spacer()
                if let detail {
                    Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        .transition(.opacity)
                }
                if chevron { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(MenuRowStyle())
    }
}

struct MenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverRow(pressed: configuration.isPressed) { configuration.label }
    }
}

private struct HoverRow<Content: View>: View {
    let pressed: Bool
    @ViewBuilder let content: () -> Content
    @State private var hover = false
    var body: some View {
        content()
            .padding(.vertical, 5)
            .padding(.horizontal, 8)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hover || pressed ? Color.primary.opacity(0.08) : .clear))
            .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    }
}

/// The seat this Mac runs and what its wallet has mined: today (UTC, paid every hour, all the wallet's Macs) and all of it
/// still locked, with dollar values at the network price. On top, the seat: a free seat is throttled (sporadic AI
/// jobs), a dedicated seat runs at full speed (AI jobs back to back) and mines at a higher rate; a seat bigger than this
/// Mac's class mines as the Mac's class, and the card says so. While a bigger seat would mine more here, the card
/// offers the upgrade.
struct EarnCard: View {
    @EnvironmentObject var m: AppModel

    var body: some View {
        let e = m.earning
        VStack(alignment: .leading, spacing: 10) {
            if let e, HelloReply.Earning.value(e.refToday) > 0 || HelloReply.Earning.value(e.refLocked) > 0 {
                Button { m.openWallet(page: .invite) } label: {
                    HStack {
                        Label("Referral bonus today", systemImage: "person.2.fill").font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Text(Self.mlx(e.refToday)).font(.system(size: 13, weight: .semibold, design: .monospaced)).contentTransition(.numericText())
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if let e, e.canUpgrade {
                UpgradeButton(
                    title: e.dedicated ? EarnCard.upgradeTitle(e.bestOffer?.name) : String(localized: "Upgrade to a dedicated seat"),
                    times: e.upgradeTimes.map { HelloReply.Earning.times($0) }
                ) {
                    // the seat picker needs mlx.app's offers; an older mlx.app has none, so the wallet's seats open instead
                    if e.offers?.isEmpty == false { m.go(.upgrade) } else { m.openNodes() }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .animation(.smooth(duration: 0.35), value: e)
    }

    /// The card shows only when it has something: a referral bonus, or an upgrade to offer (0.18.1: the seat and what
    /// was mined today moved under the Mac line).
    static func shows(_ e: HelloReply.Earning) -> Bool {
        HelloReply.Earning.value(e.refToday) > 0 || HelloReply.Earning.value(e.refLocked) > 0 || e.canUpgrade
    }

    /// "Upgrade to a Pro seat", "Upgrade to an Ultra seat" (two keys so English gets its article; other languages
    /// translate both the same way), "Upgrade to a bigger seat" without a name.
    static func upgradeTitle(_ name: String?) -> String {
        guard let name, let f = name.first else { return String(localized: "Upgrade to a bigger seat") }
        return "AEIOU".contains(f.uppercased()) ? String(localized: "Upgrade to an \(name) seat") : String(localized: "Upgrade to a \(name) seat")
    }

    private func figure(_ label: LocalizedStringKey, _ units: String?, usd: Double?, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(label).font(.callout).foregroundStyle(.secondary)
            Text(Self.mlx(units))
                .font(.system(size: 15, weight: .semibold, design: .monospaced))
                .contentTransition(.numericText())
            if let usd, usd > 0 {
                Text(Self.dollars(units, usd))
                    .font(.callout).foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
        }
    }

    /// "≈ $0.20" for base units of MLX at `usd` per MLX.
    static func dollars(_ units: String?, _ usd: Double) -> String {
        let v = (Double(units ?? "0") ?? 0) / 1_000_000 * usd
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = "USD"
        f.maximumFractionDigits = v < 1 ? 4 : 2
        f.minimumFractionDigits = 2
        return "≈ \(f.string(from: NSNumber(value: v)) ?? "$0")"
    }

    /// "0.0104 MLX" from base units (6 decimals): four decimals under 100, none from 10,000.
    static func mlx(_ units: String?) -> String { "\(amount(units)) MLX" }

    /// "0.0104", "80", "1,280" from base units, without the unit.
    static func amount(_ units: String?) -> String {
        let v = (Double(units ?? "0") ?? 0) / 1_000_000
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = v == 0 ? 0 : v < 100 ? 4 : v < 10_000 ? 2 : 0
        return f.string(from: NSNumber(value: v)) ?? "0"
    }

    static func units(_ u: Double) -> String { u == u.rounded() && abs(u) < 1e15 ? String(Int(u)) : String(u) }
}

/// The seat line at the top of the earn card: a dot (amber throttled, green full speed), "Free seat · Throttled" or
/// "Core Latest seat #1 · Full speed", and what this Mac mines an hour on it.
struct SeatStatus: View {
    let e: HelloReply.Earning

    private var color: Color { e.isThrottled ? .orange : .green }

    /// Free: "Sporadic AI jobs. Your MacBook Pro (M5) mines ~0.0417 MLX/h."
    /// Dedicated: "AI jobs back to back. Mines up to ~0.83 MLX/h here."
    /// A seat mines; nothing is paid out up front. The rates are mlx.app's caps for this Mac, given per hour only.
    private var detail: String {
        if !e.dedicated {
            let mac = SystemInfo.macName(chip: e.chip)
            guard let day = e.freeDay else { return String(localized: "Sporadic AI jobs. Your \(mac) mines a little MLX every hour.") }
            return String(localized: "Sporadic AI jobs. Your \(mac) mines \(HelloReply.Earning.rate(day)).")
        }
        let day = HelloReply.Earning.value(e.perDayCap)
        let jobs = e.isThrottled ? String(localized: "Sporadic AI jobs.") : String(localized: "AI jobs back to back.")
        guard day > 0 else { return jobs }
        return e.isThrottled ? String(localized: "Sporadic AI jobs. Mines up to \(HelloReply.Earning.rate(day)) here.")
            : String(localized: "AI jobs back to back. Mines up to \(HelloReply.Earning.rate(day)) here.")
    }

    /// "Your Ultra seat mines as Pro on this Mac." when the wallet's biggest seat outranks this Mac's chip.
    private var carriedAs: String? {
        guard e.dedicated, let full = e.fullUnits, full > e.units, let seat = e.nodeName, let mac = e.macName else { return nil }
        return String(localized: "Your \(seat) seat mines as \(mac) on this Mac.")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .shadow(color: color.opacity(0.6), radius: 3)
                .padding(.top, 4.5)
            VStack(alignment: .leading, spacing: 2) {
                (Text(e.seatTitle).foregroundColor(.primary) + Text(verbatim: " · ").foregroundColor(.secondary)
                    + Text(e.isThrottled ? "Throttled" : "Full speed").foregroundColor(color))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .contentTransition(.opacity)
                Text(detail)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                if let carriedAs {
                    Text(carriedAs)
                        .font(.callout).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            Spacer(minLength: 0)
        }
        .animation(.smooth(duration: 0.35), value: e)
    }
}

/// The card's call to action: "Upgrade to a dedicated seat" with "Mine up to 80× more" under it. Tinted with the brand
/// orange, a touch brighter under the pointer.
struct UpgradeButton: View {
    let title: String
    let times: String?
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(BrandMark.gradient, in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .contentTransition(.opacity)
                    if let times {
                        Text("Mine up to \(times) more")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(BrandMark.orange)
                            .contentTransition(.numericText())
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(BrandMark.orange.opacity(0.14), in: Capsule())
                            .transition(.opacity)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(BrandMark.orange.opacity(hover ? 0.14 : 0.08)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(BrandMark.orange.opacity(0.35), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
        .animation(.smooth(duration: 0.35), value: times)
        .animation(.smooth(duration: 0.35), value: title)
    }
}

/// A section title in the panel: "NOW", "DONE TODAY", "MINED".
struct PanelSection: View {
    let title: LocalizedStringKey
    init(_ title: LocalizedStringKey) { self.title = title }

    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .textCase(.uppercase)
            .tracking(0.3)
            .foregroundStyle(.secondary)
            .padding(.top, 2)
            .padding(.bottom, -6)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Done's last jobs (0.19): each with its kind, model and mlx.app's verdict, newest on top. Always `rows` lines tall, so
/// a new job slides in at the top while the oldest slides out at the bottom and the panel keeps its height. A click
/// opens the explorer's integrity page, where the checks are published.
struct JobList: View {
    static let rows = 3
    let jobs: [AppModel.Recent]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            VStack(spacing: 0) {
                ForEach(Array(jobs.enumerated()), id: \.element.id) { i, j in
                    JobRow(job: j, now: ctx.date)
                        .overlay(alignment: .top) { if i > 0 { Divider().opacity(0.6) } }
                        .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
                }
                if jobs.isEmpty {
                    Text("Checked jobs show up here.")
                        .font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 7)
                }
                // keeps the list's height while fewer jobs have run today
                ForEach(0 ..< max(0, JobList.rows - max(jobs.count, 1)), id: \.self) { _ in
                    Color.clear.frame(height: JobRow.height)
                }
            }
            .padding(.horizontal, 10)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .contentShape(Rectangle())
        .onTapGesture { NSWorkspace.shared.open(URL(string: "https://explorer.mlx.app/integrity")!) }
        .onHover { inside in if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
        .accessibilityAddTraits(.isLink)
        .help(Text("How jobs are checked"))
    }
}

private struct JobRow: View {
    static let height: CGFloat = 30
    let job: AppModel.Recent
    let now: Date

    var body: some View {
        HStack(spacing: 8) {
            verdict
            (Text(job.kind).foregroundColor(.primary) + Text(verbatim: " · ").foregroundColor(.secondary) + Text(verbatim: job.model).foregroundColor(.secondary))
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 6)
            Text(job.at, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .id(Int(now.timeIntervalSince1970 / 30))
                .transition(.opacity)
        }
        .frame(height: JobRow.height)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var verdict: some View {
        switch job.checked {
        case true?:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                .help(Text("Matched other Macs"))
        case false?:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.orange)
                .help(Text("Didn't match other Macs"))
        case nil:
            Image(systemName: "circle.dotted").foregroundStyle(.secondary)
                .help(Text("Sent, not compared yet"))
        }
    }
}

/// Mined (0.19): the seat this Mac runs and what it mines, then what the wallet mined today (UTC, settled every hour, all
/// its Macs) and what is still locked.
struct MinedCard: View {
    @EnvironmentObject var m: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let e = m.earning {
                SeatStatus(e: e)
                VStack(spacing: 6) {
                    line("Mined today", e.today)
                    line("Locked", e.mined)
                }
            } else {
                Text("Starting…").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .animation(.smooth(duration: 0.35), value: m.earning)
    }

    private func line(_ label: LocalizedStringKey, _ units: String) -> some View {
        HStack {
            Text(label).font(.callout).foregroundStyle(.secondary)
            Spacer()
            Text(EarnCard.mlx(units))
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .contentTransition(.numericText())
        }
    }
}

/// A small coloured label ("Best for this Mac"), used on the seat offers.
struct Tag: View {
    let text: LocalizedStringKey
    let color: Color
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.14), in: Capsule())
    }
}
