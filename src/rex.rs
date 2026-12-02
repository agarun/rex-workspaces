use serde_json::{json, Value};
use std::collections::HashSet;
use std::io::Write;
use std::process::{Command, Stdio};

fn run(host: Option<&str>, args: &[&str], input: Option<&str>) -> Result<String, String> {
    let mut cmd = Command::new("rex");
    if let Some(h) = host {
        cmd.args(["-S", h]);
    }
    let mut child = cmd
        .args(args)
        .stdin(if input.is_some() {
            Stdio::piped()
        } else {
            Stdio::null()
        })
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("cannot run rex: {e}"))?;
    if let (Some(text), Some(mut stdin)) = (input, child.stdin.take()) {
        stdin
            .write_all(text.as_bytes())
            .map_err(|e| e.to_string())?;
    }
    let out = child.wait_with_output().map_err(|e| e.to_string())?;
    if out.status.success() {
        return Ok(String::from_utf8_lossy(&out.stdout).into_owned());
    }
    let err = String::from_utf8_lossy(&out.stderr);
    let err = err.trim().trim_start_matches("Error: ").replace('\n', " ");
    Err(if err.is_empty() {
        "rex failed".into()
    } else {
        err
    })
}

fn action(host: Option<&str>, name: &str, args: Value) -> Result<Value, String> {
    action_with_timeout(host, None, name, args)
}

fn action_with_timeout(
    host: Option<&str>,
    timeout: Option<&str>,
    name: &str,
    args: Value,
) -> Result<Value, String> {
    let text = match timeout {
        Some(t) => run(
            host,
            &["--timeout", t, "do", name, "--args", "-", "--json"],
            Some(&args.to_string()),
        )?,
        None => run(
            host,
            &["do", name, "--args", "-", "--json"],
            Some(&args.to_string()),
        )?,
    };
    if text.trim().is_empty() {
        return Ok(Value::Null);
    }
    serde_json::from_str(&text).map_err(|e| e.to_string())
}

pub fn list(host: Option<&str>) -> Result<Value, String> {
    let timeout = host.map(|_| "5s");
    action_with_timeout(host, timeout, "workspace_list", json!({}))
}

pub fn host_candidates() -> Vec<String> {
    run(None, &["--timeout", "3s", "hosts", "--json"], None)
        .ok()
        .and_then(|text| serde_json::from_str(&text).ok())
        .map(|v| host_labels(&v))
        .unwrap_or_default()
}

pub fn probe_host(host: &str) -> Option<Value> {
    action_with_timeout(Some(host), Some("3s"), "workspace_list", json!({})).ok()
}

fn host_labels(v: &Value) -> Vec<String> {
    let home = &v["home"];
    let local_home = home["this_machine"] == true;
    let local_label = local_home
        .then(|| home["label"].as_str())
        .flatten()
        .filter(|l| !l.is_empty());
    let mut seen: HashSet<&str> = HashSet::new();
    if local_home {
        if let Some(ep) = home["endpoint"].as_str().filter(|e| !e.is_empty()) {
            seen.insert(ep);
        }
    }
    let mut labels = Vec::new();
    for h in v["hosts"].as_array().into_iter().flatten() {
        let h = &h["host"];
        let Some(label) = h["label"].as_str().filter(|l| !l.is_empty()) else {
            continue;
        };
        if local_label == Some(label) {
            continue;
        }
        let endpoints: Vec<&str> = h["endpoints"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(Value::as_str)
            .collect();
        if endpoints.iter().any(|e| seen.contains(e)) {
            continue;
        }
        seen.extend(endpoints);
        labels.push(label.to_string());
    }
    labels
}

pub fn verb(host: Option<&str>, verb: &str, name: &str, check: bool) -> Result<Value, String> {
    let mut args = json!({ "name": name });
    if verb != "open" {
        args["select"] = json!(false);
    }
    if check {
        args["check"] = json!(true);
    }
    action(host, &format!("workspace_{verb}"), args)
}

pub fn save(
    host: Option<&str>,
    name: &str,
    spec: &Value,
    previous: Option<&str>,
) -> Result<Value, String> {
    let mut args = json!({ "name": name, "spec": spec });
    if let Some(p) = previous {
        args["previous"] = json!(p);
    }
    action(host, "workspace_save", args)
}

pub fn remove(host: Option<&str>, name: &str) -> Result<Value, String> {
    action(host, "workspace_remove", json!({ "name": name }))
}

pub fn detect(host: Option<&str>, root: &str, name: &str) -> Result<Value, String> {
    action(
        host,
        "workspace_detect",
        json!({ "root": root, "name": name }),
    )
}

pub fn capture(host: Option<&str>, session: &str) -> Result<Value, String> {
    let mut args = json!({ "save": false });
    if !session.is_empty() {
        args["session"] = json!(session);
    }
    action(host, "workspace_capture", args)
}

pub fn resize(screen: &str) -> Result<Value, String> {
    action(None, "workspace_ui_resize", json!({ "screen": screen }))
}

pub fn reload(host: Option<&str>) -> Result<(), String> {
    run(host, &["config", "reload"], None).map(|_| ())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hosts_collapse_by_endpoint_and_skip_local_home() {
        let v = json!({
            "home": { "label": "this-box", "endpoint": "http://self:7297", "this_machine": true },
            "hosts": [
                { "host": { "label": "this-box", "endpoints": ["http://other:7297"] } },
                { "host": { "label": "self-alias", "endpoints": ["http://self:7297"] } },
                { "host": { "label": "desktop", "endpoints": ["http://d:7297"] } },
                { "host": { "label": "Desktop PC", "endpoints": ["http://d:7297"] } },
                { "host": { "label": "studio", "endpoints": ["http://s:7297"] } },
                { "host": { "label": "", "endpoints": ["http://x:7297"] } },
            ]
        });
        assert_eq!(host_labels(&v), ["desktop", "studio"]);
    }
}
