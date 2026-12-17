//! Strong random password generator using OS CSPRNG.

use rand::{Rng, rngs::OsRng};

const LOWER: &[u8] = b"abcdefghijkmnopqrstuvwxyz";
const UPPER: &[u8] = b"ABCDEFGHJKLMNPQRSTUVWXYZ";
const DIGITS: &[u8] = b"23456789";
const SYMBOLS: &[u8] = b"!@#$%^&*-_=+?";

pub fn generate(len: usize, symbols: bool) -> String {
    let len = len.clamp(8, 128);
    let mut alphabet = Vec::new();
    alphabet.extend_from_slice(LOWER);
    alphabet.extend_from_slice(UPPER);
    alphabet.extend_from_slice(DIGITS);
    if symbols {
        alphabet.extend_from_slice(SYMBOLS);
    }

    let mut rng = OsRng;
    let mut out = Vec::with_capacity(len);
    // Guarantee at least one char from each selected class.
    out.push(LOWER[rng.gen_range(0..LOWER.len())]);
    out.push(UPPER[rng.gen_range(0..UPPER.len())]);
    out.push(DIGITS[rng.gen_range(0..DIGITS.len())]);
    if symbols {
        out.push(SYMBOLS[rng.gen_range(0..SYMBOLS.len())]);
    }
    while out.len() < len {
        out.push(alphabet[rng.gen_range(0..alphabet.len())]);
    }
    // Fisher-Yates shuffle.
    for i in (1..out.len()).rev() {
        let j = rng.gen_range(0..=i);
        out.swap(i, j);
    }
    String::from_utf8(out).expect("ASCII password")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn generates_requested_length_with_all_classes() {
        let pw = generate(24, true);
        assert_eq!(pw.len(), 24);
        assert!(pw.bytes().any(|b| LOWER.contains(&b)));
        assert!(pw.bytes().any(|b| UPPER.contains(&b)));
        assert!(pw.bytes().any(|b| DIGITS.contains(&b)));
        assert!(pw.bytes().any(|b| SYMBOLS.contains(&b)));
    }
}
