//! NT-specific anonymous pipes and positioned file reads. No raw handles in callers.
use super::NtBackend;
use cx_contracts::{CxError, CxResult, IoManager, Ipc};
use std::io::{self, Write};
use std::os::windows::fs::FileExt;
use std::path::Path;

fn io_error(e: io::Error) -> CxError {
    match e.kind() {
        io::ErrorKind::PermissionDenied => CxError::AccessDenied("I/O"),
        io::ErrorKind::NotFound => CxError::NotFound("file"),
        io::ErrorKind::AlreadyExists => CxError::InvalidArgument("destination exists"),
        io::ErrorKind::InvalidInput => CxError::InvalidArgument("path or offset"),
        _ => CxError::Backend("I/O failed"),
    }
}

impl Ipc for NtBackend {
    fn pipe(&self) -> CxResult<(io::PipeReader, io::PipeWriter)> {
        io::pipe().map_err(io_error)
    }
}

impl IoManager for NtBackend {
    fn read_at(&self, path: &Path, buf: &mut [u8], offset: u64) -> CxResult<usize> {
        std::fs::File::open(path)
            .and_then(|f| f.seek_read(buf, offset))
            .map_err(io_error)
    }

    fn create_file(&self, path: &Path, bytes: &[u8]) -> CxResult<()> {
        let mut file = std::fs::File::create_new(path).map_err(io_error)?;
        file.write_all(bytes).and_then(|_| file.sync_all()).map_err(io_error)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Read;
    #[test]
    fn pipe_delivers_bytes_and_eof() {
        let (mut reader, mut writer) = NtBackend.pipe().unwrap();
        writer.write_all(b"Core X").unwrap();
        drop(writer);
        let mut out = vec![];
        reader.read_to_end(&mut out).unwrap();
        assert_eq!(out, b"Core X");
    }

    #[test]
    fn offsets_and_no_overwrite() {
        let path = std::env::temp_dir().join(format!("cx-{}-io.tmp", std::process::id()));
        NtBackend.create_file(&path, b"abc").unwrap();
        assert!(NtBackend.create_file(&path, b"overwrite").is_err());
        let mut bytes = [0; 8];
        assert_eq!(NtBackend.read_at(&path, &mut bytes, 1).unwrap(), 2);
        assert_eq!(&bytes[..2], b"bc");
        assert_eq!(NtBackend.read_at(&path, &mut bytes, 4).unwrap(), 0);
        std::fs::remove_file(path).unwrap();
    }
}
