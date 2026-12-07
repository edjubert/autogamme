//! MCP server exposing generation, editing, and review tools.


pub mod args;
pub mod cli;
pub mod document;
pub mod jsonrpc;
pub mod server;
pub mod tablature;
pub mod tools;
pub mod workspace;

pub use workspace::Workspace;
