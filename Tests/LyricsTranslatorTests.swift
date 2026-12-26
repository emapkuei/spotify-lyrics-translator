import XCTest

final class LRCParserTests: XCTestCase {
    func testParsesCentisecondsAndMilliseconds() {
        let lines = LRCParser.parse("""
        [00:12.34]first
        [01:02.345]second
        [02:00]third
        """)
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0].time, 12.34, accuracy: 0.001)
        XCTAssertEqual(lines[1].time, 62.345, accuracy: 0.001)
        XCTAssertEqual(lines[2].time, 120, accuracy: 0.001)
    }

    func testMultipleTimestampsAndOffset() {
        let lines = LRCParser.parse("""
        [offset:500]
        [00:10.00][00:20.00]chorus
        """)
        XCTAssertEqual(lines.map(\.time), [10.5, 20.5])
        XCTAssertEqual(lines.map(\.original), ["chorus", "chorus"])
    }

    func testIgnoresMetadataAndSorts() {
        let lines = LRCParser.parse("""
        [ti:Song]
        [ar:Artist]
        [00:30.00]later
        [00:05.00]earlier
        """)
        XCTAssertEqual(lines.map(\.original), ["earlier", "later"])
    }

    func testEmptyLyricLineKeptAsInstrumentalGap() {
        let lines = LRCParser.parse("[00:01.00]\n[00:02.00]sing")
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].original, "")
    }
}

final class LyricSyncTests: XCTestCase {
    private let lines = [
        LyricLine(time: 5, original: "a"),
        LyricLine(time: 10, original: "b"),
        LyricLine(time: 20, original: "c")
    ]

    func testBeforeFirstLine() {
        XCTAssertNil(LyricSync.lineIndex(in: lines, at: 4.9))
    }

    func testExactAndBetween() {
        XCTAssertEqual(LyricSync.lineIndex(in: lines, at: 5), 0)
        XCTAssertEqual(LyricSync.lineIndex(in: lines, at: 19.9), 1)
        XCTAssertEqual(LyricSync.lineIndex(in: lines, at: 999), 2)
    }

    func testSnapshotProgressInterpolationAndPause() {
        let anchor = Date(timeIntervalSince1970: 1_000)
        var snapshot = LyricSnapshot(
            track: TrackInfo(id: "1", title: "t", artist: "a", album: "al", duration: 100),
            isPlaying: true, anchorProgress: 10, anchorDate: anchor,
            lines: lines, statusMessage: nil, updatedAt: anchor)
        XCTAssertEqual(snapshot.progress(at: anchor.addingTimeInterval(5)), 15, accuracy: 0.001)
        XCTAssertEqual(snapshot.progress(at: anchor.addingTimeInterval(500)), 100, accuracy: 0.001)
        snapshot.isPlaying = false
        XCTAssertEqual(snapshot.progress(at: anchor.addingTimeInterval(500)), 10, accuracy: 0.001)
        XCTAssertNil(snapshot.date(forLineAt: 1))
    }
}

final class LanguageDetectorTests: XCTestCase {
    func testJapaneseKana() {
        XCTAssertEqual(LanguageDetector.detect("今日はいい天気ですね"), "ja")
        XCTAssertEqual(LanguageDetector.detect("ありがとう"), "ja")
    }

    func testChinese() {
        XCTAssertEqual(LanguageDetector.detect("我愛你"), "zh")
        XCTAssertTrue(LanguageDetector.isChinese("繁體中文歌詞"))
    }

    func testKoreanAndEnglish() {
        XCTAssertEqual(LanguageDetector.detect("사랑해요"), "ko")
        XCTAssertEqual(LanguageDetector.detect("I love you baby"), "en")
    }

    func testEmpty() {
        XCTAssertEqual(LanguageDetector.detect("   "), "und")
    }
}

