import XCTest

final class LocalHTTPTests: XCTestCase {
    let key = "mlxk_test"

    func req(_ headers: [String: String], body: String = "") -> Data {
        var s = "POST /v1/chat/completions?x=1 HTTP/1.1\r\n"
        for (k, v) in headers { s += "\(k): \(v)\r\n" }
        s += "Content-Length: \(body.utf8.count)\r\n\r\n\(body)"
        return Data(s.utf8)
    }

    func testParsesARequestOnlyOnceTheBodyIsIn() {
        let full = req(["Host": "127.0.0.1:47821"], body: "{\"a\":1}")
        XCTAssertEqual(LocalHTTP.parse(full.prefix(full.count - 3)), .incomplete)
        guard case .request(let r, let consumed) = LocalHTTP.parse(full) else { return XCTFail("not parsed") }
        XCTAssertEqual(r.method, "POST")
        XCTAssertEqual(r.path, "/v1/chat/completions")
        XCTAssertEqual(String(data: r.body, encoding: .utf8), "{\"a\":1}")
        XCTAssertEqual(consumed, full.count)
    }

    func testRefusesBadInput() {
        XCTAssertEqual(LocalHTTP.parse(Data("NONSENSE\r\n\r\n".utf8)), .bad("bad request line"))
        XCTAssertEqual(LocalHTTP.parse(Data("GET / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n".utf8)), .bad("chunked bodies aren't accepted"))
        XCTAssertEqual(LocalHTTP.parse(Data(String(repeating: "a", count: 20_000).utf8)), .bad("headers too large"))
    }

    func testTheRules() throws {
        func refusal(_ h: [String: String]) -> Int? {
            guard case .request(let r, _) = LocalHTTP.parse(req(h)) else { return -1 }
            return LocalHTTP.refusal(r, key: key)?.status
        }
        XCTAssertNil(refusal(["Host": "127.0.0.1:47821", "Authorization": "Bearer mlxk_test"]))
        XCTAssertNil(refusal(["Host": "localhost:47821", "Authorization": "Bearer mlxk_test"]))
        XCTAssertEqual(refusal(["Host": "evil.example", "Authorization": "Bearer mlxk_test"]), 421)
        XCTAssertEqual(refusal(["Host": "127.0.0.1:47821"]), 401)
        XCTAssertEqual(refusal(["Host": "127.0.0.1:47821", "Authorization": "Bearer mlxk_tesT"]), 401)
        XCTAssertEqual(refusal(["Host": "127.0.0.1:47821", "Authorization": "Bearer mlxk_test", "Origin": "https://evil.example"]), 403)
        XCTAssertEqual(refusal(["Host": "127.0.0.1:47821", "Authorization": "Bearer mlxk_test", "Sec-Fetch-Site": "cross-site"]), 403)
    }

    func testModelByMemory() {
        XCTAssertEqual(OwnerModelChoice.pick(memoryGB: 16).name, "Qwen3 8B")
        XCTAssertTrue(OwnerModelChoice.pick(memoryGB: 16).fits)
        XCTAssertFalse(OwnerModelChoice.pick(memoryGB: 8).fits)
        XCTAssertEqual(OwnerModelChoice.pick(memoryGB: 24).name, "Qwen3 8B")
        XCTAssertEqual(OwnerModelChoice.pick(memoryGB: 36).name, "Gemma 4 26B A4B")
        XCTAssertEqual(OwnerModelChoice.pick(memoryGB: 64).name, "Qwen3.8 27B")
    }

    func testMeterAddsSaneCountsOnly() {
        var m = OwnerMeter()
        m.add(["requests": 2, "keptOut": 5000, "trims": -3, "generated": "x"])
        m.add(["requests": 1])
        XCTAssertEqual(m.today, OwnerMeter.Day(requests: 3, generated: 0, keptOut: 5000, trims: 0))
    }
}
