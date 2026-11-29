//! Profiles (plan 3.2): `UCLIP_PROFILE=<name>` gives the agent, the CLI and the UI their own
//! state folder, IPC name, key store entry and UDP port. The empty name is the real app.
//!
//! Test profiles (any non-empty name) may use extra test switches. The real app never reads
//! them:
//!
//! | Variable | Effect (test profiles only) |
//! |---|---|
//! | `UCLIP_STATE_DIR` | state folder (tests use temp folders) |
//! | `UCLIP_TEST_KEYSTORE=file` | file key store (`uc-keys`) |
//! | `UCLIP_TEST_CLIPBOARD=os` | the OS backend, but only an isolated one: a private window station (Windows), a named pasteboard (`UCLIP_TEST_PASTEBOARD`, macOS), any display (Linux, for Docker). Else a fake clipboard. |
//! | `UCLIP_TEST_LOOPBACK=127.0.0.n` | bind only this loopback address, no mDNS (the network lab passes its namespace's LAN address, `10.77.0.n`, which counts as a physical /24) |
//! | `UCLIP_TEST_PAIR_ADDRS=ip:port,...` | where a joiner looks for the inviter (no mDNS on loopback) |
//! | `UCLIP_TEST_FAST=1` | short timers |
//! | `UCLIP_TEST_NO_LAN=1` | the only interface is a Hyper-V internal switch: no socket, the "no network it can use" path (used when `UCLIP_TEST_LOOPBACK` is not set) |
//! | `UCLIP_TEST_NO_FILES=1` | no feature bits in the `Hello` extension: acts as a 0.1.x peer that cannot receive files |
//! | `UCLIP_TEST_SEND_RATE=<bytes/s>` | file sends go no faster than this, so a test can act while one runs |
//! | `UCLIP_TEST_SERVE_REFUSED=1` | every file send fails before its stream opens, as if the receiver granted no stream |

use std::path::PathBuf;

/// The default UDP port of the real app.
pub const DEFAULT_PORT: u16 = 47390;

/// One profile.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Profile {
    /// Empty for the real app.
    pub name: String,
    /// Test profiles: the state folder (`UCLIP_STATE_DIR`), read once.
    pub dir_override: Option<PathBuf>,
    /// The real app inside the phone (`crate::embed`): `dir_override` is the state folder
    /// in the app's container, and there are no test switches.
    pub embedded: bool,
    /// Test switches set in code (tests that run a core in their own process), read before
    /// the environment. Test profiles only.
    pub test_vars: std::collections::BTreeMap<String, String>,
}

/// A bad profile name.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BadProfile;

impl std::fmt::Display for BadProfile {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("UCLIP_PROFILE must be 1 to 32 characters of a-z, 0-9 and -")
    }
}

impl Profile {
    /// A profile by name. Names are 1 to 32 characters of `a-z`, `0-9`, `-`, or empty.
    pub fn new(name: &str) -> Result<Profile, BadProfile> {
        let ok = name.len() <= 32
            && name
                .bytes()
                .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-');
        if ok {
            Ok(Profile {
                name: name.to_string(),
                dir_override: None,
                embedded: false,
                test_vars: Default::default(),
            })
        } else {
            Err(BadProfile)
        }
    }

    /// From `UCLIP_PROFILE` (empty or unset: the real app).
    pub fn from_env() -> Result<Profile, BadProfile> {
        let mut p = Profile::new(&std::env::var("UCLIP_PROFILE").unwrap_or_default())?;
        p.dir_override = p.test_env("UCLIP_STATE_DIR").map(PathBuf::from);
        Ok(p)
    }

    /// A test profile with its own state folder (tests that drive several agents).
    pub fn test(name: &str, dir: PathBuf) -> Result<Profile, BadProfile> {
        let mut p = Profile::new(name)?;
        if !p.is_test() {
            return Err(BadProfile);
        }
        p.dir_override = Some(dir);
        Ok(p)
    }

    /// The real app on a phone: the state folder is `dir` (in the App Group container, so
    /// the app and its Share Extension share it). Not a test profile.
    pub fn embedded(dir: PathBuf) -> Profile {
        Profile {
            name: String::new(),
            dir_override: Some(dir),
            embedded: true,
            test_vars: Default::default(),
        }
    }

    /// True for every profile except the real app.
    pub fn is_test(&self) -> bool {
        !self.name.is_empty()
    }

    /// A test switch, or `None` in the real app.
    pub fn test_env(&self, var: &str) -> Option<String> {
        if !self.is_test() {
            return None;
        }
        if let Some(v) = self.test_vars.get(var) {
            return Some(v.clone()).filter(|v| !v.is_empty());
        }
        std::env::var(var).ok().filter(|v| !v.is_empty())
    }

    /// True if `UCLIP_TEST_FAST=1` (test profiles only).
    pub fn fast(&self) -> bool {
        self.test_env("UCLIP_TEST_FAST").as_deref() == Some("1")
    }

    fn suffix(&self) -> String {
        if self.is_test() {
            format!("-{}", self.name)
        } else {
            String::new()
        }
    }

