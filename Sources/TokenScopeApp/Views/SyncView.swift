import SwiftUI
import TokenScopeCore

struct SyncView: View {
    @EnvironmentObject private var store: UsageStore
    @Environment(\.appLanguage) private var lang
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var server = ""
    @State private var username = ""
    @State private var password = ""
    @State private var folder = ""
    @State private var confirmDisconnect = false
    @State private var syncCompletionPulse = 0

    var body: some View {
        Form {
            accountSection

            if store.syncSettings.isConfigured {
                syncSection
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .onAppear(perform: loadAccount)
        .onChange(of: store.isSyncing) { wasSyncing, isNowSyncing in
            if wasSyncing && !isNowSyncing && !reduceMotion {
                syncCompletionPulse += 1
            }
        }
        .confirmationDialog(
            lang.select(
                "Remove the sync account? Usage already merged on this Mac and the files on the server are kept.",
                "移除同步账号？已合并到本机的用量和服务器上的文件都会保留。"
            ),
            isPresented: $confirmDisconnect,
            titleVisibility: .visible
        ) {
            Button(lang.select("Remove", "移除"), role: .destructive) {
                store.disconnectSync()
                loadAccount()
            }
            Button(lang.select("Cancel", "取消"), role: .cancel) {}
        }
    }

    private var accountSection: some View {
        Section {
            TextField(
                lang.select("Server address", "服务器地址"),
                text: $server,
                prompt: Text("https://dav.jianguoyun.com/dav/")
            )

            TextField(
                lang.select("User name", "用户名"),
                text: $username
            )

            SecureField(
                lang.select("Password", "密码"),
                text: $password,
                prompt: Text(store.syncSettings.isConfigured
                             ? lang.select("Saved — leave empty to keep it", "已保存，留空则不修改")
                             : lang.select("Usually an app password", "通常是网盘的「应用密码」"))
            )

            TextField(
                lang.select("Folder", "文件夹"),
                text: $folder,
                prompt: Text("TokenScope")
            )

            HStack(spacing: 10) {
                if store.syncSettings.isConfigured {
                    Button {
                        testAndSave()
                    } label: {
                        Label(lang.select("Test and save", "测试并保存"), systemImage: "checkmark.circle")
                    }
                    .disabled(server.trimmingCharacters(in: .whitespaces).isEmpty || store.isSyncing)

                    Button(role: .destructive) { confirmDisconnect = true } label: {
                        Label(lang.select("Remove account", "移除账号"), systemImage: "trash")
                    }
                    .disabled(store.isSyncing)
                } else {
                    Button {
                        testAndSave()
                    } label: {
                        Label(lang.select("Test and save", "测试并保存"), systemImage: "checkmark.circle")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ScopePalette.accent)
                    .disabled(server.trimmingCharacters(in: .whitespaces).isEmpty || store.isSyncing)
                }

                if store.isSyncing && !store.syncSettings.isConfigured {
                    ProgressView()
                        .controlSize(.small)
                }
                Spacer(minLength: 0)
            }
        } header: {
            GroupedFormPageHeader(
                title: lang.select("Sync", "同步"),
                subtitle: lang.select(
                    "Combine the usage statistics of all your Macs through your own WebDAV storage",
                    "通过你自己的 WebDAV 网盘，合并多台 Mac 的用量统计"
                )
            ) {
                VStack(alignment: .leading, spacing: 12) {
                    AnimatedBannerSlot(value: store.syncMessage) {
                        if let message = store.syncMessage {
                            InlineNoticeBanner(
                                tone: store.syncFailed ? .warning : .success,
                                message: message
                            )
                        }
                    }

                    Text(lang.select("WebDAV account", "WebDAV 账号"))
                        .font(.headline)
                        .foregroundStyle(.primary)
                }
            }
        } footer: {
            FormFootnote(lang.select(
                "Use the same account and folder on every Mac. The password is kept in the macOS Keychain. Synced records hold token counts, costs, model names, account labels and log file paths, never conversation content.",
                "每台 Mac 使用相同的账号和文件夹即可。密码保存在 macOS 钥匙串中。同步的记录包含 Token 数、费用、模型名、账号标识和日志文件路径，不含任何对话内容。"
            ))
        }
    }

    private var syncSection: some View {
        Section {
            LabeledContent(lang.select("Sync mode", "同步方式")) {
                Picker(lang.select("Sync mode", "同步方式"), selection: $store.syncSettings.automatic) {
                    Text(lang.select("Manual", "手动")).tag(false)
                    Text(lang.select("Automatic", "自动")).tag(true)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 180)
            }

            if store.syncSettings.automatic {
                Picker(lang.select("Every", "间隔"), selection: $store.syncSettings.interval) {
                    ForEach(WebDAVSyncSettings.intervals) { Text($0.displayName(lang)).tag($0) }
                }
                .pickerStyle(.menu)
            }

            HStack(spacing: 10) {
                Button {
                    Task { await store.syncNow() }
                } label: {
                    Label {
                        Text(lang.select("Sync now", "立即同步"))
                    } icon: {
                        RotatingRefreshIcon(
                            systemName: "arrow.triangle.2.circlepath",
                            isSpinning: store.isSyncing,
                            completionPulse: syncCompletionPulse
                        )
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(ScopePalette.accent)
                .disabled(store.isSyncing)

                if store.isSyncing {
                    ProgressView()
                        .controlSize(.small)
                }
                Spacer(minLength: 0)
            }
        } header: {
            Text(lang.select("Sync mode", "同步方式"))
                .textCase(nil)
        } footer: {
            FormFootnote(lang.select(
                "Automatic sync also runs once when the app starts. Shorter intervals use more of your storage provider's traffic.",
                "自动同步在应用启动时也会执行一次。间隔越短，消耗的网盘流量越多。"
            ))
        }
    }

    private func testAndSave() {
        Task {
            await store.connectSync(server: server, username: username, password: password, folder: folder)
            if !store.syncFailed { loadAccount() }
        }
    }

    private func loadAccount() {
        server = store.syncSettings.server
        username = store.syncSettings.username
        folder = store.syncSettings.folder
        password = ""
    }
}
