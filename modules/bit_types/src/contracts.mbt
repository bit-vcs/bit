///| Shared contract layer traits and HTTP abstractions.

///|
pub(open) trait FileSystem {
  fn mkdir_p(Self, String) -> Unit raise GitError
  fn write_file(Self, String, Bytes) -> Unit raise GitError
  fn write_string(Self, String, String) -> Unit raise GitError
  fn remove_file(Self, String) -> Unit raise GitError
  fn remove_dir(Self, String) -> Unit raise GitError
}

///|
/// Asynchronous counterpart to `FileSystem`.
pub(open) trait AsyncFileSystem {
  async fn mkdir_p(Self, String) -> Unit raise GitError
  async fn write_file(Self, String, Bytes) -> Unit raise GitError
  async fn write_string(Self, String, String) -> Unit raise GitError
  async fn remove_file(Self, String) -> Unit raise GitError
  async fn remove_dir(Self, String) -> Unit raise GitError
}

///|
pub(open) trait RepoFileSystem {
  fn read_file(Self, String) -> Bytes raise GitError
  fn readdir(Self, String) -> Array[String] raise GitError
  fn is_dir(Self, String) -> Bool
  fn is_file(Self, String) -> Bool
  /// Return the modification time as `(seconds, nanoseconds)`.
  fn mtime(Self, String) -> (Int32, Int32) raise GitError
}

///|
/// Asynchronous counterpart to `RepoFileSystem`.
pub(open) trait AsyncRepoFileSystem {
  async fn read_file(Self, String) -> Bytes raise GitError
  async fn readdir(Self, String) -> Array[String] raise GitError
  async fn is_dir(Self, String) -> Bool raise GitError
  async fn is_file(Self, String) -> Bool raise GitError
  async fn mtime(Self, String) -> (Int32, Int32) raise GitError
}

///|
pub struct HttpResponse {
  code : Int32
  headers : Map[String, String]
}

///|
pub fn HttpResponse::new(code : Int32) -> HttpResponse {
  { code, headers: Map([]), }
}

///|
pub fn HttpResponse::with_headers(
  code : Int32,
  headers : Map[String, String],
) -> HttpResponse {
  { code, headers, }
}

///|
pub(open) trait HttpClient {
  fn get(Self, String, Map[String, String]) -> (HttpResponse, Bytes) raise GitError
  fn post(Self, String, Bytes, Map[String, String]) -> (HttpResponse, Bytes) raise GitError
}

///|
/// Asynchronous counterpart to `HttpClient`.
pub(open) trait AsyncHttpClient {
  async fn get(Self, String, Map[String, String]) -> (HttpResponse, Bytes) raise GitError
  async fn post(Self, String, Bytes, Map[String, String]) -> (
    HttpResponse,
    Bytes,
  ) raise GitError
}

///|
pub struct MockHttpClient {
  responses : Map[String, (Int32, Bytes)]
}

///|
pub fn MockHttpClient::new() -> MockHttpClient {
  { responses: Map([]), }
}

///|
pub fn MockHttpClient::add_response(
  self : MockHttpClient,
  url : String,
  code : Int32,
  body : Bytes,
) -> Unit {
  self.responses[url] = (code, body)
}

///|
pub impl HttpClient for MockHttpClient with fn get(self, url, _headers) {
  match self.responses.get(url) {
    Some((code, body)) => (HttpResponse::new(code), body)
    None => raise GitError::IoError("Mock: No response for URL: " + url)
  }
}

///|
pub impl HttpClient for MockHttpClient with fn post(self, url, _body, _headers) {
  match self.responses.get(url) {
    Some((code, body)) => (HttpResponse::new(code), body)
    None => raise GitError::IoError("Mock: No response for URL: " + url)
  }
}

///|
pub impl AsyncHttpClient for MockHttpClient with fn get(self, url, headers) {
  HttpClient::get(self, url, headers)
}

///|
pub impl AsyncHttpClient for MockHttpClient with fn post(
  self,
  url,
  body,
  headers,
) {
  HttpClient::post(self, url, body, headers)
}

///|
pub extend MockHttpClient with HttpClient::{get, post}
