//! Kernel mount notifications, scoped to the exported tree. No periodic scan.
use crate::{os, Result};
use std::{
    ffi::CString,
    fs,
    io::{Read, Seek, SeekFrom},
    os::{
        fd::{AsRawFd, OwnedFd},
        unix::fs::MetadataExt,
    },
    path::Path,
};

pub struct Events {
    pub mounts: fs::File,
    pub directory: OwnedFd,
    path: String,
    mount_text: String,
}
fn unescape(s: &str) -> String {
    let b = s.as_bytes();
    let mut out = Vec::new();
    let mut i = 0;
    while i < b.len() {
        if b[i] == b'\\'
            && i + 3 < b.len()
            && b[i + 1..i + 4].iter().all(|c| (b'0'..=b'7').contains(c))
        {
            out.push((b[i + 1] - b'0') * 64 + (b[i + 2] - b'0') * 8 + b[i + 3] - b'0');
            i += 4;
        } else {
            out.push(b[i]);
            i += 1;
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}
fn relevant(text: &str, path: &Path) -> String {
    let mut rows = Vec::new();
    for line in text.lines() {
        let fields: Vec<_> = line.split_whitespace().collect();
        if fields.len() < 6 {
            continue;
        }
        let mount = unescape(fields[4]);
        let mount = Path::new(&mount);
        if path.starts_with(mount) || mount.starts_with(path) {
            rows.push(line);
        }
    }
    rows.sort_unstable();
    rows.join("\n")
}
impl Events {
    pub fn new() -> Result<Self> {
        Ok(Self {
            mounts: fs::File::open("/proc/self/mountinfo")?,
            directory: os::fd(unsafe {
                libc::inotify_init1(libc::IN_CLOEXEC | libc::IN_NONBLOCK)
            })?,
            path: String::new(),
            mount_text: String::new(),
        })
    }
    pub fn acknowledge(&mut self) -> Result<()> {
        // Always consume readiness, even when config parsing/arming later fails.
        // mountinfo POLLERR is a mount-change indication, not a broken descriptor.
        os::drain(&self.directory);
        self.mounts.seek(SeekFrom::Start(0))?;
        self.mount_text.clear();
        self.mounts.read_to_string(&mut self.mount_text)?;
        Ok(())
    }
    pub fn snapshot(&mut self, path: &str) -> Result<String> {
        let canonical = fs::canonicalize(path).unwrap_or_else(|_| Path::new(path).to_path_buf());
        let selected = canonical.to_string_lossy().into_owned();
        // Re-arm after every wake before sampling identity, closing replacement races.
        let directory =
            os::fd(unsafe { libc::inotify_init1(libc::IN_CLOEXEC | libc::IN_NONBLOCK) })?;
        let nearest_parent = |p: &Path| {
            p.ancestors()
                .skip(1)
                .find(|p| p.is_dir())
                .map(Path::to_path_buf)
        };
        let parent = nearest_parent(&canonical);
        let lexical_parent = nearest_parent(Path::new(path));
        let parent_mask = libc::IN_CREATE
            | libc::IN_MOVED_TO
            | libc::IN_DELETE
            | libc::IN_MOVED_FROM
            | libc::IN_DELETE_SELF
            | libc::IN_MOVE_SELF;
        for (p, mask) in [
            (
                Some(canonical.as_path()),
                libc::IN_DELETE_SELF | libc::IN_MOVE_SELF,
            ),
            (parent.as_deref(), parent_mask),
            (lexical_parent.as_deref(), parent_mask),
        ] {
            if let Some(p) = p {
                let c = CString::new(p.as_os_str().as_encoded_bytes())?;
                if unsafe { libc::inotify_add_watch(directory.as_raw_fd(), c.as_ptr(), mask) } < 0 {
                    let e = std::io::Error::last_os_error();
                    if e.kind() != std::io::ErrorKind::NotFound {
                        return Err(e.into());
                    }
                }
            }
        }
        self.directory = directory;
        self.path = selected;
        let identity = fs::metadata(&canonical)
            .map(|m| format!("{}:{}", m.dev(), m.ino()))
            .unwrap_or_else(|_| "missing".into());
        Ok(format!(
            "{}\n{}\n{}",
            self.path,
            identity,
            relevant(&self.mount_text, &canonical)
        ))
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn scope_and_escaped_paths() {
        let input="1 0 0:1 / / rw - rootfs rootfs rw\n2 1 0:2 / /share/sub\\040dir rw - tmpfs tmpfs rw\n3 1 0:3 / /share-other rw - tmpfs tmpfs rw";
        let result = relevant(input, Path::new("/share"));
        assert!(result.contains("2 1"));
        assert!(!result.contains("3 1"));
        assert_eq!(unescape("/share/sub\\040dir"), "/share/sub dir");
    }
}
