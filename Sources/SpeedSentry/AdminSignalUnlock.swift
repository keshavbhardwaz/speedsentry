import Foundation
import Security

/// Ask macOS to authenticate an administrator. The authorization reference is
/// destroyed immediately; only a short-lived in-memory UI unlock is retained.
enum AdminSignalUnlock {
    static func request() async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var authorization: AuthorizationRef?
                guard AuthorizationCreate(nil, nil, [], &authorization) == errAuthorizationSuccess,
                      let authorization else {
                    continuation.resume(returning: false)
                    return
                }
                defer { AuthorizationFree(authorization, [.destroyRights]) }
                let granted = "system.privilege.admin".withCString { name in
                    var item = AuthorizationItem(name: name, valueLength: 0, value: nil, flags: 0)
                    return withUnsafeMutablePointer(to: &item) { pointer in
                        var rights = AuthorizationRights(count: 1, items: pointer)
                        return AuthorizationCopyRights(authorization, &rights, nil,
                            [.interactionAllowed, .extendRights], nil) == errAuthorizationSuccess
                    }
                }
                continuation.resume(returning: granted)
            }
        }
    }
}
