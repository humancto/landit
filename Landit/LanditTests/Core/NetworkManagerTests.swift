import Foundation
import Testing
@testable import Landit

private final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }

        let (response, data) = handler(request)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private func stubbedNetwork() -> NetworkManager {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubURLProtocol.self]
    return NetworkManager(session: URLSession(configuration: configuration))
}

private func bodyData(from request: URLRequest) -> Data? {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return nil }

    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4_096)
    while stream.hasBytesAvailable {
        let count = buffer.withUnsafeMutableBytes { bytes in
            stream.read(bytes.bindMemory(to: UInt8.self).baseAddress!, maxLength: bytes.count)
        }
        guard count > 0 else { break }
        data.append(buffer, count: count)
    }
    return data
}

@Test func networkManagerPostDataUsesSharedHTTPValidationPath() async throws {
    let requestBody = Data(#"{"hello":"landit"}"#.utf8)
    let responseBody = Data(#"{"ok":true}"#.utf8)
    StubURLProtocol.handler = { request in
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "content-type") == "application/json")
        #expect(bodyData(from: request) == requestBody)
        return (
            HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!,
            responseBody
        )
    }
    defer { StubURLProtocol.handler = nil }

    let network = stubbedNetwork()
    let url = URL(string: "https://example.test/submit")!
    let result = try await network.postData(url, body: requestBody, policy: .none)
    #expect(result == responseBody)
}

@Test func networkManagerDoesNotHideTerminalHTTPFailures() async throws {
    StubURLProtocol.handler = { request in
        (
            HTTPURLResponse(
                url: request.url!,
                statusCode: 503,
                httpVersion: nil,
                headerFields: nil
            )!,
            Data()
        )
    }
    defer { StubURLProtocol.handler = nil }

    do {
        _ = try await stubbedNetwork().getData(
            URL(string: "https://example.test/unavailable")!,
            policy: .none
        )
        Issue.record("Expected terminal HTTP failure")
    } catch let error as NetworkError {
        guard case .httpError(503) = error else {
            Issue.record("Unexpected network error: \(error)")
            return
        }
    }
}

@Test func salaryServiceUsesInjectedNetworkForDeterministicBLSData() async throws {
    StubURLProtocol.handler = { request in
        let body = try! JSONSerialization.jsonObject(with: bodyData(from: request) ?? Data()) as! [String: Any]
        let ids = body["seriesid"] as! [String]
        let series = ids.map { id in
            [
                "seriesID": id,
                "data": [["year": "2025", "value": "150000"]],
            ] as [String: Any]
        }
        let payload: [String: Any] = ["Results": ["series": series]]
        return (
            HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!,
            try! JSONSerialization.data(withJSONObject: payload)
        )
    }
    defer { StubURLProtocol.handler = nil }

    let service = SalaryDataService(network: stubbedNetwork())
    let result = await service.fetchBLSSalary(socCode: "15-1252")

    #expect(result?.median == 150_000)
    #expect(result?.mean == 150_000)
    #expect(result?.year == "2025")
    #expect(result?.areaLabel == "National")
}

@Test func salaryServiceParsesInjectedH1BFixture() async throws {
    StubURLProtocol.handler = { request in
        #expect(request.httpMethod == nil || request.httpMethod == "GET")
        let html = """
        <table>
          <tr><td>Software Engineer</td><td>$120,000</td></tr>
          <tr><td>Software Engineer</td><td>$150,000</td></tr>
          <tr><td>Software Engineer</td><td>$180,000</td></tr>
        </table>
        """
        return (
            HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!,
            Data(html.utf8)
        )
    }
    defer { StubURLProtocol.handler = nil }

    let service = SalaryDataService(network: stubbedNetwork())
    let result = await service.fetchH1BSalaries(
        jobTitle: "Software Engineer",
        location: "San Francisco, CA"
    )

    #expect(result?.count == 3)
    #expect(result?.median == 150_000)
    #expect(result?.average == 150_000)
}
