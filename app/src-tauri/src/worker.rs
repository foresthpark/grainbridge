//! Client for the Python worker (protocol in protocol/PROTOCOL.md). Starts it on first use.

use serde_json::{json, Map, Value};
use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::Mutex;
use std::time::{Duration, Instant};

const PROTOCOL_VERSION: u64 = 1;
const STARTUP_TIMEOUT: Duration = Duration::from_secs(90);
// Development only: the worker runs from the repo through uv. Packaging (Step 16) bundles Python instead.
const WORKER_PROJECT_DIR: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../worker");

struct Connection {
    child: Child,
    reader: BufReader<UnixStream>,
    next_id: u64,
}

pub struct Worker {
    connection: Mutex<Option<Connection>>,
    run_dir: PathBuf,
    log_path: PathBuf,
}

impl Worker {
    pub fn new(run_dir: PathBuf, log_path: PathBuf) -> Self {
        Worker { connection: Mutex::new(None), run_dir, log_path }
    }

    /// Send one request and wait for its reply. If the worker has exited (idle timeout or crash),
    /// start a new one and retry once.
    pub fn call(&self, op: &str, fields: Value) -> Result<Value, String> {
        let mut guard = self.connection.lock().map_err(|_| "worker lock poisoned".to_string())?;
        for attempt in 0..2 {
            if guard.is_none() {
                *guard = Some(self.start()?);
            }
            match send(guard.as_mut().unwrap(), op, &fields) {
                Ok(reply) => return Ok(reply),
                Err(CallError::Worker(message)) => return Err(message),
                Err(CallError::Connection(message)) => {
                    *guard = None;
                    if attempt == 1 {
                        return Err(format!("Lost the film engine: {message}. Log: {}", self.log_path.display()));
                    }
                }
            }
        }
        unreachable!()
    }

    fn start(&self) -> Result<Connection, String> {
        std::fs::create_dir_all(&self.run_dir).map_err(|e| e.to_string())?;
        if let Some(logs) = self.log_path.parent() {
            std::fs::create_dir_all(logs).map_err(|e| e.to_string())?;
        }
        let socket_path = self.run_dir.join("w.sock");
        let child = Command::new("uv")
            .args(["run", "--project", WORKER_PROJECT_DIR, "python", "-m", "sfworker", "--socket"])
            .arg(&socket_path)
            .arg("--log")
            .arg(&self.log_path)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|e| format!("Cannot start the film engine (is uv installed?): {e}"))?;
        let stream = connect_with_retry(&socket_path, STARTUP_TIMEOUT)
            .map_err(|e| format!("The film engine did not start: {e}. Log: {}", self.log_path.display()))?;
        let mut connection = Connection { child, reader: BufReader::new(stream), next_id: 1 };
        let hello = send(&mut connection, "hello", &json!({})).map_err(|e| e.to_string())?;
        if hello["protocol"] != PROTOCOL_VERSION {
            return Err(format!("Engine speaks protocol {}, app expects {PROTOCOL_VERSION}", hello["protocol"]));
        }
        Ok(connection)
    }
}

impl Drop for Worker {
    fn drop(&mut self) {
        if let Ok(mut guard) = self.connection.lock() {
            if let Some(mut connection) = guard.take() {
                let _ = send(&mut connection, "shutdown", &json!({}));
                let _ = connection.child.wait();
            }
        }
    }
}

enum CallError {
    Connection(String),
    Worker(String),
}

impl std::fmt::Display for CallError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            CallError::Connection(m) | CallError::Worker(m) => write!(f, "{m}"),
        }
    }
}

fn connect_with_retry(path: &Path, timeout: Duration) -> Result<UnixStream, String> {
    let deadline = Instant::now() + timeout;
    loop {
        match UnixStream::connect(path) {
            Ok(stream) => return Ok(stream),
            Err(e) if Instant::now() >= deadline => return Err(e.to_string()),
            Err(_) => std::thread::sleep(Duration::from_millis(200)),
        }
    }
}

fn send(connection: &mut Connection, op: &str, fields: &Value) -> Result<Value, CallError> {
    let id = connection.next_id.to_string();
    connection.next_id += 1;
    let mut request: Map<String, Value> = fields.as_object().cloned().unwrap_or_default();
    request.insert("v".into(), json!(PROTOCOL_VERSION));
    request.insert("id".into(), json!(id));
    request.insert("op".into(), json!(op));

    let line = format!("{}\n", Value::Object(request));
    connection.reader.get_mut().write_all(line.as_bytes()).map_err(|e| CallError::Connection(e.to_string()))?;
    let mut reply_line = String::new();
    let bytes = connection.reader.read_line(&mut reply_line).map_err(|e| CallError::Connection(e.to_string()))?;
    if bytes == 0 {
        return Err(CallError::Connection("worker closed the connection".into()));
    }
    let reply: Value = serde_json::from_str(&reply_line).map_err(|e| CallError::Connection(e.to_string()))?;
    if reply["ok"] == true {
        Ok(reply)
    } else {
        Err(CallError::Worker(reply["error"]["message"].as_str().unwrap_or("unknown engine error").to_string()))
    }
}
