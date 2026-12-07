import Foundation

/// Adresse IPv4 du Mac sur le réseau local, celle que l'iPhone doit joindre.
enum LocalAddress {
    /// Première adresse IPv4 d'une interface active, hors boucle locale.
    /// Les interfaces `en*` (Wi-Fi, Ethernet) sont préférées aux autres.
    static func ipv4() -> String? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }

        var fallback: String?
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            let interface = current.pointee
            if let address = ipv4(of: interface) {
                if String(cString: interface.ifa_name).hasPrefix("en") {
                    return address
                }
                if fallback == nil {
                    fallback = address
                }
            }
            pointer = interface.ifa_next
        }
        return fallback
    }

    private static func ipv4(of interface: ifaddrs) -> String? {
        guard let address = interface.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET) else {
            return nil
        }
        let flags = Int32(interface.ifa_flags)
        guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { return nil }

        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(
            address,
            socklen_t(address.pointee.sa_len),
            &host,
            socklen_t(host.count),
            nil,
            0,
            NI_NUMERICHOST
        ) == 0 else { return nil }

        let text = String(cString: host)
        guard !text.isEmpty, text != "0.0.0.0" else { return nil }
        return text
    }
}
