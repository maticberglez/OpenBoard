use rusqlite::{Connection, OptionalExtension, params};
use serde::{Deserialize, Serialize};

use crate::error::CoreError;
use crate::model::{TaskKind, normalized_theme_colors, required_text};

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, uniffi::Record)]
pub struct TaskType {
    pub id: String,
    pub name: String,
    pub symbol: String,
    pub color: String,
}

const BUILT_INS: &[(&str, &str, &str, &str)] = &[
    ("task", "Task", "checkmark.square", "blue"),
    ("feature", "Feature", "sparkles", "indigo"),
    ("improvement", "Improvement", "arrow.up.forward.square", "green"),
    ("bug", "Bug", "ant", "red"),
];

// Shared with the label swatches. Existing hex colors remain readable and portable.
const COLOR_TOKENS: &[&str] = &["indigo", "blue", "teal", "green", "yellow", "orange", "red", "pink", "purple", "gray"];

impl TaskType {
    pub(crate) fn kind(&self) -> TaskKind {
        TaskKind::parse(&self.id).unwrap_or_else(|| TaskKind::Custom { id: self.id.clone() })
    }

    pub(crate) fn command_name(&self) -> &str {
        if self.id.starts_with("custom:") { &self.name } else { &self.id }
    }
}

pub(crate) fn seed_built_ins(conn: &Connection, include: impl Fn(&str) -> bool) -> Result<(), CoreError> {
    for &(id, name, symbol, color) in BUILT_INS.iter().filter(|(id, ..)| include(id)) {
        conn.execute(
            "INSERT OR IGNORE INTO task_type (id, name, symbol, color) VALUES (?1, ?2, ?3, ?4)",
            params![id, name, symbol, color],
        )?;
    }
    Ok(())
}

// The settings picker uses the same catalog. Persist SF Symbol names only.
pub(crate) const SYMBOLS: &[&str] = &[
    "checkmark.square",
    "sparkles",
    "arrow.up.forward.square",
    "ant",
    "tag",
    "star",
    "flag",
    "bolt",
    "wrench",
    "hammer",
    "doc.text",
    "paintbrush",
    "lightbulb",
    "magnifyingglass",
    "questionmark.circle",
    "exclamationmark.triangle",
    "calendar",
    "clock",
    "envelope",
    "person",
    "cart",
    "camera",
    "globe",
    "shippingbox",
    "chart.bar",
    "book",
    "link",
    "gearshape",
];

pub(crate) fn list(conn: &Connection) -> Result<Vec<TaskType>, CoreError> {
    let mut statement = conn.prepare(
        "SELECT id, name, symbol, color FROM task_type ORDER BY
            CASE id WHEN 'task' THEN 0 WHEN 'feature' THEN 1 WHEN 'improvement' THEN 2 WHEN 'bug' THEN 3 ELSE 4 END,
            name COLLATE NOCASE, id",
    )?;
    let rows = statement.query_map([], |row| {
        Ok(TaskType { id: row.get(0)?, name: row.get(1)?, symbol: row.get(2)?, color: row.get(3)? })
    })?;
    Ok(rows.collect::<Result<_, _>>()?)
}

pub(crate) fn name(conn: &Connection, kind: &TaskKind) -> Result<String, CoreError> {
    conn.query_row("SELECT name FROM task_type WHERE id = ?1", [kind.as_str()], |row| row.get(0))
        .optional()?
        .ok_or_else(|| CoreError::invalid("This task type no longer exists."))
}

