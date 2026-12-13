-- FilePath: crates/sv-storage/migrations/0015_drop_fallback_language.sql
-- The Fallback language setting is gone: only Groq used it, to transcribe again a recording
-- whose detected language was not one of the dictation languages, and Groq now picks that
-- language from them (`sv_domain::languages::rerun_language`). The old row is deleted so it
-- is not logged as an unknown setting on every launch.

DELETE FROM settings WHERE key = 'fallbackLanguage';
