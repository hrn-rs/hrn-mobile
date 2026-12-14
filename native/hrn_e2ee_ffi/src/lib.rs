//! C ABI over `hrn-edge-e2ee` for the Flutter app (`include/hrn_e2ee.h`, spec section 10.2).
//!
//! Every export catches panics, checks pointers before use and writes outputs only on success.

use std::panic::{AssertUnwindSafe, catch_unwind};
use std::ptr;
use std::sync::{Arc, Mutex};

use hrn_edge_e2ee::record::{MAX_FRAME, MAX_PAYLOAD, OVERHEAD};
use hrn_edge_e2ee::suite::{CH_LEN, PAIR_NONCE_LEN, SH_LEN};
use hrn_edge_e2ee::{ClientHs, ClientRand, ClientSecret, Error, Mode, pairing};
use zeroize::Zeroizing;

mod slab;

use slab::{Item, Session, lock};

pub const HC_OK: i32 = 0;
pub const HC_E_ARG: i32 = -1;
pub const HC_E_HANDLE: i32 = -2;
pub const HC_E_PARSE: i32 = -3;
pub const HC_E_AUTH: i32 = -4;
pub const HC_E_BADKEY: i32 = -5;
pub const HC_E_SPACE: i32 = -6;
pub const HC_E_EXHAUSTED: i32 = -7;
pub const HC_E_RNG: i32 = -8;

const SEED_LEN: usize = 96;

fn code(e: Error) -> i32 {
    match e {
        Error::Parse | Error::Version | Error::Protocol | Error::TooLarge => HC_E_PARSE,
        Error::HsAuth | Error::RecAuth | Error::UnknownKey | Error::PairFail => HC_E_AUTH,
        Error::BadKey | Error::ZeroSharedSecret => HC_E_BADKEY,
        Error::Exhausted => HC_E_EXHAUSTED,
        Error::Arg => HC_E_ARG,
    }
}

/// A panic here is a bug; it still must not unwind into C.
fn guard(f: impl FnOnce() -> Result<(), i32>) -> i32 {
    match catch_unwind(AssertUnwindSafe(f)) {
        Ok(Ok(())) => HC_OK,
        Ok(Err(c)) => c,
        Err(_) => HC_E_ARG,
    }
}

/// # Safety
/// `p` is null or valid for `len` bytes of reads; `len` over `isize::MAX` is refused.
unsafe fn input<'a>(p: *const u8, len: usize) -> Result<&'a [u8], i32> {
    if p.is_null() {
        return if len == 0 { Ok(&[]) } else { Err(HC_E_ARG) };
    }
    if len > isize::MAX as usize {
        return Err(HC_E_ARG);
    }
    // SAFETY: non-null, and the caller guarantees `len` readable bytes.
    Ok(unsafe { std::slice::from_raw_parts(p, len) })
}

/// # Safety
/// `p` is null or valid for `N` bytes of reads.
unsafe fn array<'a, const N: usize>(p: *const u8) -> Result<&'a [u8; N], i32> {
    // SAFETY: the caller guarantees `N` readable bytes behind a non-null `p`.
    unsafe { p.cast::<[u8; N]>().as_ref() }.ok_or(HC_E_ARG)
}

fn non_null<T>(p: *mut T) -> Result<*mut T, i32> {
    if p.is_null() { Err(HC_E_ARG) } else { Ok(p) }
}

/// # Safety
/// `dst` is valid for `src.len()` bytes of writes and does not overlap `src`.
unsafe fn write_bytes(dst: *mut u8, src: &[u8]) {
    // SAFETY: guaranteed by the caller.
    unsafe { ptr::copy_nonoverlapping(src.as_ptr(), dst, src.len()) }
}

#[unsafe(no_mangle)]
pub extern "C" fn hc_abi_version() -> i32 {
    1
}

