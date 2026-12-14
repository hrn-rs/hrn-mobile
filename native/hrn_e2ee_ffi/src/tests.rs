#![allow(
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::indexing_slicing,
    clippy::panic
)]
// SAFETY (whole module): every pointer handed to the ABI below is null or points
// into a live local buffer of at least the advertised length.
#![allow(clippy::undocumented_unsafe_blocks)]

use std::ptr::{null, null_mut};

use hrn_edge_e2ee::record::kind;
use hrn_edge_e2ee::{ClientHello, HostHs, HostKey, HostRand, Opener, Sealer};

use super::*;

const PSK: [u8; 32] = [7; 32];
const PAIR: [u8; 16] = [9; 16];

fn host_rand() -> HostRand {
    HostRand {
        e_h: [0x21; 32],
        m: [0x42; 32],
    }
}

fn start(secret: &[u8], mode: u8) -> (u64, Vec<u8>) {
    let mut hs = 0u64;
    let mut ch = vec![0u8; CH_LEN];
    let rc = unsafe {
        hc_client_start(
            secret.as_ptr(),
            secret.len(),
            mode,
            &mut hs,
            ch.as_mut_ptr(),
        )
    };
    assert_eq!(rc, HC_OK);
    (hs, ch)
}

fn host_respond(ch: &[u8], key: &HostKey) -> (HostHs, Vec<u8>) {
    let ch = ClientHello::parse(ch).unwrap();
    HostHs::respond(&ch, key, &host_rand()).unwrap()
}

struct Pair {
    sess: u64,
    sas_key: [u8; 32],
    host_sealer: Sealer,
    host_opener: Opener,
    host_sas: Option<[u8; 32]>,
}

fn finish(hs: u64, sh: &[u8]) -> (i32, [u8; 33], u64, [u8; 32]) {
    let mut cf = [0u8; 33];
    let mut sess = 0u64;
    let mut sas = [0xffu8; 32];
    let rc = unsafe {
        hc_client_finish(
            hs,
            sh.as_ptr(),
            sh.len(),
            cf.as_mut_ptr(),
            &mut sess,
            sas.as_mut_ptr(),
        )
    };
    (rc, cf, sess, sas)
}

fn connect(secret: &[u8], mode: u8) -> Pair {
    let key = if mode == 0 {
        HostKey::paired(&PSK)
    } else {
        HostKey::pairing(&PAIR)
    };
    let (hs, ch) = start(secret, mode);
    let (host, sh) = host_respond(&ch, &key);
    let (rc, cf, sess, sas_key) = finish(hs, &sh);
    assert_eq!(rc, HC_OK);
    let keys = host.finish(&cf).unwrap();
    let (host_sealer, host_opener) = keys.host_records();
    Pair {
        sess,
        sas_key,
        host_sealer,
        host_opener,
        host_sas: keys.k_sas.as_deref().copied(),
    }
}

fn seal(sess: u64, kind: u8, stream: u32, pt: &[u8], cap: usize) -> (i32, Vec<u8>, usize) {
    let mut out = vec![0u8; cap];
    let mut len = 0usize;
    let rc = unsafe {
        hc_seal(
            sess,
            kind,
            stream,
            pt.as_ptr(),
            pt.len(),
            out.as_mut_ptr(),
            cap,
            &mut len,
        )
    };
    (rc, out, len)
}

fn open(sess: u64, ct: &[u8], cap: usize) -> (i32, u8, u32, Vec<u8>, usize) {
    let mut out = vec![0u8; cap];
    let (mut k, mut s, mut len) = (0u8, 0u32, 0usize);
    let rc = unsafe {
        hc_open(
            sess,
            ct.as_ptr(),
            ct.len(),
            &mut k,
            &mut s,
            out.as_mut_ptr(),
            cap,
            &mut len,
        )
    };
    (rc, k, s, out, len)
}

#[test]
fn abi_version_is_one() {
    assert_eq!(hc_abi_version(), 1);
}

#[test]
fn paired_roundtrip_against_host() {
    let mut p = connect(&PSK, 0);
    assert_eq!(p.sas_key, [0; 32]);
    assert_eq!(p.host_sas, None);

    let body = br#"{"m":"GET","p":"/api/mux/tabs"}"#;
    let (rc, out, len) = seal(p.sess, kind::REQ, 1, body, 256);
    assert_eq!(rc, HC_OK);
    assert_eq!(len, body.len() + 21);
    let rec = p.host_opener.open(&out[..len]).unwrap();
    assert_eq!(
        (rec.kind, rec.stream, rec.payload.as_slice()),
        (kind::REQ, 1, &body[..])
    );

    let frame = p.host_sealer.seal(kind::RES_DATA, 1, b"data").unwrap();
    let (rc, k, s, out, len) = open(p.sess, &frame, 64);
    assert_eq!(rc, HC_OK);
    assert_eq!((k, s, &out[..len]), (kind::RES_DATA, 1, &b"data"[..]));

    let end = p.host_sealer.seal(kind::RES_END, 1, b"").unwrap();
    let (mut k, mut s, mut len) = (0u8, 0u32, 99usize);
    let rc = unsafe {
        hc_open(
            p.sess,
            end.as_ptr(),
            end.len(),
            &mut k,
            &mut s,
            null_mut(),
            0,
            &mut len,
        )
    };
    assert_eq!((rc, k, len), (HC_OK, kind::RES_END, 0));
    hc_free(p.sess);
}

