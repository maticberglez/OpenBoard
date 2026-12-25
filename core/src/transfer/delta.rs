//! The authenticated parent revision identifies the exact base. Reuse unchanged
//! rows by position, even when a move changes their position in the result.
use super::{ExportFile, VERSION};
use crate::{CoreError, ImportMode, ProjectStore};
use serde_json::{Value, json};
use std::collections::{HashMap, HashSet};

fn invalid() -> CoreError {
    CoreError::import("Invalid sync revision.")
}

fn parse(text: &str) -> Result<Value, CoreError> {
    let v: Value = serde_json::from_str(text).map_err(|_| invalid())?;
    if v["version"] != VERSION || v["exported_at"] != 0 || v["format"] != "openboard" {
        return Err(invalid());
    }
    Ok(v)
}

fn key(table: &str, row: &Value) -> String {
    match table {
        "history" => json!([row["task_id"], row["at"], row["field"], row["old_value"], row["new_value"]]).to_string(),
        "trash" => json!([row["kind"], row["id"]]).to_string(),
        _ => row["id"].to_string(),
    }
}

#[uniffi::export]
pub fn sync_delta(base: String, next: String) -> Result<String, CoreError> {
    let old = parse(&base)?;
    let mut changes = json!({});
    for (name, value) in parse(&next)?.as_object().ok_or_else(invalid)? {
        if old[name] == *value {
            continue;
        }
        let rows = old[name].as_array().ok_or_else(invalid)?;
        let indices: HashMap<_, _> = rows.iter().enumerate().map(|(i, row)| (key(name, row), i)).collect();
        let mut patch = Vec::new();
        for row in value.as_array().ok_or_else(invalid)? {
            if let Some(&i) = indices.get(&key(name, row))
                && rows[i] == *row
            {
                patch.push(json!(i));
            } else {
                patch.push(row.clone());
            }
        }
        changes[name] = Value::Array(patch);
    }
    Ok(changes.to_string())
}

#[uniffi::export]
pub fn sync_patched(base: String, delta: String) -> Result<String, CoreError> {
    let mut result = parse(&base)?;
    let changes: Value = serde_json::from_str(&delta).map_err(|_| invalid())?;
    for (name, patch) in changes.as_object().ok_or_else(invalid)? {
        let old = result[name].as_array().ok_or_else(invalid)?;
        let mut next = Vec::new();
        for entry in patch.as_array().ok_or_else(invalid)? {
            next.push(if let Some(i) = entry.as_u64() {
                old.get(i as usize).ok_or_else(invalid)?.clone()
            } else {
                entry.clone()
            });
        }
        result[name] = Value::Array(next);
    }
    let file: ExportFile = serde_json::from_value(result).map_err(|_| invalid())?;
    serde_json::to_string_pretty(&file).map_err(|_| invalid())
}

fn choose<'a>(
    base: Option<&Value>,
    local: Option<&'a Value>,
    remote: Option<&'a Value>,
    prefer_local: Option<bool>,
) -> Result<Option<&'a Value>, ()> {
    if local == base || local == remote {
        Ok(remote)
    } else if remote == base {
        Ok(local)
    } else {
        prefer_local.map(|local_wins| if local_wins { local } else { remote }).ok_or(())
    }
}

fn index<'a>(table: &str, rows: &'a [Value]) -> HashMap<String, &'a Value> {
    rows.iter().map(|r| (key(table, r), r)).collect()
}

fn merge_rows(
    table: &str,
    base: &[Value],
    local: &[Value],
    remote: &[Value],
    preference: Option<bool>,
) -> Result<Vec<Value>, ()> {
    let b = index(table, base);
    let l = index(table, local);
    let r = index(table, remote);
    if b.len() != base.len() || l.len() != local.len() || r.len() != remote.len() {
        return Err(());
    }
    let mut rows = Vec::new();
    let mut seen = HashSet::new();
    for row in remote.iter().chain(local) {
        let id = key(table, row);
        if !seen.insert(id.clone()) {
            continue;
        }
        let (old, left, right) = (b.get(&id).copied(), l.get(&id).copied(), r.get(&id).copied());
        if let Ok(picked) = choose(old, left, right, None) {
            if let Some(value) = picked {
                rows.push(value.clone())
            }
        } else if let (Some(old), Some(left), Some(right)) = (old, left, right) {
            let mut merged = right.clone();
            for field in old.as_object().ok_or(())?.keys() {
                merged[field] =
                    choose(old.get(field), left.get(field), right.get(field), preference)?.ok_or(())?.clone();
            }
            rows.push(merged);
        } else if let Some(picked) = choose(old, left, right, preference)? {
            rows.push(picked.clone());
        }
    }
    Ok(rows)
}

// Two devices offline can issue the same next display number. Keep both UUIDs
// and allocate a fresh number for the local addition only.
fn number_additions(rows: &mut [Value], remote: &[Value]) -> Result<(), CoreError> {
    let mut used = HashSet::new();
    let mut maximum = HashMap::new();
    let remote_ids = index("tasks", remote);
    for row in rows.iter() {
        let project = row["project_id"].to_string();
        let number = row["number"].as_i64().ok_or_else(invalid)?;
        let max = maximum.entry(project).or_insert(0);
        *max = number.max(*max);
    }
    for row in rows {
        let project = row["project_id"].to_string();
        if !used.insert((project.clone(), row["number"].as_i64().ok_or_else(invalid)?)) {
            if remote_ids.contains_key(&key("tasks", row)) {
                continue; // Preserve existing numbers, including historical Trash entries.
            }
            let max = maximum.get_mut(&project).ok_or_else(invalid)?;
            *max = max.checked_add(1).ok_or_else(invalid)?;
            row["number"] = json!(*max);
        }
    }
    Ok(())
}

#[uniffi::export]
pub fn sync_merged(
    base: String,
    local: String,
    remote: String,
    prefer_local: Option<bool>,
) -> Result<Option<String>, CoreError> {
    let b = parse(&base)?;
    let l = parse(&local)?;
    let r = parse(&remote)?;
    let mut merged = r.clone();
    for (name, value) in r.as_object().ok_or_else(invalid)? {
        if l[name] == b[name] || l[name] == *value {
            continue;
        }
        if *value == b[name] {
            merged[name] = l[name].clone();
            continue;
        }
        let remote_rows = value.as_array().ok_or_else(invalid)?;
        let Ok(mut rows) = merge_rows(
            name,
            b[name].as_array().ok_or_else(invalid)?,
            l[name].as_array().ok_or_else(invalid)?,
            remote_rows,
            prefer_local,
        ) else {
            return Ok(None);
        };
        if name == "tasks" {
            number_additions(&mut rows, remote_rows)?
        }
        merged[name] = Value::Array(rows);
    }
    // Normalize SQL ordering in isolation. Reject an import that silently
    // discards a reference or changes a field before it reaches either device.
    let scratch = ProjectStore::open(":memory:".into())?;
    if scratch.import_json(merged.to_string(), ImportMode::Replace).is_err() {
        return Ok(None);
    }
    let result = scratch.sync_snapshot()?;
    let actual = parse(&result)?;
    for (name, value) in merged.as_object().ok_or_else(invalid)? {
        if *value == actual[name] {
            continue;
        }
        let a = value.as_array().ok_or_else(invalid)?;
        let z = actual[name].as_array().ok_or_else(invalid)?;
        if a.len() != z.len() || index(name, a) != index(name, z) {
            return Ok(None);
        }
    }
    Ok(Some(result))
}
