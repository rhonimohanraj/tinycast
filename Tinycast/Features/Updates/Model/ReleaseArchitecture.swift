import Foundation

/// Upstream releases are arm64-only since 0.20, so an Intel build must never be offered one.
enum ReleaseArchitecture: Sendable {
    case appleSilicon
    case intel

    /// Resolved per slice at compile time, so a universal binary reports the one macOS launched.
    static var current: ReleaseArchitecture {
        #if arch(x86_64)
            .intel
        #else
            .appleSilicon
        #endif
    }
}
