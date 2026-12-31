//! The local files a sink writes to.
//!
//! polars 0.55 opens the files of a sink by itself if given a path, but then loses errors and files:
//!
//! - It closes a CSV or NDJSON file without asking tokio whether the last write has succeeded, so a
//!   full disk goes unnoticed and leaves a truncated file.
//! - A query that fails returns its error while the tasks of its sinks are still running. These go
//!   on to create and to write their files, over whatever the caller has put there in the meantime.
//!
//! So the files are opened here. A [`SinkFile`] hands on every error, and is closed once the query is
//! over. Windows removes a file only when nobody has it open anymore, so without that, what a failed
//! query has written would still be there after Julia has removed it.
//!
//! Tested in `test/dataframe/io.jl`.

use std::collections::HashMap;
use std::fs::File;
use std::io;
use std::sync::{Arc, Mutex, MutexGuard, RwLock, RwLockReadGuard, Weak};

use polars::io::utils::file::{Writable, WritableTrait};
use polars::io::utils::mkdir::mkdir_recursive;
use polars::prelude::*;
use polars_plan::dsl::file_provider::{FileProviderReturn, FileProviderType, HivePathProvider};
use polars_plan::dsl::sink::SinkTarget;
use polars_plan::dsl::SpecialEq;
use polars_plan::prelude::PlanCallback;
use polars_utils::file::close_file;
use polars_utils::pl_path::PlRefPath;

/// `None` once closed.
type SharedFile = Mutex<Option<File>>;

fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(|err| err.into_inner())
}

#[derive(Default)]
struct Query {
    is_over: RwLock<bool>,
    files: Mutex<Vec<Weak<SharedFile>>>,
}

/// Whether the query that a sink belongs to is still running. Shared by all files of the sink.
#[derive(Clone, Default)]
pub(crate) struct SinkState(Arc<Query>);

impl SinkState {
    /// Fails if the query is over. If not, it can't be declared over while the result is alive.
    fn running(&self) -> io::Result<RwLockReadGuard<'_, bool>> {
        let over = self.0.is_over.read();
        let over = over.unwrap_or_else(|err| err.into_inner());
        if *over {
            return Err(io::Error::other("the query of this sink is over"));
        }
        Ok(over)
    }

    /// From when this returns, none of the sink's files is created or written to anymore, and all of
    /// them are closed.
    fn stop(&self) {
        let is_over = self.0.is_over.write();
        *is_over.unwrap_or_else(|err| err.into_inner()) = true;
        for file in lock(&self.0.files).drain(..) {
            if let Some(file) = file.upgrade() {
                lock(&file).take();
            }
        }
    }

    /// Calls `stop` when the result is dropped, which includes a panic.
    pub(crate) fn stop_on_drop(&self) -> StopOnDrop<'_> {
        StopOnDrop(self)
    }
}

pub(crate) struct StopOnDrop<'a>(&'a SinkState);

impl Drop for StopOnDrop<'_> {
    fn drop(&mut self) {
        self.0.stop();
    }
}

struct SinkFile {
    file: Arc<SharedFile>,
    /// The first error of a write, for `close` to repeat in case polars has dropped it.
    failed: Option<(io::ErrorKind, String)>,
    state: SinkState,
}

impl SinkFile {
    fn with_file<T>(&self, f: impl FnOnce(&File) -> io::Result<T>) -> io::Result<T> {
        match lock(&self.file).as_ref() {
            Some(file) => f(file),
            None => Err(io::Error::other("the file of this sink is closed")),
        }
    }
}

impl io::Write for SinkFile {
    fn write(&mut self, buf: &[u8]) -> io::Result<usize> {
        let _running = self.state.running()?;
        loop {
            match self.with_file(|mut file| file.write(buf)) {
                Err(err) if err.kind() == io::ErrorKind::Interrupted => {}
                Err(err) => {
                    self.failed
                        .get_or_insert_with(|| (err.kind(), err.to_string()));
                    return Err(err);
                }
                written => return written,
            }
        }
    }

    fn flush(&mut self) -> io::Result<()> {
        Ok(()) // nothing is buffered here
    }
}

