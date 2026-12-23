import XCTest
import Security
import WebKit
@testable import Parcel_Panic

private final class StubProtocol: URLProtocol, @unchecked Sendable {
    static var reply: (URLRequest) throws -> (Int, String) = { _ in (500, "") }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (code, body) = try Self.reply(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

final class StartupTests: XCTestCase {
    let parameters = EntryParameters(systemVersion: "18.6", language: "ru", deviceModel: "iphone14,6", country: "AE")

    func testSessionCookieRestoration() throws {
        let url = URL(string: "https://example.test")!
        let cookie = try XCTUnwrap(HTTPCookie.cookies(
            withResponseHeaderFields: ["Set-Cookie": "session=abc; Path=/; Secure; HttpOnly"],
            for: url).first)
        let restored = CookieSnapshot.decode(try CookieSnapshot.encode([cookie]))
        let value = try XCTUnwrap(restored.first)
        XCTAssertEqual(value.value, "abc")
        XCTAssertTrue(value.isSecure && value.isHTTPOnly && value.isSessionOnly)
        XCTAssertEqual(CookieSnapshot.missing(saved: restored, current: [cookie]).count, 0)
    }

    @MainActor func testCookieSurvivesFreshWebKitStoreViaKeychain() async throws {
        let service = "ParcelPanicTests." + UUID().uuidString
        let vault = CookieVault(service: service)
        defer {
            SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: service] as CFDictionary)
        }
        let first = WKWebsiteDataStore.nonPersistent()
        let jar = PlatformCookieJar(store: first.httpCookieStore)
        let cookie = try XCTUnwrap(HTTPCookie.cookies(
            withResponseHeaderFields: ["Set-Cookie": "session=abc; Path=/; Secure; HttpOnly"],
            for: URL(string: "https://example.test/")!).first)
        await jar.setCookie(cookie)
        await CookieSession(jar: jar, storage: vault).capture()
        XCTAssertNotNil(try vault.read())

        let next = WKWebsiteDataStore.nonPersistent()
        let newJar = PlatformCookieJar(store: next.httpCookieStore)
        let initial = await newJar.allCookies()
        XCTAssertTrue(initial.isEmpty)
        await CookieSession(jar: newJar, storage: CookieVault(service: service)).prepare()
        let restored = await newJar.allCookies()
        let session = try XCTUnwrap(restored.first)
        XCTAssertEqual(session.name, "session")
        XCTAssertEqual(session.value, "abc")
        XCTAssertTrue(session.isSecure && session.isHTTPOnly)
    }

    @MainActor private func model(_ defaults: UserDefaults) -> StartupViewModel {
        let config = RequestPolicy.configuration()
        config.protocolClasses = [StubProtocol.self]
        return StartupViewModel(store: EntryStore(storage: defaults),
                                client: EntryClient(session: URLSession(configuration: config)), parameters: parameters)
    }

    @MainActor func testStartupAndRestoredAddress() async {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data("corrupt".utf8), forKey: "savedEntry")
        let progress = Data("existing progress".utf8)
        defaults.set(progress, forKey: "factoryProgress")
        let address = "https://example.test/a?x=1%2B2#fragment"
        StubProtocol.reply = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.timeoutInterval, 15)
            XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalAndRemoteCacheData)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Cache-Control"), "no-cache, no-store, max-age=0")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Pragma"), "no-cache")
            let components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
            XCTAssertEqual(components.host, "gtappinfo.top")
            XCTAssertEqual(components.path, "/ios-vdm-35/server.php")
            let item = try XCTUnwrap(components.queryItems?.first)
            XCTAssertEqual(item.name, "token")
            XCTAssertEqual(Data(base64Encoded: item.value ?? ""), Data("p=Bs2675kDjkb5Ga&os=18.6&lng=ru&devicemodel=iphone14,6&country=AE".utf8))
            return (200, "key#" + address)
        }
        let first = model(defaults)
        await first.start()
        XCTAssertEqual(first.route, .content(URL(string: address)!))
        XCTAssertEqual(EntryStore(storage: defaults).load()?.token, "key")
        XCTAssertEqual(defaults.data(forKey: "factoryProgress"), progress)
        StubProtocol.reply = { _ in XCTFail("Unexpected repeat request"); return (500, "") }
        let next = model(defaults)
        XCTAssertEqual(next.route, .content(URL(string: address)!))
        await next.start()
        first.openGame()
        await first.start()
        XCTAssertEqual(first.route, .game)
    }

    @MainActor func testFallbacksAllowNextLaunchToRetry() async {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        for (code, body) in [(200, " #https://example.test"), (200, "key#http://example.test"),
                             (200, "key#https:///"), (200, ""), (200, "missing separator"),
                             (503, "key#https://example.test"), (0, ""), (-1, "")] {
            StubProtocol.reply = { _ in
                if code == 0 { throw URLError(.timedOut) }
                if code == -1 { throw URLError(.notConnectedToInternet) }
                return (code, body)
            }
            let startup = model(defaults)
            await startup.start()
            XCTAssertEqual(startup.route, .game)
            XCTAssertNil(EntryStore(storage: defaults).load())
        }
        StubProtocol.reply = { _ in (200, "ok#https://example.test") }
        let next = model(defaults)
        await next.start()
        XCTAssertEqual(next.route, .content(URL(string: "https://example.test")!))
    }
}
