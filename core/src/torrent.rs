use librqbit::{api::TorrentIdOrHash, AddTorrent, AddTorrentOptions, ManagedTorrent, Session, SessionOptions};
use std::{path::PathBuf, sync::{Arc, OnceLock}, time::Duration};
use tokio::{runtime::Runtime, sync::Mutex};

static RUNTIME: OnceLock<Runtime> = OnceLock::new();

#[derive(uniffi::Record)]
pub struct DownloadStatus {
    pub state: String,
    pub name: String,
    pub percent: f64,
    pub bytes_per_second: u64,
    pub files: Vec<String>,
    pub error: String,
}

#[derive(uniffi::Object)]
pub struct TorrentDownload {
    folder: PathBuf,
    session: Mutex<Option<(Arc<Session>, Arc<ManagedTorrent>)>>,
}

#[uniffi::export]
impl TorrentDownload {
    #[uniffi::constructor]
    pub fn new(folder: String) -> Arc<Self> {
        Arc::new(Self { folder: folder.into(), session: Mutex::new(None) })
    }

    pub async fn start(self: Arc<Self>, link: String, data: Vec<u8>) -> String {
        let runtime = RUNTIME.get_or_init(|| Runtime::new().expect("Tokio runtime"));
        runtime.spawn(async move {
            let mut active = self.session.lock().await;
            if active.is_some() { return "Already active".into(); }
            if data.len() > 8 * 1024 * 1024 || link.len() > 32768 ||
                (data.is_empty() && !["magnet:?", "https://", "http://"].iter().any(|p| link.starts_with(p))) {
                return "Invalid torrent".into();
            }
            let options = SessionOptions { disable_dht_persistence: true, ..Default::default() };
            let session = match Session::new_with_opts(self.folder.clone(), options).await {
                Ok(s) => s,
                Err(e) => return e.to_string(),
            };
            let source = if data.is_empty() { AddTorrent::from_url(link) } else { AddTorrent::from_bytes(data) };
            let opts = AddTorrentOptions {
                overwrite: true,
                output_folder: Some(self.folder.to_string_lossy().into_owned()),
                ..Default::default()
            };
            let result = tokio::time::timeout(Duration::from_secs(90), session.add_torrent(source, Some(opts))).await;
            let error = match result {
                Ok(Ok(response)) => {
                    if let Some(handle) = response.into_handle() {
                        *active = Some((session, handle));
                        return String::new();
                    }
                    "Invalid response".into()
                }
                Ok(Err(e)) => e.to_string(),
                Err(_) => "Metadata timeout".into(),
            };
            session.stop().await;
            error
        }).await.unwrap_or_else(|e| e.to_string())
    }

    pub fn status(&self) -> DownloadStatus {
        let mut result = DownloadStatus {
            state: "connecting".into(), name: String::new(), percent: 0.0,
            bytes_per_second: 0, files: vec![], error: String::new(),
        };
        if let Ok(active) = self.session.try_lock() {
            if let Some((_, handle)) = active.as_ref() {
                let stats = handle.stats();
                result.name = handle.name().unwrap_or_default();
                result.state = stats.state.to_string();
                result.error = stats.error.unwrap_or_default();
                if stats.total_bytes > 0 {
                    result.percent = (100.0 * stats.progress_bytes as f64 / stats.total_bytes as f64).min(100.0);
                }
                if stats.finished {
                    result.state = "finished".into();
                    result.percent = 100.0;
                    result.files = handle.with_metadata(|meta| {
                        meta.file_infos.iter().map(|f| f.relative_filename.to_string_lossy().into_owned()).collect()
                    }).unwrap_or_default();
                } else if let Some(live) = stats.live {
                    result.bytes_per_second = (live.download_speed.mbps * 1048576.0) as u64;
                }
            }
        }
        result
    }

    pub async fn pause(self: Arc<Self>) -> String { self.control("pause").await }
    pub async fn resume(self: Arc<Self>) -> String { self.control("resume").await }
    pub async fn remove(self: Arc<Self>) -> String { self.control("remove").await }
}

impl TorrentDownload {
    async fn control(self: Arc<Self>, action: &'static str) -> String {
        let Some(runtime) = RUNTIME.get() else { return String::new() };
        runtime.spawn(async move {
            let mut active = self.session.lock().await;
            let Some((session, handle)) = active.as_ref() else { return String::new() };
            let result = match action {
                "pause" => session.pause(handle).await,
                "resume" => session.unpause(handle).await,
                _ => {
                    let result = session.delete(TorrentIdOrHash::Id(handle.id()), false).await;
                    session.stop().await;
                    *active = None;
                    result
                }
            };
            result.err().map(|e| e.to_string()).unwrap_or_default()
        }).await.unwrap_or_else(|e| e.to_string())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn local_torrent_lifecycle() {
        let path = std::env::temp_dir().join(format!("adra-test-{}", std::process::id()));
        std::fs::create_dir_all(&path).unwrap();
        let file = path.join("test.mp4");
        std::fs::write(&file, vec![42; 65536]).unwrap();
        let runtime = Runtime::new().unwrap();
        runtime.block_on(async {
            let torrent = librqbit::create_torrent(&file, Default::default()).await.unwrap();
            let job = TorrentDownload::new(path.to_string_lossy().into_owned());
            assert!(job.clone().start(String::new(), torrent.as_bytes().unwrap().to_vec()).await.is_empty());
            let handle = job.session.lock().await.as_ref().unwrap().1.clone();
            tokio::time::timeout(Duration::from_secs(10), handle.wait_until_completed()).await.unwrap().unwrap();
            assert_eq!(job.status().files, ["test.mp4"]);
            assert_eq!(job.status().percent, 100.0);
            assert!(job.clone().pause().await.is_empty());
            assert!(job.clone().resume().await.is_empty());
            assert!(job.remove().await.is_empty());
        });
        std::fs::remove_dir_all(path).unwrap();
    }
}
