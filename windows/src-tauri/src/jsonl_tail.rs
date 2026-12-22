//! Incremental reading of an append-only JSONL file: when the file only grew, reading
//! continues where it stopped, so a long session's transcript is not parsed again on every refresh.
use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::path::Path;

/// The part already read: where the complete lines ended, and the last bytes just before
/// that position. If those bytes no longer match, the file was rewritten and is read in full.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct State {
    pub offset: u64,
    pub anchor: Vec<u8>,
}

pub const ANCHOR_LENGTH: usize = 64;

pub struct Chunk {
    pub data: Vec<u8>,
    pub state: State,
    /// When false the caller must drop what it extracted from this file before.
    pub incremental: bool,
}

/// Returns only the complete lines appended since `state` while it is still valid,
/// otherwise every complete line. A half-written last line is left for the next call.
pub fn read(path: &Path, state: Option<&State>) -> Option<Chunk> {
    let mut file = File::open(path).ok()?;
    let size = file.seek(SeekFrom::End(0)).ok()?;

    let mut start = 0u64;
    if let Some(s) = state {
        let n = s.anchor.len() as u64;
        if s.offset > 0 && s.offset <= size && n > 0 && n <= s.offset {
            let mut buf = vec![0u8; s.anchor.len()];
            if file.seek(SeekFrom::Start(s.offset - n)).is_ok() && file.read_exact(&mut buf).is_ok() && buf == s.anchor {
                start = s.offset;
            }
        }
    }
    let incremental = start > 0;

    file.seek(SeekFrom::Start(start)).ok()?;
    let mut data = Vec::new();
    file.read_to_end(&mut data).ok()?;

    let Some(newline) = data.iter().rposition(|b| *b == b'\n') else {
        // No complete line: the position stays where it was.
        let state = if incremental { state.cloned().unwrap_or_default() } else { State::default() };
        return Some(Chunk { data: Vec::new(), state, incremental });
    };
    data.truncate(newline + 1);
    let mut anchor = if incremental { state.map(|s| s.anchor.clone()).unwrap_or_default() } else { Vec::new() };
    anchor.extend_from_slice(&data[data.len().saturating_sub(ANCHOR_LENGTH)..]);
    let anchor = anchor[anchor.len().saturating_sub(ANCHOR_LENGTH)..].to_vec();
    let offset = start + data.len() as u64;
    Some(Chunk { data, state: State { offset, anchor }, incremental })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    #[test]
    fn reads_only_appended_complete_lines() {
        let path = std::env::temp_dir().join(format!("aitokenbar-tail-{}.jsonl", std::process::id()));
        std::fs::write(&path, b"one\ntwo\nthr").unwrap();

        let first = read(&path, None).unwrap();
        assert_eq!(first.data, b"one\ntwo\n");
        assert!(!first.incremental);

        let mut f = std::fs::OpenOptions::new().append(true).open(&path).unwrap();
        f.write_all(b"ee\nfour\n").unwrap();
        let second = read(&path, Some(&first.state)).unwrap();
        assert_eq!(second.data, b"three\nfour\n");
        assert!(second.incremental);

        // Nothing new: an empty incremental chunk and the same position.
        let third = read(&path, Some(&second.state)).unwrap();
        assert!(third.data.is_empty() && third.incremental);
        assert_eq!(third.state, second.state);

        // Rewritten from the start: everything is read again.
        std::fs::write(&path, b"changed\nlines\nhere and more of them\n").unwrap();
        let fourth = read(&path, Some(&second.state)).unwrap();
        assert!(!fourth.incremental);
        assert_eq!(fourth.data, b"changed\nlines\nhere and more of them\n");
        std::fs::remove_file(&path).ok();
    }
}
