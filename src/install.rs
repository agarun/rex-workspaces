use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::Command;

const NAME: &str = "rex-workspaces";
const REQUIRE: &str = "require(\"rex-workspaces\").setup{}";
const REPO: &str = "agarun/rex-workspaces";
fn in_wsl() -> bool {
    std::env::var_os("WSL_DISTRO_NAME").is_some_and(|v| !v.is_empty())
}

fn open_key() -> &'static str {
    if cfg!(windows) || in_wsl() {
        "Ctrl+O"
    } else {
        "Cmd+O"
    }
}

fn plain(p: PathBuf) -> PathBuf {
    let text = p.to_string_lossy();
    match text.strip_prefix(r"\\?\") {
        Some(rest) if !rest.starts_with("UNC\\") => PathBuf::from(rest),
        _ => p,
    }
}
pub fn module_dir() -> Option<PathBuf> {
    if let Some(dir) = std::env::var_os("REX_WORKSPACES_DIR") {
        return Some(dir.into());
    }
    let exe = plain(std::env::current_exe().ok()?.canonicalize().ok()?);
    let dir = exe
        .ancestors()
        .skip(1)
        .find(|d| d.join("init.lua").is_file() && d.join("lib/lifecycle.lua").is_file())?;
    Some(stable(dir))
}
fn stable(dir: &Path) -> PathBuf {
    let text = dir.to_string_lossy();
    let marker = format!("/Cellar/{NAME}/");
    if let Some(i) = text.find(&marker) {
        let rest = &text[i + marker.len()..];
        if let Some(j) = rest.find('/') {
            let opt = PathBuf::from(format!("{}/opt/{NAME}{}", &text[..i], &rest[j..]));
            if opt.exists() {
                return opt;
            }
        }
    }
    dir.to_path_buf()
}

fn config_dir() -> PathBuf {
    let windows = cfg!(windows)
        .then(|| std::env::var_os("APPDATA").map(PathBuf::from))
        .flatten();
    let base = windows
        .or_else(|| std::env::var_os("XDG_CONFIG_HOME").map(PathBuf::from))
        .unwrap_or_else(|| {
            PathBuf::from(std::env::var_os("HOME").unwrap_or_default()).join(".config")
        });
    base.join("rex")
}

#[cfg(unix)]
fn make_link(module: &Path, at: &Path) -> std::io::Result<()> {
    std::os::unix::fs::symlink(module, at)
}

#[cfg(windows)]
fn make_link(module: &Path, at: &Path) -> std::io::Result<()> {
    if std::os::windows::fs::symlink_dir(module, at).is_ok() {
        return Ok(());
    }
    let quote = |p: &Path| format!("'{}'", p.display().to_string().replace('\'', "''"));
    let script = format!(
        "New-Item -ItemType Junction -Path {} -Target {} | Out-Null",
        quote(at),
        quote(module)
    );
    let mut cmd = Command::new("powershell.exe");
    cmd.args(["-NoProfile", "-NonInteractive", "-Command", &script]);
    crate::quiet::hide(&mut cmd);
    let out = cmd.output()?;
    if out.status.success() {
        return Ok(());
    }
    Err(std::io::Error::other(
        String::from_utf8_lossy(&out.stderr).trim().to_string(),
    ))
}

fn remove_link(at: &Path) -> std::io::Result<()> {
    if cfg!(windows) {
        fs::remove_dir(at).or_else(|_| fs::remove_file(at))
    } else {
        fs::remove_file(at)
    }
}

fn same(a: &Path, b: &Path) -> bool {
    matches!((a.canonicalize(), b.canonicalize()), (Ok(x), Ok(y)) if x == y)
}

