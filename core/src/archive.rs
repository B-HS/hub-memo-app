//! Reads and writes ZIP archives file by file, so that a large one does not have to fit into the memory.

use std::{
    fs::File,
    io::{Cursor, Read, Seek, Write},
    sync::{Mutex, MutexGuard, PoisonError},
};

use flate2::read::MultiGzDecoder;
use zip::{CompressionMethod, DateTime, ZipArchive, ZipWriter, result::ZipError, write::SimpleFileOptions};

/// Other programs need the newer form of the format beyond this, and not all of them know it.
const LARGE_FILE: u64 = 0xffff_ffff;

#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum ArchiveError {
    #[error("the archive cannot be read")]
    Unreadable,
    #[error("the archive has a password")]
    Encrypted,
    #[error("the archive cannot be written")]
    Unwritable,
}

/// More than any text has. What unpacks to more was made to fill the memory.
const MAX_UNPACKED: u64 = 256 * 1024 * 1024;

/// Unpacks data that was packed on its own, without an archive around it.
#[uniffi::export]
pub fn unpack_gzip(data: &[u8]) -> Result<Vec<u8>, ArchiveError> {
    let mut unpacked = Vec::new();
    let read = MultiGzDecoder::new(data)
        .take(MAX_UNPACKED + 1)
        .read_to_end(&mut unpacked)
        .map_err(|_| ArchiveError::Unreadable)?;
    if read as u64 > MAX_UNPACKED {
        return Err(ArchiveError::Unreadable);
    }
    Ok(unpacked)
}

/// The time on the clock where the archive was made, which does not say where that is.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct ArchiveTime {
    pub year: u16,
    pub month: u8,
    pub day: u8,
    pub hour: u8,
    pub minute: u8,
    pub second: u8,
}

#[derive(Clone, Debug, uniffi::Record)]
pub struct ArchiveEntry {
    /// The number by which the archive gives the content.
    pub index: u64,
    /// As it is written. Old programs do not say in which letters.
    pub name: Vec<u8>,
    pub size: u64,
    pub modified_at: Option<ArchiveTime>,
}

trait Source: Read + Seek + Send {}
impl<T: Read + Seek + Send> Source for T {}

/// An archive that somebody has given.
#[derive(uniffi::Object)]
pub struct ArchiveReader {
    archive: Mutex<ZipArchive<Box<dyn Source>>>,
}

fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

fn read_error(error: ZipError) -> ArchiveError {
    match error {
        ZipError::UnsupportedArchive(ZipError::PASSWORD_REQUIRED) | ZipError::InvalidPassword => ArchiveError::Encrypted,
        _ => ArchiveError::Unreadable,
    }
}

impl ArchiveReader {
    fn open(source: Box<dyn Source>) -> Result<Self, ArchiveError> {
        let archive = ZipArchive::new(source).map_err(read_error)?;
        Ok(Self {
            archive: Mutex::new(archive),
        })
    }

    fn copy(&self, index: u64, target: &mut impl Write) -> Result<(), ArchiveError> {
        let index = usize::try_from(index).map_err(|_| ArchiveError::Unreadable)?;
        let mut archive = lock(&self.archive);
        let mut entry = archive.by_index(index).map_err(read_error)?;
        std::io::copy(&mut entry, target).map_err(|_| ArchiveError::Unreadable)?;
        Ok(())
    }
}

#[uniffi::export]
impl ArchiveReader {
    #[uniffi::constructor]
    pub fn open_file(path: &str) -> Result<Self, ArchiveError> {
        Self::open(Box::new(File::open(path).map_err(|_| ArchiveError::Unreadable)?))
    }

    #[uniffi::constructor]
    pub fn open_data(data: Vec<u8>) -> Result<Self, ArchiveError> {
        Self::open(Box::new(Cursor::new(data)))
    }

