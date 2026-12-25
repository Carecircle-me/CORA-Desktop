import AppKit
import FreefallCore

/// Checks GitHub for a newer CORA Desktop release. The update icon downloads
/// the DMG, checks SHA256SUMS, replaces this app, and opens it again.
final class CoraDesktopUpdateController: NSObject, URLSessionDownloadDelegate {
    let state: AppState
    let current: String
    let installer: UpdateInstaller
    let appURL: URL
    private(set) var offer: CoraDesktopUpdate.Offer?
    private var checking = false
    private var downloading = false
    private var staged: UpdateInstaller.Staged?
    private var session: URLSession!
    private var pending: ((Result<URL, Error>) -> Void)?
    private var pendingDest: URL?

    init(state: AppState,
         current: String = CoraDesktopUpdate.currentVersion(),
         appURL: URL = Bundle.main.bundleURL) {
        self.state = state
        self.current = current
        self.appURL = appURL
        installer = UpdateInstaller(profile: UpdateController.profile)
        super.init()
        session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
    }

    func start() {
        installer.recordLaunch(version: current)
        check()
    }

    func check() {
        guard !checking, !downloading else { return }
        checking = true
        state.updateCheckStatus = "Checking for a CORA Desktop update…"
        var request = URLRequest(url: CoraDesktopUpdate.latestURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue(CoraDesktopUpdate.userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 10
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let outcome: CoraDesktopUpdate.Outcome
            if error != nil {
                outcome = .failed("Could not check for a CORA Desktop update. Check your connection and try again.")
            } else {
                outcome = CoraDesktopUpdate.parse(status: status, data: data ?? Data(), current: self?.current ?? "0.0.0")
            }
            DispatchQueue.main.async { self?.apply(outcome) }
        }.resume()
    }

    /// Icon, banner, menu, Settings: download and install, or restart if already staged.
    func open() {
        if let staged, let offer {
            askToRestart(offer, staged)
            return
        }
        guard let offer else {
            check()
            return
        }
        downloadAndInstall(offer)
    }

    private func apply(_ outcome: CoraDesktopUpdate.Outcome) {
        checking = false
        state.updateCheckStatus = CoraDesktopUpdate.statusLine(outcome)
        switch outcome {
        case .available(let offer, let current):
            self.offer = offer
            state.desktopUpdateReady = true
            state.updateNote = CoraDesktopUpdate.note(for: offer, current: current)
        case .upToDate, .noRelease:
            offer = nil
            staged = nil
            state.desktopUpdateReady = false
            state.updateNote = nil
        case .failed:
            break
        }
    }

    private func downloadAndInstall(_ offer: CoraDesktopUpdate.Offer) {
        guard !downloading else { return }
        guard CoraDesktopUpdate.allowed(offer.download), let sums = offer.sums, CoraDesktopUpdate.allowed(sums) else {
            fail("This release has no SHA256SUMS file, so CORA Desktop will not install it. Download it from GitHub instead.")
            return
        }
        downloading = true
        state.desktopUpdateReady = true
        state.updateNote = "Downloading CORA Desktop \(offer.version)…"
        state.updateCheckStatus = state.updateNote
        let dir = installer.updatesDir
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch {
            downloading = false
            fail("Could not prepare the update folder.")
            return
        }
        fetch(sums, to: dir.appendingPathComponent("SHA256SUMS")) { [weak self] sumsResult in
            guard let self else { return }
            switch sumsResult {
            case .failure:
                self.downloading = false
                self.fail("Could not download the update checksum. Try again.")
            case .success(let sumsFile):
                self.fetch(offer.download, to: dir.appendingPathComponent("CORA-Desktop.dmg")) { dmgResult in
                    self.finishDownload(offer, sumsFile: sumsFile, dmgResult: dmgResult)
                }
            }
        }
    }

    private func finishDownload(_ offer: CoraDesktopUpdate.Offer, sumsFile: URL, dmgResult: Result<URL, Error>) {
        downloading = false
        switch dmgResult {
        case .failure:
            fail("Could not download CORA Desktop \(offer.version). Try again.")
        case .success(let dmg):
            do {
                let text = try String(contentsOf: sumsFile, encoding: .utf8)
                guard let expected = CoraDesktopUpdate.sha256(ofFileNamed: "CORA-Desktop.dmg", inSums: text) else {
                    throw UpdateInstall.Failure("The release checksum file has no CORA-Desktop.dmg line.")
                }
                let got = try CoraDesktopUpdate.sha256Hex(of: dmg)
                guard got == expected else {
                    throw UpdateInstall.Failure("The downloaded disk image does not match the release checksum, so it was not installed.")
                }
                state.updateNote = "Installing CORA Desktop \(offer.version)…"
                let staged = try installer.stage(dmg: dmg, runningApp: appURL, expectedVersion: offer.version,
                                                 manifestTeamID: nil)
                try? FileManager.default.removeItem(at: dmg)
                clearQuarantine(staged.app)
                self.staged = staged
                askToRestart(offer, staged)
            } catch {
                fail((error as? UpdateInstall.Failure)?.message ?? error.localizedDescription)
            }
        }
    }

    private func askToRestart(_ offer: CoraDesktopUpdate.Offer, _ staged: UpdateInstaller.Staged) {
        var info = "CORA Desktop \(offer.version) is downloaded and checked. CORA Desktop quits and opens again."
        if let note = staged.note { info += "\n\n" + note }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Ready. Restart and install?"
        alert.informativeText = info
        alert.addButton(withTitle: "Restart")
        alert.addButton(withTitle: "Later")
        alert.buttons[1].keyEquivalent = "\r"
        alert.window.initialFirstResponder = alert.buttons[1]
        guard alert.runModal() == .alertFirstButtonReturn else {
            state.updateNote = "CORA Desktop \(offer.version) is ready. Click Update to restart."
            return
        }
        install(staged)
    }

    private func install(_ staged: UpdateInstaller.Staged) {
        if appURL.path.contains("/AppTranslocation/") || appURL.path.hasPrefix("/Volumes/") {
            fail("Move CORA Desktop to Applications, open it from there, then click Update again.")
            return
        }
        state.session?.close()
        state.brain.stop()
        do {
            try installer.install(staged, runningApp: appURL)
        } catch {
            state.connect()
            fail((error as? UpdateInstall.Failure)?.message ?? error.localizedDescription)
            return
        }
        relaunch()
    }

    private func relaunch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$2\"", "sh",
                       String(ProcessInfo.processInfo.processIdentifier), appURL.path]
        try? p.run()
        NSApp.terminate(nil)
    }

    private func fetch(_ url: URL, to dest: URL, done: @escaping (Result<URL, Error>) -> Void) {
        try? FileManager.default.removeItem(at: dest)
        pendingDest = dest
        pending = done
        var request = URLRequest(url: url)
        request.setValue(CoraDesktopUpdate.userAgent, forHTTPHeaderField: "User-Agent")
        session.downloadTask(with: request).resume()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let dest = pendingDest
        let done = pending
        pending = nil
        pendingDest = nil
        guard let dest, let done else { return }
        do {
            if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw UpdateInstall.Failure("Download failed (\(http.statusCode)).")
            }
            if let final = downloadTask.response?.url, !CoraDesktopUpdate.allowed(final) {
                throw UpdateInstall.Failure("The download left GitHub, so it was refused.")
            }
            try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: location, to: dest)
            DispatchQueue.main.async { done(.success(dest)) }
        } catch {
            DispatchQueue.main.async { done(.failure(error)) }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let done = pending else { return }
        pending = nil
        pendingDest = nil
        DispatchQueue.main.async { done(.failure(error)) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0, let version = offer?.version else { return }
        let pct = Int(totalBytesWritten * 100 / totalBytesExpectedToWrite)
        DispatchQueue.main.async {
            self.state.updateNote = "Downloading CORA Desktop \(version)… \(pct)%"
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        if let url = request.url, CoraDesktopUpdate.allowed(url) {
            completionHandler(request)
        } else {
            completionHandler(nil)
        }
    }

    private func clearQuarantine(_ app: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        p.arguments = ["-dr", "com.apple.quarantine", app.path]
        try? p.run()
        p.waitUntilExit()
    }

    private func fail(_ words: String) {
        state.updateNote = words
        state.updateCheckStatus = words
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "CORA Desktop could not update"
        alert.informativeText = words
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
