// SPDX-License-Identifier: GPL-3.0-only
// Exercise the production transfer bridge without launching an application/window.
import Foundation
import OShellCore
import Darwin
import AppKit

let arguments = CommandLine.arguments
let resultURL = URL(fileURLWithPath: arguments[1])
let cancelled = ProcessInfo.processInfo.environment["OSHELL_FIXTURE_CANCEL"] == "1"
let progressUI = ProcessInfo.processInfo.environment["OSHELL_FIXTURE_PROGRESS_UI"] == "1"
if progressUI { NSApplication.shared.setActivationPolicy(.prohibited) }
let progressView = progressUI ? ZmodemProgressView(frame: NSRect(x: 0, y: 0, width: 360, height: 72)) : nil
let downloadDirectory = ProcessInfo.processInfo.environment["OSHELL_FIXTURE_DOWNLOAD_DIRECTORY"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
let transfer = ZmodemTransfer(direction: downloadDirectory == nil ? .upload : .download)
var wireBytes = 0
var progress = [String: Int64]()
var progressCallbacks = 0
var progressNanoseconds: UInt64 = 0
var latestProgress: ZmodemProgress?
var lateProgress = 0
var endCount = 0
let startedAt = ProcessInfo.processInfo.systemUptime
var completedAt: TimeInterval = 0
let cpuStart = clock()
var cancelScheduled = false
var ended = false
transfer.onBytes = { bytes in
    wireBytes += bytes.count
    try! FileHandle.standardOutput.write(contentsOf: bytes)
    if cancelled && !cancelScheduled && wireBytes >= 131_072 {
        cancelScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { transfer.cancel() }
    }
}
transfer.onProgress = { value in
    let start = DispatchTime.now().uptimeNanoseconds
    progress[value.filename] = value.bytes
    progressCallbacks += 1
    if ended { lateProgress += 1 }
    latestProgress = value
    progressView?.update(value, direction: transfer.direction)
    progressView?.layoutSubtreeIfNeeded()
    progressNanoseconds += DispatchTime.now().uptimeNanoseconds - start
    if cancelled && downloadDirectory != nil && !cancelScheduled && value.bytes >= 131_072 {
        cancelScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { transfer.cancel() }
    }
}
func finish(_ status: Int32) {
    let result: [String: Any] = ["status": status, "wireBytes": wireBytes,
                               "progress": progress, "cancelScheduled": cancelScheduled,
                               "progressCallbacks": progressCallbacks,
                               "progressSeconds": Double(progressNanoseconds) / 1_000_000_000,
                               "cpuSeconds": Double(clock() - cpuStart) / Double(CLOCKS_PER_SEC),
                               "lateProgress": lateProgress, "endCount": endCount,
                               "completionSeconds": completedAt-startedAt,
                               "lastFilename": latestProgress?.filename ?? "",
                               "lastBytes": latestProgress?.bytes ?? -1,
                               "lastTotal": latestProgress?.total ?? -1]
    try! JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]).write(to: resultURL)
    exit(cancelled ? (status != 0 && cancelScheduled ? 0 : 1) : status)
}
transfer.onEnd = { status in
    ended = true; endCount += 1; completedAt = ProcessInfo.processInfo.systemUptime
    if ProcessInfo.processInfo.environment["OSHELL_FIXTURE_LINGER"] == "1" {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { finish(status) }
    } else { finish(status) }
}
FileHandle.standardInput.readabilityHandler = { handle in
    let data = handle.availableData
    if data.isEmpty { handle.readabilityHandler = nil; return }
    DispatchQueue.main.async { if !ended { transfer.receive(data) } }
}
DispatchQueue.main.asyncAfter(deadline: .now() + 60) { transfer.cancel(); exit(124) }
try transfer.start(files: downloadDirectory == nil ? arguments.dropFirst(2).map { URL(fileURLWithPath: $0) } : [],
                   directory: downloadDirectory, initialData: Data())
RunLoop.main.run()
