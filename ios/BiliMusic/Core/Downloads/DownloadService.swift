import Foundation
import Observation

enum DownloadLogic {
    static let maxConcurrent = 2

    static func sanitizeFilename(_ name: String) -> String {
        var value = name.replacingOccurrences(
            of: "[\\x00-\\x1F/\\\\?%*:|\"<>]",
            with: "_",
            options: .regularExpression
        )
        while value.hasSuffix(".") || value.hasSuffix(" ") {
            value.removeLast()
        }
        value = String(value.prefix(65))
        return value.isEmpty ? "untitled" : value
    }

    static func filename(for track: Track, format: String) -> String {
        let title = sanitizeFilename(track.title)
        let artist = sanitizeFilename(track.artist.isEmpty ? "未知歌手" : track.artist)
        let idPart = String(sanitizeFilename(track.id).prefix(28))
        let cleanFormat = format.lowercased().filter { $0.isLetter || $0.isNumber }
        let ext = cleanFormat.isEmpty ? "m4a" : cleanFormat
        return "\(title) - \(artist)_\(idPart).\(ext)"
    }

    static func recoveredJobs(_ jobs: [DownloadJob]) -> [DownloadJob] {
        jobs.map { job in
            var updated = job
            switch job.state {
            case .queued, .resolving, .downloading:
                updated.state = .failed
                updated.percent = nil
                updated.error = "上次下载已中断，点击重试"
            case .completed, .failed:
                break
            }
            return updated
        }
    }

    static func friendlyMessage(for error: Error) -> String {
        if let bili = error as? BiliError {
            switch bili {
            case .rateLimited:
                return "B站暂时限制请求，请稍候再重试"
            case .notLoggedIn:
                return "音频链接已失效，点击重试将重新获取"
            case .noAudioStream:
                return "未找到可用音频流"
            case .notFound:
                return "音频不存在或已失效"
            case .network:
                return "网络连接中断，请检查网络后重试"
            default:
                return bili.localizedDescription
            }
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cancelled:
                return "下载已取消"
            case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return "网络连接中断，请检查网络后重试"
            default:
                break
            }
            let text = urlError.localizedDescription
            if text.contains("412") || text.contains("429") {
                return "B站暂时限制请求，请稍候再重试"
            }
            if text.contains("401") || text.contains("403") {
                return "音频链接已失效，点击重试将重新获取"
            }
            return text
        }
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain {
            if nsError.code == CocoaError.Code.fileWriteOutOfSpace.rawValue {
                return "磁盘空间不足，请释放空间后重试"
            }
            if nsError.code == CocoaError.Code.fileWriteNoPermission.rawValue {
                return "无法写入下载目录，请检查存储权限"
            }
        }
        let text = error.localizedDescription
        if text.contains("No space left") || text.contains("ENOSPC") {
            return "磁盘空间不足，请释放空间后重试"
        }
        if text.contains("Permission denied") || text.contains("EACCES") {
            return "无法写入下载目录，请检查存储权限"
        }
        return text
    }
}

enum DownloadEvent: Sendable {
    case progress(taskID: Int, jobID: String, written: Int64, expected: Int64)
    case finished(taskID: Int, jobID: String, stagingURL: URL)
    case failed(taskID: Int, jobID: String, message: String)
}