#[test]
fn pairing_sas_matches_host() {
    let p = connect(&PAIR, 1);
    assert_eq!(Some(p.sas_key), p.host_sas);
    let (n_c, n_h) = ([1u8; 16], [2u8; 16]);
    let mut code = u32::MAX;
    let rc = unsafe { hc_sas(p.sas_key.as_ptr(), n_c.as_ptr(), n_h.as_ptr(), &mut code) };
    assert_eq!(rc, HC_OK);
    assert_eq!(code, pairing::sas(&p.sas_key, &n_c, &n_h));
    assert!(code < 1_000_000);
    hc_free(p.sess);
}

#[test]
fn null_pointers_are_arg_errors() {
    let mut hs = 0u64;
    let mut ch = vec![0u8; CH_LEN];
    unsafe {
        assert_eq!(
            hc_client_start(null(), 32, 0, &mut hs, ch.as_mut_ptr()),
            HC_E_ARG
        );
        assert_eq!(
            hc_client_start(PSK.as_ptr(), 32, 0, null_mut(), ch.as_mut_ptr()),
            HC_E_ARG
        );
        assert_eq!(
            hc_client_start(PSK.as_ptr(), 32, 0, &mut hs, null_mut()),
            HC_E_ARG
        );
    }

    let (hs, ch) = start(&PSK, 0);
    let (_, sh) = host_respond(&ch, &HostKey::paired(&PSK));
    let (mut cf, mut sess, mut sas) = ([0u8; 33], 0u64, [0u8; 32]);
    unsafe {
        assert_eq!(
            hc_client_finish(
                hs,
                null(),
                sh.len(),
                cf.as_mut_ptr(),
                &mut sess,
                sas.as_mut_ptr()
            ),
            HC_E_ARG
        );
        assert_eq!(
            hc_client_finish(
                hs,
                sh.as_ptr(),
                sh.len(),
                null_mut(),
                &mut sess,
                sas.as_mut_ptr()
            ),
            HC_E_ARG
        );
        assert_eq!(
            hc_client_finish(
                hs,
                sh.as_ptr(),
                sh.len(),
                cf.as_mut_ptr(),
                null_mut(),
                sas.as_mut_ptr()
            ),
            HC_E_ARG
        );
        assert_eq!(
            hc_client_finish(
                hs,
                sh.as_ptr(),
                sh.len(),
                cf.as_mut_ptr(),
                &mut sess,
                null_mut()
            ),
            HC_E_ARG
        );
    }
    // Pointer errors leave the handshake usable.
    assert_eq!(finish(hs, &sh).0, HC_OK);

    let mut code = 0u32;
    let k = [0u8; 32];
    let n = [0u8; 16];
    unsafe {
        assert_eq!(hc_sas(null(), n.as_ptr(), n.as_ptr(), &mut code), HC_E_ARG);
        assert_eq!(hc_sas(k.as_ptr(), null(), n.as_ptr(), &mut code), HC_E_ARG);
        assert_eq!(hc_sas(k.as_ptr(), n.as_ptr(), null(), &mut code), HC_E_ARG);
        assert_eq!(
            hc_sas(k.as_ptr(), n.as_ptr(), n.as_ptr(), null_mut()),
            HC_E_ARG
        );
    }

    let p = connect(&PSK, 0);
    let mut buf = [0u8; 64];
    let (mut kd, mut st, mut len) = (0u8, 0u32, 0usize);
    unsafe {
        assert_eq!(
            hc_seal(
                p.sess,
                kind::REQ,
                1,
                null(),
                4,
                buf.as_mut_ptr(),
                64,
                &mut len
            ),
            HC_E_ARG
        );
        assert_eq!(
            hc_seal(
                p.sess,
                kind::REQ,
                1,
                buf.as_ptr(),
                4,
                null_mut(),
                64,
                &mut len
            ),
            HC_E_ARG
        );
        assert_eq!(
            hc_seal(
                p.sess,
                kind::REQ,
                1,
                buf.as_ptr(),
                4,
                buf.as_mut_ptr(),
                64,
                null_mut()
            ),
            HC_E_ARG
        );
        assert_eq!(
            hc_open(
                p.sess,
                null(),
                30,
                &mut kd,
                &mut st,
                buf.as_mut_ptr(),
                64,
                &mut len
            ),
            HC_E_ARG
        );
        assert_eq!(
            hc_open(
                p.sess,
                buf.as_ptr(),
                30,
                null_mut(),
                &mut st,
                buf.as_mut_ptr(),
                64,
                &mut len
            ),
            HC_E_ARG
        );
        assert_eq!(
            hc_open(
                p.sess,
                buf.as_ptr(),
                30,
                &mut kd,
                null_mut(),
                buf.as_mut_ptr(),
                64,
                &mut len
            ),
            HC_E_ARG
        );
        assert_eq!(
            hc_open(
                p.sess,
                buf.as_ptr(),
                30,
                &mut kd,
                &mut st,
                null_mut(),
                64,
                &mut len
            ),
            HC_E_ARG
        );
        assert_eq!(
            hc_open(
                p.sess,
                buf.as_ptr(),
                30,
                &mut kd,
                &mut st,
                buf.as_mut_ptr(),
                64,
                null_mut()
            ),
            HC_E_ARG
        );
    }
    // An empty payload may come from a null pointer.
    let (mut out, mut len) = ([0u8; 32], 0usize);
    let rc = unsafe {
        hc_seal(
            p.sess,
            kind::REQ_END,
            1,
            null(),
            0,
            out.as_mut_ptr(),
            32,
            &mut len,
        )
    };
    assert_eq!((rc, len), (HC_OK, 21));
    hc_free(p.sess);
}

