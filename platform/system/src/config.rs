use serde_json::{json, Map, Value};
use std::env;
use std::fs;
use std::path::PathBuf;
use std::time::{SystemTime, UNIX_EPOCH};

pub struct ConfigStore {
    dir: PathBuf,
}

impl Default for ConfigStore {
    fn default() -> Self {
        let dir = match env::var("COREX_CONFIG_DIR") {
            Ok(value) if !value.is_empty() => PathBuf::from(value),
            _ => {
                let program_data = env::var("ProgramData")
                    .unwrap_or_else(|_| r"C:\ProgramData".to_string());
                PathBuf::from(program_data).join("CoreX").join("config")
            }
        };
        Self { dir }
    }
}

impl ConfigStore {
    fn current_path(&self) -> PathBuf {
        self.dir.join("corex-system.json")
    }

    fn revisions_dir(&self) -> PathBuf {
        self.dir.join("revisions")
    }

    fn read_current(&self) -> Result<Map<String, Value>, (i64, String)> {
        let path = self.current_path();
        if !path.exists() {
            return Ok(Map::new());
        }
        let text = fs::read_to_string(&path)
            .map_err(|error| (-32000, format!("config read failed: {error}")))?;
        match serde_json::from_str::<Value>(&text) {
            Ok(Value::Object(map)) => Ok(map),
            _ => Err((-32000, "config file is not a JSON object".to_string())),
        }
    }

    fn write_current(&self, map: &Map<String, Value>) -> Result<(), (i64, String)> {
        fs::create_dir_all(&self.dir)
            .map_err(|error| (-32000, format!("config dir failed: {error}")))?;
        let text = serde_json::to_string_pretty(&Value::Object(map.clone()))
            .map_err(|error| (-32000, format!("config encode failed: {error}")))?;
        fs::write(self.current_path(), text)
            .map_err(|error| (-32000, format!("config write failed: {error}")))?;
        Ok(())
    }

    fn save_revision(&self, map: &Map<String, Value>) -> Result<(), (i64, String)> {
        let dir = self.revisions_dir();
        fs::create_dir_all(&dir)
            .map_err(|error| (-32000, format!("config revisions dir failed: {error}")))?;
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|duration| duration.as_nanos())
            .unwrap_or(0);
        let mut name = format!("rev-{nanos:020}.json");
        let mut counter = 0;
        while dir.join(&name).exists() {
            counter += 1;
            name = format!("rev-{nanos:020}-{counter}.json");
        }
        let text = serde_json::to_string_pretty(&Value::Object(map.clone()))
            .map_err(|error| (-32000, format!("config encode failed: {error}")))?;
        fs::write(dir.join(name), text)
            .map_err(|error| (-32000, format!("config revision write failed: {error}")))?;
        Ok(())
    }

    pub fn get(&self) -> Result<Value, (i64, String)> {
        Ok(Value::Object(self.read_current()?))
    }

    pub fn set(&self, key: &str, value: Value) -> Result<Value, (i64, String)> {
        if key.trim().is_empty() {
            return Err((-32602, "config key must not be empty".to_string()));
        }
        let mut map = self.read_current()?;
        if !map.is_empty() {
            self.save_revision(&map)?;
        }
        map.insert(key.to_string(), value);
        self.write_current(&map)?;
        Ok(Value::Object(map))
    }

    pub fn rollback(&self) -> Result<Value, (i64, String)> {
        let dir = self.revisions_dir();
        if !dir.exists() {
            return Err((-32004, "no config revisions".to_string()));
        }
        let mut files: Vec<PathBuf> = fs::read_dir(&dir)
            .map_err(|error| (-32000, format!("config revisions read failed: {error}")))?
            .filter_map(Result::ok)
            .map(|entry| entry.path())
            .filter(|path| path.extension().and_then(|ext| ext.to_str()) == Some("json"))
            .collect();
        files.sort();
        let latest = files
            .pop()
            .ok_or_else(|| (-32004, "no config revisions".to_string()))?;
        let text = fs::read_to_string(&latest)
            .map_err(|error| (-32000, format!("config revision read failed: {error}")))?;
        let value: Value = serde_json::from_str(&text)
            .map_err(|error| (-32000, format!("config revision parse failed: {error}")))?;
        let map = match value {
            Value::Object(map) => map,
            _ => return Err((-32000, "config revision is not a JSON object".to_string())),
        };
        self.write_current(&map)?;
        let _ = fs::remove_file(&latest);
        Ok(json!(Value::Object(map)))
    }
}
