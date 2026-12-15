use crate::settings::save_settings;
use crate::window_ctrl::{sync_main_window_position, InnerState, MascotLocalPos};
use serde::Serialize;
use std::time::{Duration, Instant};
use tauri::{AppHandle, Manager};

#[derive(Debug, Clone)]
pub struct FlingState {
    pub vx: f64,
    pub vy: f64,
    pub last_tick: Instant,
    pub started: Instant,
    pub last_impact: Option<Instant>,
    pub did_hard_bounce: bool,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FlingBounceEvent {
    pub horizontal: bool,
    pub intensity: f64,
    pub first_hard: bool,
}

pub fn record_drag_sample(samples: &mut Vec<(f64, f64, Instant)>, x: f64, y: f64) {
    samples.push((x, y, Instant::now()));
    if samples.len() > 14 {
        let drop_n = samples.len() - 14;
        samples.drain(0..drop_n);
    }
}

pub fn try_start_fling(samples: &[(f64, f64, Instant)], scale_factor: f64) -> Option<FlingState> {
    let sf = scale_factor.max(0.5);
    let &(nx, ny, nt) = samples.last()?;
    if nt.elapsed() > Duration::from_millis(90) {
        return None;
    }
    let window = Duration::from_millis(95);
    let &(ox, oy, ot) = samples
        .iter()
        .find(|(_, _, t)| nt.saturating_duration_since(*t) <= window)
        .or_else(|| samples.get(samples.len().saturating_sub(2)))?;
    let dt = nt.saturating_duration_since(ot).as_secs_f64();
    if dt < 0.008 {
        return None;
    }
    let mut vx = (nx - ox) / dt;
    let mut vy = (ny - oy) / dt;
    let speed = vx.hypot(vy);
    let min_speed = 850.0 * sf;
    if speed < min_speed {
        return None;
    }
    let max_speed = 3600.0 * sf;
    if speed > max_speed {
        let s = max_speed / speed;
        vx *= s;
        vy *= s;
    }
    let now = Instant::now();
    Some(FlingState {
        vx,
        vy,
        last_tick: now,
        started: now,
        last_impact: None,
        did_hard_bounce: false,
    })
}

pub fn step_fling(
    app: &AppHandle,
    st: &mut InnerState,
) -> (Option<MascotLocalPos>, Option<FlingBounceEvent>) {
    let Some(mut f) = st.fling.take() else {
        return (None, None);
    };
    let Some((mut cx, mut cy)) = st.mascot_phys else {
        return (None, None);
    };
    let now = Instant::now();
    let dt = now
        .saturating_duration_since(f.last_tick)
        .as_secs_f64()
        .clamp(0.002, 0.033);
    f.last_tick = now;

    let drag = (-2.35 * dt).exp();
    f.vx *= drag;
    f.vy *= drag;
    cx += f.vx * dt;
    cy += f.vy * dt;

    let mut bounce_evt: Option<FlingBounceEvent> = None;
    let sf = st.scale_factor.max(0.5);

    if let Some(win) = app.get_webview_window("main") {
        let monitor = win
            .monitor_from_point(cx, cy)
            .ok()
            .flatten()
            .or_else(|| win.current_monitor().ok().flatten())
            .or_else(|| app.primary_monitor().ok().flatten());
        if let Some(mon) = monitor {
            let work = mon.work_area();
            let msf = mon.scale_factor().max(0.5);
            let half = st.settings.size * 0.5 * msf + 6.0 * msf;
            let min_x = work.position.x as f64 + half;
            let max_x = (work.position.x + work.size.width as i32) as f64 - half;
            let min_y = work.position.y as f64 + half;
            let max_y = (work.position.y + work.size.height as i32) as f64 - half;

            let mut hit_h = false;
            let mut hit_v = false;
            let mut impact_speed: f64 = 0.0;

            if cx < min_x && f.vx < 0.0 {
                cx = min_x;
                impact_speed = impact_speed.max(f.vx.abs());
                f.vx = -f.vx * 0.56;
                f.vy *= 0.88;
                hit_h = true;
            } else if cx > max_x && f.vx > 0.0 {
                cx = max_x;
                impact_speed = impact_speed.max(f.vx.abs());
                f.vx = -f.vx * 0.56;
                f.vy *= 0.88;
                hit_h = true;
            }

            if cy < min_y && f.vy < 0.0 {
                cy = min_y;
                impact_speed = impact_speed.max(f.vy.abs());
                f.vy = -f.vy * 0.56;
                f.vx *= 0.88;
                hit_v = true;
            } else if cy > max_y && f.vy > 0.0 {
                cy = max_y;
                impact_speed = impact_speed.max(f.vy.abs());
                f.vy = -f.vy * 0.56;
                f.vx *= 0.88;
                hit_v = true;
            }

            if hit_h || hit_v {
                let can_emit = f
                    .last_impact
                    .map(|t| t.elapsed() >= Duration::from_millis(95))
                    .unwrap_or(true);
                if can_emit {
                    f.last_impact = Some(now);
                    let intensity = (impact_speed / (1800.0 * msf)).clamp(0.25, 1.0);
                    let first_hard = !f.did_hard_bounce && intensity >= 0.42;
                    if first_hard {
                        f.did_hard_bounce = true;
                    }
                    bounce_evt = Some(FlingBounceEvent {
                        horizontal: hit_h && !hit_v,
                        intensity,
                        first_hard,
                    });
                }
            }
        }
    }

    st.mascot_phys = Some((cx, cy));
    let local = sync_main_window_position(app, st);

    let speed = f.vx.hypot(f.vy);
    if speed < 65.0 * sf || f.started.elapsed() > Duration::from_millis(2600) {
        st.settings.mascot_x = Some(cx);
        st.settings.mascot_y = Some(cy);
        save_settings(&st.runtime_dir, &st.settings);
        st.fling = None;
    } else {
        st.fling = Some(f);
    }

    (Some(local), bounce_evt)
}
