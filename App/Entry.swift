import AppKit

@main
struct QScreenApplication {
    @MainActor static func main() {
        let application = NSApplication.shared
        let launchCoordinator = AppLaunchCoordinator()
        guard launchCoordinator.start() else { return }
        let delegate = AppDelegate()
        launchCoordinator.onReopen = { [weak delegate] in delegate?.showMainWindow() }
        application.delegate = delegate
        withExtendedLifetime((delegate, launchCoordinator)) { application.run() }
        launchCoordinator.stop()
    }
}
