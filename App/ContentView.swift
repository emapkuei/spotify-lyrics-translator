import SwiftUI
import Translation

struct ContentView: View {
    @ObservedObject var viewModel: PlayerViewModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var translator: AppleTranslationCoordinator
    @State private var showingSettings = false

    init(viewModel: PlayerViewModel, settings: AppSettings) {
        _viewModel = ObservedObject(wrappedValue: viewModel)
        _settings = ObservedObject(wrappedValue: settings)
        _translator = ObservedObject(wrappedValue: viewModel.translator)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    modePicker
                    if settings.mode == .manual {
                        recognitionCard
                        manualSearchCard
                        if !viewModel.manualCandidates.isEmpty {
                            candidateCard
                        }
                    }
                    trackHeader
                    lyricCard
                    if settings.mode == .manual, viewModel.hasManualTrack,
                       !viewModel.snapshot.lines.isEmpty {
                        manualControls
                        allLinesCard
                    }
                    if let plain = viewModel.plainLyrics,
                       viewModel.snapshot.lines.isEmpty {
                        plainLyricsCard(plain)
                    }
                    if let status = viewModel.statusMessage {
                        Label(status, systemImage: "info.circle")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if settings.mode == .automatic {
                        automaticControls
                    } else if !viewModel.snapshot.lines.isEmpty {
                        Button("重新翻譯這首") { viewModel.retranslate() }
                            .buttonStyle(.bordered)
                            .disabled(viewModel.isTranslating)
                    }
                }
                .padding()
            }
            .navigationTitle("歌詞翻譯")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("設定")
                }
            }
            .sheet(isPresented: $showingSettings, onDismiss: {
                viewModel.refreshSettings()
            }) {
                SettingsView(viewModel: viewModel, settings: settings)
            }
        }
        // Apple Translation session host: must stay attached to a live view so
        // the system can prompt for language-pack downloads when needed.
        .onOpenURL { url in
            viewModel.handleIncomingURL(url)
        }
        .translationTask(translator.configuration) { session in
            await translator.process(session: session)
        }
    }

    // MARK: - Mode

    private var modePicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("模式", selection: Binding(
                get: { settings.mode },
                set: { viewModel.setMode($0) })) {
                ForEach(AppMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            Text(settings.mode == .manual
                 ? "免費預設模式：不需要 Spotify Premium，也不需要 Developer App。搜尋歌曲、選歌詞，在 Spotify 播放時按「開始同步」。"
                 : "進階選配：自動讀取 Spotify 播放狀態。需要 Spotify Developer App（擁有者必須有 Premium）或被加入該 App 的 allowlist；沒有 Premium 請用手動同步。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }


    // MARK: - Music recognition

    private var recognitionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("自動聽歌辨識（最方便）").font(.headline)
            Text("音樂播放中按下面按鈕，App 會聽幾秒辨識歌名，自動找同步歌詞、選好版本並跳到目前進度開始同步。換歌再按一次就好，不用搜尋。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if viewModel.isRecognizing {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在聆聽辨識…")
                    Spacer()
                    Button("取消辨識", role: .destructive) {
                        viewModel.cancelRecognition()
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                Button {
                    viewModel.recognizeAndSync()
                } label: {
                    Label("聽歌辨識並自動同步", systemImage: "waveform")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            if let status = viewModel.recognitionStatus {
                Label(status, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Text("注意：免費簽署通常沒有 ShazamKit 目錄權限（需付費 Apple Developer Program），App 內辨識可能失敗。失敗時請用下面免費的捷徑備援，一樣自動搜尋並開始同步。")
                .font(.caption)
                .foregroundStyle(.secondary)
            DisclosureGroup("免費備援：iOS 捷徑設定（一次就好）") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. 打開 iPhone 的「捷徑」App，點右上角 ＋ 新增捷徑，命名「歌詞辨識」。")
                    Text("2. 點「加入動作」，搜尋並加入「辨識音樂」。")
                    Text("3. 再加入「URL 編碼」：把輸入改成「辨識音樂」的「標題」；同樣再加一個「URL 編碼」，輸入改成「辨識音樂」的「藝人」。")
                    Text("4. 加入「文字」，內容填：lyricstranslator://recognize?title=（插入第 3 步第一個 URL 編碼結果）&artist=（插入第二個 URL 編碼結果）")
                    Text("5. 加入「開啟 URL」，輸入選上一步的「文字」。點完成。")
                    Text("之後音樂播放中執行這個捷徑（可加到主畫面或控制中心），辨識完會自動打開本 App、找同步歌詞並開始同步。捷徑辨識不提供歌曲進度，同步會從開頭開始；對不準時點目前唱到的那一句歌詞跳過去，或用微調。")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 6)
            }
            .font(.subheadline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    // MARK: - Manual search

    private var manualSearchCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("1. 找這首歌的同步歌詞").font(.headline)
            HStack(spacing: 10) {
                TextField("貼上 Spotify 歌曲連結（選用）",
                          text: $viewModel.manualLink)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                Button("解析連結") { viewModel.resolveManualLink() }
                    .buttonStyle(.bordered)
                    .disabled(viewModel.manualLink
                        .trimmingCharacters(in: .whitespaces).isEmpty
                        || viewModel.isSearchingManual)
            }
            Text("連結只用 Spotify 公開 oEmbed 解析歌名與封面，不需登入；歌手請從搜尋候選確認，或自己補上。")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("歌名（必填）", text: $viewModel.manualTitle)
            TextField("歌手（建議填，比較準）", text: $viewModel.manualArtist)
            HStack(spacing: 10) {
                TextField("專輯（選用）", text: $viewModel.manualAlbum)
                TextField("長度 3:45（選用）", text: $viewModel.manualDurationText)
                    .keyboardType(.numbersAndPunctuation)
                    .frame(maxWidth: 130)
            }
            Button {
                viewModel.searchManual()
            } label: {
                if viewModel.isSearchingManual {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("搜尋中…")
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    Label("搜尋歌詞", systemImage: "magnifyingglass")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(viewModel.isSearchingManual)
        }
        .textFieldStyle(.roundedBorder)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private var candidateCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("2. 選正確的版本").font(.headline)
            ForEach(viewModel.manualCandidates.prefix(10)) { candidate in
                Button {
                    viewModel.selectManualCandidate(candidate)
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(candidate.trackName.isEmpty
                                 ? "（無歌名）" : candidate.trackName)
                                .font(.body.bold())
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                            Text(candidateLine(candidate))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer()
                        Text(candidate.instrumental ? "純音樂"
                             : candidate.hasSyncedLyrics ? "同步" : "純文字")
                            .font(.caption.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(candidate.hasSyncedLyrics
                                        ? Color.green.opacity(0.2)
                                        : Color.secondary.opacity(0.15),
                                        in: Capsule())
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                if candidate.id != viewModel.manualCandidates.prefix(10).last?.id {
                    Divider()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private func candidateLine(_ candidate: LyricsCandidate) -> String {
        var parts: [String] = []
        if !candidate.artistName.isEmpty { parts.append(candidate.artistName) }
        if !candidate.albumName.isEmpty { parts.append(candidate.albumName) }
        if candidate.duration > 0 { parts.append(timeString(candidate.duration)) }
        return parts.joined(separator: " · ")
    }

    // MARK: - Manual playback controls

    private var manualControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("3. 在 Spotify 播放，同時按開始同步").font(.headline)
            Button {
                viewModel.toggleManualPlayback()
            } label: {
                Label(viewModel.manualClock.isPlaying ? "暫停同步" : "開始同步",
                      systemImage: viewModel.manualClock.isPlaying
                        ? "pause.fill" : "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            HStack(spacing: 10) {
                Button("倒退 5 秒") { viewModel.manualSeek(by: -5) }
                Button("快進 5 秒") { viewModel.manualSeek(by: 5) }
                Spacer()
                Button("重新開始") { viewModel.manualRestart() }
            }
            .buttonStyle(.bordered)

            HStack(spacing: 10) {
                Text("微調")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button("歌詞太早 -0.5") { viewModel.manualAdjustOffset(by: -0.5) }
                Button("歌詞太晚 +0.5") { viewModel.manualAdjustOffset(by: 0.5) }
                Spacer()
                Text(String(format: "%+.1f 秒", viewModel.manualClock.offset))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.bordered)

            Text("廣告、暫停或跳歌會讓時間偏移：暫停 Spotify 時也按「暫停同步」，回來再繼續；差一點點就用微調，差很多就點下面任一句歌詞直接跳過去。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private var allLinesCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("全部歌詞（點任一句跳到那裡）").font(.headline)
                .padding(.bottom, 6)
            ForEach(Array(viewModel.snapshot.lines.enumerated()), id: \.offset) { index, line in
                Button {
                    viewModel.manualJump(toLineAt: index)
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Text(timeString(line.time))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .frame(width: 42, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(line.original.isEmpty ? "♪" : line.original)
                                .font(index == viewModel.currentLineIndex
                                      ? .body.bold() : .body)
                                .foregroundStyle(index == viewModel.currentLineIndex
                                                 ? .primary : .secondary)
                                .multilineTextAlignment(.leading)
                            if let translation = line.translation {
                                Text(translation)
                                    .font(.callout)
                                    .foregroundStyle(.tertiary)
                                    .multilineTextAlignment(.leading)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                    .background(index == viewModel.currentLineIndex
                                ? Color.accentColor.opacity(0.12) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    // MARK: - Track + current lyric

    private var trackHeader: some View {
        HStack(spacing: 14) {
            if let urlString = viewModel.snapshot.track?.artworkURL,
               let url = URL(string: urlString) {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Color.secondary.opacity(0.2)
                }
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(viewModel.snapshot.track?.title ?? "尚未選歌")
                    .font(.title3.bold())
                    .lineLimit(2)
                Text(viewModel.snapshot.track?.artist
                     ?? (settings.mode == .manual
                         ? "先搜尋歌曲並選一個有同步歌詞的版本"
                         : "在 Spotify 播放一首歌，這裡會跟著顯示"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let track = viewModel.snapshot.track {
                    Text("\(timeString(viewModel.progress)) / \(timeString(track.duration))\(viewModel.snapshot.isPlaying ? "" : "（暫停）")")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }

    private var lyricCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if viewModel.isLoadingLyrics {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在找同步歌詞…")
                }
                .foregroundStyle(.secondary)
            } else if let line = viewModel.currentLine {
                Text(line.original.isEmpty ? "♪" : line.original)
                    .font(.system(size: 30, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true)
                if let translation = line.translation {
                    Text(translation)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !line.original.isEmpty {
                    Text(LanguageDetector.isChinese(line.original)
                         ? "中文歌詞，不需翻譯"
                         : (viewModel.isTranslating ? "翻譯中…" : "尚無翻譯"))
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                }
                if let next = viewModel.nextLine, !next.original.isEmpty {
                    Divider()
                    Text("下一句：\(next.original)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    if let nextTranslation = next.translation {
                        Text(nextTranslation)
                            .font(.callout)
                            .foregroundStyle(.tertiary)
                            .lineLimit(2)
                    }
                }
            } else if viewModel.snapshot.track != nil,
                      let first = viewModel.snapshot.lines.first,
                      viewModel.progress < first.time {
                // Before the first timed line (intro). The old placeholder
                // said "press start sync" even while the clock was already
                // running, which looked like sync was broken.
                Text("♪ 前奏中，第一句在 \(timeString(first.time)) 開始")
                    .font(.title3.bold())
                if let preview = viewModel.snapshot.lines.first(where: { !$0.original.isEmpty }) {
                    Text("第一句：\(preview.original)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Text("如果 Spotify 已經唱到後面了，往下滑點目前唱到的那一句，時間就會跳過去對齊。")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
            } else if viewModel.snapshot.track != nil {
                Text(viewModel.snapshot.statusMessage
                     ?? (settings.mode == .manual
                         ? "按「開始同步」後，這裡會顯示目前唱到的原文與繁中翻譯。"
                         : "等待歌詞…"))
                    .font(.title3)
                    .foregroundStyle(.secondary)
            } else {
                Text(settings.mode == .manual
                     ? "選好歌曲後，這裡會顯示目前唱到的原文，下一行是繁體中文翻譯。"
                     : "連接 Spotify 後，這裡會顯示目前唱到的原文，下一行是繁體中文翻譯。")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private func plainLyricsCard(_ plain: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("純文字歌詞（無同步）").font(.headline)
            Text(plain).font(.body).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    // MARK: - Automatic mode (advanced)

    private var automaticControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Spotify 自動模式（進階選配）").font(.headline)
            Text("需要 Spotify Developer App，且該 App 的擁有者必須有 Premium；或請擁有者把你的帳號加入 allowlist。沒有 Premium 時請用上面的手動同步模式，一樣有翻譯、小工具與 CarPlay。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if viewModel.spotify.isAuthorized {
                HStack {
                    Button("重新翻譯這首") { viewModel.retranslate() }
                        .buttonStyle(.bordered)
                        .disabled(viewModel.snapshot.lines.isEmpty || viewModel.isTranslating)
                    Spacer()
                    Button("登出 Spotify", role: .destructive) { viewModel.signOut() }
                        .buttonStyle(.bordered)
                }
            } else {
                Button {
                    Task { await viewModel.signIn() }
                } label: {
                    Label("登入 Spotify（自動模式）", systemImage: "music.note")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                if settings.spotifyClientID.isEmpty {
                    Text("還沒填 Client ID：點右上角齒輪。注意 Developer App 擁有者需 Premium，見 README「進階選配」。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private func timeString(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
