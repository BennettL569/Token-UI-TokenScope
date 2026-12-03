import SwiftUI
import TokenScopeCore

struct SyncView: View {
    @EnvironmentObject private var store: UsageStore
    @Environment(\.appLanguage) private var lang
    @State private var server = ""
    @State private var username = ""
    @State private var password = ""
    @State private var folder = ""
    @State private var confirmDisconnect = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HeaderBar(title: lang.select("Sync", "同步"), subtitle: lang.select("Combine the usage statistics of all your Macs through your own WebDAV storage", "通过你自己的 WebDAV 网盘，合并多台 Mac 的用量统计"))
                accountPanel
                if store.syncSettings.isConfigured { syncPanel }
                if let message = store.syncMessage {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(store.syncFailed ? Color.orange : Color.green)
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .onAppear(perform: loadAccount)
        .confirmationDialog(lang.select("Remove the sync account? Usage already merged on this Mac and the files on the server are kept.", "移除同步账号？已合并到本机的用量和服务器上的文件都会保留。"), isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button(lang.select("Remove", "移除"), role: .destructive) {
                store.disconnectSync()
                loadAccount()
            }
            Button(lang.select("Cancel", "取消"), role: .cancel) {}
        }
    }

    private var accountPanel: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 12) {
                Text(lang.select("WebDAV account", "WebDAV 账号")).font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        Text(lang.select("Server address", "服务器地址"))
                        TextField("https://dav.jianguoyun.com/dav/", text: $server)
                    }
                    GridRow {
                        Text(lang.select("User name", "用户名"))
                        TextField("", text: $username)
                    }
                    GridRow {
                        Text(lang.select("Password", "密码"))
                        SecureField(store.syncSettings.isConfigured ? lang.select("Saved — leave empty to keep it", "已保存，留空则不修改") : lang.select("Usually an app password", "通常是网盘的「应用密码」"), text: $password)
                    }
                    GridRow {
                        Text(lang.select("Folder", "文件夹"))
                        TextField("TokenScope", text: $folder)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 560)
                HStack {
                    Button {
                        Task {
                            await store.connectSync(server: server, username: username, password: password, folder: folder)
                            if !store.syncFailed { loadAccount() }
                        }
                    } label: {
                        Label(lang.select("Test and save", "测试并保存"), systemImage: "checkmark.circle")
                    }
                    .disabled(server.trimmingCharacters(in: .whitespaces).isEmpty || store.isSyncing)
                    if store.syncSettings.isConfigured {
                        Button(role: .destructive) { confirmDisconnect = true } label: {
                            Label(lang.select("Remove account", "移除账号"), systemImage: "trash")
                        }
                        .disabled(store.isSyncing)
                    }
                }
                Text(lang.select("Use the same account and folder on every Mac. The password is kept in the macOS Keychain. Synced records hold token counts, costs, model names, account labels and log file paths, never conversation content.", "每台 Mac 使用相同的账号和文件夹即可。密码保存在 macOS 钥匙串中。同步的记录包含 Token 数、费用、模型名、账号标识和日志文件路径，不含任何对话内容。"))
                    .font(.caption)
                    .foregroundStyle(Color.scopeTextMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var syncPanel: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 12) {
                Text(lang.select("Sync mode", "同步方式")).font(.headline)
                HStack(spacing: 14) {
                    Picker(lang.select("Sync mode", "同步方式"), selection: $store.syncSettings.automatic) {
                        Text(lang.select("Manual", "手动")).tag(false)
                        Text(lang.select("Automatic", "自动")).tag(true)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                    if store.syncSettings.automatic {
                        Text(lang.select("Every", "间隔"))
                        Picker(lang.select("Every", "间隔"), selection: $store.syncSettings.interval) {
                            ForEach(WebDAVSyncSettings.intervals) { Text($0.displayName(lang)).tag($0) }
                        }
                        .labelsHidden()
                        .frame(width: 130)
                    }
                }
                HStack {
                    Button {
                        Task { await store.syncNow() }
                    } label: {
                        Label(lang.select("Sync now", "立即同步"), systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.neonBlue)
                    .disabled(store.isSyncing)
                    if store.isSyncing { ProgressView().controlSize(.small) }
                }
                Text(lang.select("Automatic sync also runs once when the app starts. Shorter intervals use more of your storage provider's traffic.", "自动同步在应用启动时也会执行一次。间隔越短，消耗的网盘流量越多。"))
                    .font(.caption)
                    .foregroundStyle(Color.scopeTextMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func loadAccount() {
        server = store.syncSettings.server
        username = store.syncSettings.username
        folder = store.syncSettings.folder
        password = ""
    }
}
