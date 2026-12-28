//! Global Windows keyboard shortcuts (mapped from macOS `CineInsightMacApp.swift` Cmd -> Ctrl).
//! Received via `iced::keyboard::listen()`, which only fires on `Status::Ignored` events so
//! typing and CJK IME composition inside `TextInput` widgets are never intercepted.

use cineinsight_ui::AppSection;
use iced::keyboard::{self, key::Named, Key};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ShortcutAction {
    Quit,
    QuickSearch,
    RefreshCurrentView,
    TriggerQuickScan,
    ToggleAppearance,
    OpenSettings,
    SwitchSection(AppSection),
    DismissTopLayer,
}

/// Evaluates global Windows keyboard shortcuts (`Ctrl+...`, `Ctrl+Shift+...`, `Escape`).
pub fn match_global_shortcut(event: &keyboard::Event) -> Option<ShortcutAction> {
    let keyboard::Event::KeyPressed { key, modifiers, .. } = event else {
        return None;
    };

    if matches!(key, Key::Named(Named::Escape)) && modifiers.is_empty() {
        return Some(ShortcutAction::DismissTopLayer);
    }

    // Accept Ctrl (Windows/Linux primary) or Logo (macOS local dev convenience).
    let primary = modifiers.control() || modifiers.logo();
    if !primary || modifiers.alt() {
        return None;
    }

    let shift = modifiers.shift();
    let Key::Character(ch) = key else {
        return None;
    };
    let lower = ch.as_str().to_ascii_lowercase();

    match (shift, lower.as_str()) {
        (false, "q") => Some(ShortcutAction::Quit),
        (false, "f") => Some(ShortcutAction::QuickSearch),
        (false, "r") => Some(ShortcutAction::RefreshCurrentView),
        (false, ",") => Some(ShortcutAction::OpenSettings),
        (true, "s") => Some(ShortcutAction::TriggerQuickScan),
        (true, "l") => Some(ShortcutAction::ToggleAppearance),
        (false, "1") => Some(ShortcutAction::SwitchSection(AppSection::Home)),
        (false, "2") => Some(ShortcutAction::SwitchSection(AppSection::Library)),
        (false, "3") => Some(ShortcutAction::SwitchSection(AppSection::Photos)),
        (false, "4") => Some(ShortcutAction::SwitchSection(AppSection::Explore)),
        (false, "5") => Some(ShortcutAction::SwitchSection(
            AppSection::PeopleCollections,
        )),
        (false, "6") => Some(ShortcutAction::SwitchSection(
            AppSection::DiscoverDownloads,
        )),
        (false, "7") => Some(ShortcutAction::SwitchSection(AppSection::InboxTasks)),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use iced::keyboard::{Location, Modifiers};

    fn pressed(key: Key, modifiers: Modifiers) -> keyboard::Event {
        keyboard::Event::KeyPressed {
            key: key.clone(),
            modified_key: key,
            physical_key: keyboard::key::Physical::Unidentified(
                keyboard::key::NativeCode::Unidentified,
            ),
            location: Location::Standard,
            modifiers,
            text: None,
            repeat: false,
        }
    }

    #[test]
    fn maps_all_windows_ctrl_shortcuts() {
        assert_eq!(
            match_global_shortcut(&pressed(Key::Character("q".into()), Modifiers::CTRL)),
            Some(ShortcutAction::Quit)
        );
        assert_eq!(
            match_global_shortcut(&pressed(Key::Character("f".into()), Modifiers::CTRL)),
            Some(ShortcutAction::QuickSearch)
        );
        assert_eq!(
            match_global_shortcut(&pressed(Key::Character("r".into()), Modifiers::CTRL)),
            Some(ShortcutAction::RefreshCurrentView)
        );
        assert_eq!(
            match_global_shortcut(&pressed(Key::Character(",".into()), Modifiers::CTRL)),
            Some(ShortcutAction::OpenSettings)
        );
        assert_eq!(
            match_global_shortcut(&pressed(
                Key::Character("S".into()),
                Modifiers::CTRL | Modifiers::SHIFT
            )),
            Some(ShortcutAction::TriggerQuickScan)
        );
        assert_eq!(
            match_global_shortcut(&pressed(
                Key::Character("L".into()),
                Modifiers::CTRL | Modifiers::SHIFT
            )),
            Some(ShortcutAction::ToggleAppearance)
        );
        assert_eq!(
            match_global_shortcut(&pressed(Key::Character("1".into()), Modifiers::CTRL)),
            Some(ShortcutAction::SwitchSection(AppSection::Home))
        );
        assert_eq!(
            match_global_shortcut(&pressed(Key::Character("7".into()), Modifiers::CTRL)),
            Some(ShortcutAction::SwitchSection(AppSection::InboxTasks))
        );
        assert_eq!(
            match_global_shortcut(&pressed(Key::Named(Named::Escape), Modifiers::empty())),
            Some(ShortcutAction::DismissTopLayer)
        );
    }

    #[test]
    fn ignores_plain_characters_and_alt_combos() {
        assert_eq!(
            match_global_shortcut(&pressed(Key::Character("f".into()), Modifiers::empty())),
            None
        );
        assert_eq!(
            match_global_shortcut(&pressed(
                Key::Character("f".into()),
                Modifiers::CTRL | Modifiers::ALT
            )),
            None
        );
    }
}
