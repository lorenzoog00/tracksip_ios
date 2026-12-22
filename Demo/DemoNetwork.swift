import Foundation
import os

/// The demo's only network: `URLSession.shared` (the feed's photos, `AsyncImage`, the App
/// Store check) answers the demo's own picture URLs from the app bundle, and photos posted
/// in the demo from memory. Every other request through it fails as if offline, so the
/// demo calls nothing outside the phone.
nonisolated enum DemoNetwork {
    /// `.invalid` never resolves, so a request that got past the protocol would go nowhere.
    static let host = "demo.tracksip.invalid"

    /// The literal always parses; the file URL is only there to give the type a value.
    private static let base = URL(string: "https://\(host)") ?? URL(filePath: "/")

    /// Registers the protocol once, however many times it is called.
    private static let registered: Bool = URLProtocol.registerClass(DemoURLProtocol.self)

    /// Photos posted in the demo, by name: kept until the app quits.
    private static let posted = OSAllocatedUnfairLock<[String: Data]>(initialState: [:])

    static func start() {
        _ = registered
    }

    /// `https://demo.tracksip.invalid/<name>.jpg`: `Demo/Photos/<name>.jpg`, or a photo `serve` holds.
    static func url(for name: String) -> URL {
        base.appending(path: "\(name).jpg")
    }

    /// Serves `jpeg` at `url(for: name)` from now on.
    static func serve(_ jpeg: Data, as name: String) -> URL {
        posted.withLock { $0[name] = jpeg }
        return url(for: name)
    }

    /// The JPEG behind one of the demo's URLs; nil for any other URL.
    fileprivate static func jpeg(at url: URL) -> Data? {
        guard url.host() == host, url.pathExtension == "jpg" else { return nil }
        let name = url.deletingPathExtension().lastPathComponent
        if let data = posted.withLock({ $0[name] }) { return data }
        guard let file = Bundle.main.url(forResource: name, withExtension: "jpg") else { return nil }
        return try? Data(contentsOf: file)
    }
}

/// Takes every request of the sessions it is registered with (`URLSession.shared`): the
/// demo's pictures come back as a 200 `image/jpeg`, never stored in `URLCache` so they
/// can't outlive the demo; any other web request fails with `.notConnectedToInternet`.
/// Off the main actor: the loading system calls it on its own threads.
nonisolated final class DemoURLProtocol: URLProtocol, @unchecked Sendable {
    /// Every request to the network; a local file or `data:` URL loads as usual.
    override class func canInit(with request: URLRequest) -> Bool {
        ["http", "https"].contains(request.url?.scheme?.lowercased() ?? "")
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let client else { return }
        guard let url = request.url, let jpeg = DemoNetwork.jpeg(at: url),
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                             headerFields: ["Content-Type": "image/jpeg",
                                                            "Content-Length": String(jpeg.count)])
        else {
            client.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: jpeg)
        client.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
