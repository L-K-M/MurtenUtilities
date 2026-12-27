import notify

/// Asks macOS to forget its cached permission answers and look every
/// permission up again.
///
/// macOS posts this notification itself after every permission change, and
/// the service that guards files and drives listens for it. Posting it changes
/// no permission and needs no right. Its name is undocumented, so a macOS
/// update may end its effect.
///
/// Post it only when the user asks for it, never on a timer or at launch:
/// macOS then examines the running programs, and one it can't identify can
/// make it start refusing files.
enum PermissionRecheck {
    static func request() -> UInt32 {
        notify_post("com.apple.tcc.access.changed")
    }
}
