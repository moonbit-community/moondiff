///|
/// Lifecycle phase of a GitHub App Device Flow authorization attempt.
#derive(Eq, FromJson(style="legacy"), ToJson(style="legacy"))
pub(all) enum DevicePhase {
  Starting
  Pending
  Verifying
  Completed
  Cancelled
  Expired
  Denied
  Failed
}

///|
/// Return true while the authorization is still in progress (`Starting`,
/// `Pending`, or `Verifying`).
pub fn DevicePhase::active(self : DevicePhase) -> Bool {
  self is (Starting | Pending | Verifying)
}

///|
/// Session and authentication status returned by `/api/auth/status` and
/// `/api/auth/session`.
#derive(Eq, FromJson, ToJson)
pub(all) struct ApiAuthStatus {
  authenticated : Bool
  csrf_token : String?
  login : String?
  user_id : String?
  install_url : String?
  device_flow : ApiDeviceFlow?
}

///|
/// Public Device Flow state exposed to the browser (`expires_at` in Unix
/// seconds; `retry_after` in seconds). Device codes and tokens stay on the
/// server.
#derive(Eq, FromJson, ToJson)
pub(all) struct ApiDeviceFlow {
  id : String
  phase : DevicePhase
  user_code : String
  verification_uri : String
  expires_at : Double
  retry_after : Int32
  message : String
}

///|
/// Response payload for `/api/auth/device/{start,poll,cancel}`, echoing the
/// submitted identifier alongside the updated session status.
#derive(Eq, FromJson, ToJson)
pub(all) struct DeviceResponse {
  request_id : String
  status : ApiAuthStatus
}

///|
/// Request body for `POST /api/auth/device/start`.
#derive(Eq, FromJson, ToJson)
pub(all) struct DeviceStart {
  attempt_id : String
}

///|
/// Request body for `POST /api/auth/device/poll` and `POST /api/auth/device/cancel`.
#derive(Eq, FromJson, ToJson)
pub(all) struct DeviceAuthorization {
  authorization_id : String
}
