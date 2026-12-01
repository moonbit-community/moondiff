///|
/// Lifetime of an unsigned-in sign-in session (20 minutes, in seconds).
pub const ANONYMOUS_SESSION_LIFETIME : Int64 = 20L * 60

///|
/// Maximum duration of a single GitHub Device Flow attempt (15 minutes, in seconds).
pub const DEVICE_AUTHORIZATION_LIFETIME : Int64 = 15L * 60

///|
/// Session grace period added beyond a device authorization deadline (5 minutes, in seconds).
pub const DEVICE_AUTHORIZATION_GRACE : Int64 = 5L * 60

///|
/// Lifetime of an authenticated session after successful sign-in (30 days, in seconds).
pub const AUTHENTICATED_SESSION_LIFETIME : Int64 = 30L * 86400