final class ManualSyncClockTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 10_000)

    func testStartPauseResume() {
        var clock = ManualSyncClock()
        XCTAssertFalse(clock.isPlaying)
        XCTAssertEqual(clock.effectiveProgress(at: t0), 0, accuracy: 0.001)
        clock.start(at: t0)
        XCTAssertEqual(clock.effectiveProgress(at: t0.addingTimeInterval(10)),
                       10, accuracy: 0.001)
        clock.pause(at: t0.addingTimeInterval(10))
        XCTAssertEqual(clock.effectiveProgress(at: t0.addingTimeInterval(999)),
                       10, accuracy: 0.001)
        clock.start(at: t0.addingTimeInterval(100))
        XCTAssertEqual(clock.effectiveProgress(at: t0.addingTimeInterval(105)),
                       15, accuracy: 0.001)
    }

    func testSeekByAndClamp() {
        var clock = ManualSyncClock()
        clock.start(at: t0)
        clock.seek(by: 5, at: t0.addingTimeInterval(10), duration: 60)
        XCTAssertEqual(clock.effectiveProgress(at: t0.addingTimeInterval(10), duration: 60),
                       15, accuracy: 0.001)
        clock.seek(by: -100, at: t0.addingTimeInterval(10), duration: 60)
        XCTAssertEqual(clock.effectiveProgress(at: t0.addingTimeInterval(10), duration: 60),
                       0, accuracy: 0.001)
        clock.seek(by: 999, at: t0.addingTimeInterval(10), duration: 60)
        XCTAssertEqual(clock.effectiveProgress(at: t0.addingTimeInterval(10), duration: 60),
                       60, accuracy: 0.001)
    }

    func testOffsetShiftsLyricsOnly() {
        var clock = ManualSyncClock()
        clock.start(at: t0)
        clock.adjustOffset(by: 0.5)
        clock.adjustOffset(by: 0.5)
        XCTAssertEqual(clock.offset, 1.0, accuracy: 0.001)
        XCTAssertEqual(clock.effectiveProgress(at: t0.addingTimeInterval(10)),
                       11, accuracy: 0.001)
        clock.adjustOffset(by: -2)
        XCTAssertEqual(clock.effectiveProgress(at: t0.addingTimeInterval(10)),
                       9, accuracy: 0.001)
    }

    func testJumpToLyricTimeAccountsForOffset() {
        var clock = ManualSyncClock()
        clock.adjustOffset(by: 1)
        clock.seek(toLyricTime: 30, at: t0, duration: 120)
        XCTAssertEqual(clock.effectiveProgress(at: t0, duration: 120),
                       30, accuracy: 0.001)
        clock.start(at: t0)
        XCTAssertEqual(clock.effectiveProgress(at: t0.addingTimeInterval(5), duration: 120),
                       35, accuracy: 0.001)
    }

    func testReset() {
        var clock = ManualSyncClock()
        clock.start(at: t0)
        clock.adjustOffset(by: 1.5)
        clock.reset(at: t0.addingTimeInterval(30))
        XCTAssertFalse(clock.isPlaying)
        XCTAssertEqual(clock.offset, 0, accuracy: 0.001)
        XCTAssertEqual(clock.effectiveProgress(at: t0.addingTimeInterval(999)),
                       0, accuracy: 0.001)
    }
}

final class SpotifyLinkParserTests: XCTestCase {
    func testOpenSpotifyTrackURL() {
        let parsed = SpotifyLinkParser.parse(
            "https://open.spotify.com/track/4cOdK2wGLETKBW3PvgPWqT?si=abc123")
        XCTAssertEqual(parsed?.trackID, "4cOdK2wGLETKBW3PvgPWqT")
        XCTAssertEqual(parsed?.canonicalURL,
                       "https://open.spotify.com/track/4cOdK2wGLETKBW3PvgPWqT")
    }

    func testLocalizedURLAndShareText() {
        let parsed = SpotifyLinkParser.parse(
            "聽聽這首 https://open.spotify.com/intl-ja/track/4cOdK2wGLETKBW3PvgPWqT 好聽")
        XCTAssertEqual(parsed?.trackID, "4cOdK2wGLETKBW3PvgPWqT")
    }

    func testSpotifyURI() {
        let parsed = SpotifyLinkParser.parse("spotify:track:4cOdK2wGLETKBW3PvgPWqT")
        XCTAssertEqual(parsed?.canonicalURL,
                       "https://open.spotify.com/track/4cOdK2wGLETKBW3PvgPWqT")
    }

    func testShortLinkHasNoTrackID() {
        let parsed = SpotifyLinkParser.parse("https://spotify.link/AbC123xYz")
        XCTAssertEqual(parsed?.canonicalURL, "https://spotify.link/AbC123xYz")
        XCTAssertNil(parsed?.trackID)
    }

    func testRejectsNonTrackAndGarbage() {
        XCTAssertNil(SpotifyLinkParser.parse("https://example.com/track/abc"))
        XCTAssertNil(SpotifyLinkParser.parse("just some words"))
        XCTAssertNil(SpotifyLinkParser.parse(""))
        XCTAssertNil(SpotifyLinkParser.parse(
            "https://open.spotify.com/album/4cOdK2wGLETKBW3PvgPWqT"))
    }
}

