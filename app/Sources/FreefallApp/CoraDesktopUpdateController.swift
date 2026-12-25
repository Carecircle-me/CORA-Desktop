import AppKit
import FreefallCore

/// Checks GitHub for a newer CORA Desktop release when the app opens, and
/// when Settings asks. It only tells; the user downloads.
final class CoraDesktopUpdateController {
    let state: AppState
    let current: String
    private(set) var offer: CoraDesktopUpdate.Offer?
    private var checking = false

    init(state: AppState,
         current: String = CoraDesktopUpdate.currentVersion()) {
        self.state = state
        self.current = current
    }

    func start() {
        check()
    }

    func check() {
        guard !checking else { return }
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

    func open() {
        let url = offer?.download ?? CoraDesktopUpdate.releasesPage
        guard CoraDesktopUpdate.allowed(url) else { return }
        NSWorkspace.shared.open(url)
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
            state.desktopUpdateReady = false
            state.updateNote = nil
        case .failed:
            break
        }
    }
}
