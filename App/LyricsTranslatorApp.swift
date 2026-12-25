import SwiftUI

@main
struct LyricsTranslatorApp: App {
    @StateObject private var settings: AppSettings
    @StateObject private var viewModel: PlayerViewModel

    init() {
        let settings = AppSettings()
        _settings = StateObject(wrappedValue: settings)
        _viewModel = StateObject(wrappedValue: PlayerViewModel(settings: settings))
    }

    var body: some Scene {
        WindowGroup {
            ContentView(viewModel: viewModel, settings: settings)
                .onAppear { viewModel.start() }
        }
    }
}
