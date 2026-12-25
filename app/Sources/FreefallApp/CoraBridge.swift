import AppKit
import Foundation

/// Hands for CORA: pair with the office, heartbeat, pull the context pack, stop.
final class CoraBridge {
    static let shared = CoraBridge()

    private var timer: Timer?
    private var handledSession: String?
    private weak var state: AppState?
    private var pairing = false
    /// URL typed in the pairing dialog. A second Mac cannot use 127.0.0.1
    /// of the office computer, so pairing asks for the CORA API address.
    private var pairingApiUrl: String?

    private struct Link: Codable {
        var token: String
        var officeId: String
        var apiUrl: String
    }

    private var supportDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CORA Desktop")
    }

    private var linkURL: URL { supportDir.appendingPathComponent("link.json") }

    func start(state: AppState) {
        self.state = state
        try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        if loadLink() == nil { promptPair() }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 8, repeats: true) { [weak self] _ in
            self?.tick()
        }
        tick()
    }

    private func apiBase() -> String {
        if let pairingApiUrl, !pairingApiUrl.isEmpty { return pairingApiUrl }
        if let env = ProcessInfo.processInfo.environment["CORA_API_URL"], !env.isEmpty { return env.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
        return loadLink()?.apiUrl ?? "http://127.0.0.1:5003"
    }

    private func normalizedApiUrl(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else { return nil }
        return trimmed
    }

    private func loadLink() -> Link? {
        guard let data = try? Data(contentsOf: linkURL) else { return nil }
        return try? JSONDecoder().decode(Link.self, from: data)
    }

    private func saveLink(_ link: Link) {
        try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(link) else { return }
        try? data.write(to: linkURL, options: [.atomic, .completeFileProtection])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: linkURL.path)
    }

    func promptPair(problem: String? = nil) {
        guard !pairing else { return }
        pairing = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Connect CORA Desktop"
            var info = "On the CORA Desktop page, click Connect this Mac, then type the 8-character code here. No model key is entered. If this Mac is not the CORA computer, put that computer's API address in the first field."
            if self.loadLink() != nil {
                info += " This Mac is already connected. Click Later to keep the current connection."
            }
            if let problem, !problem.isEmpty { info = problem + "\n\n" + info }
            alert.informativeText = info
            let box = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 56))
            let urlField = NSTextField(frame: NSRect(x: 0, y: 32, width: 280, height: 24))
            urlField.placeholderString = "CORA API URL"
            urlField.stringValue = self.apiBase()
            urlField.isAutomaticTextCompletionEnabled = false
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
            field.placeholderString = "Pairing code"
            field.isAutomaticTextCompletionEnabled = false
            field.contentType = .oneTimeCode
            box.addSubview(urlField)
            box.addSubview(field)
            alert.accessoryView = box
            alert.window.initialFirstResponder = field
            alert.addButton(withTitle: "Connect")
            alert.addButton(withTitle: "Later")
            let answer = alert.runModal()
            self.pairing = false
            guard answer == .alertFirstButtonReturn else { return }
            alert.window.makeFirstResponder(nil)
            urlField.validateEditing()
            field.validateEditing()
            guard let apiUrl = self.normalizedApiUrl(urlField.stringValue) else {
                self.promptPair(problem: "Type the CORA API address, like http://127.0.0.1:5003.")
                return
            }
            self.pairingApiUrl = apiUrl
            let code = field.stringValue
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
                .filter { $0.isLetter || $0.isNumber }
            guard code.count >= 6, code.count <= 12 else {
                self.promptPair(problem: "Type the 8-character code from the CORA Desktop page.")
                return
            }
            self.claim(String(code))
        }
    }

    private func hostname() -> String {
        let localized = Host.current().localizedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !localized.isEmpty { return String(localized.prefix(120)) }
        let host = ProcessInfo.processInfo.hostName.trimmingCharacters(in: .whitespacesAndNewlines)
        return host.isEmpty ? "Mac" : String(host.prefix(120))
    }

    private func permissions() -> String {
        PermissionsModel.allGranted ? "ready" : "missing"
    }

    private func claim(_ code: String) {
        var request = URLRequest(url: URL(string: apiBase() + "/cora-desktop/pair/claim")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["code": code, "hostname": hostname()])
        URLSession.shared.dataTask(with: request) { [weak self] data, response, _ in
            guard let self else { return }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200, let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let token = json["token"] as? String,
                  let officeId = json["officeId"] as? String else {
                let problem: String
                switch status {
                case 0: problem = "CORA Desktop could not reach the CORA API at \(self.apiBase())."
                case 400: problem = "That code was not accepted. Use the 8-character code from the CORA Desktop page."
                case 404: problem = "That code is wrong, expired, or already used. Click Connect this Mac on the CORA page for a new code."
                default: problem = "Pairing failed (\(status)). Try a new code from the CORA Desktop page."
                }
                DispatchQueue.main.async { self.promptPair(problem: problem) }
                return
            }
            self.saveLink(Link(token: token, officeId: officeId, apiUrl: self.apiBase()))
            self.pairingApiUrl = nil
            guard self.loadLink()?.token == token else {
                DispatchQueue.main.async { self.promptPair(problem: "The pairing was accepted, but this Mac could not save the connection.") }
                return
            }
            self.tick()
        }.resume()
    }

    private func tick() {
        guard let link = loadLink() else { return }
        var request = URLRequest(url: URL(string: link.apiUrl + "/cora-desktop/app/heartbeat")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(link.token)", forHTTPHeaderField: "Authorization")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "officeId": link.officeId,
            "hostname": hostname(),
            "permissions": permissions(),
        ])
        URLSession.shared.dataTask(with: request) { [weak self] data, response, _ in
            guard let self else { return }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 {
                try? FileManager.default.removeItem(at: self.linkURL)
                self.handledSession = nil
                self.promptPair(problem: "The office connection expired. Type a new code from the CORA Desktop page.")
                return
            }
            guard let data, status == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            if json["stopped"] as? Bool == true {
                DispatchQueue.main.async { self.state?.stop() }
                self.handledSession = nil
                return
            }
            guard let session = json["session"] as? [String: Any],
                  let id = session["id"] as? String,
                  let path = session["path"] as? String,
                  path == "screen" else {
                if self.handledSession != nil {
                    self.handledSession = nil
                    DispatchQueue.main.async { self.state?.stop() }
                }
                return
            }
            guard id != self.handledSession else { return }
            self.pullContext(link: link, sessionId: id)
        }.resume()
    }

    private func pullContext(link: Link, sessionId: String) {
        var request = URLRequest(url: URL(string: "\(link.apiUrl)/cora-desktop/sessions/\(sessionId)/context?officeId=\(link.officeId)")!)
        request.setValue("Bearer \(link.token)", forHTTPHeaderField: "Authorization")
        URLSession.shared.dataTask(with: request) { [weak self] data, response, _ in
            guard let self, let data, (response as? HTTPURLResponse)?.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            if json["stopped"] as? Bool == true {
                DispatchQueue.main.async { self.state?.stop() }
                return
            }
            guard json["path"] as? String == "screen",
                  let instruction = json["instruction"] as? String else { return }
            self.handledSession = sessionId
            let office = json["officeName"] as? String ?? ""
            let role = json["role"] as? String ?? ""
            let route = json["modelRoute"] as? String ?? "deterministic"
            let packed = "CORA Desktop context. Office: \(office). Role: \(role). Model route: \(route). Instruction: \(instruction)"
            // Instant commands match the raw words only. Packed context would
            // send "open WhatsApp" to the Demo planner, which never acts.
            let toAsk = route == "deterministic" ? instruction : packed
            DispatchQueue.main.async {
                self.state?.useDemoModel()
                self.state?.ask(toAsk)
            }
        }.resume()
    }
}
