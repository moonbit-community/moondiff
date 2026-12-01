///|
/// Aggregated pull-request snapshot returned for bounded signed-in cold loads.
#derive(Eq, FromJson, ToJson)
pub(all) struct ApiPullSnapshot {
  metadata : ApiPull
  comparison : ApiCompare
  files : Array[ApiFile]
  signature : String
}

///|
/// Result of `PullSnapshotGet`: either a complete snapshot or `MetadataOnly`
/// when the PR exceeds `SNAPSHOT_FILE_LIMIT` or `SNAPSHOT_BYTE_LIMIT`.
#derive(Eq, FromJson(style="legacy"), ToJson(style="legacy"))
pub(all) enum ApiPullSnapshotResult {
  Complete(ApiPullSnapshot)
  MetadataOnly(ApiPull)
}

///|
/// Maximum number of changed files included in a `Complete` PR snapshot.
pub const SNAPSHOT_FILE_LIMIT : Int32 = 300

///|
/// Maximum encoded response size (8 MiB) allowed for a `Complete` PR snapshot.
pub const SNAPSHOT_BYTE_LIMIT : Int32 = 8 * 1048576

///|
/// Return true when two PR metadata reads agree on base, head, file count, and
/// commit count.
pub fn same_pull_snapshot(initial : ApiPull, verified : ApiPull) -> Bool {
  initial.base == verified.base &&
  initial.head == verified.head &&
  initial.changed_files == verified.changed_files &&
  initial.commits == verified.commits
}

///|
/// Compute a deterministic JSON version signature for a PR snapshot including
/// its resolved merge base.
pub fn snapshot_signature(pull : ApiPull, comparison : ApiCompare) -> String {
  Json::array([
    ToJson::to_json(pull.base),
    ToJson::to_json(pull.head),
    Json(pull.changed_files),
    ToJson::to_json(pull.commits),
    Json(comparison.merge_base_commit.sha),
  ]).stringify()
}
