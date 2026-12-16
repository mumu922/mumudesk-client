use super::connection::Sender;
use base::message_proto::{BackNotification, GamepadEvent, Message, Misc};
use hbb_common::{log, tokio::time::Instant};
use std::sync::Arc;
use vigem_client::{Client, TargetId, XButtons, XGamepad, XTarget};

/// Owned by the connection's synchronous input thread. Dropping the target
/// also unplugs it, including when the peer disconnects without a final report.
#[derive(Default)]
pub(super) struct Gamepad {
    target: Option<XTarget>,
    failed: bool,
}

impl Gamepad {
    fn attach() -> Result<XTarget, vigem_client::Error> {
        let mut pad = XTarget::new(Client::connect()?, TargetId::XBOX360_WIRED);
        pad.plugin()?;
        pad.wait_ready()?;
        Ok(pad)
    }

    fn notify(tx: &Sender, ready: bool) {
        let mut ack = BackNotification::new();
        ack.set_gamepad_ready(ready);
        let mut misc = Misc::new();
        misc.set_back_notification(ack);
        let mut msg = Message::new();
        msg.set_misc(misc);
        if tx.send((Instant::now(), Arc::new(msg))).is_err() {
            log::trace!("Gamepad session ended before acknowledgement");
        }
    }

    pub(super) fn handle(&mut self, report: &GamepadEvent, tx: &Sender) {
        if !report.active {
            self.target = None;
            self.failed = false;
            return;
        }
        // A missing driver is reported once. Only an explicit restart retries.
        if self.failed {
            return;
        }
        let starting = self.target.is_none();
        if starting {
            self.target = Self::attach().ok();
        }
        let axis = |v: i32| v.clamp(i16::MIN.into(), i16::MAX.into()) as i16;
        let state = XGamepad {
            buttons: XButtons(report.buttons as u16 & 0xf3ff),
            left_trigger: report.left_trigger.min(255) as u8,
            right_trigger: report.right_trigger.min(255) as u8,
            thumb_lx: axis(report.thumb_lx),
            thumb_ly: axis(report.thumb_ly),
            thumb_rx: axis(report.thumb_rx),
            thumb_ry: axis(report.thumb_ry),
        };
        if !self.target.as_mut().is_some_and(|pad| pad.update(&state).is_ok()) {
            self.target = None;
            self.failed = true;
            Self::notify(tx, false);
        } else if starting {
            Self::notify(tx, true);
        }
    }
}
