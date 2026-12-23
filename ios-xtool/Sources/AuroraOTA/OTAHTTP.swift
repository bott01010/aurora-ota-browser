import Foundation
import Combine

// MARK: - 数据模型

struct FirmwareFile: Identifiable {
    let id = UUID()
    let name: String
    let data: Data

    var sizeText: String {
        OTAFormat.bytes(data.count)
    }
}

enum OTAFormat {
    static func bytes(_ count: Int) -> String {
        if count >= 1024 * 1024 {
            return String(format: "%.2f MB", Double(count) / (1024.0 * 1024.0))
        }
        if count >= 1024 {
            return String(format: "%.1f KB", Double(count) / 1024.0)
        }
        return "\(count) B"
    }
}

struct ProbeOutcome {
    let status: Int
    let body: String
    let durationMs: Int
}

struct UploadOutcome {
    let ok: Bool
    let status: Int
    let body: String
    let error: String?
}

enum OTAError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text):
            return text
        }
    }
}

// MARK: - 地址与探测

enum OTAHTTP {
    /// 允许用户省略协议：默认补 http://
    static func normalizedBase(_ raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return text }
        let lower = text.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            return text
        }
        return "http://" + text
    }

    /// 在设备基础地址后拼接路径，例如 http://192.168.4.1 + /update
    static func join(_ base: String, _ path: String) -> URL? {
        let text = normalizedBase(base)
        guard var comps = URLComponents(string: text) else { return nil }
        guard let scheme = comps.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        guard let host = comps.host, !host.isEmpty else { return nil }
        var basePath = comps.path
        while basePath.hasSuffix("/") {
            basePath.removeLast()
        }
        comps.path = basePath + path
        comps.query = nil
        comps.fragment = nil
        return comps.url
    }

    /// GET <base>/api/info
    static func probe(base: String, completion: @escaping (Result<ProbeOutcome, Error>) -> Void) {
        guard let url = join(base, "/api/info") else {
            completion(.failure(OTAError.message("设备地址无效，示例：http://192.168.4.1")))
            return
        }
        let started = Date()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6
        cfg.timeoutIntervalForResource = 8
        let delegate = TrustAllDelegate()
        let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")

        let task = session.dataTask(with: request) { data, response, error in
            let durationMs = Int(Date().timeIntervalSince(started) * 1000)
            if let error = error {
                session.finishTasksAndInvalidate()
                completion(.failure(error))
                return
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            session.finishTasksAndInvalidate()
            completion(.success(ProbeOutcome(status: status, body: String(text.prefix(4000)), durationMs: durationMs)))
        }
        task.resume()
    }
}

/// 接受自签名 HTTPS 证书（局域网设备常见）
final class TrustAllDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        accept(challenge, completionHandler: completionHandler)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        accept(challenge, completionHandler: completionHandler)
    }

    private func accept(_ challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}

// MARK: - 固件上传（带进度与取消）

final class OTAUploader: NSObject, ObservableObject, URLSessionDataDelegate, URLSessionTaskDelegate {
    @Published var progress: Double = 0
    @Published var running: Bool = false

    private var session: URLSession?
    private var task: URLSessionUploadTask?
    private var completion: ((UploadOutcome) -> Void)?
    private var responseData = Data()
    private var statusCode = 0

    /// 开始上传
    /// - Parameters:
    ///   - mode: "raw" = 直接 POST 固件字节；"form" = multipart/form-data 字段
    func start(url: URL, firmware: Data, filename: String, mode: String, field: String, completion: @escaping (UploadOutcome) -> Void) {
        discardCurrentTask()

        var body = firmware
        var contentType = "application/octet-stream"
        if mode == "form" {
            let boundary = "----AuroraOTABoundary" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
            let safeField = field.replacingOccurrences(of: "\"", with: "_")
            let safeName = filename
                .replacingOccurrences(of: "\"", with: "_")
                .replacingOccurrences(of: "\r", with: "_")
                .replacingOccurrences(of: "\n", with: "_")
            var form = Data()
            form.append(Data("--\(boundary)\r\n".utf8))
            form.append(Data("Content-Disposition: form-data; name=\"\(safeField)\"; filename=\"\(safeName)\"\r\n".utf8))
            form.append(Data("Content-Type: application/octet-stream\r\n\r\n".utf8))
            form.append(firmware)
            form.append(Data("\r\n--\(boundary)--\r\n".utf8))
            body = form
            contentType = "multipart/form-data; boundary=\(boundary)"
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue("\(body.count)", forHTTPHeaderField: "Content-Length")
        request.setValue(filename.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "firmware.bin", forHTTPHeaderField: "X-OTA-Filename")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 300
        let newSession = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)

        session = newSession
        self.completion = completion
        responseData = Data()
        statusCode = 0
        progress = 0
        running = true

        let uploadTask = newSession.uploadTask(with: request, from: body)
        task = uploadTask
        uploadTask.resume()
    }

    /// 取消当前上传，会通过 completion 回调一次「已取消升级」
    func cancel() {
        task?.cancel()
    }

    /// 静默丢弃旧任务（不触发旧 completion）
    private func discardCurrentTask() {
        if let old = task {
            task = nil
            old.cancel()
        }
        completion = nil
        session?.invalidateAndCancel()
        session = nil
        running = false
    }

    // MARK: URLSessionDataDelegate

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard dataTask === task else { return }
        if responseData.count < 1024 * 1024 {
            responseData.append(data)
        }
        if statusCode == 0, let http = dataTask.response as? HTTPURLResponse {
            statusCode = http.statusCode
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard task === self.task, totalBytesExpectedToSend > 0 else { return }
        let fraction = Double(totalBytesSent) / Double(totalBytesExpectedToSend)
        DispatchQueue.main.async { [weak self] in
            guard let self, task === self.task else { return }
            self.progress = min(0.99, max(0, fraction))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        DispatchQueue.main.async { [weak self] in
            guard let self, task === self.task else { return }
            self.running = false
            if self.statusCode == 0, let http = task.response as? HTTPURLResponse {
                self.statusCode = http.statusCode
            }
            let text = String(data: self.responseData, encoding: .utf8) ?? ""

            let outcome: UploadOutcome
            if let error = error {
                let ns = error as NSError
                let message = (ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled)
                    ? "已取消升级"
                    : error.localizedDescription
                outcome = UploadOutcome(ok: false, status: self.statusCode, body: text, error: message)
            } else {
                let ok = (200..<300).contains(self.statusCode)
                if ok {
                    self.progress = 1
                }
                outcome = UploadOutcome(ok: ok, status: self.statusCode, body: text, error: ok ? nil : "设备返回 HTTP \(self.statusCode)")
            }

            let callback = self.completion
            self.completion = nil
            self.task = nil
            self.session?.finishTasksAndInvalidate()
            self.session = nil
            callback?(outcome)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}
