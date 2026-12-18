use std::{
    fs,
    os::{
        fd::AsRawFd,
        unix::fs::{DirBuilderExt, MetadataExt, OpenOptionsExt},
    },
    path::Path,
};

pub fn prepare(path: &Path) -> super::Result<()> {
    // The parent is root-controlled /dev. Never open up the private TMPDIR.
    match fs::DirBuilder::new().mode(0o700).create(path) {
        Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => (),
        other => other?,
    }
    let dir = fs::OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_DIRECTORY | libc::O_NOFOLLOW | libc::O_CLOEXEC)
        .open(path)?;
    let m = dir.metadata()?;
    if m.uid() != 0
        || !matches!(
            (m.mode() & 0o7777, m.gid()),
            (0o700, 0 | 9999) | (0o710, 9999)
        )
        || fs::read_dir(path)?.next().is_some()
    {
        return Err("unsafe IPC$ directory".into());
    }
    if m.gid() != 9999 && unsafe { libc::fchown(dir.as_raw_fd(), 0, 9999) } != 0 {
        return Err(std::io::Error::last_os_error().into());
    }
    use std::os::unix::fs::PermissionsExt;
    dir.set_permissions(fs::Permissions::from_mode(0o710))?;
    Ok(())
}

// Collapse only complete, consecutive Samba IPC$ teardown chains in the viewer.
fn chain(lines: &[&str]) -> Option<u32> {
    if lines.len() < 14 {
        return None;
    }
    for p in lines[..14].chunks_exact(2) {
        let func = p[1].trim_start().split_once(':')?.0;
        if !p[0].starts_with('[')
            || !p[0].contains("] ../../source3/smbd/")
            || !p[0].ends_with(&format!("({func})"))
        {
            return None;
        }
    }
    let msg = lines[1];
    if !["/data/adb/smbdwebui/runtime/tmp","/dev/smbdwebui-ipc"].iter().any(|path|
        msg==format!("  chdir_current_service: vfs_ChDir_shareroot({path}) failed: Permission denied. Current token: uid=9999, gid=9999, 1 groups: 9999")) ||
        lines[3]!=msg||lines[5]!=msg||
        lines[9]!="  smbXsrv_tcon_disconnect_all: count[1] errors[1] first[NT_STATUS_INTERNAL_ERROR]" {return None;}
    u32::from_str_radix(
        lines[7]
            .strip_prefix("  smbXsrv_tcon_disconnect: disconnect(0x")?
            .strip_suffix(", 'IPC$'): chdir_current_service() failed: NT_STATUS_INTERNAL_ERROR")?,
        16,
    )
    .ok()?;
    let id = u32::from_str_radix(
        lines[11]
            .strip_prefix("  smbXsrv_session_logoff: smbXsrv_session_logoff(0x")?
            .strip_suffix("): smb2srv_tcon_disconnect_all() failed: NT_STATUS_INTERNAL_ERROR")?,
        16,
    )
    .ok()?;
    (lines[13]==format!("  smbXsrv_session_remove_channel_done: smbXsrv_session_logoff({id}) failed: NT_STATUS_INTERNAL_ERROR")).then_some(id)
}
pub fn display(mut lines: &[&str]) -> Vec<String> {
    let mut out = Vec::new();
    while !lines.is_empty() {
        if let Some(id) = chain(lines) {
            let first = lines;
            let mut count = 1;
            lines = &lines[14..];
            while lines.get(1) == Some(&first[1]) && chain(lines).is_some() {
                count += 1;
                lines = &lines[14..];
            }
            out.push(first[0].to_owned());
            out.push(first[1].to_owned());
            out.push(format!("  IPC$ ×{count} ({} denied) NT_STATUS_INTERNAL_ERROR, first session={id}, last {}]",count*3,first[count*14-2].split(']').next().unwrap_or_default()));
        } else {
            out.push(lines[0].to_owned());
            lines = &lines[1..];
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn safe_dir() {
        if unsafe { libc::geteuid() } != 0 {
            return;
        }
        let base = std::env::temp_dir().join(format!("check-ipc-{}", std::process::id()));
        fs::create_dir(&base).unwrap();
        let p = base.join("ipc");
        prepare(&p).unwrap();
        prepare(&p).unwrap();
        let m = fs::metadata(&p).unwrap();
        assert_eq!((m.mode() & 0o777, m.gid()), (0o710, 9999));
        let l = base.join("link");
        std::os::unix::fs::symlink(&p, &l).unwrap();
        assert!(prepare(&l).is_err());
        fs::write(p.join("test"), "x").unwrap();
        assert!(prepare(&p).is_err());
        fs::remove_file(p.join("test")).unwrap();
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(&p, fs::Permissions::from_mode(0o777)).unwrap();
        assert!(prepare(&p).is_err());
        fs::remove_dir_all(base).unwrap();
    }
    #[test]
    fn exact_chains_only() {
        let d="chdir_current_service: vfs_ChDir_shareroot(/data/adb/smbdwebui/runtime/tmp) failed: Permission denied. Current token: uid=9999, gid=9999, 1 groups: 9999";
        let sample=[d,d,d,"smbXsrv_tcon_disconnect: disconnect(0x1, 'IPC$'): chdir_current_service() failed: NT_STATUS_INTERNAL_ERROR","smbXsrv_tcon_disconnect_all: count[1] errors[1] first[NT_STATUS_INTERNAL_ERROR]","smbXsrv_session_logoff: smbXsrv_session_logoff(0xa): smb2srv_tcon_disconnect_all() failed: NT_STATUS_INTERNAL_ERROR","smbXsrv_session_remove_channel_done: smbXsrv_session_logoff(10) failed: NT_STATUS_INTERNAL_ERROR"].map(|s|format!("[t] ../../source3/smbd/f:1({})\n  {s}\n",s.split(':').next().unwrap())).concat();
        let render = |s: &str| display(&s.lines().collect::<Vec<_>>()).join("\n");
        assert!(render(&sample.repeat(2)).contains("IPC$ ×2"));
        for s in [
            sample.replace("IPC$", "Files"),
            sample.replace("(10)", "(11)"),
            sample.replace("INTERNAL_ERROR", "ACCESS_DENIED"),
            sample.lines().take(12).collect::<Vec<_>>().join("\n"),
        ] {
            assert_eq!(render(&s), s.trim_end());
        }
    }
}