final class RecognitionTests: XCTestCase {
    func testRecognizedSongMakeTrimsAndValidates() {
        let song = RecognizedSong.make(title: "  Song A ", artist: " Singer ",
                                       offset: 42.5)
        XCTAssertEqual(song?.title, "Song A")
        XCTAssertEqual(song?.artist, "Singer")
        XCTAssertEqual(song?.offset, 42.5)
        XCTAssertNil(RecognizedSong.make(title: "   ", artist: "Singer"))
        XCTAssertNil(RecognizedSong.make(title: nil, artist: "Singer"))
        XCTAssertNil(RecognizedSong.make(title: "Song", artist: nil,
                                         offset: -3)?.offset)
    }

    func testRecognitionURLParsing() {
        let url = URL(string:
            "lyricstranslator://recognize?title=Song%20A&artist=Singer&offset=83.5")!
        let song = RecognitionURLParser.parse(url)
        XCTAssertEqual(song?.title, "Song A")
        XCTAssertEqual(song?.artist, "Singer")
        XCTAssertEqual(song?.offset, 83.5)
    }

    func testRecognitionURLWithoutOffsetAndArtist() {
        let url = URL(string: "lyricstranslator://recognize?title=Song")!
        let song = RecognitionURLParser.parse(url)
        XCTAssertEqual(song?.title, "Song")
        XCTAssertEqual(song?.artist, "")
        XCTAssertNil(song?.offset)
    }

    func testRecognitionURLRejectsCallbackAndGarbage() {
        XCTAssertNil(RecognitionURLParser.parse(
            URL(string: "lyricstranslator://callback?code=abc")!))
        XCTAssertNil(RecognitionURLParser.parse(
            URL(string: "https://example.com/recognize?title=Song")!))
        XCTAssertNil(RecognitionURLParser.parse(
            URL(string: "lyricstranslator://recognize?artist=Singer")!))
    }

    func testOffsetCorrectionAddsElapsedAndClamps() {
        XCTAssertEqual(
            RecognitionOffset.corrected(baseOffset: 80,
                                        elapsedSinceRecognition: 3.5,
                                        duration: 240),
            83.5, accuracy: 0.001)
        XCTAssertEqual(
            RecognitionOffset.corrected(baseOffset: nil,
                                        elapsedSinceRecognition: 2),
            2, accuracy: 0.001)
        XCTAssertEqual(
            RecognitionOffset.corrected(baseOffset: 238,
                                        elapsedSinceRecognition: 10,
                                        duration: 240),
            240, accuracy: 0.001)
        XCTAssertEqual(
            RecognitionOffset.corrected(baseOffset: 10,
                                        elapsedSinceRecognition: -5),
            10, accuracy: 0.001)
    }

    private func candidate(id: String, title: String, artist: String,
                           duration: TimeInterval, synced: Bool,
                           instrumental: Bool = false) -> LyricsCandidate {
        LyricsCandidate(
            id: id, trackName: title, artistName: artist, albumName: "",
            duration: duration, instrumental: instrumental,
            plainLyrics: synced ? nil : "plain",
            syncedLines: synced
                ? [LyricLine(time: 1, original: "line")] : [])
    }

    func testBestCandidatePrefersSyncedExactMatch() {
        let candidates = [
            candidate(id: "1", title: "Song A", artist: "Singer",
                      duration: 240, synced: false),
            candidate(id: "2", title: "Song A", artist: "Other",
                      duration: 240, synced: true),
            candidate(id: "3", title: "Song A", artist: "Singer",
                      duration: 241, synced: true)
        ]
        let best = CandidateRanking.best(in: candidates, title: "Song A",
                                         artist: "Singer", duration: 240)
        XCTAssertEqual(best?.id, "3")
    }

    func testBestCandidateDurationClosenessAndInstrumentalPenalty() {
        let candidates = [
            candidate(id: "far", title: "Song", artist: "Singer",
                      duration: 300, synced: true),
            candidate(id: "near", title: "Song", artist: "Singer",
                      duration: 242, synced: true),
            candidate(id: "inst", title: "Song", artist: "Singer",
                      duration: 240, synced: true, instrumental: true)
        ]
        let best = CandidateRanking.best(in: candidates, title: "Song",
                                         artist: "Singer", duration: 240)
        XCTAssertEqual(best?.id, "near")
    }

    func testMatchScorePartialTitle() {
        XCTAssertEqual(CandidateRanking.matchScore("Song", "song"), 1)
        XCTAssertEqual(
            CandidateRanking.matchScore("Song - Single", "Song"), 0.5)
        XCTAssertEqual(CandidateRanking.matchScore("Other", "Song"), 0)
    }
}
