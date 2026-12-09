use crate::protocol::unix_now;
use crate::settings::save_settings;
use crate::window_ctrl::{
    open_control_center, open_pet_chat_window, open_pet_shelf_window, set_main_visible,
    sync_main_window_position, AppState, InnerState,
};
use std::sync::{Arc, Mutex};
use tauri::{
    image::Image,
    menu::{CheckMenuItemBuilder, Menu, MenuBuilder, MenuItemBuilder, SubmenuBuilder},
    tray::{TrayIconBuilder, TrayIconEvent},
    AppHandle, Emitter, Manager, Wry,
};
use tauri_plugin_autostart::ManagerExt;

const TRAY_ID: &str = "main-tray";

const SKINS: &[(&str, &str)] = &[
    ("obsidian", "Обсидиан + Титан"),
    ("ceramic", "Матовая керамика"),
    ("copper", "Тёмная медь"),
    ("smoked", "Дымчатый прозрачный"),
];

const EYE_COLORS: &[(&str, &str)] = &[
    ("ice", "Ледяной белый"),
    ("amber", "Янтарный"),
    ("mint", "Мятный"),
    ("lavender", "Лавандовый"),
];

const SIZES: &[(u32, &str)] = &[
    (36, "Крошечная"),
    (66, "Маленькая"),
    (96, "Обычная"),
    (126, "Крупная"),
    (156, "Огромная"),
];

const BASIC_ANIMATIONS: &[(&str, &str)] = &[
    ("wink", "Подмигнуть"),
    ("wave", "Помахать"),
    ("hop", "Подпрыгнуть"),
    ("pirouette", "Пируэт"),
    ("backflip", "Сальто"),
    ("confetti", "Конфетти"),
];

const SIGNATURE_ANIMATIONS: &[(&str, &str)] = &[
    ("skillet", "Блин в полёте"),
    ("comet", "Карманная комета"),
    ("doze", "Клюнула носом"),
    ("heart", "Воздушный поцелуй"),
    ("music", "В наушниках"),
    ("coffee", "Кофе-брейк"),
];

