/// Options for a queued job.
#[derive(rex::Record)]
pub struct Options {
    /// The label shown in the queue.
    pub display_name: String,
    pub timeout_ms: Option<u32>,
}

/// How a job entered the queue.
#[derive(rex::Enum)]
pub enum Priority {
    Background,
    Foreground,
}

/// Progress attached to a running job.
#[derive(rex::Record)]
pub struct Progress {
    /// Bytes processed so far.
    pub bytes: u64,
    pub total: Option<u64>,
}

/// The current state of a job.
#[derive(rex::Union)]
#[rex(tag = "state")]
pub enum Status {
    Pending,
    Running(Progress),
    Finished { output: Vec<u8> },
}

#[derive(rex::ErrorCodes)]
pub enum JobError {
    /// The job has not been queued.
    #[rex(code = "ERR_UNKNOWN_JOB")]
    Unknown { job_id: u64 },
    #[rex(code = "ERR_QUEUE_BUSY", message = "The queue is busy.")]
    Busy { retry_after_ms: u32 },
}

pub struct Jobs;

/// Jobs that JavaScript can inspect or queue.
#[rex::module(name = "JobQueue")]
impl Jobs {
    /// Checks the state of one job.
    pub fn status(job_id: u64) -> Result<Status, JobError> {
        Err(JobError::Unknown { job_id })
    }

    /// Queues one job.
    pub fn enqueue(options: &Options, priority: Option<Priority>) -> i64 {
        let _ = (options, priority);
        0
    }

    /// Echoes tagged states, including nested optionals.
    pub fn echo_states(states: &[Option<Status>]) -> Vec<Option<Status>> {
        let _ = states;
        Vec::new()
    }
}

/// Implemented by the platform, in the same crate as the Rust exports.
#[rex::module(kotlin = "example.DeviceModule")]
pub trait Device {
    fn available(&self) -> bool;
}
