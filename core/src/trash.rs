use rusqlite::{Connection, params};

use crate::db;
use crate::error::CoreError;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, serde::Serialize, serde::Deserialize, uniffi::Enum)]
#[serde(rename_all = "snake_case")]
pub enum TrashKind {
    Project,
    Task,
}

impl TrashKind {
    fn table(self) -> &'static str {
        match self {
            Self::Project => "project",
            Self::Task => "task",
        }
    }
}

#[derive(uniffi::Record)]
pub struct TrashItem {
    pub id: String,
    pub kind: TrashKind,
    pub title: String,
    pub project_name: Option<String>,
    pub trashed_at: i64,
}

pub(crate) fn list(connection: &Connection) -> Result<Vec<TrashItem>, CoreError> {
    let mut statement = connection.prepare_cached(
        "SELECT id, name, NULL, trashed_at, 0 FROM project WHERE trashed_at IS NOT NULL
         UNION ALL
         SELECT t.id, t.title, p.name, t.trashed_at, 1 FROM task t JOIN project p ON p.id = t.project_id
         WHERE t.trashed_at IS NOT NULL AND p.trashed_at IS NULL
         ORDER BY 4 DESC, 1",
    )?;
    let items = statement
        .query_map([], |row| {
            Ok(TrashItem {
                id: row.get(0)?,
                kind: if row.get::<_, bool>(4)? { TrashKind::Task } else { TrashKind::Project },
                title: row.get(1)?,
                project_name: row.get(2)?,
                trashed_at: row.get(3)?,
            })
        })?
        .collect::<Result<_, _>>()?;
    Ok(items)
}

pub(crate) fn move_to_trash(connection: &Connection, kind: TrashKind, id: &str) -> Result<(), CoreError> {
    let sql = format!("UPDATE {} SET trashed_at = COALESCE(trashed_at, ?2) WHERE id = ?1", kind.table());
    changed(connection.execute(&sql, params![id, db::now_millis()])?, id)
}

pub(crate) fn restore(connection: &Connection, kind: TrashKind, id: &str) -> Result<(), CoreError> {
    let sql = format!("UPDATE {} SET trashed_at = NULL WHERE id = ?1 AND trashed_at IS NOT NULL", kind.table());
    changed(connection.execute(&sql, [id])?, id)
}

pub(crate) fn delete(connection: &Connection, kind: TrashKind, id: &str) -> Result<(), CoreError> {
    let sql = format!("DELETE FROM {} WHERE id = ?1 AND trashed_at IS NOT NULL", kind.table());
    changed(connection.execute(&sql, [id])?, id)
}

pub(crate) fn purge(connection: &mut Connection, before: i64) -> Result<bool, CoreError> {
    let transaction = connection.transaction()?;
    let projects = transaction.execute("DELETE FROM project WHERE trashed_at <= ?1", [before])?;
    let tasks = transaction.execute(
        "DELETE FROM task WHERE trashed_at <= ?1
         AND project_id IN (SELECT id FROM project WHERE trashed_at IS NULL)",
        [before],
    )?;
    transaction.commit()?;
    Ok(projects + tasks > 0)
}

/// Trash timestamps travel with backups independently of the project and task record formats.
#[derive(serde::Serialize, serde::Deserialize)]
pub(crate) struct TrashTimestamp {
    pub(crate) kind: TrashKind,
    pub(crate) id: String,
    pub(crate) at: i64,
}

pub(crate) fn timestamps(connection: &Connection, project: Option<&str>) -> Result<Vec<TrashTimestamp>, CoreError> {
    let mut statement = connection.prepare_cached(
        "SELECT id, trashed_at, 0 FROM project WHERE trashed_at IS NOT NULL AND (?1 IS NULL OR id = ?1)
         UNION ALL
         SELECT id, trashed_at, 1 FROM task WHERE trashed_at IS NOT NULL AND (?1 IS NULL OR project_id = ?1)
         ORDER BY 3, 1",
    )?;
    let stamps = statement
        .query_map([project], |row| {
            Ok(TrashTimestamp {
                id: row.get(0)?,
                at: row.get(1)?,
                kind: if row.get::<_, bool>(2)? { TrashKind::Task } else { TrashKind::Project },
            })
        })?
        .collect::<Result<_, _>>()?;
    Ok(stamps)
}

pub(crate) fn set_timestamp(
    connection: &Connection,
    kind: TrashKind,
    id: &str,
    at: Option<i64>,
) -> Result<(), CoreError> {
    let sql = format!("UPDATE {} SET trashed_at = ?2 WHERE id = ?1", kind.table());
    connection.execute(&sql, params![id, at])?;
    Ok(())
}

fn changed(count: usize, id: &str) -> Result<(), CoreError> {
    if count == 0 { Err(CoreError::not_found(id)) } else { Ok(()) }
}
