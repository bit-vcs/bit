///| JS-export specific record shapes.

///|
#derive(Debug, Eq)
pub struct JsBranchInfo {
  name : String
  commit_id : String
  is_current : Bool
}

///|
pub extend JsBranchInfo with Debug::{to_repr}

///|
pub extend JsBranchInfo with Eq::{not_equal, equal}

///|
#derive(Debug, Eq)
pub struct JsLogEntry {
  id : String
  author : String
  message : String
  timestamp : Int32
}

///|
pub extend JsLogEntry with Debug::{to_repr}

///|
pub extend JsLogEntry with Eq::{not_equal, equal}

///|
#derive(Debug, Eq)
pub struct JsRefInfo {
  name : String
  id : String
}

///|
pub extend JsRefInfo with Debug::{to_repr}

///|
pub extend JsRefInfo with Eq::{not_equal, equal}

///|
#derive(Debug, Eq)
pub struct JsReflogEntry {
  old_id : String
  new_id : String
  author : String
  email : String
  timestamp : Int32
  timezone : String
  message : String
}

///|
pub extend JsReflogEntry with Debug::{to_repr}

///|
pub extend JsReflogEntry with Eq::{not_equal, equal}

///|
#derive(Debug, Eq)
pub struct JsStashEntry {
  id : String
  message : String
}

///|
pub extend JsStashEntry with Debug::{to_repr}

///|
pub extend JsStashEntry with Eq::{not_equal, equal}

///|
#derive(Debug, Eq)
pub struct JsRemoteVerboseEntry {
  name : String
  value : String
}

///|
pub extend JsRemoteVerboseEntry with Debug::{to_repr}

///|
pub extend JsRemoteVerboseEntry with Eq::{not_equal, equal}

///|
#derive(Debug, Eq)
pub struct JsMergeResult {
  status : String
  commit_id : String
  conflicts : FixedArray[String]
}

///|
pub extend JsMergeResult with Debug::{to_repr}

///|
pub extend JsMergeResult with Eq::{not_equal, equal}

///|
#derive(Debug, Eq)
pub struct JsRebaseResult {
  status : String
  commit_id : String
  conflicts : FixedArray[String]
}

///|
pub extend JsRebaseResult with Debug::{to_repr}

///|
pub extend JsRebaseResult with Eq::{not_equal, equal}

///|
#derive(Debug, Eq)
pub struct JsCherryPickResult {
  status : String
  commit_id : String
  conflicts : FixedArray[String]
}

///|
pub extend JsCherryPickResult with Debug::{to_repr}

///|
pub extend JsCherryPickResult with Eq::{not_equal, equal}

///|
#derive(Debug, Eq)
pub struct JsFetchResult {
  status : String
  commit_id : String
  refname : String
  remote_ref : String
}

///|
pub extend JsFetchResult with Debug::{to_repr}

///|
pub extend JsFetchResult with Eq::{not_equal, equal}

///|
#derive(Debug, Eq)
pub struct JsCloneResult {
  status : String
  commit_id : String
  refname : String
}

///|
pub extend JsCloneResult with Debug::{to_repr}

///|
pub extend JsCloneResult with Eq::{not_equal, equal}

///|
#derive(Debug, Eq)
pub struct JsGcResult {
  pack_id : String
  object_count : Int32
  pack_bytes : Int32
  dangling : FixedArray[String]
}

///|
pub extend JsGcResult with Debug::{to_repr}

///|
pub extend JsGcResult with Eq::{not_equal, equal}

///|
#derive(Debug, Eq)
pub struct JsFsckResult {
  errors : Int32
  reachable : Int32
  missing : FixedArray[String]
  root_commits : FixedArray[String]
  tag_objects : FixedArray[String]
}

///|
pub extend JsFsckResult with Debug::{to_repr}

///|
pub extend JsFsckResult with Eq::{not_equal, equal}

///|
#derive(Debug, Eq)
pub struct JsWorktreeInfo {
  path : String
  head_id : String
  branch : String
  locked : Bool
  is_main : Bool
  is_bare : Bool
}

///|
pub extend JsWorktreeInfo with Debug::{to_repr}

///|
pub extend JsWorktreeInfo with Eq::{not_equal, equal}

///|
/// `Status` as it crosses the JS boundary: arrays are `FixedArray`, which the
/// JS backend represents as a plain JS array (`Array` is an internal struct).
pub struct JsStatus {
  staged_added : FixedArray[String]
  staged_modified : FixedArray[String]
  staged_deleted : FixedArray[String]
  unstaged_modified : FixedArray[String]
  unstaged_deleted : FixedArray[String]
  untracked : FixedArray[String]
}

///|
fn JsStatus::from_status(status : Status) -> JsStatus {
  {
    staged_added: FixedArray::from_array(status.staged_added),
    staged_modified: FixedArray::from_array(status.staged_modified),
    staged_deleted: FixedArray::from_array(status.staged_deleted),
    unstaged_modified: FixedArray::from_array(status.unstaged_modified),
    unstaged_deleted: FixedArray::from_array(status.unstaged_deleted),
    untracked: FixedArray::from_array(status.untracked),
  }
}
