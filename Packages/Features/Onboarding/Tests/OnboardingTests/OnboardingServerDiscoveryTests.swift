import Foundation
@testable import Onboarding
import Testing
import VikunjaCore

@MainActor
struct OnboardingServerDiscoveryTests {
    @Test func `discovery keeps the version and reuses a successful result`() async throws {
        let factory = FakeInstanceClientFactory()
        let discovery = OnboardingServerDiscovery(clientFactory: factory, debounce: .zero)
        let url = try #require(URL(string: "https://tasks.example.com"))

        await discovery.lookUp(url)
        await discovery.lookUp(url)

        #expect(try discovery.status(for: url) == .found(.init(info: factory.result.get(), supportsOAuth: false)))
        #expect(factory.requestedBaseURLs == [url])
    }

    @Test func `discovery reports a server with its own sign-in page`() async throws {
        let factory = FakeInstanceClientFactory()
        factory.supportsOAuth = true
        let discovery = OnboardingServerDiscovery(clientFactory: factory, debounce: .zero)
        let url = try #require(URL(string: "https://tasks.example.com"))

        await discovery.lookUp(url)

        #expect(try discovery.status(for: url) == .found(.init(info: factory.result.get(), supportsOAuth: true)))
    }

    @Test func `an unreachable address hides the previous server and can be retried`() async throws {
        let factory = FakeInstanceClientFactory()
        let discovery = OnboardingServerDiscovery(clientFactory: factory, debounce: .zero)
        let good = try #require(URL(string: "https://tasks.example.com"))
        let unreachable = try #require(URL(string: "https://other.example.com"))
        let info = try factory.result.get()

        await discovery.lookUp(good)
        #expect(discovery.status(for: unreachable) == nil)
        factory.result = .failure(.offline)
        await discovery.lookUp(unreachable)
        #expect(discovery.status(for: unreachable) == .failed(.offline))
        #expect(discovery.status(for: good) == nil)

        factory.result = .success(info)
        await discovery.lookUp(unreachable)
        #expect(discovery.status(for: unreachable) == .found(.init(info: info, supportsOAuth: false)))
    }

    @Test(arguments: [
        (VikunjaError.offline, OnboardingServerDiscovery.Failure.offline),
        (.timeout, .timedOut),
        (.network("no route"), .unreachable),
        (.notFound, .notVikunja),
        (.decoding("html"), .notVikunja),
        (.server(message: "", statusCode: 502), .serverError(statusCode: 502)),
    ])
    func `a failed lookup says why`(error: VikunjaError, failure: OnboardingServerDiscovery.Failure) async throws {
        let factory = FakeInstanceClientFactory()
        factory.result = .failure(error)
        let discovery = OnboardingServerDiscovery(clientFactory: factory, debounce: .zero)
        let url = try #require(URL(string: "https://tasks.example.com"))

        await discovery.lookUp(url)

        #expect(discovery.status(for: url) == .failed(failure))
    }

    @Test func `retrying looks the same address up again without waiting for typing`() async throws {
        let factory = FakeInstanceClientFactory()
        let info = try factory.result.get()
        factory.result = .failure(.offline)
        let url = try #require(URL(string: "https://tasks.example.com"))
        let discovery = OnboardingServerDiscovery(clientFactory: factory, debounce: .zero)
        await discovery.lookUp(url)
        #expect(discovery.status(for: url) == .failed(.offline))

        factory.result = .success(info)
        await discovery.lookUp(url, isRetry: true)

        #expect(discovery.status(for: url) == .found(.init(info: info, supportsOAuth: false)))
        #expect(factory.requestedBaseURLs == [url, url])
    }

    @Test func `cancelled or incomplete input does not start discovery`() async throws {
        let factory = FakeInstanceClientFactory()
        let discovery = OnboardingServerDiscovery(clientFactory: factory)
        let url = try #require(URL(string: "https://tasks.example.com"))
        let lookup = Task { await discovery.lookUp(url) }
        await Task.yield()
        lookup.cancel()
        await lookup.value

        await discovery.lookUp(nil)
        #expect(discovery.status(for: url) == nil)
        #expect(factory.requestedBaseURLs.isEmpty)
    }

    @Test func `a slow lookup times out and cancels the pending request`() async throws {
        let factory = FakeInstanceClientFactory()
        factory.responseDelay = .seconds(5)
        let discovery = OnboardingServerDiscovery(clientFactory: factory, debounce: .zero, timeout: .milliseconds(25))
        let url = try #require(URL(string: "https://tasks.example.com"))
        let started = ContinuousClock.now

        await discovery.lookUp(url)

        #expect(discovery.status(for: url) == .failed(.timedOut))
        #expect(factory.requestedBaseURLs == [url])
        #expect(started.duration(to: .now) < .seconds(3))
    }
}
