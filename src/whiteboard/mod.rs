use serde_derive::{Deserialize, Serialize};

mod client;
mod server;
#[cfg(any(windows, all(test, target_os = "linux")))]
pub(crate) mod ink;

#[cfg(target_os = "windows")]
mod windows;
#[cfg(target_os = "linux")]
mod linux;
#[cfg(target_os = "macos")]
mod macos;
#[cfg(any(target_os = "windows", target_os = "linux"))]
mod win_linux;

#[cfg(target_os = "windows")]
use windows::create_event_loop;
#[cfg(target_os = "macos")]
use macos::create_event_loop;
#[cfg(target_os = "linux")]
pub use linux::is_supported;

pub use client::*;
pub use server::*;

#[derive(Debug, Serialize, Deserialize, Clone)]
#[serde(tag = "t", content = "c")]
pub enum CustomEvent {
    Cursor(Cursor),
    #[cfg(windows)]
    Ink(ink::Drawing),
    #[cfg(windows)]
    TrackedInk {
        drawing: ink::Drawing,
        revision: u64,
        #[serde(skip)]
        presented: Option<hbb_common::tokio::sync::watch::Sender<bool>>,
    },
    #[cfg(windows)]
    Presented(u64),
    Clear,
    Exit,
}

#[derive(Debug, Serialize, Deserialize, Clone)]
#[serde(tag = "t")]
pub struct Cursor {
    pub x: f32,
    pub y: f32,
    pub argb: u32,
    pub btns: i32,
    pub text: String,
}
