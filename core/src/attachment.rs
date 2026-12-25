//! Embedded image bytes live with their task, so moving a database or export preserves its notes.
use base64::{Engine as _, engine::general_purpose::STANDARD};
use rusqlite::{Connection, OptionalExtension, Row, params};
use serde::{Deserialize, Serialize};

use crate::{CoreError, db};

pub(crate) const MAX_IMAGE_BYTES: usize = 10 * 1024 * 1024;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, uniffi::Record)]
pub struct TaskAttachment {
    pub id: String,
    pub task_id: String,
    pub name: String,
    pub mime_type: String,
    pub byte_count: u64,
    pub created_at: i64,
}

#[derive(uniffi::Record)]
pub struct PendingTaskImage {
    pub id: String,
    pub name: String,
    pub mime_type: String,
    pub data: Vec<u8>,
}

#[derive(Serialize, Deserialize)]
pub(crate) struct EmbeddedAttachment {
    #[serde(flatten)]
    pub metadata: TaskAttachment,
    pub data_base64: String,
}

const COLUMNS: &str = "id, task_id, name, mime_type, length(data), created_at";

fn from_row(row: &Row<'_>) -> rusqlite::Result<TaskAttachment> {
    Ok(TaskAttachment {
        id: row.get(0)?,
        task_id: row.get(1)?,
        name: row.get(2)?,
        mime_type: row.get(3)?,
        byte_count: row.get::<_, i64>(4)? as u64,
        created_at: row.get(5)?,
    })
}

pub(crate) fn list(connection: &Connection, task_id: &str) -> Result<Vec<TaskAttachment>, CoreError> {
    db::task(connection, task_id)?;
    let mut statement = connection
        .prepare_cached(&format!("SELECT {COLUMNS} FROM task_attachment WHERE task_id = ?1 ORDER BY created_at, id"))?;
    Ok(statement.query_map([task_id], from_row)?.collect::<Result<_, _>>()?)
}

pub(crate) fn get(connection: &Connection, id: &str) -> Result<TaskAttachment, CoreError> {
    connection
        .query_row(&format!("SELECT {COLUMNS} FROM task_attachment WHERE id = ?1"), [id], from_row)
        .optional()?
        .ok_or_else(|| CoreError::not_found(id))
}

pub(crate) fn data(connection: &Connection, id: &str) -> Result<Vec<u8>, CoreError> {
    connection
        .query_row("SELECT data FROM task_attachment WHERE id = ?1", [id], |row| row.get(0))
        .optional()?
        .ok_or_else(|| CoreError::not_found(id))
}

pub(crate) fn add(
    connection: &Connection,
    task_id: &str,
    name: &str,
    mime_type: &str,
    bytes: &[u8],
) -> Result<TaskAttachment, CoreError> {
    add_with_id(connection, task_id, db::new_id(), name, mime_type, bytes)
}

pub(crate) fn add_with_id(
    connection: &Connection,
    task_id: &str,
    id: String,
    name: &str,
    mime_type: &str,
    bytes: &[u8],
) -> Result<TaskAttachment, CoreError> {
    db::task(connection, task_id)?;
    let name = normalized_name(name)?;
    let mime_type = mime_type.trim().to_ascii_lowercase();
    validate_attachment(&mime_type, bytes)?;
    let attachment = TaskAttachment {
        id,
        task_id: task_id.into(),
        name,
        mime_type,
        byte_count: bytes.len() as u64,
        created_at: db::now_millis(),
    };
    insert(connection, &attachment, bytes)?;
    Ok(attachment)
}

pub(crate) fn insert(connection: &Connection, attachment: &TaskAttachment, bytes: &[u8]) -> Result<(), CoreError> {
    connection.execute(
        "INSERT INTO task_attachment (id, task_id, name, mime_type, data, created_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
        params![attachment.id, attachment.task_id, attachment.name, attachment.mime_type, bytes, attachment.created_at],
    )?;
    Ok(())
}

pub(crate) fn remove(connection: &Connection, id: &str) -> Result<TaskAttachment, CoreError> {
    let attachment = get(connection, id)?;
    connection.execute("DELETE FROM task_attachment WHERE id = ?1", [id])?;
    Ok(attachment)
}

