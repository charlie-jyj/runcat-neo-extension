// fetch-usage.swift
// Fetches claude.ai personal usage via URLSession (Apple's native network stack)
// instead of curl. curl gets Cloudflare-challenged because its TLS fingerprint
// (OpenSSL/BoringSSL ClientHello) reads as an automation tool; URLSession uses
// Apple's own TLS stack, which is what every legitimate macOS/iOS app uses and
// is not broadly blocked. Prints the raw JSON body to stdout on success (HTTP 200),
// prints a diagnostic to stderr and exits non-zero otherwise.
//
// Usage: SESSION_KEY=... ORG_ID=... swift fetch-usage.swift

import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(1)
}

guard let sessionKey = ProcessInfo.processInfo.environment["SESSION_KEY"], !sessionKey.isEmpty else {
    fail("ERROR: SESSION_KEY env var missing")
}
guard let orgId = ProcessInfo.processInfo.environment["ORG_ID"], !orgId.isEmpty else {
    fail("ERROR: ORG_ID env var missing")
}
guard let url = URL(string: "https://claude.ai/api/organizations/\(orgId)/usage") else {
    fail("ERROR: could not build URL from ORG_ID")
}

var request = URLRequest(url: url)
request.httpMethod = "GET"
request.setValue("sessionKey=\(sessionKey)", forHTTPHeaderField: "Cookie")
request.setValue("application/json", forHTTPHeaderField: "Accept")
request.timeoutInterval = 15

let semaphore = DispatchSemaphore(value: 0)
var resultData: Data?
var resultError: String?
var statusCode = 0

let task = URLSession.shared.dataTask(with: request) { data, response, error in
    defer { semaphore.signal() }
    if let error = error {
        resultError = error.localizedDescription
        return
    }
    if let http = response as? HTTPURLResponse {
        statusCode = http.statusCode
    }
    resultData = data
}
task.resume()
_ = semaphore.wait(timeout: .now() + 20)

if let err = resultError {
    fail("ERROR: request failed: \(err)")
}

guard statusCode == 200 else {
    let bodyPreview = resultData.flatMap { String(data: $0, encoding: .utf8) } ?? "(no body)"
    fail("ERROR: HTTP \(statusCode): \(String(bodyPreview.prefix(300)))")
}

guard let data = resultData else {
    fail("ERROR: HTTP 200 but empty body")
}

FileHandle.standardOutput.write(data)
