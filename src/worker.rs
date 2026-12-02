use crate::rex;
use serde_json::Value;
use std::sync::mpsc::Sender;
use std::thread;

pub enum Job {
    Hosts,
    List {
        gen: u64,
    },
    Verb {
        verb: String,
        name: String,
        check: bool,
    },
    Save {
        name: String,
        spec: Value,
        previous: Option<String>,
    },
    Remove {
        name: String,
    },
    Detect {
        root: String,
        name: String,
    },
    Capture {
        session: String,
    },
    Layout {
        session: String,
        name: String,
    },
}

pub enum Done {
    Host {
        index: usize,
        label: String,
        list: Value,
    },
    List {
        gen: u64,
        host: Option<String>,
        result: Result<Value, String>,
    },
    Verb {
        verb: String,
        name: String,
        result: Result<Value, String>,
    },
    Saved {
        name: String,
        result: Result<Option<String>, String>,
    },
    Removed {
        name: String,
        result: Result<Option<String>, String>,
    },
    Detected {
        root: String,
        result: Result<Value, String>,
    },
    Captured(Result<Value, String>),
    Layout {
        name: String,
        result: Result<Value, String>,
    },
}

fn reloaded(host: Option<&str>, result: Result<Value, String>) -> Result<Option<String>, String> {
    result?;
    Ok(rex::reload(host).err())
}

fn run(tx: &Sender<Done>, host: Option<String>, job: Job) {
    let h = host.as_deref();
    let done = match job {
        Job::Hosts => {
            for (index, label) in rex::host_candidates().into_iter().enumerate() {
                let tx = tx.clone();
                thread::spawn(move || {
                    if let Some(list) = rex::probe_host(&label) {
                        let _ = tx.send(Done::Host { index, label, list });
                    }
                });
            }
            return;
        }
        Job::List { gen } => Done::List {
            gen,
            host: host.clone(),
            result: rex::list(h),
        },
        Job::Verb { verb, name, check } => {
            let result = rex::verb(h, &verb, &name, check);
            Done::Verb { verb, name, result }
        }
        Job::Save {
            name,
            spec,
            previous,
        } => {
            let result = reloaded(h, rex::save(h, &name, &spec, previous.as_deref()));
            Done::Saved { name, result }
        }
        Job::Remove { name } => {
            let result = reloaded(h, rex::remove(h, &name));
            Done::Removed { name, result }
        }
        Job::Detect { root, name } => {
            let result = rex::detect(h, &root, &name);
            Done::Detected { root, result }
        }
        Job::Capture { session } => Done::Captured(rex::capture(h, &session)),
        Job::Layout { session, name } => Done::Layout {
            name,
            result: rex::capture(h, &session),
        },
    };
    let _ = tx.send(done);
}

pub fn spawn(tx: &Sender<Done>, host: Option<String>, job: Job) {
    let tx = tx.clone();
    thread::spawn(move || {
        run(&tx, host, job);
    });
}
