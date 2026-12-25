import OSLog
import Foundation
import MathDBCore

/// Reads lines in the background and reports each reading as it finishes.
///
/// - Lines are read in the order given (callers put the lines on screen first), at
///   most `maxConcurrent` at a time, so text (Vision) and math (Core ML) overlap.
/// - Updating the job list only cancels jobs whose line is gone or changed. A line
///   whose ink is unchanged keeps reading while you write elsewhere.
/// - A cancelled read is dropped, never reported, so it can't be cached as a failure.
@MainActor
final class RecognitionPipeline {
    struct Job {
        let key: LineKey
        /// Each stroke's bounds and mode, in drawing order.
        let bounds: [CGRect]
        let modes: [InkMode]
        let recognizers: InkLineRecognizers
    }

    /// Called on the main actor with each finished reading.
    var onReading: (LineKey, LineReading) -> Void = { _, _ in }
    /// Called when the pipeline goes from idle to busy or back.
    var onBusyChange: (Bool) -> Void = { _ in }

    var reader = LineReader()
    private let maxConcurrent: Int
    private var queue: [Job] = []
    private var running: [LineKey: (token: UUID, task: Task<Void, Never>)] = [:]

    init(maxConcurrent: Int = 2) {
        self.maxConcurrent = maxConcurrent
    }

    var isBusy: Bool { !running.isEmpty || !queue.isEmpty }

    /// Replaces the jobs to do, in priority order. Jobs already running for a key in
    /// `jobs` continue; the rest are cancelled.
    func update(_ jobs: [Job]) {
        let wasBusy = isBusy
        let wanted = Set(jobs.map(\.key))
        for (key, job) in running where !wanted.contains(key) {
            job.task.cancel()
            running[key] = nil
        }
        queue = jobs.filter { running[$0.key] == nil }
        startJobs()
        if isBusy != wasBusy { onBusyChange(isBusy) }
    }

    /// Stops everything, e.g. when the note closes.
    func cancelAll() {
        let wasBusy = isBusy
        queue.removeAll()
        for job in running.values { job.task.cancel() }
        running.removeAll()
        if wasBusy { onBusyChange(false) }
    }

    private func startJobs() {
        while running.count < maxConcurrent, !queue.isEmpty {
            let job = queue.removeFirst()
            let reader = reader
            let token = UUID()
            let task = Task { [weak self] in
                let interval = Log.signposter.beginInterval("read line", "\(job.key.description, privacy: .public)")
                let started = ContinuousClock.now
                let reading = try? await reader.read(bounds: job.bounds, modes: job.modes, with: job.recognizers)
                Log.signposter.endInterval("read line", interval)
                self?.finish(job.key, token: token, reading, after: ContinuousClock.now - started)
            }
            running[job.key] = (token, task)
        }
    }

    private func finish(_ key: LineKey, token: UUID, _ reading: LineReading?, after duration: Duration) {
        // Only the job currently registered for this key may finish it; a cancelled
        // job that ends late must not clear a newer job's slot.
        guard running[key]?.token == token else { return }
        running[key] = nil
        if let reading, !Task.isCancelled {
            Log.recognition.debug("Read line \(key.description, privacy: .public) in \(duration, privacy: .public)")
            onReading(key, reading)
        } else {
            Log.recognition.debug("Cancelled line \(key.description, privacy: .public)")
        }
        startJobs()
        if !isBusy { onBusyChange(false) }
    }
}
