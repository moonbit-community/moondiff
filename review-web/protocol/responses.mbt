///|
/// Structured error returned inside `Response::Failure`.
#derive(Eq, FromJson, ToJson)
pub(all) struct ApiError {
  status : Int32
  code : String
  message : String
}

///|
/// Top-level JSON envelope returned by all Moondiff Review HTTP API endpoints.
#derive(Eq, FromJson(style="legacy"), ToJson(style="legacy"))
pub(all) enum Response[T] {
  Success(value~ : T)
  Failure(error~ : ApiError)
}

///|
/// Typed success payload returned by `POST /api/rpc`.
#derive(Eq, FromJson(style="legacy"), ToJson(style="legacy"))
pub(all) enum RpcValue {
  ViewerPulls(ApiViewerPulls)
  PullCommits(ApiPullCommits)
  Commit(ApiCommit)
  Pull(ApiPull)
  PullSnapshot(ApiPullSnapshotResult)
  PullMergeStatus(ApiPullMergeStatus)
  PullMergeResult(ApiPullMergeResult)
  PullViewed(ApiPullViewed)
  FileViewed(ApiFileViewedResult)
  Compare(ApiCompare)
  RangeCompare(ApiRangeCompare)
  PullCommitPage(Array[ApiRangeCommit])
  ResolvedSha(String)
  Files(Array[ApiFile])
  Content(ApiSource)
  Comments(ApiCommentBundle)
  IssueComment(ApiIssueComment)
  ReviewComment(ApiReviewComment)
  CommitComment(ApiCommitComment)
  Deleted(DeleteResult)
}

///|
/// Base64-encoded file contents returned by `ContentGet`, together with the
/// declared byte length and MIME content type.
#derive(Eq, FromJson, ToJson)
pub(all) struct ApiSource {
  base64 : String
  size : Int32
  content_type : String
}

///|
/// Decode `base64` and verify that its byte length matches `size`.
pub fn ApiSource::decode(self : ApiSource) -> Bytes raise {
  let bytes = @base64.decode(self.base64)
  guard self.size >= 0 && bytes.length() == self.size else {
    raise ProtocolError("invalid_server_response", "Invalid source size.")
  }
  bytes
}
