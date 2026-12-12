mod app;
mod cache;
mod editor;
mod install;
mod list;
mod picker;
mod quiet;
mod rex;
mod spec;
mod theme;
mod widgets;
mod worker;

use app::{App, Start};
use ratatui::crossterm::event::{
    self, DisableMouseCapture, EnableMouseCapture, Event, KeyEventKind, KeyboardEnhancementFlags,
    PopKeyboardEnhancementFlags, PushKeyboardEnhancementFlags,
};
use ratatui::crossterm::execute;
use std::io::stdout;
use std::time::Duration;

const USAGE: &str = "usage: rex-workspaces [COMMAND]

  (none)        open the workspaces window
  edit NAME     open the window on a workspace's form
  new [DIR]     open the window on a new workspace for DIR
  capture [SESSION]
                open the window on a new workspace saved from SESSION's tabs and
                panes (default: the session this runs in)
  install       link this folder next to Rex's init.lua, add the require line,
                create workspaces.json from the example, and reload Rex
  uninstall     remove the require line and the link; keeps workspaces.json
  path          print the folder that holds the Lua module";

fn start_from_args(args: &[String]) -> Start {
    match args.first().map(String::as_str) {
        Some("edit") if args.len() > 1 => Start::Edit(args[1].clone()),
        Some("new") => {
            let dir = args.get(1).cloned().or_else(|| {
                std::env::current_dir()
                    .ok()
                    .map(|d| spec::normalize(&d.to_string_lossy()))
            });
            Start::New(dir.unwrap_or_default())
        }
        Some("capture") => Start::Capture(
            args.get(1)
                .cloned()
                .or_else(|| std::env::var("REX_SESSION").ok())
                .unwrap_or_default(),
        ),
        _ => Start::List,
    }
}

fn exit_code(result: Result<(), String>) -> i32 {
    match result {
        Ok(()) => 0,
        Err(e) => {
            eprintln!("rex-workspaces: {e}");
            1
        }
    }
}

fn command(args: &[String]) -> Option<i32> {
    match args.first().map(String::as_str) {
        Some("install") => Some(exit_code(install::run())),
        Some("uninstall") => Some(exit_code(install::uninstall())),
        Some("path") => Some(match install::module_dir() {
            Some(dir) => {
                println!("{}", dir.display());
                0
            }
            None => 1,
        }),
        Some("-h" | "--help" | "help") => {
            println!("{USAGE}");
            Some(0)
        }
        Some("-V" | "--version") => {
            println!("rex-workspaces {}", env!("CARGO_PKG_VERSION"));
            Some(0)
        }
        Some("edit" | "new" | "capture") | None => None,
        Some(other) => {
            eprintln!("rex-workspaces: unknown command: {other}\n\n{USAGE}");
            Some(2)
        }
    }
}

fn take_flags(args: &mut Vec<String>) {
    loop {
        let var = match args.first().map(String::as_str) {
            Some("--client") if args.len() > 1 => "REX_CLIENT",
            Some("--session") if args.len() > 1 => "REX_SESSION",
            _ => break,
        };
        let id = args.remove(1);
        args.remove(0);
        std::env::set_var(var, id);
    }
}

fn main() -> std::io::Result<()> {
    let mut args: Vec<String> = std::env::args().skip(1).collect();
    take_flags(&mut args);
    if let Some(code) = command(&args) {
        std::process::exit(code);
    }
    let start = start_from_args(&args);
    let refresh_theme = theme::init();
    let mut terminal = ratatui::init();
    let _restore = Restore;
    let flags = PushKeyboardEnhancementFlags(KeyboardEnhancementFlags::DISAMBIGUATE_ESCAPE_CODES);
    execute!(stdout(), EnableMouseCapture)?;
    let _ = execute!(stdout(), flags);
    let mut app = App::new(start);
    while !app.quit {
        app.tick();
        terminal.draw(|f| app.render(f))?;
        if event::poll(Duration::from_millis(150))? {
            match event::read()? {
                Event::Key(k) if k.kind == KeyEventKind::Press => app.key(k),
                Event::Mouse(m) => app.mouse(m),
                _ => {}
            }
        }
    }
    if refresh_theme {
        theme::refresh();
    }
    Ok(())
}

struct Restore;

impl Drop for Restore {
    fn drop(&mut self) {
        let _ = execute!(stdout(), PopKeyboardEnhancementFlags, DisableMouseCapture);
        ratatui::restore();
    }
}