/// # Safety
/// `secret` is valid for `secret_len` bytes; `out_hs` for one `u64`; `out_ch` for 1235 bytes.
unsafe fn start(
    secret: *const u8,
    secret_len: usize,
    mode: u8,
    seed: &[u8; SEED_LEN],
    out_hs: *mut u64,
    out_ch: *mut u8,
) -> Result<(), i32> {
    let out_hs = non_null(out_hs)?;
    let out_ch = non_null(out_ch)?;
    let mode = Mode::from_byte(mode).ok_or(HC_E_ARG)?;
    // SAFETY: forwarded from the caller.
    let secret = unsafe { input(secret, secret_len) }?;
    let secret = ClientSecret::from_slice(mode, secret).map_err(code)?;
    let (hs, ch) = ClientHs::start(&secret, &ClientRand::from_seed(seed));
    if ch.len() != CH_LEN {
        return Err(HC_E_PARSE);
    }
    let handle = slab::insert(Item::Hs(Box::new(hs))).ok_or(HC_E_ARG)?;
    // SAFETY: `out_ch` holds CH_LEN bytes and `out_hs` one u64, both non-null.
    unsafe {
        write_bytes(out_ch, &ch);
        out_hs.write_unaligned(handle);
    }
    Ok(())
}

/// Starts a handshake with fresh OS randomness and writes the 1235-byte CH.
///
/// # Safety
/// `secret` is valid for `secret_len` bytes; `out_hs` for one `u64`; `out_ch` for 1235 bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hc_client_start(
    secret: *const u8,
    secret_len: usize,
    mode: u8,
    out_hs: *mut u64,
    out_ch: *mut u8,
) -> i32 {
    guard(|| {
        let mut seed = Zeroizing::new([0u8; SEED_LEN]);
        getrandom::fill(seed.as_mut_slice()).map_err(|_| HC_E_RNG)?;
        // SAFETY: forwarded from the caller.
        unsafe { start(secret, secret_len, mode, &seed, out_hs, out_ch) }
    })
}

/// Test-vector entry: like [`hc_client_start`] with `seed = e_c || d || z`.
///
/// # Safety
/// As [`hc_client_start`], plus `seed` valid for `seed_len` bytes.
#[cfg(feature = "kat")]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hc_client_start_seeded(
    secret: *const u8,
    secret_len: usize,
    mode: u8,
    seed: *const u8,
    seed_len: usize,
    out_hs: *mut u64,
    out_ch: *mut u8,
) -> i32 {
    guard(|| {
        // SAFETY: forwarded from the caller.
        let seed = unsafe { input(seed, seed_len) }?;
        let seed: Zeroizing<[u8; SEED_LEN]> =
            Zeroizing::new(seed.try_into().map_err(|_| HC_E_ARG)?);
        // SAFETY: forwarded from the caller.
        unsafe { start(secret, secret_len, mode, &seed, out_hs, out_ch) }
    })
}

/// Processes SH; writes CF, the session handle and the SAS key. Consumes `hs`.
///
/// # Safety
/// `sh` is valid for `sh_len` bytes; `out_cf` for 33 bytes; `out_sess` for one `u64`;
/// `out_sas_key` for 32 bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hc_client_finish(
    hs: u64,
    sh: *const u8,
    sh_len: usize,
    out_cf: *mut u8,
    out_sess: *mut u64,
    out_sas_key: *mut u8,
) -> i32 {
    guard(|| {
        let out_cf = non_null(out_cf)?;
        let out_sess = non_null(out_sess)?;
        let out_sas_key = non_null(out_sas_key)?;
        // SAFETY: forwarded from the caller.
        let sh = unsafe { input(sh, sh_len) }?;
        let hs = slab::take_hs(hs).ok_or(HC_E_HANDLE)?;
        if sh.len() != SH_LEN {
            return Err(HC_E_PARSE);
        }
        let (cf, keys) = hs.finish(sh).map_err(code)?;
        let sas_key = keys.k_sas.as_deref().copied().unwrap_or([0; 32]);
        let sas_key = Zeroizing::new(sas_key);
        let (sealer, opener) = keys.client_records();
        let sess = Arc::new(Mutex::new(Session { sealer, opener }));
        let handle = slab::insert(Item::Sess(sess)).ok_or(HC_E_ARG)?;
        // SAFETY: non-null outputs of the documented sizes.
        unsafe {
            write_bytes(out_cf, &cf);
            write_bytes(out_sas_key, sas_key.as_slice());
            out_sess.write_unaligned(handle);
        }
        Ok(())
    })
}

