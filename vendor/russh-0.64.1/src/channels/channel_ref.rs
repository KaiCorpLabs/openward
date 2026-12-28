use std::sync::{Mutex, MutexGuard, PoisonError};

use bytes::{Bytes, BytesMut};
use tokio::sync::mpsc::Sender;
use tokio::sync::mpsc::error::SendError;

use super::WindowSizeRef;
use crate::ChannelMsg;

/// OpenWard: data in smaller pieces than this goes together to a reader that
/// is behind.
const PIECE: usize = 32 << 10;

/// OpenWard: data that waits to go together, and of which stream it is.
type Held = Option<(Option<u32>, BytesMut)>;

/// A handle to the [`super::Channel`]'s to be able to transmit messages
/// to it and update it's `window_size`.
#[derive(Debug)]
pub struct ChannelRef {
    pub(super) sender: Sender<ChannelMsg>,
    pub(super) window_size: WindowSizeRef,
    held: Mutex<Held>,
}

impl ChannelRef {
    pub fn new(sender: Sender<ChannelMsg>) -> Self {
        Self::with_window(sender, WindowSizeRef::new(0))
    }

    pub(super) fn with_window(sender: Sender<ChannelMsg>, window_size: WindowSizeRef) -> Self {
        Self {
            sender,
            window_size,
            held: Mutex::default(),
        }
    }

    pub(crate) fn window_size(&self) -> &WindowSizeRef {
        &self.window_size
    }

    /// OpenWard: whoever reads it is this far behind with what came.
    pub(crate) fn is_behind(&self) -> bool {
        const BEHIND: usize = 64;
        self.sender.max_capacity() - self.sender.capacity() > BEHIND
    }

    /// OpenWard: queues `data`, of the stream `ext` if it is not the main one.
    /// While the reader is behind, small pieces are held to go together: the
    /// window counts bytes, and a message for each piece would fill the queue,
    /// and memory, long before it. [`Self::flush`] queues what is held once
    /// the reader catches up, and so does whatever comes next for it.
    pub(crate) async fn send_data(&self, ext: Option<u32>, data: Bytes) {
        if data.len() >= PIECE || !self.is_behind() {
            let _ = self.send(data_msg(ext, data)).await;
        } else if let Some(msg) = self.hold(ext, &data) {
            let _ = self.sender.send(msg).await;
        }
    }

    /// OpenWard: in place of the queue's own, for nothing to get ahead of what
    /// is held.
    pub(crate) async fn send(&self, msg: ChannelMsg) -> Result<(), SendError<ChannelMsg>> {
        if let Some(first) = self.take_held() {
            self.sender.send(first).await?;
        }
        self.sender.send(msg).await
    }

    /// OpenWard: queues what is held, where there is room.
    pub(crate) fn flush(&self) {
        if let Some(msg) = self.take_held() {
            let _ = self.sender.try_send(msg);
        }
    }

    /// Holds `data`. What is to be queued by now: what was held of another
    /// stream, or all of it if it is enough.
    fn hold(&self, ext: Option<u32>, data: &[u8]) -> Option<ChannelMsg> {
        let mut held = self.held();
        let other = held.take_if(|(of, _)| *of != ext);
        let (_, all) = held.get_or_insert_with(|| (ext, BytesMut::new()));
        all.extend_from_slice(data);
        let enough = held.take_if(|(_, all)| all.len() >= PIECE);
        other
            .or(enough)
            .map(|(ext, all)| data_msg(ext, all.freeze()))
    }

    fn take_held(&self) -> Option<ChannelMsg> {
        let (ext, all) = self.held().take()?;
        Some(data_msg(ext, all.freeze()))
    }

    fn held(&self) -> MutexGuard<'_, Held> {
        self.held.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

fn data_msg(ext: Option<u32>, data: Bytes) -> ChannelMsg {
    match ext {
        Some(ext) => ChannelMsg::ExtendedData { data, ext },
        None => ChannelMsg::Data { data },
    }
}

/// OpenWard: what came before a cut is still to be read.
impl Drop for ChannelRef {
    fn drop(&mut self) {
        self.flush();
    }
}

impl std::ops::Deref for ChannelRef {
    type Target = Sender<ChannelMsg>;

    fn deref(&self) -> &Self::Target {
        &self.sender
    }
}