impl WritableTrait for SinkFile {
    fn close(&mut self) -> io::Result<()> {
        let _running = self.state.running()?;
        if let Some((kind, message)) = self.failed.take() {
            return Err(io::Error::new(kind, message));
        }
        let file = lock(&self.file).take();
        file.map_or(Ok(()), close_file)
    }

    fn sync_all(&self) -> io::Result<()> {
        self.with_file(File::sync_all)
    }

    fn sync_data(&self) -> io::Result<()> {
        self.with_file(File::sync_data)
    }
}

/// Creates the file at `path`, or empties it. `_running` keeps the query from being over meanwhile.
fn open(
    path: PlRefPath,
    state: &SinkState,
    _running: &RwLockReadGuard<'_, bool>,
) -> PolarsResult<Writable> {
    // The arguments in the middle are for cloud storage only.
    match Writable::try_new(path, None, None, 1, None)? {
        Writable::Local(file) => {
            // `stop` waits for a running write. One to a pipe may take forever.
            let state = match file.metadata()?.is_file() {
                true => state.clone(),
                false => SinkState::default(),
            };
            let file = Arc::new(Mutex::new(Some(file)));
            lock(&state.0.files).push(Arc::downgrade(&file));
            Ok(Writable::Dyn(Box::new(SinkFile {
                file,
                failed: None,
                state,
            })))
        }
        other => Ok(other),
    }
}

/// What to pass to polars for a sink to the single file at `path`.
pub(crate) fn sink_target(path: &str, mkdir: bool, state: &SinkState) -> PolarsResult<SinkTarget> {
    let path = PlRefPath::new(path);
    if path.has_scheme() {
        return Ok(SinkTarget::Path(path)); // cloud storage
    }
    if mkdir {
        mkdir_recursive(&path)?;
    }
    let file = open(path, state, &state.running()?)?;
    let file = Arc::new(Mutex::new(Some(file)));
    Ok(SinkTarget::Dyn(SpecialEq::new(file)))
}

/// What to pass to polars for a partitioned sink to `base_path`. This does what polars does with
/// `None`, its default, except for two partitions that have the same file. polars writes one over the
/// other, and here it is an error.
pub(crate) fn file_provider(
    base_path: &str,
    extension: &'static str,
    state: &SinkState,
) -> Option<FileProviderType> {
    let base_path = PlRefPath::new(base_path);
    if base_path.has_scheme() {
        return None; // cloud storage
    }
    let names = HivePathProvider {
        extension: PlSmallStr::from_static(extension),
    };
    let state = state.clone();
    // The name that each file was opened by. A file system that ignores case, as macOS and Windows
    // have, takes "k=a" and "k=A" for the same directory. And everywhere, a null and the string
    // "__HIVE_DEFAULT_PARTITION__" have the same name.
    let names_of_files = Mutex::new(HashMap::new());
    Some(FileProviderType::Function(PlanCallback::new(move |args| {
        // This has the names of the key columns in it as they are.
        let name = names.get_path(args)?;
        let path = base_path.join(&name);
        polars_ensure!(
            path.as_str().starts_with(base_path.as_str())
                && !name.split(['/', '\\']).any(|part| part == ".."),
            ComputeError: "partition '{name}' is not inside of '{base_path}'"
        );
        let running = state.running()?;
        if let Some(dir) = path.parent() {
            // If this fails, then so does `open`, with an error that names the file.
            let _ = std::fs::create_dir_all(dir);
        }
        let file = open(path.clone(), &state, &running)?;
        // This is the name that the file system has, however it was spelled.
        let real_path =
            std::fs::canonicalize(path.as_str()).unwrap_or_else(|_| path.as_str().into());
        let other = names_of_files
            .lock()
            .unwrap_or_else(|err| err.into_inner())
            .insert(real_path, name.clone());
        if let Some(other) = other {
            polars_bail!(
                ComputeError: "two partitions have the same file: '{other}' and '{name}'"
            );
        }
        Ok(FileProviderReturn::Writable(file))
    })))
}
