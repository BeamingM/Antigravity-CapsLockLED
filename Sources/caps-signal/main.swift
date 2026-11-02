import Foundation

// Tiny CLI invoked from AI Agent hooks (Antigravity agy, tkm, Claude, etc.).
// Posts a distributed notification that the running CapsLockLED menu bar app observes and reacts to.

let stateAliases: [String: String] = [
    "active": "active",
    "working": "active",
    "run": "active",
    "done": "done",
    "finish": "done",
    "finished": "done",
    "idle": "idle",
    "off": "idle",
    "waiting": "waiting",
    "wait": "waiting",
    "input": "waiting",
    "prompt": "waiting"
]

let notificationName = NSNotification.Name("com.furkansenturk.capslockled.signal")

let args = CommandLine.arguments
guard args.count == 2, let normalizedState = stateAliases[args[1].lowercased()] else {
    FileHandle.standardError.write(
        "Usage: caps-signal <active|waiting|done|idle>\n".data(using: .utf8)!
    )
    exit(1)
}

DistributedNotificationCenter.default().postNotificationName(
    notificationName,
    object: normalizedState,
    userInfo: nil,
    deliverImmediately: true
)
