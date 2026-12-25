//! Registry abstraction. The offline CLI works on mounted offline hives through Win32
//! (see winreg.rs) or on a JSON fixture with the same case-insensitive semantics for tests.

use crate::model::{Hive, RegValue};
use crate::util::{read_json_file, write_atomic};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::Path;

pub const FIXTURE_SCHEMA: &str = "corex/registry-fixture.v1";

pub trait RegistryBackend {
    fn read_value(&self, hive: Hive, key: &str, name: &str) -> Result<Option<RegValue>, String>;
    fn write_value(&mut self, hive: Hive, key: &str, name: &str, value: &RegValue) -> Result<(), String>;
    fn delete_value(&mut self, hive: Hive, key: &str, name: &str) -> Result<(), String>;
    /// Direct child key names under `key` (leaf names, original case).
    fn subkey_names(&self, hive: Hive, key: &str) -> Result<Vec<String>, String>;
    fn key_exists(&self, hive: Hive, key: &str) -> Result<bool, String>;
}

#[derive(Debug, Clone, Default)]
struct KeyNode {
    original: String,
    values: BTreeMap<String, (String, RegValue)>,
}

#[derive(Debug, Clone, Default)]
pub struct MemoryRegistry {
    hives: BTreeMap<String, BTreeMap<String, KeyNode>>,
}

fn norm_key(key: &str) -> String {
    key.trim_matches('\\').to_ascii_lowercase()
}

impl MemoryRegistry {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn insert_key(&mut self, hive: Hive, key: &str) {
        let map = self.hives.entry(hive.as_str().to_string()).or_default();
        let nk = norm_key(key);
        map.entry(nk).or_insert_with(|| KeyNode {
            original: key.trim_matches('\\').to_string(),
            values: BTreeMap::new(),
        });
    }

    pub fn set_value(&mut self, hive: Hive, key: &str, name: &str, value: RegValue) {
        self.insert_key(hive, key);
        let map = self.hives.entry(hive.as_str().to_string()).or_default();
        let node = map.get_mut(&norm_key(key)).expect("insert_key just created the node");
        node.values
            .insert(name.to_ascii_lowercase(), (name.to_string(), value));
    }

    /// Replace the whole hive content (fixture loading).
    pub fn set_hive(&mut self, hive: Hive, keys: BTreeMap<String, BTreeMap<String, RegValue>>) {
        let map = self.hives.entry(hive.as_str().to_string()).or_default();
        map.clear();
        for (key, values) in keys {
            let mut node = KeyNode {
                original: key.trim_matches('\\').to_string(),
                values: BTreeMap::new(),
            };
            for (name, value) in values {
                node.values
                    .insert(name.to_ascii_lowercase(), (name, value));
            }
            map.insert(norm_key(&key), node);
        }
    }

    pub fn hive_snapshot(&self, hive: Hive) -> BTreeMap<String, BTreeMap<String, RegValue>> {
        let mut out: BTreeMap<String, BTreeMap<String, RegValue>> = BTreeMap::new();
        if let Some(map) = self.hives.get(hive.as_str()) {
            for node in map.values() {
                let mut values = BTreeMap::new();
                for (orig, value) in node.values.values() {
                    values.insert(orig.clone(), value.clone());
                }
                out.insert(node.original.clone(), values);
            }
        }
        out
    }

    pub fn from_fixture_file(path: &Path) -> Result<Self, String> {
        let file: FixtureFile = read_json_file(path)?;
        if file.schema != FIXTURE_SCHEMA {
            return Err(format!(
                "fixture schema must be {FIXTURE_SCHEMA}, got {}",
                file.schema
            ));
        }
        let mut reg = MemoryRegistry::new();
        for (hive_name, keys) in file.hives {
            let hive = match hive_name.to_ascii_uppercase().as_str() {
                "SYSTEM" => Hive::System,
                "SOFTWARE" => Hive::Software,
                "HKCU" => Hive::Hkcu,
                other => return Err(format!("fixture contains unknown hive: {other}")),
            };
            reg.set_hive(hive, keys);
        }
        Ok(reg)
    }

    pub fn write_fixture_file(&self, path: &Path) -> Result<(), String> {
        let mut hives: BTreeMap<String, BTreeMap<String, BTreeMap<String, RegValue>>> =
            BTreeMap::new();
        for hive in [Hive::System, Hive::Software, Hive::Hkcu] {
            let snap = self.hive_snapshot(hive);
            if !snap.is_empty() {
                hives.insert(hive.as_str().to_string(), snap);
            }
        }
        let file = FixtureFile {
            schema: FIXTURE_SCHEMA.to_string(),
            hives,
        };
        let mut bytes = serde_json::to_vec_pretty(&file).map_err(|e| e.to_string())?;
        bytes.push(b'\n');
        write_atomic(path, &bytes)
    }
}

#[derive(Serialize, Deserialize)]
struct FixtureFile {
    schema: String,
    #[serde(default)]
    hives: BTreeMap<String, BTreeMap<String, BTreeMap<String, RegValue>>>,
}

impl RegistryBackend for MemoryRegistry {
    fn read_value(&self, hive: Hive, key: &str, name: &str) -> Result<Option<RegValue>, String> {
        let map = match self.hives.get(hive.as_str()) {
            Some(m) => m,
            None => return Ok(None),
        };
        let node = match map.get(&norm_key(key)) {
            Some(n) => n,
            None => return Ok(None),
        };
        Ok(node
            .values
            .get(&name.to_ascii_lowercase())
            .map(|(_, v)| v.clone()))
    }

    fn write_value(&mut self, hive: Hive, key: &str, name: &str, value: &RegValue) -> Result<(), String> {
        let map = self.hives.entry(hive.as_str().to_string()).or_default();
        let nk = norm_key(key);
        let node = map.entry(nk).or_insert_with(|| KeyNode {
            original: key.trim_matches('\\').to_string(),
            values: BTreeMap::new(),
        });
        node.values
            .insert(name.to_ascii_lowercase(), (name.to_string(), value.clone()));
        Ok(())
    }

    fn delete_value(&mut self, hive: Hive, key: &str, name: &str) -> Result<(), String> {
        if let Some(map) = self.hives.get_mut(hive.as_str()) {
            if let Some(node) = map.get_mut(&norm_key(key)) {
                node.values.remove(&name.to_ascii_lowercase());
            }
        }
        Ok(())
    }

    fn subkey_names(&self, hive: Hive, key: &str) -> Result<Vec<String>, String> {
        let map = match self.hives.get(hive.as_str()) {
            Some(m) => m,
            None => return Ok(Vec::new()),
        };
        let prefix = {
            let nk = norm_key(key);
            if nk.is_empty() {
                String::new()
            } else {
                format!("{nk}\\")
            }
        };
        let mut out = Vec::new();
        for (lower, node) in map {
            let rest = match lower.strip_prefix(&prefix) {
                Some(r) => r,
                None => continue,
            };
            if rest.is_empty() || rest.contains('\\') {
                continue;
            }
            out.push(node.original.rsplit('\\').next().unwrap_or(&node.original).to_string());
        }
        out.sort_by(|a, b| a.to_ascii_lowercase().cmp(&b.to_ascii_lowercase()));
        out.dedup();
        Ok(out)
    }

    fn key_exists(&self, hive: Hive, key: &str) -> Result<bool, String> {
        Ok(self
            .hives
            .get(hive.as_str())
            .map(|m| m.contains_key(&norm_key(key)))
            .unwrap_or(false))
    }
}