final class DownloadSessionDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    var onEvent: (@Sendable (DownloadEvent) -> Void)?

    private let lock = NSLock()
    private var backgroundCompletion: (() -> Void)?
    private var lastProgressAt: [Int: Date] = [:]

    func setBackgroundCompletion(_ handler: @escaping () -> Void) {
        lock.lock()
        backgroundCompletion = handler
        lock.unlock()
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let description = downloadTask.taskDescription,
              let jobID = description.split(separator: "|", maxSplits: 1).first.map(String.init) else {
            return
        }
        let taskID = downloadTask.taskIdentifier
        let now = Date()
        lock.lock()
        if let last = lastProgressAt[taskID], now.timeIntervalSince(last) < 0.25 {
            lock.unlock()
            return
        }
        lastProgressAt[taskID] = now
        lock.unlock()

        let expected = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : downloadTask.countOfBytesExpectedToReceive
        onEvent?(.progress(taskID: taskID, jobID: jobID, written: totalBytesWritten, expected: expected))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let description = downloadTask.taskDescription,
              let (jobID, filename) = DownloadSessionDelegate.parse(description) else {
            return
        }
        let taskID = downloadTask.taskIdentifier
        let stagingDirectory = AppPaths.staging
        do {
            try FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
            let destination = stagingDirectory.appendingPathComponent("\(taskID)-\(filename)")
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            do {
                try FileManager.default.moveItem(at: location, to: destination)
            } catch {
                try FileManager.default.copyItem(at: location, to: destination)
            }
            onEvent?(.finished(taskID: taskID, jobID: jobID, stagingURL: destination))
        } catch {
            onEvent?(.failed(taskID: taskID, jobID: jobID, message: "保存下载文件失败：\(error.localizedDescription)"))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let taskID = task.taskIdentifier
        lock.lock()
        lastProgressAt[taskID] = nil
        lock.unlock()
        guard let error else { return }
        guard let description = task.taskDescription,
              let (jobID, _) = DownloadSessionDelegate.parse(description) else {
            return
        }
        onEvent?(.failed(taskID: taskID, jobID: jobID, message: DownloadLogic.friendlyMessage(for: error)))
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        lock.lock()
        let handler = backgroundCompletion
        backgroundCompletion = nil
        lock.unlock()
        handler?()
    }

    private static func parse(_ description: String) -> (jobID: String, filename: String)? {
        guard let separator = description.firstIndex(of: "|") else { return nil }
        let jobID = String(description[..<separator])
        let filename = String(description[description.index(after: separator)...])
        guard !jobID.isEmpty, !filename.isEmpty else { return nil }
        return (jobID, filename)
    }
}

@MainActor
@Observable
final class DownloadService {
    static let sessionIdentifier = "com.example.bilimusic.downloads"

    private(set) var jobs: [DownloadJob] = []
    private(set) var downloads: [DownloadedTrack] = []

    @ObservationIgnored private let client: BiliClient
    @ObservationIgnored private let jobsStore: JSONStateStore<[DownloadJob]>
    @ObservationIgnored private let indexStore: JSONStateStore<[DownloadedTrack]>
    @ObservationIgnored private let delegate: DownloadSessionDelegate
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private var activeJobIDs: Set<String> = []
    @ObservationIgnored private var activeTasks: [String: URLSessionDownloadTask] = [:]
    @ObservationIgnored private var taskToJob: [Int: String] = [:]

    @ObservationIgnored var settingsProvider: () -> AudioQuality = { .high }

    init(client: BiliClient) {
        self.client = client
        self.jobsStore = JSONStateStore(fileName: "download-jobs.v1.json", defaultValue: { [] })
        self.indexStore = JSONStateStore(fileName: "downloads.v1.json", defaultValue: { [] })

        let delegate = DownloadSessionDelegate()
        self.delegate = delegate
        let configuration = URLSessionConfiguration.background(withIdentifier: DownloadService.sessionIdentifier)
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        configuration.timeoutIntervalForRequest = 60 * 30
        configuration.timeoutIntervalForResource = 60 * 60 * 4
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.name = "BiliMusic.DownloadDelegate"
        self.session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: queue)

