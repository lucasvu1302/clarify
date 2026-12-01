import Foundation
import XPC

/// Asks coresymbolicationd how much its symbol cache holds, as only root may read the cache's folder. The daemon answers
/// its command 6 with the cache's bytes and entries; a scan that gets no answer in time lists no cache
/// (ADR-CLARIFY-2026-10-30-004, spec 30-012, D5).
enum SymbolCacheProbe {
    /// The daemon's cache, which only root may read or change.
    static let cacheURL = URL(fileURLWithPath: "/System/Library/Caches/com.apple.coresymbolicationd")

    /// What the cache holds, as the daemon counts it.
    struct Size: Sendable, Equatable {
        let bytes: Int64
        let count: Int
    }

    /// The daemon's answer, or nil when it gives none within `timeout` seconds or answers with something else.
    static func size(timeout: TimeInterval = 3) -> Size? {
        let connection = xpc_connection_create_mach_service("com.apple.coresymbolicationd", nil, 0)
        xpc_connection_set_event_handler(connection) { _ in }
        xpc_connection_resume(connection)
        defer { xpc_connection_cancel(connection) }

        let request = xpc_dictionary_create(nil, nil, 0)
        xpc_dictionary_set_uint64(request, "cmd", 6)
        let answer = Answer()
        xpc_connection_send_message_with_reply(connection, request, DispatchQueue.global()) { reply in
            if xpc_get_type(reply) == XPC_TYPE_DICTIONARY {
                answer.set(
                    Size(
                        bytes: Int64(clamping: xpc_dictionary_get_uint64(reply, "bytes_total")),
                        count: Int(clamping: xpc_dictionary_get_uint64(reply, "count"))))
            }
            answer.done.signal()
        }
        guard answer.done.wait(timeout: .now() + timeout) == .success else { return nil }
        return answer.size
    }

    /// The reply's size, written on the reply's queue and read once it has signalled.
    private final class Answer: @unchecked Sendable {
        let done = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var value: Size?

        var size: Size? { lock.withLock { value } }

        func set(_ size: Size) {
            lock.withLock { value = size }
        }
    }
}
