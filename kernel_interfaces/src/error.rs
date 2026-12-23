//! Typed error model shared by every subsystem and backend.

use core::fmt;

use crate::capability::Capability;

pub type CxResult<T> = Result<T, CxError>;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CxError {
    /// The backend does not implement this capability. Never used as a silent fallback:
    /// the matching capability bit must be absent from the backend's set.
    NotSupported(Capability),
    /// The OS refused access (protected process, missing privilege).
    AccessDenied(&'static str),
    /// The object does not exist or vanished between enumeration and query.
    NotFound(&'static str),
    /// Caller passed inconsistent arguments.
    InvalidArgument(&'static str),
    /// Backend-specific failure, message is a stable short code, not a localized string.
    Backend(&'static str),
}

impl CxError {
    pub const fn capability(&self) -> Option<Capability> {
        match self {
            CxError::NotSupported(cap) => Some(*cap),
            _ => None,
        }
    }
}

impl fmt::Display for CxError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            CxError::NotSupported(cap) => write!(f, "not supported by backend: {cap}"),
            CxError::AccessDenied(op) => write!(f, "access denied: {op}"),
            CxError::NotFound(what) => write!(f, "not found: {what}"),
            CxError::InvalidArgument(why) => write!(f, "invalid argument: {why}"),
            CxError::Backend(code) => write!(f, "backend error: {code}"),
        }
    }
}

impl std::error::Error for CxError {}
