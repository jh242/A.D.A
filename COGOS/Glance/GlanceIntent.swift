import AppIntents

struct ShowGlanceIntent: AppIntent {
    static var title: LocalizedStringResource = "Show glance"
    static var description = IntentDescription("Open the current card deck on your G1 glasses.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let app = AppState.shared
        app.start()
        let result = await app.glance.handle(.show)
        return .result(dialog: "\(result.message)")
    }
}

struct GlanceShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ShowGlanceIntent(), phrases: ["Show my cards in \(.applicationName)"],
                    shortTitle: "Show glance", systemImageName: "eyeglasses")
    }
}
