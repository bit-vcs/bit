// FFI declarations for SHA-NI / C SHA-1 and SHA-256 (native target only).

///|
#borrow(data, out)
extern "C" fn sha1_compute_ffi(
  data : Bytes,
  len : Int32,
  out : FixedArray[Byte],
) -> Unit = "sha1_compute"

///|
#borrow(h, data)
extern "C" fn sha1_process_blocks_ffi(
  h : FixedArray[Int32],
  data : FixedArray[Byte],
  offset : Int32,
  num_blocks : Int32,
) -> Unit = "sha1_process_blocks"

///|
#borrow(data, out)
extern "C" fn sha256_compute_ffi(
  data : Bytes,
  len : Int32,
  out : FixedArray[Byte],
) -> Unit = "sha256_compute"