/// Six-digit pairing code from K_sas and both nonces.
///
/// # Safety
/// `sas_key` is valid for 32 bytes, `n_c` and `n_h` for 16, `out_code` for one `u32`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hc_sas(
    sas_key: *const u8,
    n_c: *const u8,
    n_h: *const u8,
    out_code: *mut u32,
) -> i32 {
    guard(|| {
        let out_code = non_null(out_code)?;
        // SAFETY: forwarded from the caller.
        let (k, n_c, n_h) = unsafe {
            (
                array::<32>(sas_key)?,
                array::<PAIR_NONCE_LEN>(n_c)?,
                array::<PAIR_NONCE_LEN>(n_h)?,
            )
        };
        let c = pairing::sas(k, n_c, n_h);
        // SAFETY: non-null, one u32.
        unsafe { out_code.write_unaligned(c) };
        Ok(())
    })
}

/// Seals the next c2h record.
///
/// # Safety
/// `pt` is valid for `pt_len` bytes; `out` for `out_cap` bytes; `out_len` for one `usize`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hc_seal(
    sess: u64,
    kind: u8,
    stream: u32,
    pt: *const u8,
    pt_len: usize,
    out: *mut u8,
    out_cap: usize,
    out_len: *mut usize,
) -> i32 {
    guard(|| {
        let out_len = non_null(out_len)?;
        // SAFETY: forwarded from the caller.
        let pt = unsafe { input(pt, pt_len) }?;
        if pt.len() > MAX_PAYLOAD {
            return Err(HC_E_ARG);
        }
        let s = slab::session(sess).ok_or(HC_E_HANDLE)?;
        let need = pt.len() + OVERHEAD;
        if out_cap < need {
            // SAFETY: non-null, one usize.
            unsafe { out_len.write_unaligned(need) };
            return Err(HC_E_SPACE);
        }
        let out = non_null(out)?;
        let frame = lock(&s).sealer.seal(kind, stream, pt).map_err(code)?;
        if frame.len() != need {
            return Err(HC_E_PARSE);
        }
        // SAFETY: `out` holds `out_cap >= need` bytes.
        unsafe {
            write_bytes(out, &frame);
            out_len.write_unaligned(need);
        }
        Ok(())
    })
}

/// Opens the next h2c record.
///
/// # Safety
/// `ct` is valid for `ct_len` bytes; `out` for `out_cap` bytes; `out_kind`, `out_stream`
/// and `out_len` for one value each.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hc_open(
    sess: u64,
    ct: *const u8,
    ct_len: usize,
    out_kind: *mut u8,
    out_stream: *mut u32,
    out: *mut u8,
    out_cap: usize,
    out_len: *mut usize,
) -> i32 {
    guard(|| {
        let out_kind = non_null(out_kind)?;
        let out_stream = non_null(out_stream)?;
        let out_len = non_null(out_len)?;
        // SAFETY: forwarded from the caller.
        let ct = unsafe { input(ct, ct_len) }?;
        let s = slab::session(sess).ok_or(HC_E_HANDLE)?;
        if ct.len() > MAX_FRAME {
            return Err(HC_E_PARSE);
        }
        if ct.len() < OVERHEAD {
            return Err(HC_E_AUTH);
        }
        let need = ct.len() - OVERHEAD;
        if out_cap < need {
            // SAFETY: non-null, one usize.
            unsafe { out_len.write_unaligned(need) };
            return Err(HC_E_SPACE);
        }
        if need > 0 {
            non_null(out)?;
        }
        let rec = lock(&s).opener.open(ct).map_err(code)?;
        let payload = Zeroizing::new(rec.payload);
        if payload.len() != need {
            return Err(HC_E_PARSE);
        }
        // SAFETY: `out` holds `out_cap >= need` bytes (or need is 0); the scalars are non-null.
        unsafe {
            if need > 0 {
                write_bytes(out, &payload);
            }
            out_kind.write(rec.kind);
            out_stream.write_unaligned(rec.stream);
            out_len.write_unaligned(need);
        }
        Ok(())
    })
}

/// Frees a handshake or session handle. Unknown, stale and repeated handles are ignored.
#[unsafe(no_mangle)]
pub extern "C" fn hc_free(handle: u64) {
    let _ = catch_unwind(|| slab::free(handle));
}

#[cfg(test)]
mod tests;