/// One joined query reads only attachments from the requested project, including archived tasks.
pub(crate) fn export(connection: &Connection, project_id: Option<&str>) -> Result<Vec<EmbeddedAttachment>, CoreError> {
    let mut statement = connection.prepare(
        "SELECT a.id, a.task_id, a.name, a.mime_type, length(a.data), a.created_at, a.data \
         FROM task_attachment a JOIN task t ON t.id = a.task_id \
         WHERE (?1 IS NULL OR t.project_id = ?1) ORDER BY a.created_at, a.id",
    )?;
    Ok(statement
        .query_map([project_id], |row| {
            let bytes: Vec<u8> = row.get(6)?;
            Ok(EmbeddedAttachment { metadata: from_row(row)?, data_base64: STANDARD.encode(bytes) })
        })?
        .collect::<Result<_, _>>()?)
}

impl EmbeddedAttachment {
    pub(crate) fn decode(&self) -> Result<Vec<u8>, CoreError> {
        // Check the encoded bound before allocating the decoded buffer.
        if self.data_base64.len() > MAX_IMAGE_BYTES.div_ceil(3) * 4 {
            return Err(CoreError::invalid("Attachments must be 10 MiB or smaller."));
        }
        let bytes = STANDARD.decode(&self.data_base64).map_err(|_| CoreError::invalid("Invalid attachment base64."))?;
        if bytes.len() as u64 != self.metadata.byte_count {
            return Err(CoreError::invalid("The attachment size does not match its bytes."));
        }
        if normalized_name(&self.metadata.name)? != self.metadata.name {
            return Err(CoreError::invalid("Attachment names cannot start or end with whitespace."));
        }
        if uuid::Uuid::parse_str(&self.metadata.id).is_err() {
            return Err(CoreError::invalid("An attachment id must be a UUID."));
        }
        validate_attachment(&self.metadata.mime_type, &bytes)?;
        Ok(bytes)
    }
}

fn normalized_name(name: &str) -> Result<String, CoreError> {
    let name = name.trim();
    if name.is_empty()
        || name == "."
        || name == ".."
        || name.chars().count() > 180
        || name.chars().any(|character| character.is_control() || matches!(character, '/' | '\\' | ':'))
    {
        return Err(CoreError::invalid("Use a filename of up to 180 characters without paths or control characters."));
    }
    Ok(name.into())
}

