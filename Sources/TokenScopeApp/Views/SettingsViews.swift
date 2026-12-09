import SwiftUI
import TokenScopeCore

struct DataSourcesView: View {
    @EnvironmentObject private var store: UsageStore
    @Environment(\.appLanguage) private var lang

    var body: some View {
        let firstID = store.sources.first?.id
        Form {
            if store.sources.isEmpty {
                Section {
                    ContentUnavailableView(
                        lang.select("No data sources", "暂无数据源"),
                        systemImage: "externaldrive.connected.to.line.below"
                    )
                    .frame(maxWidth: .infinity, minHeight: 160)
                } header: {
                    GroupedFormPageHeader(
                        title: lang.select("Data Sources", "数据源"),
                        subtitle: lang.select(
                            "Local logs, imported files, account identity and sync status",
                            "本地日志、导入文件、账号标识与同步状态"
                        )
                    ) {
                        EmptyView()
                    }
                }
            } else {
                ForEach($store.sources) { $source in
                    BindingSourceSection(
                        source: $source,
                        showsPageHeader: source.id == firstID
                    )
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

private struct BindingSourceSection: View {
    @EnvironmentObject private var store: UsageStore
    @Environment(\.appLanguage) private var lang
    @Binding var source: UsageSource
    var showsPageHeader: Bool = false

    var body: some View {
        Section {
            Toggle(lang.select("Enabled", "启用"), isOn: $source.isEnabled)
            TextField(lang.select("Source name", "数据源名称"), text: $source.name)
            TextField(lang.select("Account identity", "账号标识"), text: $source.accountId)
            TextField(lang.select("API Key identity", "API Key 标识"), text: $source.apiKeyIdentity)
            TextField(lang.select("Local log path", "本地日志路径"), text: $source.localLogPath)
                .font(.body.monospaced())

            LabeledContent {
                Button(lang.select("Refresh this source", "刷新此源")) {
                    Task { await store.refreshAll() }
                }
                .scopeSecondaryButtonStyle()
                .disabled(store.isRefreshing)
            } label: {
                Text(source.syncStatus.kind == .idle
                     ? lang.select("Not synced yet", "尚未同步")
                     : source.syncStatus.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(2)
            }
        } header: {
            if showsPageHeader {
                GroupedFormPageHeader(
                    title: lang.select("Data Sources", "数据源"),
                    subtitle: lang.select(
                        "Local logs, imported files, account identity and sync status",
                        "本地日志、导入文件、账号标识与同步状态"
                    )
                ) {
                    sectionTitleRow
                }
            } else {
                sectionTitleRow
                    .textCase(nil)
            }
        }
    }

    private var sectionTitleRow: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(source.tool.displayColor)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(source.tool.rawValue)
                .font(.headline)
                .foregroundStyle(.primary)
            Spacer()
            StatusBadge(status: source.syncStatus)
        }
    }
}

struct StatusBadge: View {
    @Environment(\.appLanguage) private var lang
    @Environment(\.scopeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var statusChangePulse = 0
    let status: SyncStatus

    var body: some View {
        HStack(spacing: 5) {
            RotatingRefreshIcon(
                systemName: iconName,
                isSpinning: status.kind == .syncing,
                completionPulse: statusChangePulse
            )
            .font(.caption2)
            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            .accessibilityHidden(true)
            Text(label)
                .font(.caption.weight(.medium))
        }
        .foregroundStyle(foregroundColor)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(backgroundColor, in: Capsule())
        .animation(reduceMotion ? ScopeMotion.reducedFade : ScopeMotion.easeOut(duration: 0.2), value: status.kind)
        .onChange(of: status.kind) { _, next in
            guard !reduceMotion else { return }
            if next == .success || next == .warning || next == .failed {
                statusChangePulse += 1
            }
        }
    }

    private var label: String {
        switch status.kind {
        case .idle: return lang.select("Idle", "空闲")
        case .syncing: return lang.select("Syncing", "同步中")
        case .success: return lang.select("Synced", "已同步")
        case .warning: return lang.select("Warning", "警告")
        case .failed: return lang.select("Failed", "失败")
        }
    }

    private var iconName: String {
        switch status.kind {
        case .idle: return "circle"
        case .syncing: return "arrow.triangle.2.circlepath"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .failed: return "xmark.circle.fill"
        }
    }

    private var foregroundColor: Color {
        switch status.kind {
        case .idle: return ScopePalette.secondaryText
        case .syncing: return ScopePalette.accentText
        case .success: return ScopePalette.statusSuccessText
        case .warning: return ScopePalette.statusWarningText
        case .failed: return ScopePalette.statusDangerText
        }
    }

    private var backgroundColor: Color {
        let tintOpacity = theme.scheme == .dark ? 0.18 : 0.12
        switch status.kind {
        case .idle: return ScopePalette.insetFill
        case .syncing: return ScopePalette.accent.opacity(tintOpacity)
        case .success: return ScopePalette.statusSuccess.opacity(tintOpacity)
        case .warning: return ScopePalette.statusWarning.opacity(tintOpacity)
        case .failed: return ScopePalette.statusDanger.opacity(tintOpacity)
        }
    }
}

struct AccountsView: View {
    @EnvironmentObject private var store: UsageStore
    @Environment(\.appLanguage) private var lang

    var body: some View {
        VStack(alignment: .leading, spacing: ScopeMetrics.sectionSpacing) {
            PageHeader(
                title: lang.select("Accounts", "账号"),
                subtitle: lang.select(
                    "Account configuration and masked API Key display; real keys are stored in the macOS Keychain",
                    "账号配置与 API Key 脱敏展示；真实密钥写入 macOS Keychain"
                )
            )

            ScopeCard(padding: 0) {
                Table(store.sources) {
                    TableColumn(lang.select("Tool", "工具")) { source in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(source.tool.displayColor)
                                .frame(width: 8, height: 8)
                                .accessibilityHidden(true)
                            Text(source.tool.rawValue)
                        }
                    }
                    .width(min: 120, ideal: 150)

                    TableColumn(lang.select("Account", "账号")) { source in
                        Text(source.accountId)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    TableColumn(lang.select("API Key identity", "API Key 标识")) { source in
                        Text(source.apiKeyIdentity)
                            .font(.callout.monospaced())
                            .foregroundStyle(ScopePalette.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    TableColumn("Keychain") { _ in
                        Label(lang.select("Stored locally", "本机保存"), systemImage: "key.fill")
                            .font(.callout)
                            .foregroundStyle(ScopePalette.secondaryText)
                    }
                    .width(min: 120, ideal: 140)
                }
                // A scrolling table keeps the solid system background: with scroll bars shown (System
                // Settings › Show scroll bars › Always), the table draws an opaque header corner and
                // scroller track that would sit on the glass as patches.
                .tableStyle(.inset(alternatesRowBackgrounds: true))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, ScopeMetrics.pageHorizontalPadding)
        .padding(.vertical, ScopeMetrics.pageVerticalPadding)
    }
}

struct PricingView: View {
    @EnvironmentObject private var store: UsageStore
    @Environment(\.appLanguage) private var lang
    @State private var newTool: ToolKind = .hermes
    @State private var newModel = ""
    @State private var newInputPrice: Decimal = 0
    @State private var newOutputPrice: Decimal = 0
    @State private var newCachePrice: Decimal = 0
    @State private var validationMessage = ""
    @State private var validationIsSuccess = false
    @State private var pendingDelete: ModelPricing?

    var body: some View {
        VStack(alignment: .leading, spacing: ScopeMetrics.sectionSpacing) {
            PageHeader(
                title: lang.select("Pricing", "定价"),
                subtitle: lang.select(
                    "Configure per-model input/output/cache token unit prices (USD per million tokens)",
                    "按模型配置输入、输出、缓存 tokens 单价（美元 / 百万 tokens）"
                )
            )

            ScopeGlassContainer(spacing: 12) {
                VStack(alignment: .leading, spacing: ScopeMetrics.sectionSpacing) {
                    ScopeCard {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(lang.select("Add a model price manually", "手动添加模型价格"))
                                    .font(.headline)
                                Spacer()
                                Text(lang.select("USD / 1M tokens", "美元 / 百万 tokens"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            HStack(alignment: .bottom, spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(lang.select("Tool", "工具"))
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                    Picker(lang.select("Tool", "工具"), selection: $newTool) {
                                        ForEach(ToolKind.allCases) { tool in
                                            Text(tool.rawValue).tag(tool)
                                        }
                                    }
                                    .labelsHidden()
                                    .frame(width: 146)
                                }

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(lang.select("Model name", "模型名称"))
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                    TextField(
                                        lang.select("e.g. gpt-5.5 / claude-opus-4-6", "例如 gpt-5.5 / claude-opus-4-6"),
                                        text: $newModel
                                    )
                                    .textFieldStyle(.roundedBorder)
                                    .frame(minWidth: 190)
                                }

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(lang.select("Input price", "输入价"))
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                    DecimalField(value: $newInputPrice, accessibilityLabel: lang.select("Input price", "输入价"))
                                        .frame(width: 88)
                                }

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(lang.select("Output price", "输出价"))
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                    DecimalField(value: $newOutputPrice, accessibilityLabel: lang.select("Output price", "输出价"))
                                        .frame(width: 88)
                                }

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(lang.select("Cache price", "缓存价"))
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                    DecimalField(value: $newCachePrice, accessibilityLabel: lang.select("Cache price", "缓存价"))
                                        .frame(width: 88)
                                }

                                Button {
                                    addPricing()
                                } label: {
                                    Label(lang.select("Add / Update", "添加 / 更新"), systemImage: "plus")
                                }
                                .scopePrimaryButtonStyle()
                                .disabled(newModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }

                            AnimatedBannerSlot(value: validationMessage) {
                                if !validationMessage.isEmpty {
                                    HStack(spacing: 6) {
                                        Image(systemName: validationIsSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                            .font(.caption)
                                            .foregroundStyle(validationIsSuccess ? ScopePalette.statusSuccess : ScopePalette.statusWarning)
                                            .accessibilityHidden(true)
                                        Text(validationMessage)
                                            .font(.caption)
                                            .foregroundStyle(validationIsSuccess ? ScopePalette.statusSuccessText : ScopePalette.statusWarningText)
                                    }
                                }
                            }

                            Text(lang.select(
                                "Note: prices are in USD per million tokens. When a tool and model name match a usage record, its cost is re-estimated using these prices.",
                                "说明：单价单位为美元 / 百万 tokens。若工具和模型名称与 usage 记录匹配，费用会使用这里的价格重新估算。"
                            ))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }

                    ScopeCard(padding: 0) {
                        Table($store.pricing) {
                            TableColumn(lang.select("Tool", "工具")) { row in
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(row.wrappedValue.tool.displayColor)
                                        .frame(width: 7, height: 7)
                                        .accessibilityHidden(true)
                                    Text(row.wrappedValue.tool.rawValue)
                                        .lineLimit(1)
                                }
                            }
                            .width(min: 112, ideal: 136)

                            TableColumn(lang.select("Model", "模型")) { row in
                                TextField(lang.select("Model", "模型"), text: row.model)
                                    .textFieldStyle(.plain)
                            }
                            .width(min: 160, ideal: 220)

                            TableColumn(lang.select("Input", "输入")) { row in
                                DecimalField(value: row.inputPerMillion, isBordered: false)
                            }
                            .width(min: 76, ideal: 96)
                            .alignment(.trailing)

                            TableColumn(lang.select("Output", "输出")) { row in
                                DecimalField(value: row.outputPerMillion, isBordered: false)
                            }
                            .width(min: 76, ideal: 96)
                            .alignment(.trailing)

                            TableColumn(lang.select("Cache", "缓存")) { row in
                                DecimalField(value: row.cachePerMillion, isBordered: false)
                            }
                            .width(min: 76, ideal: 96)
                            .alignment(.trailing)

                            TableColumn(lang.select("Delete", "删除")) { row in
                                HStack {
                                    Spacer(minLength: 0)
                                    Button(role: .destructive) {
                                        pendingDelete = row.wrappedValue
                                    } label: {
                                        Image(systemName: "trash")
                                            .foregroundStyle(ScopePalette.statusDanger)
                                    }
                                    .buttonStyle(.borderless)
                                    .help(lang.select("Delete this price", "删除该定价"))
                                    .accessibilityLabel(lang.select(
                                        "Delete \(row.wrappedValue.tool.rawValue) \(row.wrappedValue.model)",
                                        "删除 \(row.wrappedValue.tool.rawValue) \(row.wrappedValue.model)"
                                    ))
                                    Spacer(minLength: 0)
                                }
                            }
                            .width(56)
                            .alignment(.center)
                        }
                        // A scrolling table keeps the solid system background: with scroll bars shown (System
                        // Settings › Show scroll bars › Always), the table draws an opaque header corner and
                        // scroller track that would sit on the glass as patches.
                        .tableStyle(.inset(alternatesRowBackgrounds: true))
                        .onChange(of: store.pricing) { _, _ in
                            store.saveAllPricing()
                        }
                        .confirmationDialog(
                            lang.select("Delete this price?", "删除该定价？"),
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            presenting: pendingDelete
                        ) { item in
                            Button(
                                lang.select("Delete \(item.tool.rawValue) / \(item.model)", "删除 \(item.tool.rawValue) / \(item.model)"),
                                role: .destructive
                            ) {
                                store.deletePricing(item)
                                validationIsSuccess = true
                                validationMessage = lang.select(
                                    "Deleted price for \(item.tool.rawValue) / \(item.model)",
                                    "已删除 \(item.tool.rawValue) / \(item.model) 的定价"
                                )
                                pendingDelete = nil
                            }
                            Button(lang.select("Cancel", "取消"), role: .cancel) { pendingDelete = nil }
                        } message: { _ in
                            Text(lang.select(
                                "This only removes the price entry; historical usage records are unaffected. You can re-add it anytime.",
                                "仅删除该价格条目，不影响历史用量记录，可随时重新添加。"
                            ))
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .padding(.horizontal, ScopeMetrics.pageHorizontalPadding)
        .padding(.vertical, ScopeMetrics.pageVerticalPadding)
    }

    private func addPricing() {
        let model = newModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            validationIsSuccess = false
            validationMessage = lang.select("Model name cannot be empty", "模型名称不能为空")
            return
        }
        let item = ModelPricing(
            tool: newTool,
            model: model,
            inputPerMillion: newInputPrice,
            outputPerMillion: newOutputPrice,
            cachePerMillion: newCachePrice
        )
        let existed = store.pricing.contains { $0.tool == newTool && $0.model.caseInsensitiveCompare(model) == .orderedSame }
        store.setPricing(item)
        validationIsSuccess = true
        if existed {
            validationMessage = lang.select(
                "Updated and saved price for \(newTool.rawValue) / \(model)",
                "已更新并保存 \(newTool.rawValue) / \(model) 的价格"
            )
        } else {
            validationMessage = lang.select(
                "Added and saved price for \(newTool.rawValue) / \(model)",
                "已添加并保存 \(newTool.rawValue) / \(model) 的价格"
            )
        }
        newModel = ""
        newInputPrice = 0
        newOutputPrice = 0
        newCachePrice = 0
    }
}

struct DecimalField: View {
    @Binding var value: Decimal
    var isBordered: Bool = true
    var accessibilityLabel: String? = nil

    var body: some View {
        Group {
            if isBordered {
                TextField("", value: $value, format: .number.precision(.fractionLength(0...4)), prompt: Text("0"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
            } else {
                TextField("", value: $value, format: .number.precision(.fractionLength(0...4)), prompt: Text("0"))
                    .labelsHidden()
                    .textFieldStyle(.plain)
            }
        }
        .monospacedDigit()
        .multilineTextAlignment(.trailing)
        .frame(minWidth: 70)
        .modifier(OptionalAccessibilityLabelModifier(label: accessibilityLabel))
    }
}

private struct OptionalAccessibilityLabelModifier: ViewModifier {
    let label: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let label {
            content.accessibilityLabel(label)
        } else {
            content
        }
    }
}

struct BudgetsView: View {
    @EnvironmentObject private var store: UsageStore
    @Environment(\.appLanguage) private var lang
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var saveMessage = ""
    @State private var savePulse = 0

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent(lang.select("Budget Progress Basis", "预算进度计算")) {
                        Picker(lang.select("Budget Progress Basis", "预算进度计算"), selection: $store.budgetProgressMode) {
                            ForEach(BudgetProgressMode.allCases) { mode in
                                Text(mode.displayName(lang)).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 180)
                    }

                    FormFootnote(lang.select(
                        "The progress switch only controls whether the bar is computed by tokens or cost.",
                        "预算进度开关仅控制进度条按 Tokens 或费用计算。"
                    ))
                }

                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                    GridRow {
                        Text(lang.select("Period", "周期"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        Text(lang.select("Token Limit", "Token 上限"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .gridColumnAlignment(.trailing)

                        Text(lang.select("Cost Limit (USD)", "费用上限 (USD)"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .gridColumnAlignment(.trailing)

                        Color.clear
                            .gridCellUnsizedAxes([.horizontal, .vertical])
                    }

                    ForEach($store.budgets) { $rule in
                        GridRow {
                            Text(rule.period.displayName(lang))
                                .font(.body.weight(.medium))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .frame(minWidth: 72, alignment: .leading)

                            TextField("", value: $rule.tokenLimit, format: .number, prompt: Text("0"))
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .monospacedDigit()
                                .multilineTextAlignment(.trailing)
                                .frame(minWidth: 196, idealWidth: 214, maxWidth: 244)
                                .accessibilityLabel(lang.select(
                                    "\(rule.period.displayName(lang)) token limit",
                                    "\(rule.period.displayName(lang)) Token 上限"
                                ))

                            DecimalField(
                                value: $rule.costLimit,
                                accessibilityLabel: lang.select(
                                    "\(rule.period.displayName(lang)) cost limit (USD)",
                                    "\(rule.period.displayName(lang)) 费用上限 (USD)"
                                )
                            )
                            .frame(minWidth: 112, idealWidth: 124, maxWidth: 148)

                            Button(lang.select("Save", "保存")) {
                                store.setBudget(rule)
                                saveMessage = lang.select(
                                    "Saved \(rule.period.displayName(lang)) budget",
                                    "已保存 \(rule.period.displayName(lang)) 预算"
                                )
                                if !reduceMotion { savePulse += 1 }
                            }
                            .scopeSecondaryButtonStyle()
                            .fixedSize()
                        }
                    }
                }
                .padding(.vertical, 2)
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 10) {
                    Button {
                        store.saveAllBudgets()
                        saveMessage = lang.select("All budgets saved", "全部预算已保存")
                        if !reduceMotion { savePulse += 1 }
                    } label: {
                        Label(lang.select("Save All Budgets", "保存全部预算"), systemImage: "checkmark.circle")
                    }
                    .scopePrimaryButtonStyle()

                    Button {
                        store.budgets = UsageStore.defaultBudgets()
                        store.saveAllBudgets()
                        saveMessage = lang.select("Restored default budgets", "已恢复默认预算")
                        if !reduceMotion { savePulse += 1 }
                    } label: {
                        Label(lang.select("Restore Defaults", "恢复默认"), systemImage: "arrow.counterclockwise")
                    }
                    .scopeSecondaryButtonStyle()

                    if !saveMessage.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(ScopePalette.statusSuccess)
                                .symbolEffect(.bounce, value: savePulse)
                                .accessibilityHidden(true)
                            Text(saveMessage)
                                .font(.caption)
                                .foregroundStyle(ScopePalette.statusSuccessText)
                        }
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.95)))
                    }
                    Spacer(minLength: 0)
                }
                .animation(reduceMotion ? ScopeMotion.reducedFade : ScopeMotion.easeOut(duration: 0.18), value: saveMessage)
            } header: {
                GroupedFormPageHeader(
                    title: lang.select("Budgets", "预算"),
                    subtitle: lang.select(
                        "Daily / weekly / monthly token and cost budgets, with 80% and 100% tiered alerts",
                        "每日 / 每周 / 每月 tokens 与费用预算，80% 和 100% 分级提醒"
                    )
                ) {
                    Text(lang.select("Budget Settings", "预算设置"))
                        .font(.headline)
                        .foregroundStyle(.primary)
                }
            } footer: {
                FormFootnote(lang.select(
                    "Note: cost budgets are in USD. After editing you can save a single period or all of them. Budgets are written to SQLite and kept across restarts.",
                    "说明：费用预算单位为美元；修改后可单独保存某一周期，也可以保存全部。预算会写入 SQLite，重启后保留。"
                ))
            }

            Section {
                BudgetOverviewView(
                    rows: store.dashboardSnapshot.budgetRows,
                    budgetProgressMode: $store.budgetProgressMode,
                    showsCardChrome: false
                )
            } header: {
                Text(lang.select("Current Progress", "当前进度"))
                    .textCase(nil)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .onChange(of: store.budgets) { _, _ in
            store.saveAllBudgets()
        }
    }
}
