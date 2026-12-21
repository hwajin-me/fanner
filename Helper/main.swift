//
//  main.swift
//  Fan Control Helper CLI
//

import Darwin
import Foundation
import os

func printHelp() {
    let help = """
    SMC Fan Control Helper CLI
    Usage:
      smc-helper get
      smc-helper set <fanId> <mode> [<speed>]   (mode: 0 = auto, 1 = manual; speed in RPM)
      smc-helper reset
      smc-helper watchdog                       (started by itself while a fan is manual)
    """
    print(help)
}

func getStatus() {
    guard let status = SystemStatusReader.read(from: SMC.shared) else {
        print("{}")
        return
    }

    if let jsonData = try? JSONEncoder().encode(status),
       let jsonString = String(data: jsonData, encoding: .utf8) {
        print(jsonString)
    } else {
        print("{}")
    }
}

/// Returns a fan to automatic control. Other fans that the user set to manual keep
/// their mode; only when none is left does macOS get back control completely, which
/// also releases Ftst on Apple Silicon.
@discardableResult
func rollBack(_ fanId: Int, smc: SMC) -> Bool {
    // Hand everything back only when every other fan is known to be automatic. An
    // unreadable count or mode must not stop a fan that another command controls.
    guard let count = SystemStatusReader.count(smc.getValue("FNum")) else {
        return smc.setFanMode(fanId, mode: .automatic)
    }
    // Older Intel Macs report forced fans only through the FS! mask.
    let mask = smc.getValue("FS! ")
    let othersAutomatic = (0..<count).allSatisfy { index in
        guard index != fanId else { return true }
        let mode = smc.getValue(smc.fanModeKey(index))
        if mode == nil && mask == nil { return false }
        return SystemStatusReader.fanMode(index: index, mode: mode, forcedMask: mask) != 1
    }
    return othersAutomatic ? smc.resetFanControl() : smc.setFanMode(fanId, mode: .automatic)
}

func setFan(fanId: Int, mode: Int, speed: Int?) {
    let smc = SMC.shared
    
    if mode == 0 {
        // Automatic mode. The last manual fan returns control completely, which also
        // releases Ftst on Apple Silicon; otherwise macOS would not take the fans back.
        let success = rollBack(fanId, smc: smc)
        if success {
            print("SUCCESS: Fan \(fanId) set to Automatic")
        } else {
            print("ERROR: Failed to set Fan \(fanId) to Automatic")
            exit(1)
        }
    } else if mode == 1 {
        // Manual mode
        guard let targetSpeed = speed else {
            print("ERROR: Speed in RPM is required for manual mode")
            exit(1)
        }
        
        // A fan that macOS controlled until now may be taken back right after the write.
        let wasForced = smc.getValue(smc.fanModeKey(fanId)) == 1

        // 1. Set mode to forced
        let modeSuccess = smc.setFanMode(fanId, mode: .forced)
        guard modeSuccess else {
            rollBack(fanId, smc: smc)
            print("ERROR: Failed to set Fan \(fanId) mode to Manual")
            exit(1)
        }
        
        // 2. Set speed
        let speedSuccess = smc.setFanSpeed(fanId, speed: targetSpeed)
            && (wasForced || smc.holdForcedMode(fanId, speed: targetSpeed))
        if speedSuccess {
            startWatchdogIfNeeded()
            print("SUCCESS: Fan \(fanId) set to Manual (\(targetSpeed) RPM)")
        } else {
            rollBack(fanId, smc: smc)
            print("ERROR: Failed to set Fan \(fanId) speed to \(targetSpeed) RPM")
            exit(1)
        }
    } else {
        print("ERROR: Invalid mode. Use 0 for auto, 1 for manual.")
        exit(1)
    }
}

// MARK: - Watchdog

private let watchdogLog = Logger(subsystem: "us.myong.Fanner", category: "watchdog")
/// /var/db is writable by root alone, so no one else can create or hold this lock.
private let watchdogLockPath = "/var/db/us.myong.Fanner.watchdog.lock"

/// The descriptor that holds the lock, or nil when another watchdog holds it.
private func lockWatchdog() -> Int32? {
    let descriptor = open(watchdogLockPath, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard descriptor >= 0 else { return nil }
    guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { close(descriptor); return nil }
    return descriptor
}

/// Starts the watchdog unless one runs. Only the installed copy starts it, whose path
/// only root can change; the path is the one the kernel ran, not the one given.
func startWatchdogIfNeeded() {
    guard geteuid() == 0, let descriptor = lockWatchdog() else { return }
    close(descriptor)
    var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    guard proc_pidpath(getpid(), &buffer, UInt32(buffer.count)) > 0 else { return }
    let path = String(cString: buffer)
    guard path.hasPrefix("/Library/PrivilegedHelperTools/") else { return }

    var attributes: posix_spawnattr_t?
    var actions: posix_spawn_file_actions_t?
    guard posix_spawnattr_init(&attributes) == 0 else { return }
    defer { posix_spawnattr_destroy(&attributes) }
    guard posix_spawn_file_actions_init(&actions) == 0 else { return }
    defer { posix_spawn_file_actions_destroy(&actions) }
    // Its own session, so that it outlives the app and a closed terminal.
    // Default handling of every signal, none blocked, and no descriptor of the caller.
    posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF
                                                 | POSIX_SPAWN_CLOEXEC_DEFAULT))
    var noSignals = sigset_t()
    var allSignals = sigset_t()
    sigemptyset(&noSignals)
    sigfillset(&allSignals)
    posix_spawnattr_setsigmask(&attributes, &noSignals)
    posix_spawnattr_setsigdefault(&attributes, &allSignals)
    posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
    posix_spawn_file_actions_addopen(&actions, 1, "/dev/null", O_WRONLY, 0)
    posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)
    let arguments = [strdup(path), strdup("watchdog")]
    defer { arguments.forEach { free($0) } }
    let environment: [UnsafeMutablePointer<CChar>?] = [nil]
    // Fully root first, so that the user who ran this cannot stop the watchdog with a
    // signal before it gets there itself. This process ends right after.
    guard setgroups(0, nil) == 0, setgid(0) == 0, setuid(0) == 0 else { return }
    var pid = pid_t()
    let result = posix_spawn(&pid, path, &actions, &attributes, arguments + [nil], environment)
    if result != 0 { watchdogLog.error("The watchdog could not start: \(result, privacy: .public)") }
}

