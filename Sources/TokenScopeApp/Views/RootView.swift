import SwiftUI
import TokenScopeCore

struct RootView: View {
    @EnvironmentObject private var store: UsageStore
    @Environment(\.appLanguage) private var lang
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var selection: Section = .dashboard
    @State private var sectionSelectCounts: [Section: Int] = [:]
    @State private var refreshCompletionPulse = 0

    enum Section: String, CaseIterable, Identifiable {
        case dashboard = "Dashboard"
        case models = "Models"
        case details = "Usage 明细"
        case sources = "Data Sources"
        case accounts = "Accounts"
        case pricing = "Pricing"
        case budgets = "Budgets"
        case export = "Export"
        case sync = "Sync"
        case settings = "Settings"
        case widgets = "Widgets"
        var id: String { rawValue }

        func displayName(_ language: AppLanguage) -> String {
            switch self {
            case .dashboard: return language.select("Dashboard", "仪表盘")
            case .models: return language.select("Models", "模型统计")
            case .details: return language.select("Usage", "用量明细")
            case .sources: return language.select("Data Sources", "数据源")
            case .accounts: return language.select("Accounts", "账号")
            case .pricing: return language.select("Pricing", "定价")
            case .budgets: return language.select("Budgets", "预算")
            case .export: return language.select("Export", "导出")
            case .sync: return language.select("Sync", "同步")
            case .settings: return language.select("Settings", "设置")
            case .widgets: return language.select("Widgets", "小组件")
            }
        }
    }

    private static let overviewSections: [Section] = [.dashboard, .models, .details]
    private static let configurationSections: [Section] = [.sources, .accounts, .pricing, .budgets]
    private static let systemSections: [Section] = [.export, .sync, .settings, .widgets]

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                SwiftUI.Section(lang.select("Overview", "概览")) {
                    ForEach(Self.overviewSections) { item in
                        sidebarRow(for: item)
                    }
                }
                SwiftUI.Section(lang.select("Configuration", "配置")) {
                    ForEach(Self.configurationSections) { item in
                        sidebarRow(for: item)
                    }
                }
                SwiftUI.Section(lang.select("Data & System", "数据与系统")) {
                    ForEach(Self.systemSections) { item in
                        sidebarRow(for: item)
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 196, ideal: 216, max: 260)
        } detail: {
            selectedView
                .id(selection)
                .transition(
                    reduceMotion
                        ? .opacity
                        : .asymmetric(
                            insertion: .opacity.combined(with: .offset(y: 6)),
                            removal: .opacity
                        )
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .animation(reduceMotion ? ScopeMotion.reducedFade : ScopeMotion.pageSwitch, value: selection)
                .background {
                    PageBackdropWash()
                        .scopeBackgroundExtension(reduceTransparency: reduceTransparency)
                }
                .modifier(RefreshToolbar(refresh: refreshButton, status: toolbarProgressView))
        }
        .onChange(of: selection) { _, newSelection in
            guard !reduceMotion else { return }
            sectionSelectCounts[newSelection, default: 0] += 1
        }
        .onChange(of: store.isRefreshing) { wasRefreshing, isNowRefreshing in
            if wasRefreshing && !isNowRefreshing && !reduceMotion {
                refreshCompletionPulse += 1
            }
        }
    }

    private var refreshButton: some View {
        Button {
            Task { await store.refreshAll() }
        } label: {
            Label {
                Text(lang.select("Refresh All", "刷新全部"))
            } icon: {
                RotatingRefreshIcon(
                    systemName: "arrow.clockwise",
                    isSpinning: store.isRefreshing,
                    completionPulse: refreshCompletionPulse
                )
            }
            .labelStyle(.titleAndIcon)
        }
        .keyboardShortcut("r", modifiers: .command)
        .disabled(store.isRefreshing)
        // The spinning icon is the only busy cue outside Reduce Motion, and VoiceOver can't see it.
        .accessibilityValue(store.isRefreshing ? lang.select("Refreshing", "正在刷新") : "")
        .help(lang.select("Refresh all configured data sources (⌘R)", "刷新全部已配置数据源 (⌘R)"))
    }

    @ViewBuilder
    private var toolbarProgressView: some View {
        let isVisible = store.isRefreshing || !store.refreshProgress.isEmpty
        HStack(spacing: 6) {
            if isVisible {
                // The button's icon spins while refreshing; under Reduce Motion it stands still,
                // so a spinner shows the work instead.
                if store.isRefreshing && reduceMotion {
                    ProgressView()
                        .controlSize(.small)
                }
                if !store.refreshProgress.isEmpty {
                    Text(store.refreshProgress)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .frame(maxWidth: 260, alignment: .leading)
                }
            }
        }
        .animation(reduceMotion ? ScopeMotion.reducedFade : ScopeMotion.easeOut(duration: 0.18), value: isVisible)
    }

    private func sidebarRow(for item: Section) -> some View {
        Label {
            Text(item.displayName(lang))
        } icon: {
            Image(systemName: icon(for: item))
                .symbolEffect(.bounce, value: sectionSelectCounts[item, default: 0])
        }
        .tag(item)
    }

    @ViewBuilder private var selectedView: some View {
        switch selection {
        case .dashboard: DashboardView()
        case .models: ModelStatsView()
        case .details: UsageDetailView()
        case .sources: DataSourcesView()
        case .accounts: AccountsView()
        case .pricing: PricingView()
        case .budgets: BudgetsView()
        case .export: ExportView()
        case .sync: SyncView()
        case .settings: SettingsView()
        case .widgets: WidgetGuideView()
        }
    }

    private func icon(for section: Section) -> String {
        switch section {
        case .dashboard: "gauge.with.dots.needle.50percent"
        case .models: "chart.pie"
        case .details: "tablecells"
        case .sources: "externaldrive.connected.to.line.below"
        case .accounts: "person.crop.circle"
        case .pricing: "dollarsign.circle"
        case .budgets: "speedometer"
        case .export: "square.and.arrow.up"
        case .sync: "arrow.triangle.2.circlepath.icloud"
        case .settings: "gearshape"
        case .widgets: "rectangle.grid.2x2"
        }
    }
}

/// The toolbar's Refresh All button, followed by the sync status. macOS puts primary actions at
/// the toolbar's leading edge, so the status comes after the button: before it, the text sat
/// against the sidebar, and an empty status still pushed the button along. On macOS 26 the
/// toolbar also puts the items of a placement into one Liquid Glass capsule, which squeezed the
/// text against the capsule's edge as if it were part of the button, so there the status gets no
/// glass and the standard gap between toolbar groups. The check is on a view because an
/// `if #available` inside a toolbar builder needs macOS 14.5 to erase the macOS 26 types.
private struct RefreshToolbar<Refresh: View, Status: View>: ViewModifier {
    let refresh: Refresh
    let status: Status

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.toolbar {
                ToolbarItem(placement: .primaryAction) { refresh }
                ToolbarSpacer(.fixed, placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) { status }
                    .sharedBackgroundVisibility(.hidden)
            }
        } else {
            content.toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    refresh
                    status
                }
            }
        }
    }
}