pub fn build_companion_menu(app: &AppHandle, state: &InnerState) -> tauri::Result<Menu<Wry>> {
    let now = unix_now();
    let autostart_on = app.autolaunch().is_enabled().unwrap_or(false);

    let control_item = MenuItemBuilder::with_id("open_control", "Панель управления…").build(app)?;
    let chat_item = MenuItemBuilder::with_id("open_chat", "Открыть чат с Dots").build(app)?;
    let vis_label = if state.settings.visible {
        "Спрятать питомца"
    } else {
        "Показать питомца"
    };
    let vis_item = MenuItemBuilder::with_id("toggle_visibility", vis_label).build(app)?;

    let qt_label = if state.quick_timer_active && !state.quick_timer_formatted.is_empty() {
        format!("Быстрый таймер ({})…", state.quick_timer_formatted)
    } else {
        "Быстрый таймер… (Ctrl+Alt+T)".to_string()
    };
    let qt_item = MenuItemBuilder::with_id("quick_timer", qt_label).build(app)?;
    let clean_kb_item =
        MenuItemBuilder::with_id("clean_keyboard", "Протереть клавиатуру (30с)").build(app)?;

    // Pomodoro submenu
    let pom_title = if state.pomodoro.active {
        let tag = if state.pomodoro.paused {
            "пауза"
        } else {
            &state.pomodoro.short_label
        };
        format!(
            "Помодоро ({tag} {} • {}/{})",
            state.pomodoro.formatted_time,
            state.pomodoro.current_period.max(1),
            state.pomodoro.total_periods.max(1)
        )
    } else {
        format!(
            "Помодоро ({}/{} мин)",
            state.settings.pomodoro.work_minutes, state.settings.pomodoro.break_minutes
        )
    };
    let mut pom_sub = SubmenuBuilder::new(app, pom_title);
    let pom_toggle = MenuItemBuilder::with_id(
        "pom_toggle",
        if state.pomodoro.active { "Стоп" } else { "Старт" },
    )
    .build(app)?;
    pom_sub = pom_sub.item(&pom_toggle);

    if state.pomodoro.active {
        let pom_pause = MenuItemBuilder::with_id(
            "pom_pause",
            if state.pomodoro.paused {
                "Продолжить"
            } else {
                "Пауза"
            },
        )
        .build(app)?;
        let pom_skip = MenuItemBuilder::with_id("pom_skip", "Следующий этап").build(app)?;
        pom_sub = pom_sub.item(&pom_pause).item(&pom_skip);
    }

    let pom_show = CheckMenuItemBuilder::with_id("pom_show_timer", "Показывать таймер")
        .checked(state.settings.pomodoro.show_timer)
        .build(app)?;
    pom_sub = pom_sub.item(&pom_show).separator();

    let mut work_sub = SubmenuBuilder::new(
        app,
        format!("Работа: {} мин", state.settings.pomodoro.work_minutes),
    );
    for m in [15u32, 20, 25, 30] {
        let item = CheckMenuItemBuilder::with_id(format!("pom_work_{m}"), format!("{m} мин"))
            .checked(state.settings.pomodoro.work_minutes == m)
            .build(app)?;
        work_sub = work_sub.item(&item);
    }
    pom_sub = pom_sub.item(&work_sub.build()?);

    let mut brk_sub = SubmenuBuilder::new(
        app,
        format!("Перерыв: {} мин", state.settings.pomodoro.break_minutes),
    );
    for m in [5u32, 10, 15] {
        let item = CheckMenuItemBuilder::with_id(format!("pom_break_{m}"), format!("{m} мин"))
            .checked(state.settings.pomodoro.break_minutes == m)
            .build(app)?;
        brk_sub = brk_sub.item(&item);
    }
    pom_sub = pom_sub.item(&brk_sub.build()?);

    let mut periods_sub = SubmenuBuilder::new(
        app,
        format!("Периодов работы: {}", state.settings.pomodoro.periods),
    );
    for p in [2u32, 3, 4, 6] {
        let item = CheckMenuItemBuilder::with_id(format!("pom_periods_{p}"), format!("{p}"))
            .checked(state.settings.pomodoro.periods == p)
            .build(app)?;
        periods_sub = periods_sub.item(&item);
    }
    pom_sub = pom_sub.item(&periods_sub.build()?);

    let mut lbrk_sub = SubmenuBuilder::new(
        app,
        format!(
            "Большой перерыв: {} мин",
            state.settings.pomodoro.long_break_minutes
        ),
    );
    for m in [15u32, 20, 25, 30] {
        let item = CheckMenuItemBuilder::with_id(format!("pom_long_{m}"), format!("{m} мин"))
            .checked(state.settings.pomodoro.long_break_minutes == m)
            .build(app)?;
        lbrk_sub = lbrk_sub.item(&item);
    }
    pom_sub = pom_sub.item(&lbrk_sub.build()?);
    let pom_menu = pom_sub.build()?;

    // DND submenu
    let dnd_until = state.settings.dnd_until;
    let dnd_active = state.settings.is_dnd_active(now);
    let dnd_title = if dnd_until < 0.0 {
        "Не беспокоить (вкл)".to_string()
    } else if dnd_active {
        let mins = ((dnd_until - now) / 60.0).ceil().max(1.0) as u64;
        format!("Не беспокоить (ещё {mins} мин)")
    } else {
        "Не беспокоить".to_string()
    };
    let dnd_off = CheckMenuItemBuilder::with_id("dnd_off", "Выключено")
        .checked(!dnd_active)
        .build(app)?;
    let dnd_30m = CheckMenuItemBuilder::with_id("dnd_30m", "На 30 минут")
        .checked(dnd_active && dnd_until > 0.0 && (dnd_until - now) <= 1860.0)
        .build(app)?;
    let dnd_1h = CheckMenuItemBuilder::with_id("dnd_1h", "На 1 час")
        .checked(dnd_active && dnd_until > 0.0 && (dnd_until - now) > 1860.0)
        .build(app)?;
    let dnd_forever = CheckMenuItemBuilder::with_id("dnd_forever", "До отмены")
        .checked(dnd_until < 0.0)
        .build(app)?;
    let quiet_calls = CheckMenuItemBuilder::with_id("toggle_quiet_calls", "Тихо на созвонах")
        .checked(state.settings.quiet_calls)
        .build(app)?;
    let dnd_menu = SubmenuBuilder::new(app, dnd_title)
        .item(&dnd_off)
        .item(&dnd_30m)
        .item(&dnd_1h)
        .item(&dnd_forever)
        .separator()
        .item(&quiet_calls)
        .build()?;

    // Card history
    let last_card = MenuItemBuilder::with_id("reopen_last_card", "Последняя карточка")
        .enabled(!state.settings.card_history.is_empty())
        .build(app)?;

    let hist_title = if state.settings.card_history.is_empty() {
        "История карточек".to_string()
    } else {
        format!("История карточек ({})", state.settings.card_history.len())
    };
    let mut hist_sub = SubmenuBuilder::new(app, hist_title);
    if state.settings.card_history.is_empty() {
        let empty = MenuItemBuilder::with_id("hist_empty", "Пока пусто")
            .enabled(false)
            .build(app)?;
        hist_sub = hist_sub.item(&empty);
    } else {
        for (idx, entry) in state.settings.card_history.iter().enumerate() {
            let first = entry.text.lines().next().unwrap_or(&entry.text);
            let clipped: String = if first.chars().count() > 36 {
                let s: String = first.chars().take(35).collect();
                format!("{s}…")
            } else {
                first.to_string()
            };
            let item = MenuItemBuilder::with_id(format!("hist_{idx}"), clipped).build(app)?;
            hist_sub = hist_sub.item(&item);
        }
        let clear_item = MenuItemBuilder::with_id("hist_clear", "Очистить историю").build(app)?;
        hist_sub = hist_sub.separator().item(&clear_item);
    }
    let hist_menu = hist_sub.build()?;

    // Animations submenu
    let mut anim_sub = SubmenuBuilder::new(app, "Анимации");
    for (id, title) in BASIC_ANIMATIONS {
        let item = MenuItemBuilder::with_id(format!("anim_{id}"), *title).build(app)?;
        anim_sub = anim_sub.item(&item);
    }
    anim_sub = anim_sub.separator();
    for (id, title) in SIGNATURE_ANIMATIONS {
        let item = MenuItemBuilder::with_id(format!("anim_{id}"), *title).build(app)?;
        anim_sub = anim_sub.item(&item);
    }
    let anim_menu = anim_sub.build()?;

    // Appearance submenu
    let mut app_sub = SubmenuBuilder::new(app, "Внешность");
    if !state.custom_pets.is_empty() {
        for pet in &state.custom_pets {
            let checked = state.active_custom_pet_id.as_deref() == Some(pet.id.as_str());
            let item = CheckMenuItemBuilder::with_id(format!("cpet_{}", pet.id), format!("✦ {}", pet.name))
                .checked(checked)
                .build(app)?;
            app_sub = app_sub.item(&item);
        }
        app_sub = app_sub.separator();
    }
    for (id, title) in SKINS {
        let item = CheckMenuItemBuilder::with_id(format!("skin_{id}"), *title)
            .checked(state.active_custom_pet_id.is_none() && state.settings.skin == *id)
            .build(app)?;
        app_sub = app_sub.item(&item);
    }
    app_sub = app_sub.separator();
    for (id, title) in EYE_COLORS {
        let item = CheckMenuItemBuilder::with_id(format!("eye_{id}"), format!("Глаза: {title}"))
            .checked(state.settings.eye_color == *id)
            .build(app)?;
        app_sub = app_sub.item(&item);
    }
    let appearance_menu = app_sub.build()?;

    // Size submenu
    let mut size_sub = SubmenuBuilder::new(app, "Размер");
    for (sz, label) in SIZES {
        let item = CheckMenuItemBuilder::with_id(format!("size_{sz}"), *label)
            .checked((state.settings.size - *sz as f64).abs() < 1.0)
            .build(app)?;
        size_sub = size_sub.item(&item);
    }
    let size_menu = size_sub.build()?;

    let autostart_item = CheckMenuItemBuilder::with_id("toggle_autostart", "Автозапуск")
        .checked(autostart_on)
        .build(app)?;
    let quit_item = MenuItemBuilder::with_id("quit", "Выйти").build(app)?;

    let mut root = MenuBuilder::new(app).item(&control_item);
    let ask_item = MenuItemBuilder::with_id("open_ai_ask", "Спроси Пикси… (Ctrl+Alt+Space)").build(app)?;
    let voice_ask_item = MenuItemBuilder::with_id("open_ai_voice", "Голосовой запрос (Ctrl+Alt+V)").build(app)?;
    let clip_ask_item = MenuItemBuilder::with_id("open_ai_clipboard", "Разобрать буфер (Ctrl+Alt+E)").build(app)?;
    root = root
        .item(&ask_item)
        .item(&voice_ask_item)
        .item(&clip_ask_item);
    if state.settings.dots_enabled {
        root = root.item(&chat_item);
    }
    if state.settings.pet_link_enabled {
        let pet_chat_item = MenuItemBuilder::with_id("open_pet_chat", "Мини-чат питомцев…").build(app)?;
        root = root.item(&pet_chat_item);
    }
    let shelf_item = MenuItemBuilder::with_id("open_pet_shelf", "Кармашек…").build(app)?;
    root = root
        .item(&shelf_item)
        .item(&vis_item)
        .separator()
        .item(&qt_item)
        .item(&clean_kb_item);

    if state.settings.dots_enabled && state.is_working {
        let reset_work =
            MenuItemBuilder::with_id("reset_working", "Сбросить статус «В работе»").build(app)?;
        root = root.item(&reset_work);
    }

    root.separator()
        .item(&pom_menu)
        .item(&dnd_menu)
        .separator()
        .item(&last_card)
        .item(&hist_menu)
        .separator()
        .item(&anim_menu)
        .item(&appearance_menu)
        .item(&size_menu)
        .item(&autostart_item)
        .separator()
        .item(&quit_item)
        .build()
}

