//! Finds local session logs; shared by the file-based sources.
use std::path::{Path, PathBuf};
use std::time::SystemTime;

#[derive(Debug, Clone, PartialEq)]
pub struct FileKey {
    pub mtime: SystemTime,
    pub size: u64,
}

pub fn key_of(path: &Path) -> Option<FileKey> {
    let meta = std::fs::metadata(path).ok()?;
    Some(FileKey { mtime: meta.modified().ok()?, size: meta.len() })
}

/// Regular files under `root` with one of `extensions`, modified at or after `since`.
pub fn files(root: &Path, extensions: &[&str], since: SystemTime) -> Vec<(PathBuf, FileKey)> {
    walkdir::WalkDir::new(root)
        .into_iter()
        .filter_map(Result::ok)
        .filter(|e| e.file_type().is_file() && e.path().extension().and_then(|x| x.to_str()).is_some_and(|x| extensions.contains(&x)))
        .filter_map(|e| {
            let meta = e.metadata().ok()?;
            let mtime = meta.modified().ok()?;
            (mtime >= since).then(|| (e.into_path(), FileKey { mtime, size: meta.len() }))
        })
        .collect()
}
