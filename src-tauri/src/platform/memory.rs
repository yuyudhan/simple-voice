// FilePath: src-tauri/src/platform/memory.rs
//! Installed memory, which some recommendations ask for. Read once and kept on the device.

use tokio::sync::OnceCell;

/// `None` when the system does not say.
pub(crate) async fn installed_bytes() -> Option<u64> {
    static INSTALLED: OnceCell<Option<u64>> = OnceCell::const_new();
    *INSTALLED.get_or_init(read).await
}

#[cfg(target_os = "macos")]
async fn read() -> Option<u64> {
    let output = tokio::process::Command::new("/usr/sbin/sysctl")
        .args(["-n", "hw.memsize"])
        .output()
        .await
        .ok()?;
    String::from_utf8(output.stdout).ok()?.trim().parse().ok()
}

#[cfg(not(target_os = "macos"))]
async fn read() -> Option<u64> {
    let info = tokio::fs::read_to_string("/proc/meminfo").await.ok()?;
    let line = info
        .lines()
        .find_map(|line| line.strip_prefix("MemTotal:"))?;
    let kilobytes: u64 = line.split_whitespace().next()?.parse().ok()?;
    Some(kilobytes * 1024)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn this_computer_reports_its_memory() {
        let bytes = installed_bytes().await.unwrap();
        assert!(bytes > 1 << 30, "{bytes} bytes");
    }
}