/// Signature checks reject mislabeled files; the platform image decoder still validates the full image.
fn validate_attachment(mime_type: &str, bytes: &[u8]) -> Result<(), CoreError> {
    if bytes.is_empty() || bytes.len() > MAX_IMAGE_BYTES {
        return Err(CoreError::invalid("Attachments must contain data and be 10 MiB or smaller."));
    }
    let matches = match mime_type {
        "image/png" => {
            bytes.len() >= 45
                && bytes.starts_with(b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR")
                && bytes.ends_with(b"\0\0\0\0IEND\xaeB`\x82")
                && valid_dimensions(
                    u32::from_be_bytes(bytes[16..20].try_into().unwrap()),
                    u32::from_be_bytes(bytes[20..24].try_into().unwrap()),
                )
        }
        "image/jpeg" => bytes.len() >= 4 && bytes.starts_with(b"\xff\xd8\xff") && bytes.ends_with(b"\xff\xd9"),
        "image/gif" => {
            bytes.len() >= 14
                && (bytes.starts_with(b"GIF87a") || bytes.starts_with(b"GIF89a"))
                && bytes.last() == Some(&0x3b)
                && valid_dimensions(
                    u16::from_le_bytes([bytes[6], bytes[7]]) as u32,
                    u16::from_le_bytes([bytes[8], bytes[9]]) as u32,
                )
        }
        "image/webp" => {
            bytes.len() >= 20
                && bytes.starts_with(b"RIFF")
                && &bytes[8..12] == b"WEBP"
                && matches!(&bytes[12..16], b"VP8 " | b"VP8L" | b"VP8X")
                && u32::from_le_bytes(bytes[4..8].try_into().unwrap()) as usize == bytes.len() - 8
        }
        "image/heic" | "image/heif" => {
            bytes.len() >= 24
                && &bytes[4..8] == b"ftyp"
                && matches!(
                    &bytes[8..12],
                    b"heic" | b"heix" | b"hevc" | b"hevx" | b"heim" | b"heis" | b"mif1" | b"msf1"
                )
        }
        "image/tiff" => bytes.len() >= 10 && (bytes.starts_with(b"II*\0") || bytes.starts_with(b"MM\0*")),
        "application/pdf" => bytes.starts_with(b"%PDF-") && bytes.windows(5).any(|s| s == b"%%EOF"),
        "text/plain" => !bytes.contains(&0) && std::str::from_utf8(bytes).is_ok(),
        _ => return Err(CoreError::invalid("Choose a supported image, PDF or plain text file.")),
    };
    if !matches {
        return Err(CoreError::invalid("The file does not match the declared attachment type."));
    }
    Ok(())
}

fn valid_dimensions(width: u32, height: u32) -> bool {
    width > 0
        && height > 0
        && width <= 32_768
        && height <= 32_768
        && u64::from(width) * u64::from(height) <= 100_000_000
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{ImportMode, ProjectStore};

    fn png() -> Vec<u8> {
        STANDARD
            .decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl6zQAAAABJRU5ErkJggg==")
            .unwrap()
    }

    #[test]
    fn task_editor_saves_atomically_and_keeps_images_available_for_undo() {
        let store = ProjectStore::open(":memory:".into()).unwrap();
        let original = task(&store);
        let id = uuid::Uuid::new_v4().to_string();
        let image =
            || PendingTaskImage { id: id.clone(), name: "test.png".into(), mime_type: "image/png".into(), data: png() };
        let mut edited = original.clone();
        edited.title = "Autosaved title".into();
        edited.notes = format!("![test](openboard-attachment://{id})");
        edited.lane_id = "missing-lane".into();
        assert!(store.save_task_edit(edited.clone(), original.clone(), vec![image()], false).is_err());
        assert!(store.task_attachments(original.id.clone()).unwrap().is_empty());
        assert_eq!(store.tasks(original.project_id.clone()).unwrap()[0].title, original.title);
        edited.lane_id = original.lane_id.clone();
        let mut saved = store.save_task_edit(edited.clone(), original.clone(), vec![image()], false).unwrap();
        assert_eq!(saved.title, edited.title);
        assert_eq!(store.attachment_data(id.clone()).unwrap(), png());
        let expected = saved.clone();
        saved.notes.clear();
        let saved = store.save_task_edit(saved, expected, vec![], false).unwrap();
        assert_eq!(store.attachment_data(id.clone()).unwrap(), png());
        store.save_task_edit(saved.clone(), saved, vec![], true).unwrap();
        assert!(store.attachment_data(id).is_err());
    }

    fn task(store: &ProjectStore) -> crate::TaskItem {
        let project = store.create_project("Attachments".into()).unwrap();
        let lane = store.lanes(project.id).unwrap().remove(1);
        store.create_task(lane.id, "A task".into(), false).unwrap()
    }

    #[test]
    fn attachment_lifecycle_is_portable_and_cascades_with_its_task() {
        let store = ProjectStore::open(":memory:".into()).unwrap();
        let task = task(&store);
        let added =
            store.add_task_attachment(task.id.clone(), " photo.png ".into(), "IMAGE/PNG".into(), png()).unwrap();
        assert_eq!(
            (&added.name[..], &added.mime_type[..], added.byte_count),
            ("photo.png", "image/png", png().len() as u64)
        );
        assert_eq!(store.task_attachments(task.id.clone()).unwrap(), std::slice::from_ref(&added));
        assert_eq!(store.attachment_data(added.id.clone()).unwrap(), png());
        store.archive_task(task.id.clone()).unwrap();
        assert_eq!(store.task_attachments(task.id.clone()).unwrap(), std::slice::from_ref(&added));
        let exported = store.export_json().unwrap();
        let restored = ProjectStore::open(":memory:".into()).unwrap();
        restored.import_json(exported, ImportMode::Replace).unwrap();
        assert_eq!(restored.task_attachments(task.id.clone()).unwrap(), std::slice::from_ref(&added));
        assert_eq!(restored.attachment_data(added.id.clone()).unwrap(), png());
        restored.delete_task(task.id.clone()).unwrap();
        assert!(matches!(restored.attachment_data(added.id.clone()), Err(CoreError::NotFound { .. })));
        store.remove_task_attachment(added.id.clone()).unwrap();
        assert!(store.task_attachments(task.id.clone()).unwrap().is_empty());
        assert!(matches!(store.remove_task_attachment(added.id), Err(CoreError::NotFound { .. })));
        let history = store.task_history(task.id).unwrap();
        assert_eq!(history.iter().filter(|change| change.field == "attachment").count(), 2);
    }

    #[test]
    fn document_types_are_checked_before_storage() {
        assert!(validate_attachment("application/pdf", b"%PDF-1.7\n%%EOF").is_ok());
        assert!(validate_attachment("application/pdf", b"not a pdf").is_err());
        assert!(validate_attachment("text/plain", b"Notes").is_ok());
        assert!(validate_attachment("text/plain", &png()).is_err());
    }

    #[test]
    fn invalid_attachment_input_leaves_the_task_unchanged() {
        let store = ProjectStore::open(":memory:".into()).unwrap();
        let task = task(&store);
        let history = store.task_history(task.id.clone()).unwrap();
        for (name, mime_type, data) in [
            ("../photo.png".to_string(), "image/png", png()),
            ("bad\nname.png".into(), "image/png", png()),
            ("a".repeat(181), "image/png", png()),
            ("photo.png".into(), "text/html", png()),
            ("photo.jpg".into(), "image/jpeg", png()),
            ("empty.png".into(), "image/png", vec![]),
            ("large.png".into(), "image/png", vec![0; MAX_IMAGE_BYTES + 1]),
        ] {
            assert!(matches!(
                store.add_task_attachment(task.id.clone(), name, mime_type.into(), data),
                Err(CoreError::InvalidInput { .. })
            ));
        }
        assert!(store.task_attachments(task.id.clone()).unwrap().is_empty());
        assert_eq!(store.task_history(task.id).unwrap(), history);
        assert!(matches!(
            store.add_task_attachment("missing".into(), "image.png".into(), "image/png".into(), png()),
            Err(CoreError::NotFound { .. })
        ));
    }

    #[test]
    fn image_signatures_match_the_mime_and_dimensions_are_bounded() {
        assert!(validate_attachment("image/png", &png()).is_ok());
        let mut huge = png();
        huge[16..20].copy_from_slice(&u32::MAX.to_be_bytes());
        assert!(validate_attachment("image/png", &huge).is_err());
        for mime in ["image/png", "image/jpeg", "image/gif", "image/webp", "image/heic", "image/tiff"] {
            assert!(validate_attachment(mime, b"not an image").is_err());
        }
        let gif = STANDARD.decode("R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7").unwrap();
        assert!(validate_attachment("image/gif", &gif).is_ok());
        // Signature validation is deliberately distinct from the platform's full image decoder.
        assert!(validate_attachment("image/jpeg", b"\xff\xd8\xff\xe0\xff\xd9").is_ok());
        let mut webp = b"RIFF\x0c\0\0\0WEBPVP8L\0\0\0\0".to_vec();
        assert!(validate_attachment("image/webp", &webp).is_ok());
        webp[4] = 100;
        assert!(validate_attachment("image/webp", &webp).is_err());
        assert!(validate_attachment("image/heic", b"\0\0\0\x18ftypheic\0\0\0\0heicmif1").is_ok());
        assert!(validate_attachment("image/tiff", b"II*\0\x08\0\0\0\0\0").is_ok());
    }

    #[test]
    fn version_nine_merge_replaces_attachments_but_older_merge_preserves_them() {
        let store = ProjectStore::open(":memory:".into()).unwrap();
        let task = task(&store);
        let added = store.add_task_attachment(task.id.clone(), "image.png".into(), "image/png".into(), png()).unwrap();
        let mut file: serde_json::Value = serde_json::from_str(&store.export_json().unwrap()).unwrap();
        file["version"] = 8.into();
        file.as_object_mut().unwrap().remove("attachments");
        file.as_object_mut().unwrap().remove("task_types");
        store.import_json(file.to_string(), ImportMode::Merge).unwrap();
        assert_eq!(store.attachment_data(added.id.clone()).unwrap(), png());
        file["version"] = 9.into();
        file["attachments"] = serde_json::json!([]);
        store.import_json(file.to_string(), ImportMode::Merge).unwrap();
        assert!(store.task_attachments(task.id).unwrap().is_empty());
    }

    #[test]
    fn invalid_embedded_images_roll_back_replace_and_merge() {
        let store = ProjectStore::open(":memory:".into()).unwrap();
        let task = task(&store);
        let added = store.add_task_attachment(task.id.clone(), "image.png".into(), "image/png".into(), png()).unwrap();
        let original: serde_json::Value = serde_json::from_str(&store.export_json().unwrap()).unwrap();
        let mut changes = vec![];
        for (field, value) in [
            ("data_base64", serde_json::json!("bad!")),
            ("byte_count", serde_json::json!(1)),
            ("mime_type", serde_json::json!("text/html")),
            ("name", serde_json::json!("../image.png")),
            ("id", serde_json::json!("not-a-uuid")),
            ("task_id", serde_json::json!("unknown-task")),
        ] {
            let mut file = original.clone();
            file["attachments"][0][field] = value;
            changes.push(file);
        }
        let mut duplicate = original.clone();
        duplicate["attachments"].as_array_mut().unwrap().push(original["attachments"][0].clone());
        changes.push(duplicate);
        for file in changes {
            for mode in [ImportMode::Replace, ImportMode::Merge] {
                assert!(matches!(store.import_json(file.to_string(), mode), Err(CoreError::Import { .. })));
                assert_eq!(store.task_attachments(task.id.clone()).unwrap(), std::slice::from_ref(&added));
                assert_eq!(store.attachment_data(added.id.clone()).unwrap(), png());
            }
        }
    }

    #[test]
    fn merge_cannot_move_an_existing_attachment_to_another_task() {
        let store = ProjectStore::open(":memory:".into()).unwrap();
        let one = task(&store);
        let two = task(&store);
        let added = store.add_task_attachment(one.id.clone(), "image.png".into(), "image/png".into(), png()).unwrap();
        let mut file: serde_json::Value = serde_json::from_str(&store.export_json().unwrap()).unwrap();
        file["attachments"][0]["task_id"] = two.id.clone().into();
        assert!(matches!(store.import_json(file.to_string(), ImportMode::Merge), Err(CoreError::Import { .. })));
        assert_eq!(store.task_attachments(one.id).unwrap(), std::slice::from_ref(&added));
        assert!(store.task_attachments(two.id).unwrap().is_empty());
        assert_eq!(store.attachment_data(added.id).unwrap(), png());
    }

    #[test]
    fn project_export_contains_only_its_attachments() {
        let store = ProjectStore::open(":memory:".into()).unwrap();
        let one = task(&store);
        let two = task(&store);
        let first = store.add_task_attachment(one.id.clone(), "one.png".into(), "image/png".into(), png()).unwrap();
        store.add_task_attachment(two.id, "two.png".into(), "image/png".into(), png()).unwrap();
        let exported = store.export_project_json(one.project_id).unwrap();
        let value: serde_json::Value = serde_json::from_str(&exported).unwrap();
        assert_eq!(value["attachments"].as_array().unwrap().len(), 1);
        let restored = ProjectStore::open(":memory:".into()).unwrap();
        restored.import_json(exported, ImportMode::Replace).unwrap();
        assert_eq!(restored.task_attachments(one.id).unwrap(), [first]);
    }

    #[test]
    fn schema_eight_database_gains_attachments_without_changing_tasks() {
        let path = std::env::temp_dir().join(format!("openboard-attachment-migration-{}.sqlite", uuid::Uuid::new_v4()));
        let task = {
            let store = ProjectStore::open(path.to_string_lossy().into()).unwrap();
            task(&store)
        };
        {
            let connection = Connection::open(&path).unwrap();
            connection
                .execute_batch(
                    "DROP TABLE task_type; DROP TABLE task_attachment;
                     DROP INDEX project_in_trash; DROP INDEX task_in_trash;
                     ALTER TABLE project DROP COLUMN trashed_at; ALTER TABLE task DROP COLUMN trashed_at;
                     PRAGMA user_version = 8;",
                )
                .unwrap();
        }
        let store = ProjectStore::open(path.to_string_lossy().into()).unwrap();
        assert_eq!(store.tasks(task.project_id.clone()).unwrap(), std::slice::from_ref(&task));
        assert!(store.task_attachments(task.id.clone()).unwrap().is_empty());
        store.add_task_attachment(task.id, "migrated.png".into(), "image/png".into(), png()).unwrap();
        drop(store);
        std::fs::remove_file(path).unwrap();
    }
}
