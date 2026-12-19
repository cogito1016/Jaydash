import Foundation

/// Jaydash never becomes the active app (the panel is non-activating), and macOS ignores
/// cursor changes from inactive apps, so the resize and drag pointers over the panel's edges
/// would never show. This turns on the window server's "set cursor in background" property for
/// this app's connection. The functions are private, so they are looked up at runtime: if a
/// future macOS removes them, this does nothing and the panel just keeps the arrow pointer.
enum BackgroundCursor {
    static func enable() {
        typealias ConnectionFn = @convention(c) () -> Int32
        typealias SetPropertyFn = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        let anyImage = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let connSym = dlsym(anyImage, "_CGSDefaultConnection") ?? dlsym(anyImage, "CGSMainConnectionID"),
              let setSym = dlsym(anyImage, "CGSSetConnectionProperty") else { return }
        let conn = unsafeBitCast(connSym, to: ConnectionFn.self)()
        _ = unsafeBitCast(setSym, to: SetPropertyFn.self)(conn, conn, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }
}
