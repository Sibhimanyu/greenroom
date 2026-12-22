//! Running system commands (`launchctl`, `ditto`) for install and uninstall. Plans are built as `Command`s first
//! so `--dry-run` can print them and tests can check them; only `SystemRunner` runs anything, and only `grlab
//! install` / `uninstall` build it.

use std::io::Write;
use std::process::{Command as Process, Stdio};

use anyhow::{anyhow, Result};

/// One command to run.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Command {
    pub program: String,
    pub args: Vec<String>,
    /// A failure of this step does not stop the plan (stopping a job that is not running).
    pub ignore_failure: bool,
}

impl Command {
    pub fn new(program: &str, args: &[&str]) -> Command {
        Command { program: program.into(), args: args.iter().map(|s| s.to_string()).collect(), ignore_failure: false }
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
        let out = Process::new(&cmd.program).args(&cmd.args).stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::piped()).output()?;
        let text = format!("{}{}", String::from_utf8_lossy(&out.stdout), String::from_utf8_lossy(&out.stderr));
        if !out.status.success() && !cmd.ignore_failure {
            let _ = std::io::stderr().flush();
            return Err(anyhow!("{} failed: {}", cmd.program, text.trim()));
        }
        Ok(CommandOutput { success: out.status.success(), output: text })
    }
}
