import Foundation

/// HTTPS downloads that are stopped as soon as they exceed a size limit, instead of after buffering everything.
/// Use from the main thread; delegate callbacks and completions run on the main queue.
final class BoundedLoader: NSObject, URLSessionDataDelegate {
    private struct Transfer {
        let url: URL
        let maxBytes: Int
        let truncate: Bool
        let completion: (Result<Data, Error>) -> Void
        var data = Data()
        var outcome: Result<Void, Error>?
    }

    private var transfers: [Int: Transfer] = [:]
    private var session: URLSession!

    init(configuration: URLSessionConfiguration) {
        super.init()
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 300      // a server that trickles data cannot hold on forever
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
    }

    /// The session retains its delegate, so the owner must call this when done.
    func invalidate() { session.invalidateAndCancel() }

    /// With `truncate`, a longer response yields its first `maxBytes` bytes instead of an error.
    func load(_ request: URLRequest, maxBytes: Int, truncate: Bool = false,
              completion: @escaping (Result<Data, Error>) -> Void) {
        guard let url = request.url else { completion(.failure(URLError(.badURL))); return }
        let task = session.dataTask(with: request)
        transfers[task.taskIdentifier] = Transfer(url: url, maxBytes: maxBytes, truncate: truncate, completion: completion)
        task.resume()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url?.scheme?.lowercased() == "https" ? request : nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let id = dataTask.taskIdentifier
        guard let t = transfers[id] else { completionHandler(.cancel); return }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            transfers[id]?.outcome = .failure(PetCatalog.CatalogError.http(http.statusCode, t.url))
            completionHandler(.cancel)
        } else if !t.truncate, response.expectedContentLength > Int64(t.maxBytes) {
            transfers[id]?.outcome = .failure(PetCatalog.CatalogError.tooLarge(t.url))
            completionHandler(.cancel)
        } else {
            completionHandler(.allow)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let id = dataTask.taskIdentifier
        guard let t = transfers[id], t.outcome == nil else { return }
        let room = t.maxBytes - t.data.count
        if data.count <= room {
            transfers[id]?.data.append(data)
            return
        }
        if t.truncate {
            transfers[id]?.data.append(data.prefix(room))
            transfers[id]?.outcome = .success(())
        } else {
            transfers[id]?.data = Data()
            transfers[id]?.outcome = .failure(PetCatalog.CatalogError.tooLarge(t.url))
        }
        dataTask.cancel()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let t = transfers.removeValue(forKey: task.taskIdentifier) else { return }
        switch t.outcome {
        case .failure(let e): t.completion(.failure(e))
        case .success: t.completion(.success(t.data))
        case nil:
            if let e = error { t.completion(.failure(e)) } else { t.completion(.success(t.data)) }
        }
    }
}