fn link(module: &Path, conf: &Path) -> Result<(), String> {
    let at = conf.join(NAME);
    if same(&at, module) {
        return Ok(());
    }
    match fs::symlink_metadata(&at) {
        Ok(m) if m.file_type().is_symlink() => remove_link(&at).map_err(|e| e.to_string())?,
        Ok(_) => {
            return Err(format!(
                "{} exists and is not a link to {}; move it away and run install again",
                at.display(),
                module.display()
            ))
        }
        Err(_) => {}
    }
    make_link(module, &at).map_err(|e| format!("cannot link {}: {e}", at.display()))?;
    println!("Linked {} -> {}", at.display(), module.display());
    Ok(())
}

fn mentions_module(text: &str) -> bool {
    text.contains("\"rex-workspaces\"") || text.contains("'rex-workspaces'")
}

fn loads_other_file(text: &str) -> bool {
    text.lines().any(|line| {
        let code = line.split("--").next().unwrap_or_default();
        code.contains("dofile") || code.contains("loadfile")
    })
}

fn add_require(conf: &Path) -> Result<(), String> {
    let init = conf.join("init.lua");
    let text = fs::read_to_string(&init).unwrap_or_default();
    if mentions_module(&text) {
        return Ok(());
    }
    if loads_other_file(&text) {
        println!(
            "{} loads another config file, so it was left alone. If that file doesn't already set up rex-workspaces, add this line to it:\n  {REQUIRE}",
            init.display()
        );
        return Ok(());
    }
    let mut file = fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(&init)
        .map_err(|e| format!("cannot open {}: {e}", init.display()))?;
    writeln!(file, "\n{REQUIRE}").map_err(|e| e.to_string())?;
    println!("Added {REQUIRE} to {}", init.display());
    Ok(())
}

fn add_example(module: &Path, conf: &Path) -> Result<(), String> {
    let file = conf.join("workspaces.json");
    if file.exists() || std::env::var_os("REX_WORKSPACES_NO_EXAMPLE").is_some() {
        return Ok(());
    }
    let mut text =
        fs::read_to_string(module.join("examples/workspaces.json")).map_err(|e| e.to_string())?;
    if cfg!(windows) {
        let here = conf.join(NAME).display().to_string().replace('\\', "/");
        text = text
            .replace("~/.config/rex/rex-workspaces", &here)
            .replace("ctrl+cmd+1", "ctrl+alt+1");
    }
    fs::write(&file, text).map_err(|e| e.to_string())?;
    println!("Created {} with a my-project demo", file.display());
    Ok(())
}

fn rex(args: &[&str]) -> Result<(), String> {
    let mut cmd = Command::new("rex");
    cmd.args(args);
    crate::quiet::hide(&mut cmd);
    let out = cmd.output().map_err(|e| format!("cannot run rex: {e}"))?;
    if out.status.success() {
        return Ok(());
    }
    Err(String::from_utf8_lossy(&out.stderr).trim().to_string())
}

pub fn run() -> Result<(), String> {
    let module =
        module_dir().ok_or("cannot find init.lua next to this binary; set REX_WORKSPACES_DIR")?;
    let conf = config_dir();
    fs::create_dir_all(&conf).map_err(|e| e.to_string())?;
    link(&module, &conf)?;
    add_require(&conf)?;
    add_example(&module, &conf)?;
    rex(&["config", "check"])?;
    rex(&["config", "reload"])?;
    windows_side(&module, true);
    println!(
        "Done. Press {} in Rex, or run: rex do workspace_list",
        open_key()
    );
    Ok(())
}

fn confirm(question: &str) -> bool {
    let Ok(mut tty) = fs::OpenOptions::new()
        .read(true)
        .write(true)
        .open("/dev/tty")
    else {
        return false;
    };
    if tty.write_all(question.as_bytes()).is_err() {
        return false;
    }
    let mut answer = String::new();
    match std::io::BufRead::read_line(&mut std::io::BufReader::new(tty), &mut answer) {
        Ok(n) if n > 0 => {}
        _ => return false,
    }
    let answer = answer.trim().to_lowercase();
    answer.is_empty() || answer == "y" || answer == "yes"
}