pub(crate) fn save(conn: &Connection, mut item: TaskType) -> Result<TaskType, CoreError> {
    item.name = required_text(&item.name, "Task type name")?;
    if item.name.chars().count() > 60
        || item.name.chars().any(|c| {
            !c.is_alphabetic() && !c.is_ascii_digit() && !matches!(c, ' ' | '-' | '_' | '/' | '&' | '.' | '(' | ')')
        })
    {
        return Err(CoreError::invalid("Use up to 60 letters, digits, spaces, or punctuation in the task type name."));
    }
    let built_in = BUILT_INS.iter().find(|(id, ..)| *id == item.id);
    let is_custom = item.id.starts_with("custom:") && item.id.len() > "custom:".len();
    if built_in.is_none() && !is_custom {
        return Err(CoreError::invalid("Unknown task type id."));
    }
    if is_custom && TaskKind::parse(&item.name.to_lowercase()).is_some()
        || list(conn)?.iter().any(|other| other.id != item.id && other.name.to_lowercase() == item.name.to_lowercase())
    {
        return Err(CoreError::invalid("A task type already uses this name."));
    }
    if let Some((_, name, symbol, color)) = built_in
        && (item.name != *name || item.symbol != *symbol || item.color != *color)
    {
        return Err(CoreError::invalid("The built-in type has a fixed name, icon, and color."));
    }
    if !SYMBOLS.contains(&item.symbol.as_str()) {
        return Err(CoreError::invalid("Choose a task type icon from the symbol picker."));
    }
    if !COLOR_TOKENS.contains(&item.color.as_str()) {
        item.color = normalized_theme_colors(&[item.color])?.remove(0);
    }
    conn.execute(
        "INSERT INTO task_type (id, name, symbol, color) VALUES (?1, ?2, ?3, ?4)
         ON CONFLICT(id) DO UPDATE SET name = excluded.name, symbol = excluded.symbol, color = excluded.color",
        params![item.id, item.name, item.symbol, item.color],
    )?;
    Ok(item)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{ImportMode, ProjectStore};

    #[test]
    fn custom_type_can_be_assigned_edited_exported_and_removed() {
        let store = ProjectStore::open(":memory:".into()).unwrap();
        let project = store.create_project("Project".into()).unwrap();
        let lane = &store.lanes(project.id.clone()).unwrap()[0];
        let mut task = store.create_task(lane.id.clone(), "Book interview".into(), false).unwrap();
        let mut kind = store
            .save_task_type(TaskType {
                id: String::new(),
                name: "Research".into(),
                symbol: "book".into(),
                color: "#15a709".into(),
            })
            .unwrap();
        task.kind = TaskKind::Custom { id: kind.id.clone() };
        store.update_task(task.clone()).unwrap();
        assert_eq!(store.task_history(task.id.clone()).unwrap()[0].new_value, "Research");

        kind.name = "Interview".into();
        kind.symbol = "person".into();
        kind.color = "#330066".into();
        assert_eq!(store.save_task_type(kind.clone()).unwrap(), kind);
        let copy = ProjectStore::open(":memory:".into()).unwrap();
        copy.import_json(store.export_project_json(project.id.clone()).unwrap(), ImportMode::Replace).unwrap();
        assert_eq!(copy.task_types().unwrap(), store.task_types().unwrap());
        assert_eq!(copy.tasks(project.id.clone()).unwrap()[0].kind, task.kind);

        store.archive_task(task.id.clone()).unwrap();
        store.delete_task_type(kind.id).unwrap();
        assert_eq!(store.task_types().unwrap().len(), BUILT_INS.len());
        assert_eq!(store.archived_tasks(project.id).unwrap()[0].kind, TaskKind::Task);
        let history = store.task_history(task.id.clone()).unwrap();
        assert_eq!((&*history[0].old_value, &*history[0].new_value), ("Interview", "Task"));
        assert!(store.update_task(task).is_err());
    }

    #[test]
    fn rejects_emojis_for_task_type_names_and_icons() {
        let store = ProjectStore::open(":memory:".into()).unwrap();
        let mut draft =
            TaskType { id: String::new(), name: "Follow-up".into(), symbol: "📚".into(), color: "#007AFF".into() };
        assert!(store.save_task_type(draft.clone()).is_err());
        draft.symbol = "book".into();
        draft.name.push('📚');
        assert!(store.save_task_type(draft).is_err());
        assert_eq!(store.task_types().unwrap().len(), BUILT_INS.len());
    }

    #[test]
    fn built_in_types_can_be_removed_and_backups_preserve_the_remaining_type() {
        let store = ProjectStore::open(":memory:".into()).unwrap();
        let project = store.create_project("Project".into()).unwrap();
        let lane = &store.lanes(project.id.clone()).unwrap()[0];
        let first = store.create_task(lane.id.clone(), "Existing task".into(), false).unwrap();
        store.delete_task_type("task".into()).unwrap();
        assert_eq!(store.tasks(project.id.clone()).unwrap()[0].kind, TaskKind::Feature);
        assert_eq!(store.task_history(first.id).unwrap()[0].new_value, "Feature");
        assert!(!store.task_types().unwrap().iter().any(|item| item.id == "task"));
        let custom = store
            .save_task_type(TaskType {
                id: String::new(),
                name: "Research".into(),
                symbol: "book".into(),
                color: "purple".into(),
            })
            .unwrap();
        for id in ["feature", "improvement", "bug"] {
            store.delete_task_type(id.into()).unwrap();
        }
        assert!(store.delete_task_type(custom.id.clone()).is_err());
        assert_eq!(store.create_task(lane.id.clone(), "New task".into(), false).unwrap().kind, custom.kind());

        let restored = ProjectStore::open(":memory:".into()).unwrap();
        restored.import_json(store.export_json().unwrap(), ImportMode::Replace).unwrap();
        assert_eq!(restored.task_types().unwrap(), vec![custom.clone()]);
        assert!(restored.tasks(project.id).unwrap().iter().all(|task| task.kind == custom.kind()));
    }
}
