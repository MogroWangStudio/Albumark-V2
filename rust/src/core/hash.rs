//! 导入照片时用的识别码：整份文件内容的 SHA-256 取前 32 位十六进制（小写）。
//!
//! 重新链接源文件时靠它校对「选中的还是不是原来那张图」，所以必须覆盖全部
//! 字节而不能只哈希头部；文件版走流式读取，不给几十 MB 的原图整份驻留内存。

use sha2::{Digest, Sha256};
use std::fs::File;
use std::io::{self, BufReader, Read};
use std::path::Path;

/// 识别码长度（十六进制字符数）
pub const CODE_LEN: usize = 32;

const CHUNK: usize = 64 * 1024;

fn code_from_digest(digest: impl AsRef<[u8]>) -> String {
    let mut hex = hex::encode(digest);
    hex.truncate(CODE_LEN);
    hex
}

/// 完整 SHA-256（64 位十六进制）
pub fn sha256_hex(bytes: &[u8]) -> String {
    let mut hasher = Sha256::new();
    hasher.update(bytes);
    hex::encode(hasher.finalize())
}

/// 内存中字节的识别码
pub fn code_of_bytes(bytes: &[u8]) -> String {
    let mut hasher = Sha256::new();
    hasher.update(bytes);
    code_from_digest(hasher.finalize())
}

/// 文件的识别码（流式读取）
pub fn code_of_file(path: &Path) -> io::Result<String> {
    let mut reader = BufReader::new(File::open(path)?);
    let mut hasher = Sha256::new();
    let mut buf = vec![0u8; CHUNK];
    loop {
        let n = reader.read(&mut buf)?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
    }
    Ok(code_from_digest(hasher.finalize()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    fn temp_file(tag: &str, bytes: &[u8]) -> std::path::PathBuf {
        let mut path = std::env::temp_dir();
        path.push(format!(
            "albumark-hash-{tag}-{}-{:?}.bin",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .map(|d| d.as_nanos())
                .unwrap_or_default()
        ));
        fs::write(&path, bytes).unwrap();
        path
    }

    #[test]
    fn known_vectors() {
        assert_eq!(
            sha256_hex(b"abc"),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        );
        assert_eq!(code_of_bytes(b"abc"), "ba7816bf8f01cfea414140de5dae2223");
        assert_eq!(
            code_of_bytes(b""),
            "e3b0c44298fc1c149afbf4c8996fb924"
        );
        assert_eq!(code_of_bytes(b"abc").len(), CODE_LEN);
    }

    #[test]
    fn file_matches_bytes_across_chunks() {
        // 跨多个读取分块，验证流式与一次性计算一致
        let bytes: Vec<u8> = (0..CHUNK * 3 + 17).map(|i| (i % 251) as u8).collect();
        let path = temp_file("stream", &bytes);
        let from_file = code_of_file(&path).unwrap();
        assert_eq!(from_file, code_of_bytes(&bytes));
        assert_eq!(from_file, sha256_hex(&bytes)[..CODE_LEN]);
        fs::remove_file(&path).unwrap();
    }

    #[test]
    fn missing_file_is_an_error() {
        let mut path = std::env::temp_dir();
        path.push("albumark-hash-does-not-exist.bin");
        assert!(code_of_file(&path).is_err());
    }
}