    /// Lists the files. Folders are left out, because the names have them.
    pub fn entries(&self) -> Result<Vec<ArchiveEntry>, ArchiveError> {
        let mut archive = lock(&self.archive);
        let mut entries = Vec::with_capacity(archive.len());
        for index in 0..archive.len() {
            let entry = archive.by_index_raw(index).map_err(read_error)?;
            if entry.is_dir() || entry.name_raw().ends_with(b"\\") {
                continue;
            }
            if entry.encrypted() {
                return Err(ArchiveError::Encrypted);
            }
            entries.push(ArchiveEntry {
                index: index as u64,
                name: entry.name_raw().to_vec(),
                size: entry.size(),
                modified_at: entry.last_modified().map(|time| ArchiveTime {
                    year: time.year(),
                    month: time.month(),
                    day: time.day(),
                    hour: time.hour(),
                    minute: time.minute(),
                    second: time.second(),
                }),
            });
        }
        Ok(entries)
    }

    pub fn read(&self, index: u64) -> Result<Vec<u8>, ArchiveError> {
        let mut data = Vec::new();
        self.copy(index, &mut data)?;
        Ok(data)
    }

    /// Unpacks a file to a place on this device.
    pub fn unpack(&self, index: u64, path: &str) -> Result<(), ArchiveError> {
        let mut file = File::create(path).map_err(|_| ArchiveError::Unwritable)?;
        self.copy(index, &mut file)
    }
}

/// An archive that is being made.
#[derive(uniffi::Object)]
pub struct ArchiveWriter {
    writer: Mutex<Option<ZipWriter<File>>>,
}

impl ArchiveWriter {
    fn copy(&self, name: &str, time: ArchiveTime, size: u64, source: &mut impl Read) -> Result<(), ArchiveError> {
        let ArchiveTime {
            year,
            month,
            day,
            hour,
            minute,
            second,
        } = time;
        let time = DateTime::from_date_and_time(year, month, day, hour, minute, second).unwrap_or_default();
        let options = SimpleFileOptions::default()
            .compression_method(CompressionMethod::Deflated)
            .last_modified_time(time)
            .large_file(size >= LARGE_FILE);
        let mut writer = lock(&self.writer);
        let writer = writer.as_mut().ok_or(ArchiveError::Unwritable)?;
        writer.start_file(name, options).map_err(|_| ArchiveError::Unwritable)?;
        std::io::copy(source, writer).map_err(|_| ArchiveError::Unwritable)?;
        Ok(())
    }
}

#[uniffi::export]
impl ArchiveWriter {
    #[uniffi::constructor]
    pub fn create(path: &str) -> Result<Self, ArchiveError> {
        let file = File::create(path).map_err(|_| ArchiveError::Unwritable)?;
        Ok(Self {
            writer: Mutex::new(Some(ZipWriter::new(file))),
        })
    }

    pub fn add_data(&self, name: &str, time: ArchiveTime, data: Vec<u8>) -> Result<(), ArchiveError> {
        self.copy(name, time, data.len() as u64, &mut &*data)
    }

    pub fn add_file(&self, name: &str, time: ArchiveTime, path: &str) -> Result<(), ArchiveError> {
        let mut file = File::open(path).map_err(|_| ArchiveError::Unreadable)?;
        let size = file.metadata().map_err(|_| ArchiveError::Unreadable)?.len();
        self.copy(name, time, size, &mut file)
    }

    /// The archive is whole after this, and takes nothing more.
    pub fn finish(&self) -> Result<(), ArchiveError> {
        let writer = lock(&self.writer).take().ok_or(ArchiveError::Unwritable)?;
        writer.finish().map_err(|_| ArchiveError::Unwritable)?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use flate2::{Compression, write::GzEncoder};

    use super::*;

    #[test]
    fn unpacks_what_was_packed_alone() {
        let mut encoder = GzEncoder::new(Vec::new(), Compression::default());
        encoder.write_all("메모".as_bytes()).unwrap();
        let packed = encoder.finish().unwrap();
        assert_eq!(unpack_gzip(&packed).unwrap(), "메모".as_bytes());
        assert!(unpack_gzip(&packed[..packed.len() - 4]).is_err());
        assert!(unpack_gzip(b"locked").is_err());
    }
}
