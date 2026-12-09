use chacha20poly1305::{aead::AeadInPlace, ChaCha20Poly1305, KeyInit, Nonce, Tag};

/// Transform one SCMEDIA1 record using the same AEAD as the portable reader.
/// The final 16 bytes are the input tag for opening or the output tag for sealing.
///
/// # Safety
/// Caller owns a writable, non-aliased buffer of exactly `buffer_len` bytes for
/// this call. No pointers or key material are retained after return.
#[no_mangle]
pub unsafe extern "C" fn sc_media_record_v1(buffer: *mut u8, buffer_len: usize, open: u8) -> i32 {
    const PREFIX: usize = 32 + 12 + 29;
    const OVERHEAD: usize = PREFIX + 16;
    if buffer.is_null()
        || !(OVERHEAD..=OVERHEAD + 16 * 1024 * 1024).contains(&buffer_len)
        || open > 1
    {
        return -1;
    }
    let bytes = unsafe { std::slice::from_raw_parts_mut(buffer, buffer_len) };
    let (prefix, record) = bytes.split_at_mut(PREFIX);
    let (key, rest) = prefix.split_at(32);
    let (nonce, aad) = rest.split_at(12);
    let (payload, tag) = record.split_at_mut(record.len() - 16);
    let cipher = ChaCha20Poly1305::new(key.into());
    let nonce = Nonce::from_slice(nonce);
    if open == 1 {
        return match cipher.decrypt_in_place_detached(nonce, aad, payload, Tag::from_slice(tag)) {
            Ok(()) => 0,
            Err(_) => -1,
        };
    }
    match cipher.encrypt_in_place_detached(nonce, aad, payload) {
        Ok(mac) => {
            tag.copy_from_slice(&mac);
            0
        }
        Err(_) => -1,
    }
}