#[test]
fn bad_mode_and_lengths_are_arg_errors() {
    let mut hs = 0u64;
    let mut ch = vec![0u8; CH_LEN];
    unsafe {
        assert_eq!(
            hc_client_start(PSK.as_ptr(), 32, 2, &mut hs, ch.as_mut_ptr()),
            HC_E_ARG
        );
        assert_eq!(
            hc_client_start(PSK.as_ptr(), 16, 0, &mut hs, ch.as_mut_ptr()),
            HC_E_ARG
        );
        assert_eq!(
            hc_client_start(PAIR.as_ptr(), 32, 1, &mut hs, ch.as_mut_ptr()),
            HC_E_ARG
        );
    }
    let p = connect(&PSK, 0);
    let big = vec![0u8; 65_532];
    assert_eq!(seal(p.sess, kind::REQ_BODY, 1, &big, 70_000).0, HC_E_ARG);
    hc_free(p.sess);
}

#[test]
fn lengths_past_isize_max_are_arg_errors() {
    let byte = 0u8;
    let huge = isize::MAX as usize + 1;
    assert_eq!(unsafe { input(&byte, huge) }.err(), Some(HC_E_ARG));
    assert_eq!(unsafe { input(&byte, usize::MAX) }.err(), Some(HC_E_ARG));
    assert_eq!(unsafe { input(&byte, 1) }.ok(), Some(&[0u8][..]));

    let p = connect(&PSK, 0);
    let (mut k, mut st, mut out, mut len) = (0u8, 0u32, [0u8; 8], 0usize);
    let rc = unsafe {
        hc_open(
            p.sess,
            &byte,
            huge,
            &mut k,
            &mut st,
            out.as_mut_ptr(),
            out.len(),
            &mut len,
        )
    };
    assert_eq!(rc, HC_E_ARG);
    hc_free(p.sess);
}

#[test]
fn stale_and_wrong_handles() {
    let (hs, ch) = start(&PSK, 0);
    let (_, sh) = host_respond(&ch, &HostKey::paired(&PSK));

    // An hs handle is not a session.
    assert_eq!(seal(hs, kind::REQ, 1, b"x", 64).0, HC_E_HANDLE);
    assert_eq!(open(hs, &[0u8; 30], 64).0, HC_E_HANDLE);

    let (rc, _, sess, _) = finish(hs, &sh);
    assert_eq!(rc, HC_OK);
    // Consumed.
    assert_eq!(finish(hs, &sh).0, HC_E_HANDLE);
    // A session handle is not a handshake, and survives the attempt.
    assert_eq!(finish(sess, &sh).0, HC_E_HANDLE);
    assert_eq!(seal(sess, kind::REQ, 1, b"x", 64).0, HC_OK);

    hc_free(sess);
    hc_free(sess);
    assert_eq!(seal(sess, kind::REQ, 1, b"x", 64).0, HC_E_HANDLE);
    assert_eq!(open(sess, &[0u8; 30], 64).0, HC_E_HANDLE);

    // A reused slot gets a new generation; the old handle still misses.
    let fresh = connect(&PSK, 0);
    assert_ne!(fresh.sess, sess);
    assert_eq!(seal(sess, kind::REQ, 1, b"x", 64).0, HC_E_HANDLE);
    assert_eq!(seal(fresh.sess, kind::REQ, 1, b"x", 64).0, HC_OK);
    hc_free(fresh.sess);

    for h in [0, u64::MAX, 1 << 32, 0xdead_beef] {
        assert_eq!(seal(h, kind::REQ, 1, b"x", 64).0, HC_E_HANDLE);
        assert_eq!(finish(h, &sh).0, HC_E_HANDLE);
        hc_free(h);
    }
}