pub fn refresh_tray(app: &AppHandle, inner: &Arc<Mutex<InnerState>>) {
    let Some(tray) = app.tray_by_id(TRAY_ID) else {
        return;
    };
    let (menu_opt, tooltip) = {
        let Ok(st) = inner.lock() else {
            return;
        };
        let name = st.settings.display_name().to_string();
        let now = unix_now();
        let tip = if st.settings.is_dnd_active(now) {
            format!("{name} · Не беспокоить")
        } else if st.is_working {
            match &st.working_status {
                Some(s) if !s.is_empty() => format!("{name} · {s}"),
                _ => format!("{name} · В работе"),
            }
        } else if !st.settings.visible {
            format!("{name} (спрятан)")
        } else {
            name
        };
        let m = build_companion_menu(app, &st).ok();
        (m, tip)
    };
    if let Some(m) = menu_opt {
        let _ = tray.set_menu(Some(m));
    }
    let _ = tray.set_tooltip(Some(tooltip));
}

pub fn setup_tray(app: &AppHandle, inner: &Arc<Mutex<InnerState>>) -> tauri::Result<()> {
    let menu = {
        let st = inner.lock().map_err(|_| tauri::Error::AssetNotFound("state lock".into()))?;
        build_companion_menu(app, &st)?
    };
    let icon = Image::from_bytes(include_bytes!("../icons/tray.png"))?;

    TrayIconBuilder::with_id(TRAY_ID)
        .icon(icon)
        .menu(&menu)
        .show_menu_on_left_click(true)
        .tooltip("Dots")
        .on_tray_icon_event(|_tray, _event: TrayIconEvent| {})
        .build(app)?;

    refresh_tray(app, inner);
    Ok(())
}