func runWatchdog() -> Never {
    // Fully root, so that the user who started it cannot stop it with a signal.
    guard geteuid() == 0, setgroups(0, nil) == 0, setgid(0) == 0, setuid(0) == 0,
          let descriptor = lockWatchdog() else { exit(0) }
    signal(SIGHUP, SIG_IGN)
    // Limits come from whoever ran the helper. A CPU time limit, for example, would end
    // the watchdog while a fan stays slow.
    let unlimited = rlim_t(Int64.max)  // RLIM_INFINITY, a macro Swift does not import
    for resource in [RLIMIT_CPU, RLIMIT_FSIZE, RLIMIT_DATA, RLIMIT_STACK, RLIMIT_CORE, RLIMIT_AS,
                     RLIMIT_MEMLOCK, RLIMIT_NPROC, RLIMIT_NOFILE] {
        var limit = rlimit()
        guard getrlimit(resource, &limit) == 0 else { continue }
        var raised = rlimit(rlim_cur: unlimited, rlim_max: unlimited)
        if setrlimit(resource, &raised) != 0 {
            // Some limits have a lower ceiling; take the highest allowed.
            limit.rlim_cur = limit.rlim_max
            setrlimit(resource, &limit)
        }
    }
    watchdogLog.notice("Watching manual fans")
    let smc = SMC.shared
    var watchdog = HelperWatchdog()
    while true {
        let status = SystemStatusReader.read(from: smc)
        if status == nil { smc.refreshAfterWake() }
        switch watchdog.evaluate(status) {
        case .keepWatching:
            break
        case .release:
            let hottest = [status?.cpuTemp, status?.gpuTemp].compactMap { $0 }.max() ?? 0
            let success = smc.resetFanControl()
            watchdogLog.notice("Returned manual fans to macOS at \(hottest, privacy: .public) °C: \(success ? "done" : "failed", privacy: .public)")
        case .stop:
            watchdogLog.notice("No manual fans left; the watchdog ends")
            close(descriptor)
            exit(0)
        }
        Thread.sleep(forTimeInterval: watchdog.interval)
    }
}

/// The caller's environment must not reach Foundation running as root. The kernel and
/// dyld already ignore DYLD_ variables for a setuid program; this covers the rest.
private func clearEnvironmentIfPrivileged() {
    guard geteuid() == 0, getuid() != 0 else { return }
    // Ends the list at its first entry. Removing entries one by one misses some, such as
    // an entry without a name.
    environ.pointee = nil
    setenv("PATH", "/usr/bin:/bin:/usr/sbin:/sbin", 1)
}

func main() {
    clearEnvironmentIfPrivileged()
    let args = CommandLine.arguments
    guard args.count > 1 else {
        printHelp()
        return
    }
    
    let cmd = args[1].lowercased()
    
    switch cmd {
    case "get":
        getStatus()
    case "set":
        guard args.count >= 4 else {
            print("ERROR: Missing arguments for 'set'")
            printHelp()
            exit(1)
        }
        guard let fanId = Int(args[2]), let mode = Int(args[3]) else {
            print("ERROR: Invalid fanId or mode")
            exit(1)
        }
        // This runs as root and any local user can invoke it, so only accept
        // fans that exist and nonnegative speeds (setFanSpeed clamps to min/max).
        guard let count = SMC.shared.getValue("FNum"), count.isFinite, (0...10).contains(count) else {
            print("ERROR: Invalid fan count")
            exit(1)
        }
        let fanCount = Int(count)
        guard (0..<fanCount).contains(fanId) else {
            print("ERROR: Invalid fanId \(fanId); this Mac has \(fanCount) fan(s)")
            exit(1)
        }
        let speed = args.count > 4 ? Int(args[4]) : nil
        if let speed, speed < 0 {
            print("ERROR: Speed must be a nonnegative RPM value")
            exit(1)
        }
        setFan(fanId: fanId, mode: mode, speed: speed)
    case "watchdog":
        runWatchdog()
    case "reset":
        let success = SMC.shared.resetFanControl()
        if success {
            print("SUCCESS: Reset fan controls")
        } else {
            print("ERROR: Failed to reset fan controls")
            exit(1)
        }
    default:
        print("ERROR: Unknown command '\(cmd)'")
        printHelp()
        exit(1)
    }
}

main()