    /// The state folder (plan 3.12).
    pub fn state_dir(&self) -> PathBuf {
        if let Some(d) = self
            .dir_override
            .as_ref()
            .filter(|_| self.is_test() || self.embedded)
        {
            return d.clone();
        }
        let home = || {
            std::env::var_os("HOME")
                .map(PathBuf::from)
                .unwrap_or_default()
        };
        if cfg!(windows) {
            let base = std::env::var_os("LOCALAPPDATA")
                .map(PathBuf::from)
                .unwrap_or_default();
            base.join(format!("UniversalClipboard{}", self.suffix()))
        } else if cfg!(target_os = "macos") {
            home()
                .join("Library/Application Support")
                .join(format!("uclip{}", self.suffix()))
        } else {
            let base = std::env::var_os("XDG_DATA_HOME")
                .map(PathBuf::from)
                .filter(|p| p.is_absolute())
                .unwrap_or_else(|| home().join(".local/share"));
            base.join(format!("uclip{}", self.suffix()))
        }
    }

    /// The folder for received files (file sync spec 2.5): the user's cache or temp space,
    /// never the state folder and never a RAM disk. Windows `%LOCALAPPDATA%\Temp\Universal
    /// Clipboard`, macOS `~/Library/Caches/Universal Clipboard` (`$TMPDIR` is purged by macOS),
    /// Linux `$XDG_CACHE_HOME/Universal Clipboard` (`/tmp` is often in RAM). Profiles add
    /// `-<name>`; test profiles with their own state folder use `<state folder>/files`.
    pub fn files_dir(&self) -> PathBuf {
        if let Some(d) = self
            .dir_override
            .as_ref()
            .filter(|_| self.is_test() || self.embedded)
        {
            return d.join("files");
        }
        let name = format!("Universal Clipboard{}", self.suffix());
        let home = || {
            std::env::var_os("HOME")
                .map(PathBuf::from)
                .unwrap_or_default()
        };
        if cfg!(windows) {
            let base = std::env::var_os("LOCALAPPDATA")
                .map(PathBuf::from)
                .unwrap_or_else(std::env::temp_dir);
            base.join("Temp").join(name)
        } else if cfg!(target_os = "macos") {
            home().join("Library/Caches").join(name)
        } else {
            let base = std::env::var_os("XDG_CACHE_HOME")
                .map(PathBuf::from)
                .filter(|p| p.is_absolute())
                .unwrap_or_else(|| home().join(".cache"));
            base.join(name)
        }
    }

    /// The Unix socket path (plan 3.2): `$XDG_RUNTIME_DIR/uclip[-profile]/agent.sock` on
    /// Linux when that folder exists, else `agent.sock` in the state folder.
    #[cfg(unix)]
    pub fn socket_path(&self) -> PathBuf {
        if self.dir_override.is_none()
            && cfg!(target_os = "linux")
            && let Some(rt) = std::env::var_os("XDG_RUNTIME_DIR").map(PathBuf::from)
            && rt.is_absolute()
            && rt.is_dir()
        {
            return rt
                .join(format!("uclip{}", self.suffix()))
                .join("agent.sock");
        }
        self.state_dir().join("agent.sock")
    }

    /// The Windows pipe name (plan 3.2): `\\.\pipe\uclip-<user SID>[-profile]`.
    #[cfg(windows)]
    pub fn pipe_name(&self) -> std::io::Result<String> {
        let sid = crate::win::current_user_sid()?;
        Ok(format!(r"\\.\pipe\uclip-{sid}{}", self.suffix()))
    }

    /// The first UDP port to try. Profiles get their own (the agent moves to another one if
    /// it is taken, plan 3.2).
    pub fn default_port(&self) -> u16 {
        if !self.is_test() {
            return DEFAULT_PORT;
        }
        let mut h: u32 = 2166136261;
        for b in self.name.bytes() {
            h = (h ^ u32::from(b)).wrapping_mul(16777619);
        }
        DEFAULT_PORT + 1 + (h % 500) as u16
    }

    /// Service name of the key store entry (`uc-keys` adds the profile).
    pub fn keystore_name(&self) -> &str {
        &self.name
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names() {
        assert!(Profile::new("").is_ok());
        assert!(Profile::new("dev").is_ok());
        assert!(Profile::new("t-1").is_ok());
        assert!(Profile::new("Dev").is_err());
        assert!(Profile::new("a/b").is_err());
        assert!(Profile::new(&"a".repeat(33)).is_err());
    }

    #[test]
    fn real_app_ignores_test_switches() {
        let p = Profile::new("").unwrap();
        assert_eq!(p.test_env("PATH"), None);
        assert!(!p.fast());
        assert_eq!(p.default_port(), DEFAULT_PORT);
    }

    #[test]
    fn profiles_get_their_own_folder_and_port() {
        let a = Profile::new("dev").unwrap();
        let b = Profile::new("dev2").unwrap();
        assert_ne!(a.default_port(), DEFAULT_PORT);
        assert!(a.state_dir().to_string_lossy().ends_with("-dev"));
        assert_ne!(a.state_dir(), b.state_dir());
    }

    #[test]
    fn files_folder_per_profile() {
        let real = Profile::new("").unwrap();
        let dev = Profile::new("dev").unwrap();
        assert!(real.files_dir().ends_with("Universal Clipboard"));
        assert!(dev.files_dir().ends_with("Universal Clipboard-dev"));
        if cfg!(windows) {
            assert!(real.files_dir().parent().unwrap().ends_with("Temp"));
        } else if cfg!(target_os = "macos") {
            assert!(
                real.files_dir()
                    .parent()
                    .unwrap()
                    .ends_with("Library/Caches")
            );
        }
        // Never inside the state folder of the real app.
        assert!(!real.files_dir().starts_with(real.state_dir()));
        let t = Profile::test("t1", PathBuf::from("/tmp/uc-t1")).unwrap();
        assert_eq!(t.files_dir(), PathBuf::from("/tmp/uc-t1").join("files"));
    }
}
