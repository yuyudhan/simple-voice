// FilePath: crates/sv-storage/src/settings/patch.rs
//! Applying a `SettingsPatch`: every field the UI sent replaces the stored one, normalised on the
//! way in (trimmed strings, canonical language tags, unique app lists) so validation and every
//! reader see one spelling.

use sv_domain::{AppStyle, Settings, SettingsPatch, VocabularyPack};

use super::canonical_tag;

pub(super) fn apply_patch(settings: &mut Settings, patch: SettingsPatch) {
    // Exhaustive destructuring: a new patch field fails to compile until it is handled here.
    let SettingsPatch {
        hold_shortcut,
        toggle_shortcut,
        edit_shortcut,
        escape_cancels,
        microphone,
        languages,
        fallback_language,
        transcription_model,
        transcription_provider,
        groq_whisper_model,
        smart_retry,
        booster_auto_download,
        style,
        category_styles,
        app_styles,
        sounds,
        sound_theme,
        sound_volume,
        mute_while_recording,
        launch_at_login,
        show_bar_always,
        pasted_text_seconds,
        post_processing,
        local_llm_model,
        groq_formatting_model,
        meeting_assistant,
        foreground_context,
        ide_context,
        context_excluded_apps,
        live_transcript,
        meeting_system_audio,
        translation_language,
        show_in_dock,
        theme,
        restore_clipboard,
        max_recording_seconds,
        onboarding_complete,
        check_for_updates,
        skipped_update,
        dictionary_sort,
        learn_from_edits,
        phone_model,
        apple_speech_offline,
        session_minutes,
        keyboard_style,
        full_keyboard,
        keyboard_haptics,
        vocabulary_packs,
    } = patch;

    set_trimmed(&mut settings.hold_shortcut, hold_shortcut);
    set_trimmed(&mut settings.toggle_shortcut, toggle_shortcut);
    set_trimmed(&mut settings.edit_shortcut, edit_shortcut);
    set(&mut settings.escape_cancels, escape_cancels);
    if let Some(microphone) = microphone {
        settings.microphone = microphone
            .map(|name| name.trim().to_owned())
            .filter(|name| !name.is_empty());
    }
    // Stored as the registry's canonical tag so every reader can compare tags exactly.
    if let Some(languages) = languages {
        settings.languages = languages.iter().map(|tag| canonical_tag(tag)).collect();
    }
    if let Some(fallback) = fallback_language {
        settings.fallback_language = canonical_tag(&fallback);
    }
    set_trimmed(&mut settings.transcription_model, transcription_model);
    set(&mut settings.transcription_provider, transcription_provider);
    set_trimmed(&mut settings.groq_whisper_model, groq_whisper_model);
    set(&mut settings.smart_retry, smart_retry);
    set(&mut settings.booster_auto_download, booster_auto_download);
    set(&mut settings.style, style);
    set(&mut settings.category_styles, category_styles);
    if let Some(apps) = app_styles {
        settings.app_styles = clean_app_styles(apps);
    }
    set(&mut settings.sounds, sounds);
    set(&mut settings.sound_theme, sound_theme);
    set(&mut settings.sound_volume, sound_volume);
    set(&mut settings.mute_while_recording, mute_while_recording);
    set(&mut settings.launch_at_login, launch_at_login);
    set(&mut settings.show_bar_always, show_bar_always);
    set(&mut settings.pasted_text_seconds, pasted_text_seconds);
    set(&mut settings.post_processing, post_processing);
    set_trimmed(&mut settings.local_llm_model, local_llm_model);
    set_trimmed(&mut settings.groq_formatting_model, groq_formatting_model);
    set(&mut settings.meeting_assistant, meeting_assistant);
    set(&mut settings.foreground_context, foreground_context);
    set(&mut settings.ide_context, ide_context);
    if let Some(apps) = context_excluded_apps {
        settings.context_excluded_apps = clean_bundle_ids(apps);
    }
    set(&mut settings.live_transcript, live_transcript);
    set(&mut settings.meeting_system_audio, meeting_system_audio);
    if let Some(tag) = translation_language {
        settings.translation_language = canonical_tag(&tag);
    }
    set(&mut settings.show_in_dock, show_in_dock);
    set(&mut settings.theme, theme);
    set(&mut settings.restore_clipboard, restore_clipboard);
    set(&mut settings.max_recording_seconds, max_recording_seconds);
    set(&mut settings.onboarding_complete, onboarding_complete);
    set(&mut settings.check_for_updates, check_for_updates);
    set_trimmed(&mut settings.skipped_update, skipped_update);
    set(&mut settings.dictionary_sort, dictionary_sort);
    set(&mut settings.learn_from_edits, learn_from_edits);
    set_trimmed(&mut settings.phone_model, phone_model);
    set(&mut settings.apple_speech_offline, apple_speech_offline);
    set(&mut settings.session_minutes, session_minutes);
    set(&mut settings.keyboard_style, keyboard_style);
    set(&mut settings.full_keyboard, full_keyboard);
    set(&mut settings.keyboard_haptics, keyboard_haptics);
    if let Some(packs) = vocabulary_packs {
        // One canonical order, so the prompt's pack priority never depends on click order.
        settings.vocabulary_packs = VocabularyPack::ALL
            .into_iter()
            .filter(|pack| packs.contains(pack))
            .collect();
    }
}

/// Trimmed, without blank bundle ids; a later entry for the same app (ignoring case) replaces
/// the earlier one, so the list stays unique.
fn clean_app_styles(apps: Vec<AppStyle>) -> Vec<AppStyle> {
    let mut cleaned: Vec<AppStyle> = Vec::with_capacity(apps.len());
    for app in apps {
        let bundle_id = app.bundle_id.trim().to_owned();
        if bundle_id.is_empty() {
            continue;
        }
        let app = AppStyle {
            app_name: app.app_name.trim().to_owned(),
            bundle_id,
            style: app.style,
        };
        match cleaned
            .iter_mut()
            .find(|kept| kept.bundle_id.eq_ignore_ascii_case(&app.bundle_id))
        {
            Some(kept) => *kept = app,
            None => cleaned.push(app),
        }
    }
    cleaned
}

/// Trimmed, non-blank and unique ignoring case, first spelling kept.
fn clean_bundle_ids(ids: Vec<String>) -> Vec<String> {
    let mut cleaned: Vec<String> = Vec::with_capacity(ids.len());
    for id in ids {
        let id = id.trim();
        if !id.is_empty() && !cleaned.iter().any(|kept| kept.eq_ignore_ascii_case(id)) {
            cleaned.push(id.to_owned());
        }
    }
    cleaned
}

fn set<T>(field: &mut T, value: Option<T>) {
    if let Some(value) = value {
        *field = value;
    }
}

fn set_trimmed(field: &mut String, value: Option<String>) {
    if let Some(value) = value {
        *field = value.trim().to_owned();
    }
}