pub fn handle_menu_action(app: &AppHandle, id: &str) {
    let state = app.state::<AppState>();
    match id {
        "quit" => {
            app.exit(0);
        }
        "open_control" => {
            open_control_center(app);
        }
        "open_ai_ask" => {
            crate::window_ctrl::open_ai_ask_window(
                app,
                crate::ai_brain::AIAskLaunchPayload {
                    mode: "plain".to_string(),
                    text: None,
                    source_label: None,
                    shelf_item_json: None,
                },
            );
        }
        "open_ai_voice" => {
            crate::window_ctrl::open_ai_ask_window(
                app,
                crate::ai_brain::AIAskLaunchPayload {
                    mode: "voice".to_string(),
                    text: None,
                    source_label: None,
                    shelf_item_json: None,
                },
            );
        }
        "open_ai_clipboard" => {
            let clip = crate::ai_brain::ai_read_clipboard_text();
            crate::window_ctrl::open_ai_ask_window(
                app,
                crate::ai_brain::AIAskLaunchPayload {
                    mode: "clipboard".to_string(),
                    text: clip,
                    source_label: Some("Буфер обмена".to_string()),
                    shelf_item_json: None,
                },
            );
        }
        "open_pet_chat" => {
            open_pet_chat_window(app);
        }
        "open_pet_shelf" => {
            open_pet_shelf_window(app);
        }
        "open_chat" => {
            if let Ok(settings) = state.inner.lock().map(|s| s.settings.clone()) {
                let _ = crate::open_chat_with_settings(app, &settings);
            }
        }
        "toggle_visibility" => {
            let next = state
                .inner
                .lock()
                .map(|s| !s.settings.visible)
                .unwrap_or(true);
            set_main_visible(app, &state.inner, next);
            refresh_tray(app, &state.inner);
        }
        "quick_timer" => {
            set_main_visible(app, &state.inner, true);
            let _ = app.emit("companion://action", serde_json::json!({ "type": "toggleQuickTimer" }));
        }
        "clean_keyboard" => {
            crate::clean_mode::start_clean_mode(app.clone(), 30);
        }
        "reset_working" => {
            if let Ok(mut st) = state.inner.lock() {
                st.is_working = false;
                st.working_status = None;
            }
            let _ = app.emit("companion://action", serde_json::json!({ "type": "stopWorking" }));
            refresh_tray(app, &state.inner);
        }
        "pom_toggle" => {
            let _ = app.emit("companion://action", serde_json::json!({ "type": "pomodoroToggle" }));
        }
        "pom_pause" => {
            let _ = app.emit("companion://action", serde_json::json!({ "type": "pomodoroPause" }));
        }
        "pom_skip" => {
            let _ = app.emit("companion://action", serde_json::json!({ "type": "pomodoroSkip" }));
        }
        "pom_show_timer" => {
            if let Ok(mut st) = state.inner.lock() {
                st.settings.pomodoro.show_timer = !st.settings.pomodoro.show_timer;
                save_settings(&st.runtime_dir, &st.settings);
            }
            let _ = app.emit("companion://settings-updated", ());
            refresh_tray(app, &state.inner);
        }
        "dnd_off" | "dnd_30m" | "dnd_1h" | "dnd_forever" => {
            let until = match id {
                "dnd_30m" => unix_now() + 1800.0,
                "dnd_1h" => unix_now() + 3600.0,
                "dnd_forever" => -1.0,
                _ => 0.0,
            };
            if let Ok(mut st) = state.inner.lock() {
                st.settings.dnd_until = until;
                save_settings(&st.runtime_dir, &st.settings);
            }
            let _ = app.emit("companion://settings-updated", ());
            refresh_tray(app, &state.inner);
        }
        "toggle_quiet_calls" => {
            if let Ok(mut st) = state.inner.lock() {
                st.settings.quiet_calls = !st.settings.quiet_calls;
                save_settings(&st.runtime_dir, &st.settings);
            }
            let _ = app.emit("companion://settings-updated", ());
            refresh_tray(app, &state.inner);
        }
        "reopen_last_card" => {
            set_main_visible(app, &state.inner, true);
            let _ = app.emit("companion://action", serde_json::json!({ "type": "reopenHistory", "index": 0 }));
        }
        "hist_clear" => {
            if let Ok(mut st) = state.inner.lock() {
                st.settings.card_history.clear();
                save_settings(&st.runtime_dir, &st.settings);
            }
            let _ = app.emit("companion://settings-updated", ());
            refresh_tray(app, &state.inner);
        }
        "toggle_autostart" => {
            let auto = app.autolaunch();
            if auto.is_enabled().unwrap_or(false) {
                let _ = auto.disable();
            } else {
                let _ = auto.enable();
            }
            let _ = app.emit("companion://settings-updated", ());
            refresh_tray(app, &state.inner);
        }
        _ => {
            if let Some(effect) = id.strip_prefix("anim_") {
                set_main_visible(app, &state.inner, true);
                let _ = app.emit("companion://action", serde_json::json!({ "type": "animate", "effect": effect }));
            } else if let Some(pet_id) = id.strip_prefix("cpet_") {
                if let Ok(mut st) = state.inner.lock() {
                    st.active_custom_pet_id = Some(pet_id.to_string());
                }
                let _ = app.emit("companion://action", serde_json::json!({ "type": "selectCustomPet", "id": pet_id }));
                refresh_tray(app, &state.inner);
            } else if let Some(skin) = id.strip_prefix("skin_") {
                if let Ok(mut st) = state.inner.lock() {
                    st.active_custom_pet_id = None;
                    st.settings.skin = skin.to_string();
                    save_settings(&st.runtime_dir, &st.settings);
                }
                let _ = app.emit("companion://action", serde_json::json!({ "type": "selectCustomPet", "id": serde_json::Value::Null }));
                let _ = app.emit("companion://settings-updated", ());
                refresh_tray(app, &state.inner);
            } else if let Some(eye) = id.strip_prefix("eye_") {
                if let Ok(mut st) = state.inner.lock() {
                    st.settings.eye_color = eye.to_string();
                    save_settings(&st.runtime_dir, &st.settings);
                }
                let _ = app.emit("companion://settings-updated", ());
                refresh_tray(app, &state.inner);
            } else if let Some(raw_sz) = id.strip_prefix("size_") {
                if let Ok(sz) = raw_sz.parse::<f64>() {
                    if let Ok(mut st) = state.inner.lock() {
                        st.settings.size = sz;
                        save_settings(&st.runtime_dir, &st.settings);
                        let local = sync_main_window_position(app, &mut st);
                        let _ = app.emit("companion://mascot-pos", local);
                    }
                    let _ = app.emit("companion://settings-updated", ());
                    refresh_tray(app, &state.inner);
                }
            } else if let Some(raw_idx) = id.strip_prefix("hist_") {
                if let Ok(idx) = raw_idx.parse::<usize>() {
                    set_main_visible(app, &state.inner, true);
                    let _ = app.emit("companion://action", serde_json::json!({ "type": "reopenHistory", "index": idx }));
                }
            } else if let Some(raw_m) = id.strip_prefix("pom_work_") {
                if let Ok(m) = raw_m.parse::<u32>() {
                    if let Ok(mut st) = state.inner.lock() {
                        st.settings.pomodoro.work_minutes = m;
                        save_settings(&st.runtime_dir, &st.settings);
                    }
                    let _ = app.emit("companion://settings-updated", ());
                    refresh_tray(app, &state.inner);
                }
            } else if let Some(raw_m) = id.strip_prefix("pom_break_") {
                if let Ok(m) = raw_m.parse::<u32>() {
                    if let Ok(mut st) = state.inner.lock() {
                        st.settings.pomodoro.break_minutes = m;
                        save_settings(&st.runtime_dir, &st.settings);
                    }
                    let _ = app.emit("companion://settings-updated", ());
                    refresh_tray(app, &state.inner);
                }
            } else if let Some(raw_p) = id.strip_prefix("pom_periods_") {
                if let Ok(p) = raw_p.parse::<u32>() {
                    if let Ok(mut st) = state.inner.lock() {
                        st.settings.pomodoro.periods = p;
                        save_settings(&st.runtime_dir, &st.settings);
                    }
                    let _ = app.emit("companion://settings-updated", ());
                    refresh_tray(app, &state.inner);
                }
            } else if let Some(raw_m) = id.strip_prefix("pom_long_") {
                if let Ok(m) = raw_m.parse::<u32>() {
                    if let Ok(mut st) = state.inner.lock() {
                        st.settings.pomodoro.long_break_minutes = m;
                        save_settings(&st.runtime_dir, &st.settings);
                    }
                    let _ = app.emit("companion://settings-updated", ());
                    refresh_tray(app, &state.inner);
                }
            }
        }
    }
}
