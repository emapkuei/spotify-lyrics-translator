import SwiftUI

struct SettingsView: View {
    @ObservedObject var viewModel: PlayerViewModel
    @ObservedObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var diagnosticRefresh = 0

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Spotify Client ID", text: $settings.spotifyClientID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                    LabeledContent("Redirect URI", value: settings.redirectURI)
                        .font(.footnote)
                } header: {
                    Text("Spotify 自動模式（進階選配）")
                } footer: {
                    Text("手動同步模式（預設、免費）不需要這裡的任何設定。只有自動模式才需要 Client ID，且 Spotify Developer App 的擁有者必須有 Premium，或把你的帳號加入 allowlist。Client ID 不是密碼，可以填在這裡；請不要把 Spotify 密碼、Client Secret 或任何 token 貼給任何人。Redirect URI 必須和 Dashboard 裡註冊的完全一致。")
                }

                Section {
                    Picker("原文語言", selection: $settings.sourceLanguageOverride) {
                        ForEach(SourceLanguageOverride.allCases) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                } header: {
                    Text("翻譯")
                } footer: {
                    Text("翻譯使用 Apple 裝置端翻譯，目標語言固定為繁體中文。第一次使用某種語言時，系統可能會詢問下載語言包。中文歌詞不會重複翻譯。")
                }

                Section {
                    Toggle("即時動態（鎖定畫面／CarPlay）", isOn: $settings.liveActivityEnabled)
                    Toggle("背景保持更新（靜音音訊）", isOn: $settings.backgroundKeepAlive)
                } header: {
                    Text("顯示")
                } footer: {
                    Text("CarPlay 小工具會依歌詞時間軸自動換句，不需要背景保持更新。即時動態在 App 被系統暫停時可能停在上一句；開啟背景保持更新可改善，但會增加耗電。")
                }

                // 0.2.6: CarPlay diagnostic. Read-only flags/counts only —
                // no group IDs, account data or song titles — so the whole
                // section can be screenshotted and sent back as-is.
                Section {
                    ForEach(LiveActivityManager.diagnosticLines(), id: \.self) { line in
                        Text(line)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                    ForEach(SharedStore.diagnosticLines(), id: \.self) { line in
                        Text(line)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                    Text("lastSave: \(SharedStore.lastSaveDiagnostic)")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                    Button("重新整理診斷（\(diagnosticRefresh)）") {
                        diagnosticRefresh += 1
                    }
                } header: {
                    Text("CarPlay 診斷（0.2.6）")
                } footer: {
                    Text("播歌並開始同步後，回到這裡按「重新整理診斷」，把這一整段截圖傳回來即可。內容只有開關狀態和數量，沒有帳號或個人資料。")
                }

                Section {
                    Text("歌詞來源：LRCLIB 社群資料庫（個人試作）。Spotify 官方 API 不提供歌詞。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("開車時請勿盯著歌詞看；歌詞顯示是給乘客或停車時使用的。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("關於")
                }
            }
            .navigationTitle("設定")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
