import AVFoundation
import SwiftUI

@main
struct LibreTVApp: App {
    init() {
        configureAudioSession()
    }

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .task {
                    await SourceManager.shared.syncDailyPresetSources(force: false)
                    if CloudSyncManager.shared.isSignedIn {
                        await CloudSyncManager.shared.syncAll(isInitialMerge: true)
                    }
                }
        }
    }

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [.allowAirPlay])
            try session.setActive(true)
        } catch {
            // Audio session configuration failure is non-fatal
        }
    }
}
