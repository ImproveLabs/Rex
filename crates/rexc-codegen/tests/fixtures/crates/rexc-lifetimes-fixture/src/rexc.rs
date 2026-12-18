use std::sync::Arc;

/// The active download.
pub struct Download;

#[rexc::object]
impl Download {
    /// Bytes received so far.
    #[rexc(get)]
    pub fn received(&self) -> u64 {
        0
    }

    pub fn cancel(&self) {}

    pub async fn finished(&self) -> u64 {
        0
    }
}

#[rexc::listener]
pub trait Progress: Send + Sync {
    /// The latest byte count.
    fn changed(&self, bytes: u64);
}

#[rexc::listener]
pub trait Lifecycle: Send + Sync {
    fn started(&self);
    fn stopped(&self);
}

#[derive(rexc::Record)]
pub struct DownloadGroup {
    pub items: Vec<Arc<Download>>,
}

#[derive(rexc::Union)]
pub enum DownloadState {
    Idle,
    Running { handle: Arc<Download> },
}

pub struct Downloads;

#[rexc::module]
impl Downloads {
    pub fn start(url: &str, listener: Box<dyn Progress>) -> Download {
        let _ = (url, listener);
        Download
    }

    pub fn observe(listener: Arc<dyn Lifecycle>) {
        let _ = listener;
    }

    pub async fn size(url: &str) -> Option<u64> {
        let _ = url;
        None
    }

    pub fn group(items: Vec<Arc<Download>>) -> DownloadGroup {
        DownloadGroup { items }
    }

    pub fn active(item: Option<Arc<Download>>) -> DownloadState {
        match item {
            None => DownloadState::Idle,
            Some(handle) => DownloadState::Running { handle },
        }
    }

    pub fn cancel(item: &Download) {
        item.cancel();
    }
}