fn windows_side(module: &Path, install: bool) {
    if !in_wsl() || cfg!(windows) {
        return;
    }
    let version = format!("v{}", env!("CARGO_PKG_VERSION"));
    let command = format!(
        "$env:REX_WORKSPACES_VERSION = '{version}'; $env:REX_WORKSPACES_NO_EXAMPLE = '1'; irm https://raw.githubusercontent.com/{REPO}/{version}/install.ps1 | iex"
    );
    let ps = |script: &str| {
        let mut cmd = Command::new("powershell.exe");
        cmd.args(["-NoProfile", "-NonInteractive", "-Command", script])
            .stdin(std::process::Stdio::null());
        crate::quiet::hide(&mut cmd);
        cmd.status()
    };
    let has_rex =
        "if (-not (Test-Path (Join-Path $env:LOCALAPPDATA 'Superlogical\\Rex'))) { exit 1 }";
    match ps(has_rex) {
        Ok(s) if s.success() => {}
        Ok(_) => return,
        Err(_) => {
            if install {
                println!("For Ctrl+O in the Rex app on Windows, run in PowerShell:\n  {command}");
            }
            return;
        }
    }
    if !install {
        println!(
            "rex-workspaces on Windows was kept. To remove it, run in PowerShell:\n  & \"$env:APPDATA\\rex\\rex-workspaces\\bin\\rex-workspaces.exe\" uninstall"
        );
        return;
    }
    if module.join(".git").exists() {
        println!(
            "Rex on Windows needs rex-workspaces for Ctrl+O. From this checkout, run: make install-windows"
        );
        return;
    }
    let question = format!(
        "Also install rex-workspaces {version} on Windows, so Ctrl+O works in the Rex app? [Y/n] "
    );
    if !confirm(&question) {
        println!("To install it on Windows later, run in PowerShell:\n  {command}");
        return;
    }
    if !ps(&command).is_ok_and(|s| s.success()) {
        eprintln!("Could not install on Windows. In PowerShell, run:\n  {command}");
        return;
    }
    println!(
        "Ctrl+O lists your WSL workspaces in WSL sessions, and Windows ones in Windows sessions."
    );
}

fn unlink(conf: &Path) -> Result<(), String> {
    let at = conf.join(NAME);
    let Ok(meta) = fs::symlink_metadata(&at) else {
        return Ok(());
    };
    if meta.file_type().is_symlink() {
        remove_link(&at).map_err(|e| format!("cannot remove {}: {e}", at.display()))?;
    } else if module_dir().is_some_and(|m| same(&m, &at)) {
        fs::remove_dir_all(&at).map_err(|e| format!("cannot remove {}: {e}", at.display()))?;
    } else {
        return Err(format!(
            "{} is not a rex-workspaces install; remove it yourself",
            at.display()
        ));
    }
    println!("Removed {}", at.display());
    Ok(())
}

fn remove_require(conf: &Path) -> Result<(), String> {
    let init = conf.join("init.lua");
    let Ok(text) = fs::read_to_string(&init) else {
        return Ok(());
    };
    let kept: Vec<&str> = text.lines().filter(|l| l.trim() != REQUIRE).collect();
    if kept.len() == text.lines().count() {
        if mentions_module(&text) {
            eprintln!(
                "{} still requires rex-workspaces; remove that line",
                init.display()
            );
        }
        return Ok(());
    }
    let mut out = kept.join("\n").trim_end().to_string();
    out.push('\n');
    fs::write(&init, out).map_err(|e| format!("cannot write {}: {e}", init.display()))?;
    println!("Removed {REQUIRE} from {}", init.display());
    Ok(())
}

pub fn uninstall() -> Result<(), String> {
    let conf = config_dir();
    remove_require(&conf)?;
    unlink(&conf)?;
    windows_side(Path::new(""), false);
    if rex(&["config", "reload"]).is_err() {
        eprintln!("Could not reload Rex; restart it to finish");
    }
    println!("Kept {}", conf.join("workspaces.json").display());
    Ok(())
}
