import AppKit

@MainActor
final class AppLaunchCoordinator {
    private static let reopenNotification = NSNotification.Name("com.qscreen.app.reopen-existing")
    private var instanceLock: InstanceLock?
    private var reopenObserver: NSObjectProtocol?
    var onReopen: (() -> Void)?

    func start() -> Bool {
        do {
            let identifier = Bundle.main.bundleIdentifier ?? "com.qscreen.app"
            let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                        appropriateFor: nil, create: true)
                .appendingPathComponent(identifier, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
            let url = directory.appendingPathComponent("instance.lock")
            var lastOwner: pid_t?
            // A simultaneous first launch may not have published its PID or
            // registered with Launch Services yet. Also retry if that owner dies.
            for _ in 0..<40 {
                switch try InstanceLock.acquire(at: url) {
                case .acquired(let lock):
                    instanceLock = lock
                    // Pre-fix versions do not hold the lock or receive our IPC.
                    // Only finished launches count, so two fresh launchers cannot
                    // both hand off to one another and leave no app running.
                    let existing = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
                        .filter { $0.processIdentifier != getpid() && !$0.isTerminated && $0.isFinishedLaunching }
                        .sorted { $0.processIdentifier < $1.processIdentifier }
                    if let peer = existing.first {
                        Diagnostics.log("app.launch.reused-legacy pid=\(peer.processIdentifier)")
                        if let applicationURL = peer.bundleURL { NSWorkspace.shared.open(applicationURL) }
                        peer.activate(options: [.activateIgnoringOtherApps])
                        instanceLock = nil
                        return false
                    }
                    reopenObserver = DistributedNotificationCenter.default().addObserver(
                        forName: Self.reopenNotification, object: String(getpid()), queue: .main
                    ) { [weak self] _ in
                        MainActor.assumeIsolated {
                            Diagnostics.log("app.launch.reopen-received")
                            self?.onReopen?()
                        }
                    }
                    return true
                case .busy(let owner):
                    lastOwner = owner
                    if let owner, let peer = NSRunningApplication(processIdentifier: owner),
                       !peer.isTerminated, peer.bundleIdentifier == identifier, peer.isFinishedLaunching {
                        reopen(peer)
                        return false
                    }
                    Thread.sleep(forTimeInterval: 0.05)
                }
            }
            if let owner = lastOwner {
                DistributedNotificationCenter.default().postNotificationName(
                    Self.reopenNotification, object: String(owner), userInfo: nil, deliverImmediately: true)
            }
            Diagnostics.log("app.launch.existing-still-starting")
        } catch {
            Diagnostics.log("app.launch.lock-failed \(error.localizedDescription)")
            let alert = NSAlert()
            alert.messageText = "QScreen"
            alert.informativeText = QSStateStore.language() == "en"
                ? "Could not check whether QScreen is already running. Please try opening it again."
                : "无法检查 QScreen 是否已在运行，请重试打开。"
            alert.runModal()
        }
        return false
    }

    private func reopen(_ peer: NSRunningApplication) {
        Diagnostics.log("app.launch.reused pid=\(peer.processIdentifier)")
        DistributedNotificationCenter.default().postNotificationName(
            Self.reopenNotification, object: String(peer.processIdentifier), userInfo: nil, deliverImmediately: true)
        peer.activate(options: [.activateIgnoringOtherApps])
    }

    func stop() {
        if let reopenObserver { DistributedNotificationCenter.default().removeObserver(reopenObserver) }
        reopenObserver = nil
        instanceLock = nil
    }
}
