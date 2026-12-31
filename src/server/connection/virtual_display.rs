//! Verify manual display changes against the active Windows desktop.
use super::*;
use base::message_proto::{virtual_display_result::State, VirtualDisplayResult};
use hbb_common::tokio::{sync::oneshot, task};
use virtual_display_manager as displays;

pub(super) struct Pending {
    report: bool,
    result: oneshot::Receiver<(State, usize)>,
}

fn change(index: i32, add: bool, cancelled: impl Fn() -> bool) -> ResultType<State> {
    if !displays::is_virtual_display_supported()
        || !crate::platform::is_installed()
        || !crate::platform::windows::is_self_service_running()
    {
        return Ok(State::Unavailable);
    }
    if displays::is_amyuni_idd() {
        return displays::amyuni_idd::change_from_peer(index, add, cancelled);
    }
    // Preserve the optional legacy IDD implementation and reserved index 0.
    if !(1..=4).contains(&index) && (add || index != -1) {
        return Ok(State::Unavailable);
    }
    if cancelled() || privacy_mode::is_in_privacy_mode() {
        return Ok(State::Denied);
    }
    let before = displays::active_count();
    if add {
        displays::plug_in_monitor(index as u32, Vec::new())?;
    } else {
        displays::plug_out_monitor(index, false, false)?;
    }
    for _ in 0..60 {
        let count = displays::active_count();
        if (add && count == before + 1) || (!add && count < before && (index != -1 || count == 0)) {
            return Ok(State::Applied);
        }
        if cancelled() {
            break;
        }
        std::thread::sleep(std::time::Duration::from_millis(100));
    }
    Ok(State::Failed)
}

impl Connection<'_> {
    pub(super) async fn toggle_virtual_display(&mut self, t: ToggleVirtualDisplay) {
        if !self.peer_keyboard_enabled() || self.privacy_preparation.is_some()
            || privacy_mode::is_in_privacy_mode()
        {
            self.display_response(t.report_result, State::Denied, 0).await;
            return;
        }
        if self.pending_virtual_display.is_some() {
            self.display_response(t.report_result, State::Busy, 0).await;
            return;
        }
        let (tx, result) = oneshot::channel();
        self.pending_virtual_display = Some(Pending { report: t.report_result, result });
        task::spawn_blocking(move || {
            let state = change(t.display, t.on, || tx.is_closed()).unwrap_or_else(|e| {
                log::warn!("Virtual display change failed: {e}");
                State::Failed
            });
            let _ = tx.send((state, displays::active_count()));
        });
    }

    pub(super) async fn poll_virtual_display(&mut self) {
        let Some(pending) = &mut self.pending_virtual_display else { return };
        let (state, count) = match pending.result.try_recv() {
            Ok(result) => result,
            Err(oneshot::error::TryRecvError::Empty) => return,
            Err(oneshot::error::TryRecvError::Closed) => (State::Failed, 0),
        };
        let report = pending.report;
        self.pending_virtual_display = None;
        self.display_response(report, state, count).await;
    }

    async fn display_response(&mut self, report: bool, state: State, active: usize) {
        let mut msg = Message::new();
        if report {
            let mut ack = BackNotification::new();
            ack.set_virtual_display(VirtualDisplayResult {
                state: state.into(),
                active_count: active as _,
                ..Default::default()
            });
            let mut misc = Misc::new();
            misc.set_back_notification(ack);
            msg.set_misc(misc);
        } else if state != State::Applied {
            msg.set_message_box(MessageBox {
                msgtype: "nook-nocancel-hasclose".into(),
                title: "Virtual display".into(),
                text: format!("Virtual display change not fully applied ({state:?})"),
                ..Default::default()
            });
        } else {
            return;
        }
        self.send(msg).await;
    }
}
