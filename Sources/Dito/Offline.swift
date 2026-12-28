import Foundation

@_silgen_name("sandbox_init")
private func sandbox_init(_ profile: UnsafePointer<CChar>, _ flags: UInt64, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Int32

/// Has macOS block the network for this process and everything it launches, including whisper-cli.
/// The kernel enforces it, and it can't be undone while the process is alive.
enum Offline {
    private static let profile = """
    (version 1)
    (allow default)
    (deny network-outbound (remote ip "*:*"))
    (deny network-inbound (local ip "*:*"))
    (deny network-bind (local ip "*:*"))
    (deny network-outbound (literal "/private/var/run/mDNSResponder"))
    """

    static func lock() throws {
        var message: UnsafeMutablePointer<CChar>?
        guard sandbox_init(profile, 0, &message) == 0 else {
            throw WhisperError(message: "Couldn't block internet access: \(message.map { String(cString: $0) } ?? "unknown error")")
        }
    }

    // MARK: Checks

    /// A server on this Mac, so the checks can tell "blocked" from "nothing there".
    static func listen() -> (socket: Int32, port: UInt16)? {
        let s = socket(AF_INET, SOCK_STREAM, 0)
        var a = address(0), size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &a) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(s, $0, size) == 0 && Darwin.listen(s, 8) == 0 && getsockname(s, $0, &size) == 0
            }
        }
        return ok ? (s, UInt16(bigEndian: a.sin_port)) : nil
    }

    /// 0 when it connects; otherwise the system error (EPERM when blocked).
    static func connect(_ port: UInt16) -> Int32 {
        let s = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(s) }
        var a = address(port)
        let r = withUnsafePointer(to: &a) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        return r == 0 ? 0 : errno
    }

    /// Whether a program launched by this process, like whisper-cli, can connect.
    static func childConnects(_ port: UInt16) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/nc")
        p.arguments = ["-z", "-w", "2", "127.0.0.1", "\(port)"]
        p.standardError = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    static func resolves(_ host: String) -> Bool {
        var list: UnsafeMutablePointer<addrinfo>?
        defer { if let list { freeaddrinfo(list) } }
        return getaddrinfo(host, "443", nil, &list) == 0
    }

    static func downloads(_ url: String) async -> Bool {
        var r = URLRequest(url: URL(string: url)!)
        r.timeoutInterval = 5
        return (try? await URLSession(configuration: .ephemeral).data(for: r)) != nil
    }

    private static func address(_ port: UInt16) -> sockaddr_in {
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = port.bigEndian
        a.sin_addr.s_addr = inet_addr("127.0.0.1")
        return a
    }
}
