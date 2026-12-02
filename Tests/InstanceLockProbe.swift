import Foundation
import Darwin

@main
struct InstanceLockProbe {
    static func main() {
        guard CommandLine.arguments.count == 2 else { exit(2) }
        print("ready")
        fflush(stdout)
        guard readLine() == "go" else { exit(2) }
        do {
            switch try InstanceLock.acquire(at: URL(fileURLWithPath: CommandLine.arguments[1])) {
            case .acquired(let lock):
                print("owned \(getpid())")
                fflush(stdout)
                withExtendedLifetime(lock) { _ = readLine() }
            case .busy(let owner):
                print("busy \(owner ?? 0)")
                fflush(stdout)
            }
        } catch {
            print("error")
            fflush(stdout)
            exit(1)
        }
    }
}
