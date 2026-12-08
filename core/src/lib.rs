uniffi::setup_scaffolding!();

pub mod agent;
mod attachment;
pub mod cli;
mod db;
mod error;
mod model;
pub mod previous;
mod search;
mod store;
mod task_type;
mod transfer;
mod trash;

pub use attachment::{PendingTaskImage, TaskAttachment};
pub use error::CoreError;
pub use model::{
    Cycle, Lane, Module, NewProject, Pin, PinKind, Priority, Project, TaskChange, TaskItem, TaskKind, TaskLabel,
    TaskStatus, ThemeMode,
};
pub use search::SearchResults;
pub use store::ProjectStore;
pub use task_type::TaskType;
pub use transfer::{ImportMode, ImportSummary};
pub use trash::{TrashItem, TrashKind};

/// The `openboard` command, for the app's executable when it starts under that name.
#[uniffi::export]
pub fn run_command_line(arguments: Vec<String>) -> i32 {
    cli::run(arguments)
}
