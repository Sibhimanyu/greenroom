//! Running system commands (`launchctl`, `ditto`) for install and uninstall. Plans are built as `Command`s first
//! so `--dry-run` can print them and tests can check them; only `SystemRunner` runs anything, and only `grlab
//! install` / `uninstall` build it.

use std::io::{Read, Write};
use std::process::{Command as Process, Stdio};

use anyhow::{anyhow, Result};

/// One command to run.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Command {
    pub program: String,
    pub args: Vec<String>,
    /// A failure of this step does not stop the plan (stopping a job that is not running).
    pub ignore_failure: bool,
    /// Written to the program's standard input, for what must not show in the process list.
    pub input: Option<String>,
    /// The most bytes of output accepted; a program that says more is stopped and the run fails. Only standard
    /// output is kept then.
    pub max_output: Option<usize>,
}

impl Command {
    pub fn new(program: &str, args: &[&str]) -> Command {
        Command { program: program.into(), args: args.iter().map(|s| s.to_string()).collect(), ignore_failure: false, input: None, max_output: None }
    }
    pub fn tolerant(mut self) -> Command {
        self.ignore_failure = true;
        self
    }
    pub fn display(&self) -> String {
        format!("{} {}", self.program, self.args.join(" ")).trim_end().to_string()
    }
}

#[derive(Debug, Default, Clone)]
pub struct CommandOutput {
    pub success: bool,
    pub output: String,
}

pub trait CommandRunner: Send {
    fn run(&mut self, cmd: &Command) -> Result<CommandOutput>;
}

/// Remembers what it was asked to run and runs nothing. For tests.
#[derive(Default)]
pub struct RecordingRunner {
    pub log: std::sync::Arc<std::sync::Mutex<Vec<Command>>>,
}

impl CommandRunner for RecordingRunner {
    fn run(&mut self, cmd: &Command) -> Result<CommandOutput> {
        self.log.lock().unwrap().push(cmd.clone());
        Ok(CommandOutput { success: true, output: String::new() })
    }
}

/// Runs the commands for real.
pub struct SystemRunner;

impl CommandRunner for SystemRunner {
    fn run(&mut self, cmd: &Command) -> Result<CommandOutput> {
        if cmd.input.is_some() || cmd.max_output.is_some() {
            return fed(cmd);
        }
        let out = Process::new(&cmd.program).args(&cmd.args).stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::piped()).output()?;
        let text = format!("{}{}", String::from_utf8_lossy(&out.stdout), String::from_utf8_lossy(&out.stderr));
        if !out.status.success() && !cmd.ignore_failure {
            let _ = std::io::stderr().flush();
            return Err(anyhow!("{} failed: {}", cmd.program, text.trim()));
        }
        Ok(CommandOutput { success: out.status.success(), output: text })
    }
}

/// A run with something on standard input and a limit on what comes back.
fn fed(cmd: &Command) -> Result<CommandOutput> {
    let mut child = Process::new(&cmd.program).args(&cmd.args).stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::null()).spawn()?;
    let written = child.stdin.take().expect("piped").write_all(cmd.input.as_deref().unwrap_or("").as_bytes());
    let max = cmd.max_output.unwrap_or(usize::MAX - 1);
    let mut out = Vec::new();
    let read = child.stdout.take().expect("piped").take(max as u64 + 1).read_to_end(&mut out);
    if out.len() > max || read.is_err() || written.is_err() {
        let _ = child.kill();
        let _ = child.wait();
        return Err(anyhow!("{} said too much or could not be talked to", cmd.program));
    }
    let status = child.wait()?;
    if !status.success() && !cmd.ignore_failure {
        return Err(anyhow!("{} failed: {status}", cmd.program));
    }
    Ok(CommandOutput { success: status.success(), output: String::from_utf8_lossy(&out).into_owned() })
}
