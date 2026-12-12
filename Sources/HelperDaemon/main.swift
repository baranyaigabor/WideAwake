import Darwin
import Foundation
import OSLog
import SharedKit

private let logger = Logger(subsystem: WideAwakeConstants.helperBundleIdentifier, category: "Main")

private let controller = PmsetController()

do {
    try controller.resetDisableSleep()
    logger.info("Boot reset: disablesleep 0 applied")
} catch {
    logger.error("Boot reset failed: \(error.localizedDescription, privacy: .public)")
}

private let watchdog = CrashWatchdog(target: controller)
private let daemon = HelperDaemon(controller: controller, watchdog: watchdog)

private func makeTerminationSource(for signalNumber: Int32) -> DispatchSourceSignal {
    signal(signalNumber, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
    source.setEventHandler {
        logger.info("Received signal \(signalNumber, privacy: .public), restoring defaults before exit")
        try? controller.restoreDefaults()
        exit(EXIT_SUCCESS)
    }
    source.resume()
    return source
}

private let terminationSources = [SIGTERM, SIGINT].map(makeTerminationSource(for:))

daemon.start()
RunLoop.main.run()
