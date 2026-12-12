use std::process::Command;

/// Keeps Windows from opening a console window for a command this program runs.
///
/// The workspaces window is often launched by the Rex app, which has no
/// console, so every console program it starts (rex, powershell, git) would
/// get a console window of its own. With no window, their output still comes
/// back through the pipes we set.
pub fn hide(cmd: &mut Command) {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        cmd.creation_flags(CREATE_NO_WINDOW);
    }
    #[cfg(not(windows))]
    let _ = cmd;
}