        delegate.onEvent = { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handle(event: event)
            }
        }

        self.jobs = DownloadLogic.recoveredJobs(jobsStore.load())
        self.downloads = indexStore.load()
        persistJobs()
    }

    // MARK: - Queries

    func localURL(for track: Track) -> URL? {
        guard let item = downloads.first(where: { $0.id == track.id }) else { return nil }
        let url = AppPaths.downloads.appendingPathComponent(item.filename)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let size = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
        return size > 0 ? url : nil
    }

    func isDownloaded(_ trackID: String) -> Bool {
        guard let item = downloads.first(where: { $0.id == trackID }) else { return false }
        let url = AppPaths.downloads.appendingPathComponent(item.filename)
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        let size = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
        return size > 0
    }

    func hasActiveJob(_ trackID: String) -> Bool {
        jobs.contains { $0.id == trackID && $0.isActive }
    }

    // MARK: - Queue actions

    func enqueue(_ track: Track) {
        if isDownloaded(track.id) || hasActiveJob(track.id) {
            return
        }
        if let index = jobs.firstIndex(where: { $0.id == track.id }) {
            if jobs[index].state == .failed {
                jobs[index].state = .queued
                jobs[index].percent = 0
                jobs[index].error = nil
                jobs[index].filename = nil
                persistJobs()
                pump()
            } else if jobs[index].state == .completed {
                jobs[index].state = .queued
                jobs[index].percent = 0
                jobs[index].error = nil
                jobs[index].filename = nil
                persistJobs()
                pump()
            }
            return
        }
        let job = DownloadJob(
            id: track.id,
            track: track,
            state: .queued,
            percent: 0,
            error: nil,
            filename: nil,
            createdAt: Date()
        )
        jobs.append(job)
        persistJobs()
        pump()
    }

    func retry(_ jobID: String) {
        guard let index = jobs.firstIndex(where: { $0.id == jobID }),
              jobs[index].state == .failed else {
            return
        }
        jobs[index].state = .queued
        jobs[index].percent = 0
        jobs[index].error = nil
        jobs[index].filename = nil
        persistJobs()
        pump()
    }

    func cancel(_ jobID: String) {
        guard let index = jobs.firstIndex(where: { $0.id == jobID }) else { return }
        let state = jobs[index].state
        if let task = activeTasks[jobID] {
            task.cancel()
            taskToJob[task.taskIdentifier] = nil
            activeTasks[jobID] = nil
        }
        if state == .queued || state == .resolving || state == .downloading {
            activeJobIDs.remove(jobID)
        }
        jobs.remove(at: index)
        persistJobs()
        pump()
    }

    func deleteDownload(trackID: String) {
        if hasActiveJob(trackID) {
            cancel(trackID)
        }
        if let index = downloads.firstIndex(where: { $0.id == trackID }) {
            let filename = downloads[index].filename
            try? FileManager.default.removeItem(at: AppPaths.downloads.appendingPathComponent(filename))
            downloads.remove(at: index)
            persistIndex()
        }
        jobs.removeAll { $0.id == trackID && !$0.isActive }
        persistJobs()
    }

    // MARK: - Scheduling

    private func pump() {
        while activeJobIDs.count < DownloadLogic.maxConcurrent {
            guard let index = jobs.firstIndex(where: { $0.state == .queued && !activeJobIDs.contains($0.id) }) else {
                break
            }
            let jobID = jobs[index].id
            activeJobIDs.insert(jobID)
            jobs[index].state = .resolving
            jobs[index].percent = 0
            jobs[index].error = nil
            persistJobs()
            Task { @MainActor [weak self] in
                await self?.begin(jobID: jobID)
            }
        }
    }

    private func begin(jobID: String) async {
        guard let index = jobs.firstIndex(where: { $0.id == jobID }), jobs[index].state == .resolving else {
            activeJobIDs.remove(jobID)
            pump()
            return
        }
        let track = jobs[index].track
        let quality = settingsProvider()
        do {
            let resolved = try await client.resolveAudio(track: track, quality: quality)
            guard let currentIndex = jobs.firstIndex(where: { $0.id == jobID }),
                  jobs[currentIndex].state == .resolving else {
                activeJobIDs.remove(jobID)
                pump()
                return
            }
            let filename = DownloadLogic.filename(for: track, format: resolved.format)
            jobs[currentIndex].filename = filename
            jobs[currentIndex].state = .downloading
            jobs[currentIndex].percent = 0
            persistJobs()

            var request = URLRequest(url: resolved.url)
            request.timeoutInterval = 60 * 60 * 4
            for (key, value) in resolved.headers {
                request.setValue(value, forHTTPHeaderField: key)
            }
            let task = session.downloadTask(with: request)
            task.taskDescription = "\(jobID)|\(filename)"
            taskToJob[task.taskIdentifier] = jobID
            activeTasks[jobID] = task
            task.resume()
        } catch {
            guard let currentIndex = jobs.firstIndex(where: { $0.id == jobID }) else {
                activeJobIDs.remove(jobID)
                pump()
                return
            }
            jobs[currentIndex].state = .failed
            jobs[currentIndex].percent = nil
            jobs[currentIndex].error = DownloadLogic.friendlyMessage(for: error)
            persistJobs()
            activeJobIDs.remove(jobID)
            pump()
        }
    }

    // MARK: - Background session events

    func handleBackgroundEvents(identifier: String, completionHandler: @escaping () -> Void) {
        if identifier == DownloadService.sessionIdentifier {
            delegate.setBackgroundCompletion(completionHandler)
        } else {
            completionHandler()
        }
    }

    private func handle(event: DownloadEvent) {
        switch event {
        case .progress(let taskID, let jobID, let written, let expected):
            _ = taskID
            guard expected > 0,
                  let index = jobs.firstIndex(where: { $0.id == jobID }),
                  jobs[index].state == .downloading else {
                return
            }
            jobs[index].percent = min(100, max(0, Double(written) / Double(expected) * 100))

        case .finished(let taskID, let jobID, let stagingURL):
            taskToJob[taskID] = nil
            if let task = activeTasks[jobID] {
                taskToJob[task.taskIdentifier] = nil
                activeTasks[jobID] = nil
            }
            guard let index = jobs.firstIndex(where: { $0.id == jobID }) else {
                try? FileManager.default.removeItem(at: stagingURL)
                activeJobIDs.remove(jobID)
                pump()
                return
            }
            finishJob(at: index, stagingURL: stagingURL)
            activeJobIDs.remove(jobID)
            pump()

        case .failed(let taskID, let jobID, let message):
            taskToJob[taskID] = nil
            if let task = activeTasks[jobID] {
                taskToJob[task.taskIdentifier] = nil
                activeTasks[jobID] = nil
            }
            if let index = jobs.firstIndex(where: { $0.id == jobID }), jobs[index].state != .completed {
                jobs[index].state = .failed
                jobs[index].percent = nil
                jobs[index].error = message
                persistJobs()
            }
            activeJobIDs.remove(jobID)
            pump()
        }
    }

    private func finishJob(at index: Int, stagingURL: URL) {
        let job = jobs[index]
        let filename = job.filename ?? stagingURL.lastPathComponent
        let directory = AppPaths.downloads
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let finalURL = directory.appendingPathComponent(filename)
            if FileManager.default.fileExists(atPath: finalURL.path) {
                try FileManager.default.removeItem(at: finalURL)
            }
            try FileManager.default.moveItem(at: stagingURL, to: finalURL)
            let attributes = try FileManager.default.attributesOfItem(atPath: finalURL.path)
            let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            if size <= 0 {
                try? FileManager.default.removeItem(at: finalURL)
                jobs[index].state = .failed
                jobs[index].percent = nil
                jobs[index].error = "下载文件为空，请重试"
                persistJobs()
                return
            }
            var localTrack = job.track
            localTrack.isLocal = true
            localTrack.localFilename = filename
            localTrack.audioFormat = (filename as NSString).pathExtension
            let downloaded = DownloadedTrack(
                id: localTrack.id,
                track: localTrack,
                filename: filename,
                size: size,
                downloadedAt: Date()
            )
            downloads.removeAll { $0.id == localTrack.id }
            downloads.insert(downloaded, at: 0)
            jobs[index].state = .completed
            jobs[index].percent = 100
            jobs[index].error = nil
            jobs[index].filename = filename
            persistIndex()
            persistJobs()
        } catch {
            try? FileManager.default.removeItem(at: stagingURL)
            jobs[index].state = .failed
            jobs[index].percent = nil
            jobs[index].error = "保存下载文件失败：\(error.localizedDescription)"
            persistJobs()
        }
    }

    private func persistJobs() {
        jobsStore.save(jobs)
    }

    private func persistIndex() {
        indexStore.save(downloads)
    }
}
