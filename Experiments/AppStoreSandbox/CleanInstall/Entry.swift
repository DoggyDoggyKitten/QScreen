import AppKit

@main
struct FirstInstallCheck {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let model = QScreenModel()
        model.beginSetup()
        let installedBefore = model.installed
        model.installSaver()
        model.advanceSetup()
        let result: [String: Any] = [
            "installedBefore": installedBefore,
            "installedAfter": model.installed,
            "error": model.error ?? "",
            "nextStep": String(describing: model.setupStep),
            "destination": model.saverDestination.path,
            "containerID": ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] ?? ""
        ]
        let data = try JSONSerialization.data(withJSONObject: result)
        FileHandle.standardOutput.write(data)
    }
}
