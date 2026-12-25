use serde::{Deserialize, Serialize};
use std::fmt;

pub const PROTOCOL_VERSION: u32 = 4;
pub const MAXIMUM_MESSAGE_BYTES: usize = 262144;

/// 待つ時間と，返事の遅れを許す数(schema.json の timing)
pub mod timing {
    pub const KEY_RESPONSE_MILLISECONDS: u64 = 50;
    pub const CONVERSION_RESPONSE_MILLISECONDS: u64 = 250;
    pub const RECONNECT_MILLISECONDS: u64 = 2000;
    pub const ENGINE_STALL_MILLISECONDS: u64 = 10000;
    pub const MAXIMUM_LATE_KEYS: usize = 16;
}

const REDACTED: &str = "<伏せた>";

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum InputMode {
    Japanese,
    Direct,
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct Modifiers {
    pub shift: bool,
    pub control: bool,
    pub alt: bool,
}

impl fmt::Debug for Modifiers {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Modifiers")
            .field("shift", &self.shift)
            .field("control", &self.control)
            .field("alt", &self.alt)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum Key {
    Character {
        text: String,
    },
    Space,
    Enter,
    Backspace,
    Delete,
    Escape,
    Tab,
    Up,
    Down,
    Left,
    Right,
    Home,
    End,
    PageUp,
    PageDown,
    Eisu,
    Kana,
    Yen,
    Function {
        number: u8,
    },
    HankakuZenkaku,
    Henkan,
    Muhenkan,
    LeftAlt,
    RightAlt,
    CapsLock,
}

impl fmt::Debug for Key {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Character { .. } => f
                .debug_struct("Character")
                .field("text", &REDACTED)
                .finish(),
            Self::Space => f.write_str("Space"),
            Self::Enter => f.write_str("Enter"),
            Self::Backspace => f.write_str("Backspace"),
            Self::Delete => f.write_str("Delete"),
            Self::Escape => f.write_str("Escape"),
            Self::Tab => f.write_str("Tab"),
            Self::Up => f.write_str("Up"),
            Self::Down => f.write_str("Down"),
            Self::Left => f.write_str("Left"),
            Self::Right => f.write_str("Right"),
            Self::Home => f.write_str("Home"),
            Self::End => f.write_str("End"),
            Self::PageUp => f.write_str("PageUp"),
            Self::PageDown => f.write_str("PageDown"),
            Self::Eisu => f.write_str("Eisu"),
            Self::Kana => f.write_str("Kana"),
            Self::Yen => f.write_str("Yen"),
            Self::Function { number, .. } => f
                .debug_struct("Function")
                .field("number", number)
                .finish(),
            Self::HankakuZenkaku => f.write_str("HankakuZenkaku"),
            Self::Henkan => f.write_str("Henkan"),
            Self::Muhenkan => f.write_str("Muhenkan"),
            Self::LeftAlt => f.write_str("LeftAlt"),
            Self::RightAlt => f.write_str("RightAlt"),
            Self::CapsLock => f.write_str("CapsLock"),
        }
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct KeyInput {
    pub key: Key,
    pub modifiers: Modifiers,
    #[serde(rename = "keyLabel")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub key_label: Option<String>,
    #[serde(rename = "isKeypad")]
    pub is_keypad: bool,
    #[serde(rename = "pressedAt")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub pressed_at: Option<u32>,
    #[serde(rename = "isRepeat")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub is_repeat: Option<bool>,
    #[serde(rename = "setsMode")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub sets_mode: Option<InputMode>,
}

impl fmt::Debug for KeyInput {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("KeyInput")
            .field("key", &self.key)
            .field("modifiers", &self.modifiers)
            .field("keyLabel", &REDACTED)
            .field("isKeypad", &self.is_keypad)
            .field("pressedAt", &self.pressed_at)
            .field("isRepeat", &self.is_repeat)
            .field("setsMode", &self.sets_mode)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct KeyChord {
    pub key: Key,
    pub modifiers: Modifiers,
}

impl fmt::Debug for KeyChord {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("KeyChord")
            .field("key", &self.key)
            .field("modifiers", &self.modifiers)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct Rect {
    pub x: i32,
    pub y: i32,
    pub width: i32,
    pub height: i32,
}

impl fmt::Debug for Rect {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Rect")
            .field("x", &self.x)
            .field("y", &self.y)
            .field("width", &self.width)
            .field("height", &self.height)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct TargetInfo {
    #[serde(rename = "windowClass")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub window_class: Option<String>,
    #[serde(rename = "hasContext")]
    pub has_context: bool,
    #[serde(rename = "keyboardDisabled")]
    pub keyboard_disabled: bool,
    #[serde(rename = "emptyContext")]
    pub empty_context: bool,
    #[serde(rename = "dynamicFlags")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub dynamic_flags: Option<u32>,
    #[serde(rename = "staticFlags")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub static_flags: Option<u32>,
    #[serde(rename = "activeFlags")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub active_flags: Option<u32>,
    #[serde(rename = "exclusiveFullScreen")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub exclusive_full_screen: Option<bool>,
}

impl fmt::Debug for TargetInfo {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("TargetInfo")
            .field("windowClass", &REDACTED)
            .field("hasContext", &self.has_context)
            .field("keyboardDisabled", &self.keyboard_disabled)
            .field("emptyContext", &self.empty_context)
            .field("dynamicFlags", &self.dynamic_flags)
            .field("staticFlags", &self.static_flags)
            .field("activeFlags", &self.active_flags)
            .field("exclusiveFullScreen", &self.exclusive_full_screen)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct TargetEntry {
    #[serde(rename = "applicationId")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub application_id: Option<String>,
    pub target: TargetInfo,
}

impl fmt::Debug for TargetEntry {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("TargetEntry")
            .field("applicationId", &REDACTED)
            .field("target", &self.target)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct FieldContext {
    #[serde(rename = "applicationId")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub application_id: Option<String>,
    #[serde(rename = "isSecure")]
    pub is_secure: bool,
    #[serde(rename = "precedingText")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub preceding_text: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub caret: Option<Rect>,
    #[serde(rename = "canReplacePrecedingText")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub can_replace_preceding_text: Option<bool>,
    #[serde(rename = "canShowMenu")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub can_show_menu: Option<bool>,
    #[serde(rename = "canSendKeys")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub can_send_keys: Option<bool>,
    #[serde(rename = "canRequestWordRegistration")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub can_request_word_registration: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub target: Option<TargetInfo>,
    #[serde(rename = "isPrivate")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub is_private: Option<bool>,
    #[serde(rename = "appDrawsCandidates")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub app_draws_candidates: Option<bool>,
    #[serde(rename = "windowId")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub window_id: Option<String>,
}

impl fmt::Debug for FieldContext {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("FieldContext")
            .field("applicationId", &REDACTED)
            .field("isSecure", &self.is_secure)
            .field("precedingText", &REDACTED)
            .field("caret", &self.caret)
            .field("canReplacePrecedingText", &self.can_replace_preceding_text)
            .field("canShowMenu", &self.can_show_menu)
            .field("canSendKeys", &self.can_send_keys)
            .field("canRequestWordRegistration", &self.can_request_word_registration)
            .field("target", &self.target)
            .field("isPrivate", &self.is_private)
            .field("appDrawsCandidates", &self.app_draws_candidates)
            .field("windowId", &REDACTED)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct SessionState {
    pub mode: InputMode,
    #[serde(rename = "isComposing")]
    pub is_composing: bool,
    #[serde(rename = "consumedKeys")]
    pub consumed_keys: Vec<KeyChord>,
    #[serde(rename = "wakeAfterMilliseconds")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub wake_after_milliseconds: Option<u32>,
    #[serde(rename = "precedingTextLength")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub preceding_text_length: Option<u32>,
    #[serde(rename = "keyboardLayout")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub keyboard_layout: Option<String>,
    #[serde(rename = "directAfterKeys")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub direct_after_keys: Option<Vec<KeyChord>>,
    #[serde(rename = "wantsKeyReleases")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub wants_key_releases: Option<bool>,
    #[serde(rename = "soloKeys")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub solo_keys: Option<Vec<Key>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub candidates: Option<AppCandidates>,
    #[serde(rename = "passesUnlistedKeys")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub passes_unlisted_keys: Option<bool>,
    #[serde(rename = "consumesOnlyLetters")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub consumes_only_letters: Option<bool>,
}

impl fmt::Debug for SessionState {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("SessionState")
            .field("mode", &self.mode)
            .field("isComposing", &self.is_composing)
            .field("consumedKeys", &self.consumed_keys)
            .field("wakeAfterMilliseconds", &self.wake_after_milliseconds)
            .field("precedingTextLength", &self.preceding_text_length)
            .field("keyboardLayout", &REDACTED)
            .field("directAfterKeys", &self.direct_after_keys)
            .field("wantsKeyReleases", &self.wants_key_releases)
            .field("soloKeys", &self.solo_keys)
            .field("candidates", &self.candidates)
            .field("passesUnlistedKeys", &self.passes_unlisted_keys)
            .field("consumesOnlyLetters", &self.consumes_only_letters)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct AppCandidates {
    pub texts: Vec<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub selected: Option<u32>,
}

impl fmt::Debug for AppCandidates {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("AppCandidates")
            .field("texts", &REDACTED)
            .field("selected", &self.selected)
            .finish()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum TextStyle {
    Reading,
    Converted,
    Focused,
    Correction,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum TextMark {
    Disputed,
    Agreed,
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct TextSegment {
    pub text: String,
    pub style: TextStyle,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mark: Option<TextMark>,
}

impl fmt::Debug for TextSegment {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("TextSegment")
            .field("text", &REDACTED)
            .field("style", &self.style)
            .field("mark", &self.mark)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "camelCase")]
pub enum EditOperation {
    Commit {
        text: String,
    },
    SetComposition {
        segments: Vec<TextSegment>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        caret: Option<u32>,
        #[serde(rename = "panelAnchor")]
        #[serde(default, skip_serializing_if = "Option::is_none")]
        panel_anchor: Option<u32>,
        #[serde(rename = "replacedLength")]
        #[serde(default, skip_serializing_if = "Option::is_none")]
        replaced_length: Option<u32>,
    },
    SelectMode {
        mode: InputMode,
    },
    RequestReconversion {
        #[serde(rename = "maximumLength")]
        maximum_length: u32,
    },
    RequestWordRegistration {
        #[serde(rename = "maximumLength")]
        maximum_length: u32,
    },
    ShowMenu,
    SendKey {
        key: Key,
        modifiers: Modifiers,
    },
}

impl fmt::Debug for EditOperation {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Commit { .. } => f
                .debug_struct("Commit")
                .field("text", &REDACTED)
                .finish(),
            Self::SetComposition { segments, caret, panel_anchor, replaced_length, .. } => f
                .debug_struct("SetComposition")
                .field("segments", segments)
                .field("caret", caret)
                .field("panelAnchor", panel_anchor)
                .field("replacedLength", replaced_length)
                .finish(),
            Self::SelectMode { mode, .. } => f
                .debug_struct("SelectMode")
                .field("mode", mode)
                .finish(),
            Self::RequestReconversion { maximum_length, .. } => f
                .debug_struct("RequestReconversion")
                .field("maximumLength", maximum_length)
                .finish(),
            Self::RequestWordRegistration { maximum_length, .. } => f
                .debug_struct("RequestWordRegistration")
                .field("maximumLength", maximum_length)
                .finish(),
            Self::ShowMenu => f.write_str("ShowMenu"),
            Self::SendKey { key, modifiers, .. } => f
                .debug_struct("SendKey")
                .field("key", key)
                .field("modifiers", modifiers)
                .finish(),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ErrorCode {
    UnsupportedVersion,
    UnknownSession,
    TooManySessions,
    Malformed,
    TooLarge,
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct SettingsSnapshot {
    pub theme: String,
    #[serde(rename = "inputStyle")]
    pub input_style: String,
    #[serde(rename = "liveConversion")]
    pub live_conversion: bool,
    #[serde(rename = "showsModeIndicator")]
    pub shows_mode_indicator: bool,
    #[serde(rename = "showsKeyHints")]
    pub shows_key_hints: bool,
    #[serde(rename = "candidateFontSize")]
    pub candidate_font_size: f64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub handwriting: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub palette: Option<bool>,
    #[serde(rename = "learningPaused")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub learning_paused: Option<bool>,
}

impl fmt::Debug for SettingsSnapshot {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("SettingsSnapshot")
            .field("theme", &REDACTED)
            .field("inputStyle", &REDACTED)
            .field("liveConversion", &self.live_conversion)
            .field("showsModeIndicator", &self.shows_mode_indicator)
            .field("showsKeyHints", &self.shows_key_hints)
            .field("candidateFontSize", &self.candidate_font_size)
            .field("handwriting", &self.handwriting)
            .field("palette", &self.palette)
            .field("learningPaused", &self.learning_paused)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "camelCase")]
pub enum MenuCommand {
    ToggleLiveConversion,
    OpenSettings,
    OpenUserDictionary,
    ToggleLearningPause,
}

impl fmt::Debug for MenuCommand {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::ToggleLiveConversion => f.write_str("ToggleLiveConversion"),
            Self::OpenSettings => f.write_str("OpenSettings"),
            Self::OpenUserDictionary => f.write_str("OpenUserDictionary"),
            Self::ToggleLearningPause => f.write_str("ToggleLearningPause"),
        }
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "camelCase")]
pub enum PointerTarget {
    Segment {
        index: u32,
    },
    Alternative {
        index: u32,
    },
    Variant {
        index: u32,
    },
    Entry {
        index: u32,
    },
    ListVariant {
        index: u32,
    },
    Comment {
        index: u32,
    },
}

impl fmt::Debug for PointerTarget {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Segment { index, .. } => f
                .debug_struct("Segment")
                .field("index", index)
                .finish(),
            Self::Alternative { index, .. } => f
                .debug_struct("Alternative")
                .field("index", index)
                .finish(),
            Self::Variant { index, .. } => f
                .debug_struct("Variant")
                .field("index", index)
                .finish(),
            Self::Entry { index, .. } => f
                .debug_struct("Entry")
                .field("index", index)
                .finish(),
            Self::ListVariant { index, .. } => f
                .debug_struct("ListVariant")
                .field("index", index)
                .finish(),
            Self::Comment { index, .. } => f
                .debug_struct("Comment")
                .field("index", index)
                .finish(),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum RuleList {
    CorrectionRules,
    Exceptions,
    EnglishWords,
    JapaneseWords,
    Romaji,
    RomajiTable,
    SymbolSequences,
    SymbolReadings,
    SymbolKeys,
    EnglishTerms,
    HiddenPredictions,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum SyncProblem {
    Failed,
    Unreadable,
    FolderUnavailable,
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct SyncGroupState {
    pub group: String,
    pub scope: String,
    pub fields: Vec<String>,
}

impl fmt::Debug for SyncGroupState {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("SyncGroupState")
            .field("group", &REDACTED)
            .field("scope", &REDACTED)
            .field("fields", &REDACTED)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct SyncStatus {
    #[serde(rename = "isEnabled")]
    pub is_enabled: bool,
    #[serde(rename = "folderPath")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub folder_path: Option<String>,
    #[serde(rename = "folderName")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub folder_name: Option<String>,
    pub groups: Vec<SyncGroupState>,
    #[serde(rename = "localFields")]
    pub local_fields: Vec<String>,
    #[serde(rename = "lastSyncedAt")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub last_synced_at: Option<String>,
    #[serde(rename = "isSyncing")]
    pub is_syncing: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub problem: Option<SyncProblem>,
}

impl fmt::Debug for SyncStatus {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("SyncStatus")
            .field("isEnabled", &self.is_enabled)
            .field("folderPath", &REDACTED)
            .field("folderName", &REDACTED)
            .field("groups", &self.groups)
            .field("localFields", &REDACTED)
            .field("lastSyncedAt", &REDACTED)
            .field("isSyncing", &self.is_syncing)
            .field("problem", &self.problem)
            .finish()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum LinkedDictionaryFailure {
    InvalidPath,
    Missing,
    Unreadable,
    TooLarge,
    TooManyEntries,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum LinkedDictionaryEditFailure {
    InvalidPath,
    AlreadyLinked,
    TooMany,
    UnknownDictionary,
    WriteFailed,
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct LinkedDictionaryInfo {
    pub id: String,
    pub path: String,
    #[serde(rename = "isEnabled")]
    pub is_enabled: bool,
    #[serde(rename = "entryCount")]
    pub entry_count: u32,
    #[serde(rename = "skippedLineCount")]
    pub skipped_line_count: u32,
    #[serde(rename = "lastReadAt")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub last_read_at: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub failure: Option<LinkedDictionaryFailure>,
}

impl fmt::Debug for LinkedDictionaryInfo {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("LinkedDictionaryInfo")
            .field("id", &REDACTED)
            .field("path", &REDACTED)
            .field("isEnabled", &self.is_enabled)
            .field("entryCount", &self.entry_count)
            .field("skippedLineCount", &self.skipped_line_count)
            .field("lastReadAt", &REDACTED)
            .field("failure", &self.failure)
            .finish()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ImportKind {
    UserDictionary,
    Dictionary,
    Association,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ImportFormat {
    TabSeparated,
    CommaSeparated,
    Skk,
    PropertyList,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ImportColumn {
    Reading,
    Word,
    WordClass,
    Comment,
    Meaning,
    Words,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ImportRowStatus {
    Ok,
    DefaultedWordClass,
    Unreadable,
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct ImportPreviewRow {
    pub line: u32,
    pub cells: Vec<String>,
    pub status: ImportRowStatus,
}

impl fmt::Debug for ImportPreviewRow {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("ImportPreviewRow")
            .field("line", &self.line)
            .field("cells", &REDACTED)
            .field("status", &self.status)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct ImportPreview {
    pub format: ImportFormat,
    pub columns: Vec<ImportColumn>,
    pub rows: Vec<ImportPreviewRow>,
    pub importable: u32,
    pub defaulted: u32,
    pub unreadable: u32,
}

impl fmt::Debug for ImportPreview {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("ImportPreview")
            .field("format", &self.format)
            .field("columns", &self.columns)
            .field("rows", &self.rows)
            .field("importable", &self.importable)
            .field("defaulted", &self.defaulted)
            .field("unreadable", &self.unreadable)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct KeymapSkippedRow {
    pub line: u32,
    pub text: String,
    pub reason: String,
}

impl fmt::Debug for KeymapSkippedRow {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("KeymapSkippedRow")
            .field("line", &self.line)
            .field("text", &REDACTED)
            .field("reason", &REDACTED)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct KeymapFile {
    pub format: String,
    pub values: String,
    pub accepted: u32,
    pub skipped: Vec<KeymapSkippedRow>,
}

impl fmt::Debug for KeymapFile {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("KeymapFile")
            .field("format", &REDACTED)
            .field("values", &REDACTED)
            .field("accepted", &self.accepted)
            .field("skipped", &self.skipped)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct ImportedDictionaryInfo {
    pub id: String,
    pub name: String,
    #[serde(rename = "wordCount")]
    pub word_count: u32,
}

impl fmt::Debug for ImportedDictionaryInfo {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("ImportedDictionaryInfo")
            .field("id", &REDACTED)
            .field("name", &REDACTED)
            .field("wordCount", &self.word_count)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct AssociationDictionaryInfo {
    pub id: String,
    pub name: String,
    #[serde(rename = "groupCount")]
    pub group_count: u32,
}

impl fmt::Debug for AssociationDictionaryInfo {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("AssociationDictionaryInfo")
            .field("id", &REDACTED)
            .field("name", &REDACTED)
            .field("groupCount", &self.group_count)
            .finish()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum FileFailure {
    InvalidPath,
    NotFound,
    TooLarge,
    Unreadable,
    Empty,
    NotSettings,
    TooMany,
    UnknownDictionary,
    WriteFailed,
    NotVocabulary,
    Busy,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ExtraVocabularyState {
    NotInstalled,
    InUse,
    StartsNextTime,
    EndsNextTime,
    Rejected,
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct ExtraVocabularyInfo {
    pub state: ExtraVocabularyState,
    pub version: String,
    #[serde(rename = "fileName")]
    pub file_name: String,
    #[serde(rename = "wordCount")]
    pub word_count: u32,
}

impl fmt::Debug for ExtraVocabularyInfo {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("ExtraVocabularyInfo")
            .field("state", &self.state)
            .field("version", &REDACTED)
            .field("fileName", &REDACTED)
            .field("wordCount", &self.word_count)
            .finish()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum SymbolKind {
    Sequence,
    Reading,
    Key,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum SymbolOrigin {
    Standard,
    Changed,
    Added,
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct SymbolItem {
    pub input: String,
    pub output: String,
    #[serde(rename = "isEnabled")]
    pub is_enabled: bool,
    pub origin: SymbolOrigin,
}

impl fmt::Debug for SymbolItem {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("SymbolItem")
            .field("input", &REDACTED)
            .field("output", &REDACTED)
            .field("isEnabled", &self.is_enabled)
            .field("origin", &self.origin)
            .finish()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum SymbolSaveResult {
    Saved,
    Invalid,
    Full,
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct KeymapRowIssue {
    pub row: u32,
    #[serde(rename = "hiddenBy")]
    pub hidden_by: Vec<u32>,
    #[serde(rename = "hiddenStates")]
    pub hidden_states: Vec<String>,
    #[serde(rename = "blocksTyping")]
    pub blocks_typing: bool,
}

impl fmt::Debug for KeymapRowIssue {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("KeymapRowIssue")
            .field("row", &self.row)
            .field("hiddenBy", &self.hidden_by)
            .field("hiddenStates", &REDACTED)
            .field("blocksTyping", &self.blocks_typing)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct KeymapMissing {
    pub state: String,
    pub command: String,
}

impl fmt::Debug for KeymapMissing {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("KeymapMissing")
            .field("state", &REDACTED)
            .field("command", &REDACTED)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct KeymapReport {
    pub rows: Vec<KeymapRowIssue>,
    pub missing: Vec<KeymapMissing>,
}

impl fmt::Debug for KeymapReport {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("KeymapReport")
            .field("rows", &self.rows)
            .field("missing", &self.missing)
            .finish()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ContrastPair {
    Text,
    TextDetail,
    TextMuted,
    SelectionText,
    Correction,
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct ContrastIssue {
    pub pair: ContrastPair,
    pub ratio: f64,
    pub minimum: f64,
}

impl fmt::Debug for ContrastIssue {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("ContrastIssue")
            .field("pair", &self.pair)
            .field("ratio", &self.ratio)
            .field("minimum", &self.minimum)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct PreviewWord {
    pub typed: String,
    pub shown: String,
    pub language: String,
}

impl fmt::Debug for PreviewWord {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PreviewWord")
            .field("typed", &REDACTED)
            .field("shown", &REDACTED)
            .field("language", &REDACTED)
            .finish()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum WordClass {
    Noun,
    ProperNoun,
    PersonName,
    Surname,
    GivenName,
    Organization,
    Place,
    Symbol,
    SuruNoun,
    AdjectivalNoun,
    Adverb,
    Interjection,
    Abbreviation,
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct DictionaryEntry {
    pub reading: String,
    pub word: String,
    #[serde(rename = "wordClass")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub word_class: Option<WordClass>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub comment: Option<String>,
}

impl fmt::Debug for DictionaryEntry {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("DictionaryEntry")
            .field("reading", &REDACTED)
            .field("word", &REDACTED)
            .field("wordClass", &self.word_class)
            .field("comment", &REDACTED)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct LearnedEntry {
    pub reading: String,
    pub text: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub rejected: Option<String>,
    pub count: u32,
}

impl fmt::Debug for LearnedEntry {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("LearnedEntry")
            .field("reading", &REDACTED)
            .field("text", &REDACTED)
            .field("rejected", &REDACTED)
            .field("count", &self.count)
            .finish()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum DictionaryAddResult {
    Added,
    AlreadyRegistered,
    Invalid,
    Full,
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "camelCase")]
pub enum RequestBody {
    Progress,
    Hello {
        #[serde(rename = "protocolVersion")]
        protocol_version: u32,
    },
    OpenSession,
    OpenClientSession {
        #[serde(rename = "drawsWindow")]
        #[serde(default, skip_serializing_if = "Option::is_none")]
        draws_window: Option<bool>,
    },
    CloseSession {
        session: u32,
    },
    Key {
        session: u32,
        input: KeyInput,
        context: FieldContext,
    },
    SetMode {
        session: u32,
        mode: InputMode,
    },
    Activate {
        session: u32,
        context: FieldContext,
    },
    Deactivate {
        session: u32,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        leaves: Option<bool>,
    },
    Abandon {
        session: u32,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        shown: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        leaves: Option<bool>,
    },
    KeyReleased {
        session: u32,
        input: KeyInput,
        context: FieldContext,
    },
    Wake {
        session: u32,
        context: FieldContext,
    },
    OpenHandwriting {
        session: u32,
        context: FieldContext,
    },
    OpenPalette {
        session: u32,
        context: FieldContext,
    },
    RequestReconversion {
        session: u32,
        context: FieldContext,
    },
    Reconvert {
        session: u32,
        text: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        reading: Option<String>,
        context: FieldContext,
    },
    Caret {
        session: u32,
        rect: Rect,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        composition: Option<Rect>,
    },
    ReadSettings,
    WriteSettings {
        settings: SettingsSnapshot,
    },
    Menu {
        command: MenuCommand,
    },
    ReadSync,
    SetSyncFolder {
        path: String,
    },
    SetSyncEnabled {
        enabled: bool,
    },
    SetSyncScope {
        group: String,
        scope: String,
    },
    SetSyncLocalField {
        field: String,
        #[serde(rename = "isLocal")]
        is_local: bool,
    },
    SyncNow,
    ReadTargets,
    ReadLinkedDictionaries,
    AddLinkedDictionary {
        path: String,
    },
    RemoveLinkedDictionary {
        id: String,
    },
    SetLinkedDictionaryEnabled {
        id: String,
        enabled: bool,
    },
    ReloadLinkedDictionaries,
    ReadExtraVocabulary,
    InstallExtraVocabulary {
        path: String,
    },
    RemoveExtraVocabulary,
    ImportDictionary {
        path: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        replacing: Option<String>,
    },
    RemoveDictionary {
        id: String,
    },
    ImportAssociationDictionary {
        path: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        replacing: Option<String>,
    },
    RemoveAssociationDictionary {
        id: String,
    },
    ExportSettings {
        path: String,
    },
    ImportSettings {
        path: String,
    },
    ImportProfileRules {
        path: String,
    },
    ExportProfileRules {
        path: String,
    },
    ReadKeymapFile {
        path: String,
    },
    ExportKeymap {
        path: String,
    },
    ImportRuleList {
        list: RuleList,
        path: String,
    },
    ExportRuleList {
        list: RuleList,
        path: String,
    },
    ReadSymbolItems {
        kind: SymbolKind,
    },
    SaveSymbolRule {
        kind: SymbolKind,
        input: String,
        output: String,
        #[serde(rename = "isEnabled")]
        is_enabled: bool,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        replacing: Option<String>,
    },
    RemoveSymbolRules {
        kind: SymbolKind,
        inputs: Vec<String>,
    },
    PreviewImport {
        kind: ImportKind,
        path: String,
    },
    ImportUserDictionary {
        path: String,
    },
    ExportUserDictionary {
        path: String,
    },
    HandwritingChosen {
        text: String,
    },
    HandwritingClosed,
    ChooseCandidate {
        target: PointerTarget,
    },
    ChoosePalette {
        target: PaletteTarget,
    },
    ReadSettingsFields {
        names: Vec<String>,
        defaults: bool,
    },
    WriteSettingsFields {
        values: String,
    },
    ReadKeymapPreset {
        preset: String,
    },
    CheckKeymap {
        values: String,
    },
    CheckCustomTheme {
        theme: String,
    },
    ResetLearning,
    ReadUsage,
    ResetUsage,
    ResetPaletteHistory,
    PreviewLanguage {
        text: String,
        #[serde(rename = "precedingText")]
        #[serde(default, skip_serializing_if = "Option::is_none")]
        preceding_text: Option<String>,
    },
    PreviewMacros {
        text: String,
        reading: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        pattern: Option<String>,
    },
    ReadLearned {
        offset: u32,
        limit: u32,
    },
    RemoveLearned {
        entries: Vec<LearnedEntry>,
    },
    ReadUserDictionary {
        offset: u32,
        limit: u32,
    },
    AddUserDictionaryEntry {
        entry: DictionaryEntry,
    },
    RemoveUserDictionaryEntry {
        entry: DictionaryEntry,
    },
    MergeUserDictionary {
        entries: Vec<DictionaryEntry>,
    },
    OpenWordRegistration {
        text: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        reading: Option<String>,
    },
    TakeWordRegistration,
    BranchLayout {
        mirrored: bool,
    },
    Announce {
        text: String,
    },
    ReadControlStatus,
    SelectMode {
        mode: InputMode,
    },
}

impl fmt::Debug for RequestBody {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Progress => f.write_str("Progress"),
            Self::Hello { protocol_version, .. } => f
                .debug_struct("Hello")
                .field("protocolVersion", protocol_version)
                .finish(),
            Self::OpenSession => f.write_str("OpenSession"),
            Self::OpenClientSession { draws_window, .. } => f
                .debug_struct("OpenClientSession")
                .field("drawsWindow", draws_window)
                .finish(),
            Self::CloseSession { session, .. } => f
                .debug_struct("CloseSession")
                .field("session", session)
                .finish(),
            Self::Key { session, input, context, .. } => f
                .debug_struct("Key")
                .field("session", session)
                .field("input", input)
                .field("context", context)
                .finish(),
            Self::SetMode { session, mode, .. } => f
                .debug_struct("SetMode")
                .field("session", session)
                .field("mode", mode)
                .finish(),
            Self::Activate { session, context, .. } => f
                .debug_struct("Activate")
                .field("session", session)
                .field("context", context)
                .finish(),
            Self::Deactivate { session, leaves, .. } => f
                .debug_struct("Deactivate")
                .field("session", session)
                .field("leaves", leaves)
                .finish(),
            Self::Abandon { session, leaves, .. } => f
                .debug_struct("Abandon")
                .field("session", session)
                .field("shown", &REDACTED)
                .field("leaves", leaves)
                .finish(),
            Self::KeyReleased { session, input, context, .. } => f
                .debug_struct("KeyReleased")
                .field("session", session)
                .field("input", input)
                .field("context", context)
                .finish(),
            Self::Wake { session, context, .. } => f
                .debug_struct("Wake")
                .field("session", session)
                .field("context", context)
                .finish(),
            Self::OpenHandwriting { session, context, .. } => f
                .debug_struct("OpenHandwriting")
                .field("session", session)
                .field("context", context)
                .finish(),
            Self::OpenPalette { session, context, .. } => f
                .debug_struct("OpenPalette")
                .field("session", session)
                .field("context", context)
                .finish(),
            Self::RequestReconversion { session, context, .. } => f
                .debug_struct("RequestReconversion")
                .field("session", session)
                .field("context", context)
                .finish(),
            Self::Reconvert { session, context, .. } => f
                .debug_struct("Reconvert")
                .field("session", session)
                .field("text", &REDACTED)
                .field("reading", &REDACTED)
                .field("context", context)
                .finish(),
            Self::Caret { session, rect, composition, .. } => f
                .debug_struct("Caret")
                .field("session", session)
                .field("rect", rect)
                .field("composition", composition)
                .finish(),
            Self::ReadSettings => f.write_str("ReadSettings"),
            Self::WriteSettings { settings, .. } => f
                .debug_struct("WriteSettings")
                .field("settings", settings)
                .finish(),
            Self::Menu { command, .. } => f
                .debug_struct("Menu")
                .field("command", command)
                .finish(),
            Self::ReadSync => f.write_str("ReadSync"),
            Self::SetSyncFolder { .. } => f
                .debug_struct("SetSyncFolder")
                .field("path", &REDACTED)
                .finish(),
            Self::SetSyncEnabled { enabled, .. } => f
                .debug_struct("SetSyncEnabled")
                .field("enabled", enabled)
                .finish(),
            Self::SetSyncScope { .. } => f
                .debug_struct("SetSyncScope")
                .field("group", &REDACTED)
                .field("scope", &REDACTED)
                .finish(),
            Self::SetSyncLocalField { is_local, .. } => f
                .debug_struct("SetSyncLocalField")
                .field("field", &REDACTED)
                .field("isLocal", is_local)
                .finish(),
            Self::SyncNow => f.write_str("SyncNow"),
            Self::ReadTargets => f.write_str("ReadTargets"),
            Self::ReadLinkedDictionaries => f.write_str("ReadLinkedDictionaries"),
            Self::AddLinkedDictionary { .. } => f
                .debug_struct("AddLinkedDictionary")
                .field("path", &REDACTED)
                .finish(),
            Self::RemoveLinkedDictionary { .. } => f
                .debug_struct("RemoveLinkedDictionary")
                .field("id", &REDACTED)
                .finish(),
            Self::SetLinkedDictionaryEnabled { enabled, .. } => f
                .debug_struct("SetLinkedDictionaryEnabled")
                .field("id", &REDACTED)
                .field("enabled", enabled)
                .finish(),
            Self::ReloadLinkedDictionaries => f.write_str("ReloadLinkedDictionaries"),
            Self::ReadExtraVocabulary => f.write_str("ReadExtraVocabulary"),
            Self::InstallExtraVocabulary { .. } => f
                .debug_struct("InstallExtraVocabulary")
                .field("path", &REDACTED)
                .finish(),
            Self::RemoveExtraVocabulary => f.write_str("RemoveExtraVocabulary"),
            Self::ImportDictionary { .. } => f
                .debug_struct("ImportDictionary")
                .field("path", &REDACTED)
                .field("replacing", &REDACTED)
                .finish(),
            Self::RemoveDictionary { .. } => f
                .debug_struct("RemoveDictionary")
                .field("id", &REDACTED)
                .finish(),
            Self::ImportAssociationDictionary { .. } => f
                .debug_struct("ImportAssociationDictionary")
                .field("path", &REDACTED)
                .field("replacing", &REDACTED)
                .finish(),
            Self::RemoveAssociationDictionary { .. } => f
                .debug_struct("RemoveAssociationDictionary")
                .field("id", &REDACTED)
                .finish(),
            Self::ExportSettings { .. } => f
                .debug_struct("ExportSettings")
                .field("path", &REDACTED)
                .finish(),
            Self::ImportSettings { .. } => f
                .debug_struct("ImportSettings")
                .field("path", &REDACTED)
                .finish(),
            Self::ImportProfileRules { .. } => f
                .debug_struct("ImportProfileRules")
                .field("path", &REDACTED)
                .finish(),
            Self::ExportProfileRules { .. } => f
                .debug_struct("ExportProfileRules")
                .field("path", &REDACTED)
                .finish(),
            Self::ReadKeymapFile { .. } => f
                .debug_struct("ReadKeymapFile")
                .field("path", &REDACTED)
                .finish(),
            Self::ExportKeymap { .. } => f
                .debug_struct("ExportKeymap")
                .field("path", &REDACTED)
                .finish(),
            Self::ImportRuleList { list, .. } => f
                .debug_struct("ImportRuleList")
                .field("list", list)
                .field("path", &REDACTED)
                .finish(),
            Self::ExportRuleList { list, .. } => f
                .debug_struct("ExportRuleList")
                .field("list", list)
                .field("path", &REDACTED)
                .finish(),
            Self::ReadSymbolItems { kind, .. } => f
                .debug_struct("ReadSymbolItems")
                .field("kind", kind)
                .finish(),
            Self::SaveSymbolRule { kind, is_enabled, .. } => f
                .debug_struct("SaveSymbolRule")
                .field("kind", kind)
                .field("input", &REDACTED)
                .field("output", &REDACTED)
                .field("isEnabled", is_enabled)
                .field("replacing", &REDACTED)
                .finish(),
            Self::RemoveSymbolRules { kind, .. } => f
                .debug_struct("RemoveSymbolRules")
                .field("kind", kind)
                .field("inputs", &REDACTED)
                .finish(),
            Self::PreviewImport { kind, .. } => f
                .debug_struct("PreviewImport")
                .field("kind", kind)
                .field("path", &REDACTED)
                .finish(),
            Self::ImportUserDictionary { .. } => f
                .debug_struct("ImportUserDictionary")
                .field("path", &REDACTED)
                .finish(),
            Self::ExportUserDictionary { .. } => f
                .debug_struct("ExportUserDictionary")
                .field("path", &REDACTED)
                .finish(),
            Self::HandwritingChosen { .. } => f
                .debug_struct("HandwritingChosen")
                .field("text", &REDACTED)
                .finish(),
            Self::HandwritingClosed => f.write_str("HandwritingClosed"),
            Self::ChooseCandidate { target, .. } => f
                .debug_struct("ChooseCandidate")
                .field("target", target)
                .finish(),
            Self::ChoosePalette { target, .. } => f
                .debug_struct("ChoosePalette")
                .field("target", target)
                .finish(),
            Self::ReadSettingsFields { defaults, .. } => f
                .debug_struct("ReadSettingsFields")
                .field("names", &REDACTED)
                .field("defaults", defaults)
                .finish(),
            Self::WriteSettingsFields { .. } => f
                .debug_struct("WriteSettingsFields")
                .field("values", &REDACTED)
                .finish(),
            Self::ReadKeymapPreset { .. } => f
                .debug_struct("ReadKeymapPreset")
                .field("preset", &REDACTED)
                .finish(),
            Self::CheckKeymap { .. } => f
                .debug_struct("CheckKeymap")
                .field("values", &REDACTED)
                .finish(),
            Self::CheckCustomTheme { .. } => f
                .debug_struct("CheckCustomTheme")
                .field("theme", &REDACTED)
                .finish(),
            Self::ResetLearning => f.write_str("ResetLearning"),
            Self::ReadUsage => f.write_str("ReadUsage"),
            Self::ResetUsage => f.write_str("ResetUsage"),
            Self::ResetPaletteHistory => f.write_str("ResetPaletteHistory"),
            Self::PreviewLanguage { .. } => f
                .debug_struct("PreviewLanguage")
                .field("text", &REDACTED)
                .field("precedingText", &REDACTED)
                .finish(),
            Self::PreviewMacros { .. } => f
                .debug_struct("PreviewMacros")
                .field("text", &REDACTED)
                .field("reading", &REDACTED)
                .field("pattern", &REDACTED)
                .finish(),
            Self::ReadLearned { offset, limit, .. } => f
                .debug_struct("ReadLearned")
                .field("offset", offset)
                .field("limit", limit)
                .finish(),
            Self::RemoveLearned { entries, .. } => f
                .debug_struct("RemoveLearned")
                .field("entries", entries)
                .finish(),
            Self::ReadUserDictionary { offset, limit, .. } => f
                .debug_struct("ReadUserDictionary")
                .field("offset", offset)
                .field("limit", limit)
                .finish(),
            Self::AddUserDictionaryEntry { entry, .. } => f
                .debug_struct("AddUserDictionaryEntry")
                .field("entry", entry)
                .finish(),
            Self::RemoveUserDictionaryEntry { entry, .. } => f
                .debug_struct("RemoveUserDictionaryEntry")
                .field("entry", entry)
                .finish(),
            Self::MergeUserDictionary { entries, .. } => f
                .debug_struct("MergeUserDictionary")
                .field("entries", entries)
                .finish(),
            Self::OpenWordRegistration { .. } => f
                .debug_struct("OpenWordRegistration")
                .field("text", &REDACTED)
                .field("reading", &REDACTED)
                .finish(),
            Self::TakeWordRegistration => f.write_str("TakeWordRegistration"),
            Self::BranchLayout { mirrored, .. } => f
                .debug_struct("BranchLayout")
                .field("mirrored", mirrored)
                .finish(),
            Self::Announce { .. } => f
                .debug_struct("Announce")
                .field("text", &REDACTED)
                .finish(),
            Self::ReadControlStatus => f.write_str("ReadControlStatus"),
            Self::SelectMode { mode, .. } => f
                .debug_struct("SelectMode")
                .field("mode", mode)
                .finish(),
        }
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct Request {
    pub id: u32,
    pub body: RequestBody,
}

impl fmt::Debug for Request {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Request")
            .field("id", &self.id)
            .field("body", &self.body)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "camelCase")]
pub enum ResponseBody {
    Progress {
        value: u32,
    },
    Hello {
        #[serde(rename = "protocolVersion")]
        protocol_version: u32,
    },
    SessionOpened {
        session: u32,
        state: SessionState,
    },
    Edit {
        handled: bool,
        operations: Vec<EditOperation>,
        state: SessionState,
    },
    Done,
    Settings {
        settings: SettingsSnapshot,
    },
    SyncStatus {
        status: SyncStatus,
    },
    Targets {
        targets: Vec<TargetEntry>,
    },
    LinkedDictionaries {
        dictionaries: Vec<LinkedDictionaryInfo>,
        limit: u32,
    },
    LinkedDictionaryFailed {
        reason: LinkedDictionaryEditFailure,
    },
    ExtraVocabulary {
        info: ExtraVocabularyInfo,
    },
    DictionaryImported {
        dictionary: ImportedDictionaryInfo,
    },
    AssociationImported {
        dictionary: AssociationDictionaryInfo,
    },
    ImportPreview {
        preview: ImportPreview,
    },
    Imported {
        added: u32,
        skipped: u32,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        note: Option<String>,
    },
    FileFailed {
        reason: FileFailure,
    },
    SymbolItems {
        items: Vec<SymbolItem>,
    },
    SymbolSaved {
        result: SymbolSaveResult,
    },
    SettingsFields {
        values: String,
    },
    KeymapFile {
        file: KeymapFile,
    },
    KeymapReport {
        report: KeymapReport,
    },
    ThemeReport {
        issues: Vec<ContrastIssue>,
    },
    Usage {
        values: String,
        #[serde(rename = "firstCandidateRate")]
        #[serde(default, skip_serializing_if = "Option::is_none")]
        first_candidate_rate: Option<f64>,
    },
    LanguagePreview {
        words: Vec<PreviewWord>,
    },
    MacroPreview {
        results: Vec<String>,
    },
    Learned {
        entries: Vec<LearnedEntry>,
        total: u32,
    },
    UserDictionary {
        entries: Vec<DictionaryEntry>,
        total: u32,
    },
    DictionaryAdded {
        result: DictionaryAddResult,
    },
    DictionaryMerged {
        added: u32,
    },
    Error {
        code: ErrorCode,
    },
    WordRegistration {
        #[serde(default, skip_serializing_if = "Option::is_none")]
        word: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        reading: Option<String>,
    },
    ControlStatus {
        #[serde(default, skip_serializing_if = "Option::is_none")]
        version: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        mode: Option<InputMode>,
    },
}

impl fmt::Debug for ResponseBody {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Progress { value, .. } => f
                .debug_struct("Progress")
                .field("value", value)
                .finish(),
            Self::Hello { protocol_version, .. } => f
                .debug_struct("Hello")
                .field("protocolVersion", protocol_version)
                .finish(),
            Self::SessionOpened { session, state, .. } => f
                .debug_struct("SessionOpened")
                .field("session", session)
                .field("state", state)
                .finish(),
            Self::Edit { handled, operations, state, .. } => f
                .debug_struct("Edit")
                .field("handled", handled)
                .field("operations", operations)
                .field("state", state)
                .finish(),
            Self::Done => f.write_str("Done"),
            Self::Settings { settings, .. } => f
                .debug_struct("Settings")
                .field("settings", settings)
                .finish(),
            Self::SyncStatus { status, .. } => f
                .debug_struct("SyncStatus")
                .field("status", status)
                .finish(),
            Self::Targets { targets, .. } => f
                .debug_struct("Targets")
                .field("targets", targets)
                .finish(),
            Self::LinkedDictionaries { dictionaries, limit, .. } => f
                .debug_struct("LinkedDictionaries")
                .field("dictionaries", dictionaries)
                .field("limit", limit)
                .finish(),
            Self::LinkedDictionaryFailed { reason, .. } => f
                .debug_struct("LinkedDictionaryFailed")
                .field("reason", reason)
                .finish(),
            Self::ExtraVocabulary { info, .. } => f
                .debug_struct("ExtraVocabulary")
                .field("info", info)
                .finish(),
            Self::DictionaryImported { dictionary, .. } => f
                .debug_struct("DictionaryImported")
                .field("dictionary", dictionary)
                .finish(),
            Self::AssociationImported { dictionary, .. } => f
                .debug_struct("AssociationImported")
                .field("dictionary", dictionary)
                .finish(),
            Self::ImportPreview { preview, .. } => f
                .debug_struct("ImportPreview")
                .field("preview", preview)
                .finish(),
            Self::Imported { added, skipped, .. } => f
                .debug_struct("Imported")
                .field("added", added)
                .field("skipped", skipped)
                .field("note", &REDACTED)
                .finish(),
            Self::FileFailed { reason, .. } => f
                .debug_struct("FileFailed")
                .field("reason", reason)
                .finish(),
            Self::SymbolItems { items, .. } => f
                .debug_struct("SymbolItems")
                .field("items", items)
                .finish(),
            Self::SymbolSaved { result, .. } => f
                .debug_struct("SymbolSaved")
                .field("result", result)
                .finish(),
            Self::SettingsFields { .. } => f
                .debug_struct("SettingsFields")
                .field("values", &REDACTED)
                .finish(),
            Self::KeymapFile { file, .. } => f
                .debug_struct("KeymapFile")
                .field("file", file)
                .finish(),
            Self::KeymapReport { report, .. } => f
                .debug_struct("KeymapReport")
                .field("report", report)
                .finish(),
            Self::ThemeReport { issues, .. } => f
                .debug_struct("ThemeReport")
                .field("issues", issues)
                .finish(),
            Self::Usage { first_candidate_rate, .. } => f
                .debug_struct("Usage")
                .field("values", &REDACTED)
                .field("firstCandidateRate", first_candidate_rate)
                .finish(),
            Self::LanguagePreview { words, .. } => f
                .debug_struct("LanguagePreview")
                .field("words", words)
                .finish(),
            Self::MacroPreview { .. } => f
                .debug_struct("MacroPreview")
                .field("results", &REDACTED)
                .finish(),
            Self::Learned { entries, total, .. } => f
                .debug_struct("Learned")
                .field("entries", entries)
                .field("total", total)
                .finish(),
            Self::UserDictionary { entries, total, .. } => f
                .debug_struct("UserDictionary")
                .field("entries", entries)
                .field("total", total)
                .finish(),
            Self::DictionaryAdded { result, .. } => f
                .debug_struct("DictionaryAdded")
                .field("result", result)
                .finish(),
            Self::DictionaryMerged { added, .. } => f
                .debug_struct("DictionaryMerged")
                .field("added", added)
                .finish(),
            Self::Error { code, .. } => f
                .debug_struct("Error")
                .field("code", code)
                .finish(),
            Self::WordRegistration { .. } => f
                .debug_struct("WordRegistration")
                .field("word", &REDACTED)
                .field("reading", &REDACTED)
                .finish(),
            Self::ControlStatus { mode, .. } => f
                .debug_struct("ControlStatus")
                .field("version", &REDACTED)
                .field("mode", mode)
                .finish(),
        }
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct Response {
    pub id: u32,
    pub body: ResponseBody,
}

impl fmt::Debug for Response {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Response")
            .field("id", &self.id)
            .field("body", &self.body)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct CandidateVariant {
    pub label: String,
    #[serde(rename = "isAvailable")]
    pub is_available: bool,
}

impl fmt::Debug for CandidateVariant {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("CandidateVariant")
            .field("label", &REDACTED)
            .field("isAvailable", &self.is_available)
            .finish()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum CommandKind {
    OpenApplication,
    OpenURL,
    OpenFile,
    RunShortcut,
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct CandidateEntry {
    pub text: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub annotation: Option<String>,
    #[serde(rename = "correctedStart")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub corrected_start: Option<u32>,
    #[serde(rename = "correctedLength")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub corrected_length: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub command: Option<CommandKind>,
    #[serde(rename = "hasComment")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub has_comment: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub detail: Option<String>,
}

impl fmt::Debug for CandidateEntry {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("CandidateEntry")
            .field("text", &REDACTED)
            .field("annotation", &REDACTED)
            .field("correctedStart", &self.corrected_start)
            .field("correctedLength", &self.corrected_length)
            .field("command", &self.command)
            .field("hasComment", &self.has_comment)
            .field("detail", &REDACTED)
            .finish()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum CandidateFocus {
    Candidate,
    Variants,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum NoteTone {
    Correction,
    Suggestion,
    Info,
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct Note {
    pub tone: NoteTone,
    pub title: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub subject: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub key: Option<String>,
    #[serde(rename = "keyAction")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub key_action: Option<String>,
    pub text: String,
}

impl fmt::Debug for Note {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Note")
            .field("tone", &self.tone)
            .field("title", &REDACTED)
            .field("subject", &REDACTED)
            .field("key", &REDACTED)
            .field("keyAction", &REDACTED)
            .field("text", &REDACTED)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct Prediction {
    pub typed: String,
    pub completion: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub key: Option<String>,
}

impl fmt::Debug for Prediction {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Prediction")
            .field("typed", &REDACTED)
            .field("completion", &REDACTED)
            .field("key", &REDACTED)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct AssociationHeading {
    pub headword: String,
    pub label: String,
    pub group: u32,
    #[serde(rename = "groupCount")]
    pub group_count: u32,
}

impl fmt::Debug for AssociationHeading {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("AssociationHeading")
            .field("headword", &REDACTED)
            .field("label", &REDACTED)
            .field("group", &self.group)
            .field("groupCount", &self.group_count)
            .finish()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum PartOfSpeech {
    Noun,
    Verb,
    Adjective,
    AdjectivalNoun,
    Adverb,
    Prenominal,
    Conjunction,
    Interjection,
    Pronoun,
    Prefix,
    Suffix,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum MeaningPlacement {
    Side,
    Below,
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct HomophoneSense {
    pub meaning: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub example: Option<String>,
}

impl fmt::Debug for HomophoneSense {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("HomophoneSense")
            .field("meaning", &REDACTED)
            .field("example", &REDACTED)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct HomophoneNote {
    pub word: String,
    #[serde(rename = "partOfSpeech")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub part_of_speech: Option<PartOfSpeech>,
    pub senses: Vec<HomophoneSense>,
    pub others: Vec<String>,
}

impl fmt::Debug for HomophoneNote {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("HomophoneNote")
            .field("word", &REDACTED)
            .field("partOfSpeech", &self.part_of_speech)
            .field("senses", &self.senses)
            .field("others", &REDACTED)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct CandidateList {
    pub variants: Vec<CandidateVariant>,
    #[serde(rename = "selectedVariant")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub selected_variant: Option<u32>,
    pub entries: Vec<CandidateEntry>,
    #[serde(rename = "selectedEntry")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub selected_entry: Option<u32>,
    pub focus: CandidateFocus,
    pub position: u32,
    pub total: u32,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub note: Option<Note>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub hints: Option<Vec<KeyHint>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub association: Option<AssociationHeading>,
    #[serde(rename = "associationHint")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub association_hint: Option<String>,
    #[serde(rename = "associationKey")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub association_key: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub homophone: Option<HomophoneNote>,
    #[serde(rename = "showsNumbers")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub shows_numbers: Option<bool>,
    #[serde(rename = "meaningPlacement")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub meaning_placement: Option<MeaningPlacement>,
    #[serde(rename = "columnLength")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub column_length: Option<u32>,
    #[serde(rename = "isEditing")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub is_editing: Option<bool>,
}

impl fmt::Debug for CandidateList {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("CandidateList")
            .field("variants", &self.variants)
            .field("selectedVariant", &self.selected_variant)
            .field("entries", &self.entries)
            .field("selectedEntry", &self.selected_entry)
            .field("focus", &self.focus)
            .field("position", &self.position)
            .field("total", &self.total)
            .field("note", &self.note)
            .field("hints", &self.hints)
            .field("association", &self.association)
            .field("associationHint", &REDACTED)
            .field("associationKey", &REDACTED)
            .field("homophone", &self.homophone)
            .field("showsNumbers", &self.shows_numbers)
            .field("meaningPlacement", &self.meaning_placement)
            .field("columnLength", &self.column_length)
            .field("isEditing", &self.is_editing)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct BranchColumn {
    pub text: String,
    pub alternatives: Vec<String>,
    #[serde(rename = "selectedAlternative")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub selected_alternative: Option<u32>,
    pub variants: Vec<String>,
    #[serde(rename = "selectedVariant")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub selected_variant: Option<u32>,
    #[serde(rename = "isFocused")]
    pub is_focused: bool,
    #[serde(rename = "isUncertain")]
    pub is_uncertain: bool,
    #[serde(rename = "isDecided")]
    pub is_decided: bool,
    #[serde(rename = "isCorrected")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub is_corrected: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub preview: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub shorter: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub longer: Option<String>,
    #[serde(rename = "usageNote")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub usage_note: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub homophone: Option<HomophoneNote>,
    #[serde(rename = "alternativeNotes")]
    pub alternative_notes: Vec<Option<String>>,
    #[serde(rename = "alternativeCommands")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub alternative_commands: Option<Vec<Option<CommandKind>>>,
    #[serde(rename = "alternativeComments")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub alternative_comments: Option<Vec<bool>>,
    #[serde(rename = "alternativeDetails")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub alternative_details: Option<Vec<Option<String>>>,
    #[serde(rename = "sourceName")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub source_name: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub split: Option<BranchSplit>,
    #[serde(rename = "isEditing")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub is_editing: Option<bool>,
    #[serde(rename = "jumpKey")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub jump_key: Option<String>,
    #[serde(rename = "variantKeys")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub variant_keys: Option<Vec<Option<String>>>,
}

impl fmt::Debug for BranchColumn {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("BranchColumn")
            .field("text", &REDACTED)
            .field("alternatives", &REDACTED)
            .field("selectedAlternative", &self.selected_alternative)
            .field("variants", &REDACTED)
            .field("selectedVariant", &self.selected_variant)
            .field("isFocused", &self.is_focused)
            .field("isUncertain", &self.is_uncertain)
            .field("isDecided", &self.is_decided)
            .field("isCorrected", &self.is_corrected)
            .field("preview", &REDACTED)
            .field("shorter", &REDACTED)
            .field("longer", &REDACTED)
            .field("usageNote", &REDACTED)
            .field("homophone", &self.homophone)
            .field("alternativeNotes", &REDACTED)
            .field("alternativeCommands", &self.alternative_commands)
            .field("alternativeComments", &self.alternative_comments)
            .field("alternativeDetails", &REDACTED)
            .field("sourceName", &REDACTED)
            .field("split", &self.split)
            .field("isEditing", &self.is_editing)
            .field("jumpKey", &REDACTED)
            .field("variantKeys", &REDACTED)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct BranchSplit {
    pub pieces: Vec<String>,
}

impl fmt::Debug for BranchSplit {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("BranchSplit")
            .field("pieces", &REDACTED)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct KeyHint {
    pub keys: String,
    pub label: String,
}

impl fmt::Debug for KeyHint {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("KeyHint")
            .field("keys", &REDACTED)
            .field("label", &REDACTED)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct BranchHints {
    pub boundary: Vec<KeyHint>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub variant: Option<KeyHint>,
    pub candidates: Vec<KeyHint>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub expand: Option<KeyHint>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub items: Option<Vec<KeyHint>>,
}

impl fmt::Debug for BranchHints {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("BranchHints")
            .field("boundary", &self.boundary)
            .field("variant", &self.variant)
            .field("candidates", &self.candidates)
            .field("expand", &self.expand)
            .field("items", &self.items)
            .finish()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum BranchStationKind {
    Meaning,
    Association,
    Macro,
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct BranchStation {
    pub kind: BranchStationKind,
    pub title: String,
}

impl fmt::Debug for BranchStation {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("BranchStation")
            .field("kind", &self.kind)
            .field("title", &REDACTED)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct BranchDetail {
    pub stations: Vec<BranchStation>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub current: Option<u32>,
    pub items: Vec<String>,
    #[serde(rename = "selectedItem")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub selected_item: Option<u32>,
    pub label: String,
    pub group: u32,
    #[serde(rename = "groupCount")]
    pub group_count: u32,
    pub position: u32,
    pub total: u32,
    #[serde(rename = "pageSize")]
    pub page_size: u32,
    pub candidates: Vec<String>,
    #[serde(rename = "selectedCandidate")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub selected_candidate: Option<u32>,
}

impl fmt::Debug for BranchDetail {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("BranchDetail")
            .field("stations", &self.stations)
            .field("current", &self.current)
            .field("items", &REDACTED)
            .field("selectedItem", &self.selected_item)
            .field("label", &REDACTED)
            .field("group", &self.group)
            .field("groupCount", &self.group_count)
            .field("position", &self.position)
            .field("total", &self.total)
            .field("pageSize", &self.page_size)
            .field("candidates", &REDACTED)
            .field("selectedCandidate", &self.selected_candidate)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct BranchMap {
    pub columns: Vec<BranchColumn>,
    pub position: u32,
    pub total: u32,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub note: Option<Note>,
    pub hints: Vec<KeyHint>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub association: Option<AssociationHeading>,
    #[serde(rename = "associationHint")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub association_hint: Option<String>,
    #[serde(rename = "associationKey")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub association_key: Option<String>,
    #[serde(rename = "meaningPlacement")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub meaning_placement: Option<MeaningPlacement>,
    #[serde(rename = "collapsesVariants")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub collapses_variants: Option<bool>,
    #[serde(rename = "collapsesDetail")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub collapses_detail: Option<bool>,
    #[serde(rename = "placedHints")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub placed_hints: Option<BranchHints>,
    #[serde(rename = "trunkFocused")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub trunk_focused: Option<bool>,
    #[serde(rename = "pageSize")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub page_size: Option<u32>,
    #[serde(rename = "hintsOnHold")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub hints_on_hold: Option<bool>,
    #[serde(rename = "groupStart")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub group_start: Option<u32>,
    #[serde(rename = "groupEnd")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub group_end: Option<u32>,
    #[serde(rename = "continuesBefore")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub continues_before: Option<bool>,
    #[serde(rename = "continuesAfter")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub continues_after: Option<bool>,
    #[serde(rename = "keepsWidth")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub keeps_width: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub detail: Option<BranchDetail>,
    #[serde(rename = "conversionId")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub conversion_id: Option<u32>,
}

impl fmt::Debug for BranchMap {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("BranchMap")
            .field("columns", &self.columns)
            .field("position", &self.position)
            .field("total", &self.total)
            .field("note", &self.note)
            .field("hints", &self.hints)
            .field("association", &self.association)
            .field("associationHint", &REDACTED)
            .field("associationKey", &REDACTED)
            .field("meaningPlacement", &self.meaning_placement)
            .field("collapsesVariants", &self.collapses_variants)
            .field("collapsesDetail", &self.collapses_detail)
            .field("placedHints", &self.placed_hints)
            .field("trunkFocused", &self.trunk_focused)
            .field("pageSize", &self.page_size)
            .field("hintsOnHold", &self.hints_on_hold)
            .field("groupStart", &self.group_start)
            .field("groupEnd", &self.group_end)
            .field("continuesBefore", &self.continues_before)
            .field("continuesAfter", &self.continues_after)
            .field("keepsWidth", &self.keeps_width)
            .field("detail", &self.detail)
            .field("conversionId", &self.conversion_id)
            .finish()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum PaletteKind {
    Emoji,
    Symbol,
    Kaomoji,
    Kanji,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum SkinTone {
    None,
    Light,
    MediumLight,
    Medium,
    MediumDark,
    Dark,
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct PaletteMode {
    pub kind: PaletteKind,
    pub title: String,
    #[serde(rename = "isSelected")]
    pub is_selected: bool,
}

impl fmt::Debug for PaletteMode {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PaletteMode")
            .field("kind", &self.kind)
            .field("title", &REDACTED)
            .field("isSelected", &self.is_selected)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct PaletteTab {
    pub section: String,
    pub title: String,
    pub symbol: String,
    #[serde(rename = "isSelected")]
    pub is_selected: bool,
}

impl fmt::Debug for PaletteTab {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PaletteTab")
            .field("section", &REDACTED)
            .field("title", &REDACTED)
            .field("symbol", &REDACTED)
            .field("isSelected", &self.is_selected)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct PaletteCell {
    pub text: String,
    pub name: String,
    #[serde(rename = "isPinned")]
    pub is_pinned: bool,
}

impl fmt::Debug for PaletteCell {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PaletteCell")
            .field("text", &REDACTED)
            .field("name", &REDACTED)
            .field("isPinned", &self.is_pinned)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct PaletteRow {
    pub index: u32,
    pub cells: Vec<PaletteCell>,
    #[serde(rename = "startsSection")]
    pub starts_section: bool,
    #[serde(rename = "sectionTitle")]
    pub section_title: String,
}

impl fmt::Debug for PaletteRow {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PaletteRow")
            .field("index", &self.index)
            .field("cells", &self.cells)
            .field("startsSection", &self.starts_section)
            .field("sectionTitle", &REDACTED)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct PalettePosition {
    pub row: u32,
    pub column: u32,
}

impl fmt::Debug for PalettePosition {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PalettePosition")
            .field("row", &self.row)
            .field("column", &self.column)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct PalettePreview {
    pub text: String,
    #[serde(rename = "japaneseName")]
    pub japanese_name: String,
    #[serde(rename = "englishName")]
    pub english_name: String,
    pub shortcodes: Vec<String>,
    pub readings: Vec<String>,
    #[serde(rename = "codePoints")]
    pub code_points: String,
    #[serde(rename = "isPinned")]
    pub is_pinned: bool,
    #[serde(rename = "nameSource")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub name_source: Option<String>,
    #[serde(rename = "englishNameSource")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub english_name_source: Option<String>,
    #[serde(rename = "onReadings")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub on_readings: Option<Vec<String>>,
    #[serde(rename = "kunReadings")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub kun_readings: Option<Vec<String>>,
    #[serde(rename = "canPin")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub can_pin: Option<bool>,
}

impl fmt::Debug for PalettePreview {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PalettePreview")
            .field("text", &REDACTED)
            .field("japaneseName", &REDACTED)
            .field("englishName", &REDACTED)
            .field("shortcodes", &REDACTED)
            .field("readings", &REDACTED)
            .field("codePoints", &REDACTED)
            .field("isPinned", &self.is_pinned)
            .field("nameSource", &REDACTED)
            .field("englishNameSource", &REDACTED)
            .field("onReadings", &REDACTED)
            .field("kunReadings", &REDACTED)
            .field("canPin", &self.can_pin)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct PalettePreviewFields {
    #[serde(rename = "unicodeName")]
    pub unicode_name: bool,
    pub readings: bool,
    pub shortcodes: bool,
    #[serde(rename = "codePoints")]
    pub code_points: bool,
}

impl fmt::Debug for PalettePreviewFields {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PalettePreviewFields")
            .field("unicodeName", &self.unicode_name)
            .field("readings", &self.readings)
            .field("shortcodes", &self.shortcodes)
            .field("codePoints", &self.code_points)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct PaletteSkinTonePicker {
    pub options: Vec<String>,
    pub selected: u32,
}

impl fmt::Debug for PaletteSkinTonePicker {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PaletteSkinTonePicker")
            .field("options", &REDACTED)
            .field("selected", &self.selected)
            .finish()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum PaletteContentMotion {
    Next,
    Previous,
    Down,
    Up,
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct PaletteMotion {
    #[serde(rename = "selectionFrom")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub selection_from: Option<PalettePosition>,
    #[serde(rename = "modeFrom")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mode_from: Option<PaletteKind>,
    #[serde(rename = "tabFrom")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tab_from: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub content: Option<PaletteContentMotion>,
    #[serde(rename = "opensPicker")]
    pub opens_picker: bool,
    #[serde(rename = "togglesPin")]
    pub toggles_pin: bool,
}

impl fmt::Debug for PaletteMotion {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PaletteMotion")
            .field("selectionFrom", &self.selection_from)
            .field("modeFrom", &self.mode_from)
            .field("tabFrom", &REDACTED)
            .field("content", &self.content)
            .field("opensPicker", &self.opens_picker)
            .field("togglesPin", &self.toggles_pin)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct PalettePanel {
    pub modes: Vec<PaletteMode>,
    pub query: String,
    pub placeholder: String,
    pub tabs: Vec<PaletteTab>,
    pub heading: String,
    pub rows: Vec<PaletteRow>,
    #[serde(rename = "rowCount")]
    pub row_count: u32,
    #[serde(rename = "firstRow")]
    pub first_row: u32,
    pub columns: u32,
    #[serde(rename = "visibleRows")]
    pub visible_rows: u32,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub selection: Option<PalettePosition>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub preview: Option<PalettePreview>,
    #[serde(rename = "showsPreview")]
    pub shows_preview: bool,
    #[serde(rename = "skinTone")]
    pub skin_tone: SkinTone,
    #[serde(rename = "skinTonePicker")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub skin_tone_picker: Option<PaletteSkinTonePicker>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub message: Option<String>,
    pub hints: Vec<KeyHint>,
    #[serde(rename = "cellSize")]
    pub cell_size: f64,
    #[serde(rename = "cellsPerRow")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub cells_per_row: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub motion: Option<PaletteMotion>,
    #[serde(rename = "previewFields")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub preview_fields: Option<PalettePreviewFields>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub scale: Option<f64>,
}

impl fmt::Debug for PalettePanel {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PalettePanel")
            .field("modes", &self.modes)
            .field("query", &REDACTED)
            .field("placeholder", &REDACTED)
            .field("tabs", &self.tabs)
            .field("heading", &REDACTED)
            .field("rows", &self.rows)
            .field("rowCount", &self.row_count)
            .field("firstRow", &self.first_row)
            .field("columns", &self.columns)
            .field("visibleRows", &self.visible_rows)
            .field("selection", &self.selection)
            .field("preview", &self.preview)
            .field("showsPreview", &self.shows_preview)
            .field("skinTone", &self.skin_tone)
            .field("skinTonePicker", &self.skin_tone_picker)
            .field("message", &REDACTED)
            .field("hints", &self.hints)
            .field("cellSize", &self.cell_size)
            .field("cellsPerRow", &self.cells_per_row)
            .field("motion", &self.motion)
            .field("previewFields", &self.preview_fields)
            .field("scale", &self.scale)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "camelCase")]
pub enum PaletteTarget {
    Cell {
        row: u32,
        column: u32,
    },
    Hover {
        row: u32,
        column: u32,
    },
    Tab {
        section: String,
    },
    Mode {
        kind: PaletteKind,
    },
    Scroll {
        rows: i32,
    },
    SkinTone {
        tone: SkinTone,
    },
    SkinToneButton,
    Pin,
    Close,
}

impl fmt::Debug for PaletteTarget {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Cell { row, column, .. } => f
                .debug_struct("Cell")
                .field("row", row)
                .field("column", column)
                .finish(),
            Self::Hover { row, column, .. } => f
                .debug_struct("Hover")
                .field("row", row)
                .field("column", column)
                .finish(),
            Self::Tab { .. } => f
                .debug_struct("Tab")
                .field("section", &REDACTED)
                .finish(),
            Self::Mode { kind, .. } => f
                .debug_struct("Mode")
                .field("kind", kind)
                .finish(),
            Self::Scroll { rows, .. } => f
                .debug_struct("Scroll")
                .field("rows", rows)
                .finish(),
            Self::SkinTone { tone, .. } => f
                .debug_struct("SkinTone")
                .field("tone", tone)
                .finish(),
            Self::SkinToneButton => f.write_str("SkinToneButton"),
            Self::Pin => f.write_str("Pin"),
            Self::Close => f.write_str("Close"),
        }
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct Color {
    pub red: u8,
    pub green: u8,
    pub blue: u8,
}

impl fmt::Debug for Color {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Color")
            .field("red", &self.red)
            .field("green", &self.green)
            .field("blue", &self.blue)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct CustomTheme {
    pub base: String,
    pub surface: Color,
    pub text: Color,
    #[serde(rename = "textDetail")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub text_detail: Option<Color>,
    #[serde(rename = "textMuted")]
    pub text_muted: Color,
    pub selection: Color,
    #[serde(rename = "selectionText")]
    pub selection_text: Color,
    pub correction: Color,
    pub line: Color,
    #[serde(rename = "fontName")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub font_name: Option<String>,
    #[serde(rename = "cornerRadius")]
    pub corner_radius: f64,
    #[serde(rename = "straightBranches")]
    pub straight_branches: bool,
}

impl fmt::Debug for CustomTheme {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("CustomTheme")
            .field("base", &REDACTED)
            .field("surface", &self.surface)
            .field("text", &self.text)
            .field("textDetail", &self.text_detail)
            .field("textMuted", &self.text_muted)
            .field("selection", &self.selection)
            .field("selectionText", &self.selection_text)
            .field("correction", &self.correction)
            .field("line", &self.line)
            .field("fontName", &REDACTED)
            .field("cornerRadius", &self.corner_radius)
            .field("straightBranches", &self.straight_branches)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct Presentation {
    pub theme: String,
    #[serde(rename = "fontSize")]
    pub font_size: f64,
    #[serde(rename = "modeIndicatorMilliseconds")]
    pub mode_indicator_milliseconds: u32,
    #[serde(rename = "customTheme")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub custom_theme: Option<CustomTheme>,
    #[serde(rename = "branchShrinkDelayMilliseconds")]
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub branch_shrink_delay_milliseconds: Option<u32>,
}

impl fmt::Debug for Presentation {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Presentation")
            .field("theme", &REDACTED)
            .field("fontSize", &self.font_size)
            .field("modeIndicatorMilliseconds", &self.mode_indicator_milliseconds)
            .field("customTheme", &self.custom_theme)
            .field("branchShrinkDelayMilliseconds", &self.branch_shrink_delay_milliseconds)
            .finish()
    }
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "camelCase")]
pub enum UiCommand {
    Hello {
        #[serde(rename = "protocolVersion")]
        protocol_version: u32,
    },
    SetPresentation {
        presentation: Presentation,
    },
    ShowCandidates {
        list: CandidateList,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        anchor: Option<Rect>,
    },
    ShowBranchMap {
        map: BranchMap,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        anchor: Option<Rect>,
    },
    ShowNote {
        note: Note,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        anchor: Option<Rect>,
    },
    ShowPrediction {
        #[serde(default, skip_serializing_if = "Option::is_none")]
        prediction: Option<Prediction>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        anchor: Option<Rect>,
    },
    ShowReading {
        #[serde(default, skip_serializing_if = "Option::is_none")]
        reading: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        anchor: Option<Rect>,
    },
    ShowMode {
        mode: InputMode,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        anchor: Option<Rect>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        label: Option<String>,
    },
    ShowHandwriting {
        #[serde(default, skip_serializing_if = "Option::is_none")]
        anchor: Option<Rect>,
        #[serde(rename = "recognitionDelayMilliseconds")]
        recognition_delay_milliseconds: u32,
        #[serde(rename = "recognitionTimeoutMilliseconds")]
        recognition_timeout_milliseconds: u32,
    },
    HideHandwriting,
    ShowPalette {
        panel: PalettePanel,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        anchor: Option<Rect>,
    },
    HidePalette,
    Move {
        anchor: Rect,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        composition: Option<Rect>,
    },
    Hide,
    Announce {
        text: String,
    },
    SelectMode {
        mode: InputMode,
    },
}

impl fmt::Debug for UiCommand {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Hello { protocol_version, .. } => f
                .debug_struct("Hello")
                .field("protocolVersion", protocol_version)
                .finish(),
            Self::SetPresentation { presentation, .. } => f
                .debug_struct("SetPresentation")
                .field("presentation", presentation)
                .finish(),
            Self::ShowCandidates { list, anchor, .. } => f
                .debug_struct("ShowCandidates")
                .field("list", list)
                .field("anchor", anchor)
                .finish(),
            Self::ShowBranchMap { map, anchor, .. } => f
                .debug_struct("ShowBranchMap")
                .field("map", map)
                .field("anchor", anchor)
                .finish(),
            Self::ShowNote { note, anchor, .. } => f
                .debug_struct("ShowNote")
                .field("note", note)
                .field("anchor", anchor)
                .finish(),
            Self::ShowPrediction { prediction, anchor, .. } => f
                .debug_struct("ShowPrediction")
                .field("prediction", prediction)
                .field("anchor", anchor)
                .finish(),
            Self::ShowReading { anchor, .. } => f
                .debug_struct("ShowReading")
                .field("reading", &REDACTED)
                .field("anchor", anchor)
                .finish(),
            Self::ShowMode { mode, anchor, .. } => f
                .debug_struct("ShowMode")
                .field("mode", mode)
                .field("anchor", anchor)
                .field("label", &REDACTED)
                .finish(),
            Self::ShowHandwriting { anchor, recognition_delay_milliseconds, recognition_timeout_milliseconds, .. } => f
                .debug_struct("ShowHandwriting")
                .field("anchor", anchor)
                .field("recognitionDelayMilliseconds", recognition_delay_milliseconds)
                .field("recognitionTimeoutMilliseconds", recognition_timeout_milliseconds)
                .finish(),
            Self::HideHandwriting => f.write_str("HideHandwriting"),
            Self::ShowPalette { panel, anchor, .. } => f
                .debug_struct("ShowPalette")
                .field("panel", panel)
                .field("anchor", anchor)
                .finish(),
            Self::HidePalette => f.write_str("HidePalette"),
            Self::Move { anchor, composition, .. } => f
                .debug_struct("Move")
                .field("anchor", anchor)
                .field("composition", composition)
                .finish(),
            Self::Hide => f.write_str("Hide"),
            Self::Announce { .. } => f
                .debug_struct("Announce")
                .field("text", &REDACTED)
                .finish(),
            Self::SelectMode { mode, .. } => f
                .debug_struct("SelectMode")
                .field("mode", mode)
                .finish(),
        }
    }
}