#[test]
fn small_buffers_report_needed_size() {
    let mut p = connect(&PSK, 0);
    let pt = [5u8; 100];

    let (rc, _, len) = seal(p.sess, kind::REQ_BODY, 3, &pt, 120);
    assert_eq!((rc, len), (HC_E_SPACE, 121));
    let mut len = 0usize;
    let rc = unsafe {
        hc_seal(
            p.sess,
            kind::REQ_BODY,
            3,
            pt.as_ptr(),
            pt.len(),
            null_mut(),
            0,
            &mut len,
        )
    };
    assert_eq!((rc, len), (HC_E_SPACE, 121));
    // No counter was spent: the host opens it at counter 0.
    let (rc, out, len) = seal(p.sess, kind::REQ_BODY, 3, &pt, 121);
    assert_eq!(rc, HC_OK);
    assert_eq!(p.host_opener.open(&out[..len]).unwrap().payload, pt);

    let frame = p.host_sealer.seal(kind::RES_DATA, 3, &pt).unwrap();
    let (rc, .., len) = open(p.sess, &frame, 99);
    assert_eq!((rc, len), (HC_E_SPACE, 100));
    let (rc, k, s, out, len) = open(p.sess, &frame, 100);
    assert_eq!((rc, k, s, len), (HC_OK, kind::RES_DATA, 3, 100));
    assert_eq!(&out[..len], &pt);
    hc_free(p.sess);
}

#[test]
fn tampering_fails_closed() {
    let (hs, ch) = start(&PSK, 0);
    let (_, mut sh) = host_respond(&ch, &HostKey::paired(&PSK));
    let last = sh.len() - 1;
    sh[last] ^= 1;
    assert_eq!(finish(hs, &sh).0, HC_E_AUTH);
    assert_eq!(finish(hs, &sh).0, HC_E_HANDLE);

    let (hs, ch) = start(&PSK, 0);
    let (_, sh) = host_respond(&ch, &HostKey::paired(&PSK));
    assert_eq!(finish(hs, &sh[..sh.len() - 1]).0, HC_E_PARSE);

    let mut p = connect(&PSK, 0);
    let a = p.host_sealer.seal(kind::RES_DATA, 1, b"a").unwrap();
    let b = p.host_sealer.seal(kind::RES_DATA, 1, b"b").unwrap();
    assert_eq!(open(p.sess, &b, 64).0, HC_E_AUTH);
    let mut bad = a.clone();
    bad[0] ^= 1;
    assert_eq!(open(p.sess, &bad, 64).0, HC_E_AUTH);
    assert_eq!(open(p.sess, &a[..10], 64).0, HC_E_AUTH);
    assert_eq!(open(p.sess, &vec![0u8; 65_553], 70_000).0, HC_E_PARSE);
    hc_free(p.sess);

    // REQ is c2h only, so an h2c REQ is a protocol error.
    let mut p = connect(&PSK, 0);
    let req = p.host_sealer.seal(kind::REQ, 1, b"").unwrap();
    assert_eq!(open(p.sess, &req, 64).0, HC_E_PARSE);
    hc_free(p.sess);
}

#[cfg(feature = "kat")]
#[test]
fn seeded_start_is_the_production_path() {
    let seed: Vec<u8> = (0..96u8).collect();
    let mut hs = 0u64;
    let mut ch = vec![0u8; CH_LEN];
    let rc = unsafe {
        hc_client_start_seeded(
            PSK.as_ptr(),
            32,
            0,
            seed.as_ptr(),
            96,
            &mut hs,
            ch.as_mut_ptr(),
        )
    };
    assert_eq!(rc, HC_OK);
    let secret = ClientSecret::from_slice(Mode::Paired, &PSK).unwrap();
    let (_, want) = ClientHs::start(
        &secret,
        &ClientRand::from_seed(seed.as_slice().try_into().unwrap()),
    );
    assert_eq!(ch, want);
    hc_free(hs);

    let rc = unsafe {
        hc_client_start_seeded(
            PSK.as_ptr(),
            32,
            0,
            seed.as_ptr(),
            95,
            &mut hs,
            ch.as_mut_ptr(),
        )
    };
    assert_eq!(rc, HC_E_ARG);
}
