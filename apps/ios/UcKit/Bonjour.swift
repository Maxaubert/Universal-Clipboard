// Finds the computers on this network with Bonjour (NWBrowser) and hands each resolved
// service to the core (uc_net::BridgeDiscovery). NWBrowser goes through the system's
// mDNSResponder, so it needs the Local Network permission and NSBonjourServices, but not the
// restricted multicast entitlement that raw mDNS sockets need (spike S5, docs/ios.md).

import Foundation
import Network

public final class Bonjour: @unchecked Sendable {
    /// What the browser learned about the Local Network permission.
    public enum Access: Sendable { case unknown, allowed, denied }

    private let core: CoreAPI
    private let queue = DispatchQueue(label: "uc.bonjour")
    private var browsers: [NWBrowser] = []
    private var resolving: [String: NWConnection] = [:]
    private let onAccess: @Sendable (Access) -> Void

    public init(core: CoreAPI, onAccess: @escaping @Sendable (Access) -> Void = { _ in }) {
        self.core = core
        self.onAccess = onAccess
    }

    /// Start browsing `_uclip._udp` and `_uclip-pair._udp`. Starting the browser is also what
    /// makes iOS show the Local Network prompt the first time.
    public func start() {
        queue.async { [self] in
            guard browsers.isEmpty else { return }
            for (type, pairing) in [("_uclip._udp", false), ("_uclip-pair._udp", true)] {
                let b = NWBrowser(for: .bonjour(type: type, domain: nil), using: .udp)
                b.stateUpdateHandler = { [weak self] st in self?.on(state: st) }
                b.browseResultsChangedHandler = { [weak self] results, _ in
                    for r in results { self?.resolve(r.endpoint, pairing: pairing) }
                }
                b.start(queue: queue)
                browsers.append(b)
            }
        }
    }

    public func stop() {
        queue.async { [self] in
            browsers.forEach { $0.cancel() }
            browsers.removeAll()
            resolving.values.forEach { $0.cancel() }
            resolving.removeAll()
        }
    }

    private func on(state: NWBrowser.State) {
        switch state {
        case .ready:
            onAccess(.allowed)
        case .waiting(let e), .failed(let e):
            // kDNSServiceErr_PolicyDenied: the user said no to Local Network.
            if case .dns(let code) = e, code == -65570 { onAccess(.denied) }
        default:
            break
        }
    }

    /// Resolve a service to an address: a UDP connection becomes ready once the name is
    /// resolved, before any packet is sent; its remote endpoint is the address.
    private func resolve(_ ep: NWEndpoint, pairing: Bool) {
        guard case .service(let name, _, _, _) = ep else { return }
        let key = "\(pairing)/\(name)"
        guard resolving[key] == nil else { return }
        let c = NWConnection(to: ep, using: .udp)
        resolving[key] = c
        c.stateUpdateHandler = { [weak self, weak c] st in
            guard let self, let c else { return }
            switch st {
            case .ready:
                if case .hostPort(let host, let port)? = c.currentPath?.remoteEndpoint {
                    let addr: String
                    switch host {
                    case .ipv4(let a): addr = "\(a)"
                    case .ipv6(let a): addr = "\(a)"
                    default: addr = ""
                    }
                    if !addr.isEmpty {
                        self.core.bonjourFound(pairing: pairing, instance: name,
                                               port: port.rawValue, addrs: [addr])
                    }
                }
                c.cancel()
            case .failed, .cancelled:
                self.queue.asyncAfter(deadline: .now() + 5) { self.resolving[key] = nil }
            default:
                break
            }
        }
        c.start(queue: queue)
    }
}
