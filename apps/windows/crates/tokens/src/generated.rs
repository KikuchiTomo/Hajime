#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Rgb {
    pub red: u8,
    pub green: u8,
    pub blue: u8,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Palette {
    pub bevel_light: Rgb,
    pub bevel_shadow: Rgb,
    pub correction: Rgb,
    pub frame: Rgb,
    pub prediction: Rgb,
    pub selection: Rgb,
    pub selection_text: Rgb,
    pub surface: Rgb,
    pub text: Rgb,
    pub text_detail: Rgb,
    pub text_muted: Rgb,
}

pub const THEMES: &[(&str, Palette)] = &[
    ("standard", Palette {
        bevel_light: Rgb { red: 0x1E, green: 0x1E, blue: 0x1E },
        bevel_shadow: Rgb { red: 0x1E, green: 0x1E, blue: 0x1E },
        correction: Rgb { red: 0xFF, green: 0x37, blue: 0x5F },
        frame: Rgb { red: 0xA9, green: 0xA8, blue: 0xB6 },
        prediction: Rgb { red: 0xA9, green: 0xA8, blue: 0xB6 },
        selection: Rgb { red: 0x01, green: 0x69, blue: 0xFF },
        selection_text: Rgb { red: 0xFF, green: 0xFF, blue: 0xFF },
        surface: Rgb { red: 0x1E, green: 0x1E, blue: 0x1E },
        text: Rgb { red: 0xFF, green: 0xFF, blue: 0xFF },
        text_detail: Rgb { red: 0xA9, green: 0xA8, blue: 0xB6 },
        text_muted: Rgb { red: 0xFF, green: 0xFF, blue: 0xFF },
    }),
    ("platinum", Palette {
        bevel_light: Rgb { red: 0xFF, green: 0xFF, blue: 0xFF },
        bevel_shadow: Rgb { red: 0x99, green: 0x99, blue: 0x99 },
        correction: Rgb { red: 0xCC, green: 0x33, blue: 0x66 },
        frame: Rgb { red: 0x00, green: 0x00, blue: 0x00 },
        prediction: Rgb { red: 0x66, green: 0x66, blue: 0x66 },
        selection: Rgb { red: 0x33, green: 0x66, blue: 0x99 },
        selection_text: Rgb { red: 0xFF, green: 0xFF, blue: 0xFF },
        surface: Rgb { red: 0xDD, green: 0xDD, blue: 0xDD },
        text: Rgb { red: 0x00, green: 0x00, blue: 0x00 },
        text_detail: Rgb { red: 0x55, green: 0x55, blue: 0x55 },
        text_muted: Rgb { red: 0x55, green: 0x55, blue: 0x55 },
    }),
    ("desk", Palette {
        bevel_light: Rgb { red: 0x44, green: 0x22, blue: 0x77 },
        bevel_shadow: Rgb { red: 0x11, green: 0x00, blue: 0x22 },
        correction: Rgb { red: 0x33, green: 0xFF, blue: 0xCC },
        frame: Rgb { red: 0x00, green: 0x00, blue: 0x00 },
        prediction: Rgb { red: 0x99, green: 0x77, blue: 0xBB },
        selection: Rgb { red: 0xFF, green: 0x33, blue: 0x99 },
        selection_text: Rgb { red: 0x22, green: 0x00, blue: 0x44 },
        surface: Rgb { red: 0x22, green: 0x00, blue: 0x44 },
        text: Rgb { red: 0xFF, green: 0xCC, blue: 0x66 },
        text_detail: Rgb { red: 0x99, green: 0x77, blue: 0xBB },
        text_muted: Rgb { red: 0x99, green: 0x77, blue: 0xBB },
    }),
    ("washi", Palette {
        bevel_light: Rgb { red: 0xFF, green: 0xFB, blue: 0xF2 },
        bevel_shadow: Rgb { red: 0xD8, green: 0xCD, blue: 0xB8 },
        correction: Rgb { red: 0x1D, green: 0x4E, blue: 0x89 },
        frame: Rgb { red: 0xC9, green: 0xBC, blue: 0xA3 },
        prediction: Rgb { red: 0x6B, green: 0x5F, blue: 0x53 },
        selection: Rgb { red: 0xB3, green: 0x26, blue: 0x2D },
        selection_text: Rgb { red: 0xFF, green: 0xFF, blue: 0xFF },
        surface: Rgb { red: 0xF5, green: 0xEF, blue: 0xE3 },
        text: Rgb { red: 0x2A, green: 0x24, blue: 0x20 },
        text_detail: Rgb { red: 0x6B, green: 0x5F, blue: 0x53 },
        text_muted: Rgb { red: 0x6B, green: 0x5F, blue: 0x53 },
    }),
    ("neon", Palette {
        bevel_light: Rgb { red: 0x2B, green: 0x24, blue: 0x59 },
        bevel_shadow: Rgb { red: 0x1C, green: 0x17, blue: 0x40 },
        correction: Rgb { red: 0x2E, green: 0xE6, blue: 0xFF },
        frame: Rgb { red: 0x3D, green: 0x34, blue: 0x80 },
        prediction: Rgb { red: 0xA6, green: 0x9E, blue: 0xDB },
        selection: Rgb { red: 0xFF, green: 0x2E, blue: 0x93 },
        selection_text: Rgb { red: 0x14, green: 0x00, blue: 0x1F },
        surface: Rgb { red: 0x0E, green: 0x0B, blue: 0x22 },
        text: Rgb { red: 0xF1, green: 0xEE, blue: 0xFF },
        text_detail: Rgb { red: 0xA6, green: 0x9E, blue: 0xDB },
        text_muted: Rgb { red: 0xA6, green: 0x9E, blue: 0xDB },
    }),
    ("terminal", Palette {
        bevel_light: Rgb { red: 0x1E, green: 0x35, blue: 0x22 },
        bevel_shadow: Rgb { red: 0x15, green: 0x26, blue: 0x1A },
        correction: Rgb { red: 0xFF, green: 0xD4, blue: 0x4D },
        frame: Rgb { red: 0x2E, green: 0x55, blue: 0x34 },
        prediction: Rgb { red: 0x5D, green: 0xB8, blue: 0x6C },
        selection: Rgb { red: 0x86, green: 0xF5, blue: 0x9A },
        selection_text: Rgb { red: 0x0A, green: 0x11, blue: 0x0B },
        surface: Rgb { red: 0x0A, green: 0x11, blue: 0x0B },
        text: Rgb { red: 0x86, green: 0xF5, blue: 0x9A },
        text_detail: Rgb { red: 0x5D, green: 0xB8, blue: 0x6C },
        text_muted: Rgb { red: 0x5D, green: 0xB8, blue: 0x6C },
    }),
    ("nordic", Palette {
        bevel_light: Rgb { red: 0xFF, green: 0xFF, blue: 0xFF },
        bevel_shadow: Rgb { red: 0xD7, green: 0xDE, blue: 0xE1 },
        correction: Rgb { red: 0xB5, green: 0x57, blue: 0x3A },
        frame: Rgb { red: 0xC5, green: 0xCF, blue: 0xD4 },
        prediction: Rgb { red: 0x5D, green: 0x6C, blue: 0x77 },
        selection: Rgb { red: 0x41, green: 0x70, blue: 0x9C },
        selection_text: Rgb { red: 0xFF, green: 0xFF, blue: 0xFF },
        surface: Rgb { red: 0xF4, green: 0xF6, blue: 0xF6 },
        text: Rgb { red: 0x24, green: 0x30, blue: 0x3A },
        text_detail: Rgb { red: 0x5D, green: 0x6C, blue: 0x77 },
        text_muted: Rgb { red: 0x5D, green: 0x6C, blue: 0x77 },
    }),
    ("contrast", Palette {
        bevel_light: Rgb { red: 0xFF, green: 0xFF, blue: 0xFF },
        bevel_shadow: Rgb { red: 0xFF, green: 0xFF, blue: 0xFF },
        correction: Rgb { red: 0x00, green: 0xE5, blue: 0xFF },
        frame: Rgb { red: 0xFF, green: 0xFF, blue: 0xFF },
        prediction: Rgb { red: 0xE6, green: 0xE6, blue: 0xE6 },
        selection: Rgb { red: 0xFF, green: 0xE6, blue: 0x00 },
        selection_text: Rgb { red: 0x00, green: 0x00, blue: 0x00 },
        surface: Rgb { red: 0x00, green: 0x00, blue: 0x00 },
        text: Rgb { red: 0xFF, green: 0xFF, blue: 0xFF },
        text_detail: Rgb { red: 0xB8, green: 0xB8, blue: 0xB8 },
        text_muted: Rgb { red: 0xE6, green: 0xE6, blue: 0xE6 },
    }),
    ("indigo", Palette {
        bevel_light: Rgb { red: 0xFF, green: 0xFF, blue: 0xFF },
        bevel_shadow: Rgb { red: 0xE8, green: 0xEB, blue: 0xF0 },
        correction: Rgb { red: 0xC2, green: 0x45, blue: 0x2D },
        frame: Rgb { red: 0xCD, green: 0xD2, blue: 0xD8 },
        prediction: Rgb { red: 0x53, green: 0x5A, blue: 0x61 },
        selection: Rgb { red: 0x4B, green: 0x57, blue: 0xF2 },
        selection_text: Rgb { red: 0xFF, green: 0xFF, blue: 0xFF },
        surface: Rgb { red: 0xFD, green: 0xFD, blue: 0xFE },
        text: Rgb { red: 0x16, green: 0x18, blue: 0x1C },
        text_detail: Rgb { red: 0x62, green: 0x69, blue: 0x70 },
        text_muted: Rgb { red: 0x53, green: 0x5A, blue: 0x61 },
    }),
    ("indigo-night", Palette {
        bevel_light: Rgb { red: 0x3A, green: 0x3E, blue: 0x46 },
        bevel_shadow: Rgb { red: 0x1F, green: 0x21, blue: 0x26 },
        correction: Rgb { red: 0xFF, green: 0x9E, blue: 0x85 },
        frame: Rgb { red: 0x4B, green: 0x50, blue: 0x58 },
        prediction: Rgb { red: 0xB6, green: 0xBC, blue: 0xC3 },
        selection: Rgb { red: 0x98, green: 0xA2, blue: 0xFF },
        selection_text: Rgb { red: 0x16, green: 0x18, blue: 0x1C },
        surface: Rgb { red: 0x2A, green: 0x2D, blue: 0x34 },
        text: Rgb { red: 0xF1, green: 0xF3, blue: 0xF5 },
        text_detail: Rgb { red: 0xA7, green: 0xAE, blue: 0xB6 },
        text_muted: Rgb { red: 0xB6, green: 0xBC, blue: 0xC3 },
    }),
];

pub const GLASS_LIGHT: Palette = Palette {
    bevel_light: Rgb { red: 0xFF, green: 0xFF, blue: 0xFF },
    bevel_shadow: Rgb { red: 0xE5, green: 0xE5, blue: 0xE5 },
    correction: Rgb { red: 0xD6, green: 0x00, blue: 0x5A },
    frame: Rgb { red: 0xE5, green: 0xE5, blue: 0xE5 },
    prediction: Rgb { red: 0x5D, green: 0x5D, blue: 0x5D },
    selection: Rgb { red: 0x00, green: 0x5F, blue: 0xB8 },
    selection_text: Rgb { red: 0xFF, green: 0xFF, blue: 0xFF },
    surface: Rgb { red: 0xF9, green: 0xF9, blue: 0xF9 },
    text: Rgb { red: 0x1A, green: 0x1A, blue: 0x1A },
    text_detail: Rgb { red: 0x5D, green: 0x5D, blue: 0x5D },
    text_muted: Rgb { red: 0x5D, green: 0x5D, blue: 0x5D },
};

pub const GLASS_DARK: Palette = Palette {
    bevel_light: Rgb { red: 0x3B, green: 0x3B, blue: 0x3B },
    bevel_shadow: Rgb { red: 0x1F, green: 0x1F, blue: 0x1F },
    correction: Rgb { red: 0xFF, green: 0x6F, blue: 0xA5 },
    frame: Rgb { red: 0x45, green: 0x45, blue: 0x45 },
    prediction: Rgb { red: 0xC5, green: 0xC5, blue: 0xC5 },
    selection: Rgb { red: 0x60, green: 0xCD, blue: 0xFF },
    selection_text: Rgb { red: 0x00, green: 0x00, blue: 0x00 },
    surface: Rgb { red: 0x2C, green: 0x2C, blue: 0x2C },
    text: Rgb { red: 0xFF, green: 0xFF, blue: 0xFF },
    text_detail: Rgb { red: 0xC5, green: 0xC5, blue: 0xC5 },
    text_muted: Rgb { red: 0xC5, green: 0xC5, blue: 0xC5 },
};

pub const GLASS_SHADOW: Rgb = Rgb { red: 0x00, green: 0x00, blue: 0x00 };

pub const GLASS_SNAPSHOT_LIGHT: Rgb = Rgb { red: 0x9F, green: 0x9F, blue: 0x9F };

pub const GLASS_SNAPSHOT_DARK: Rgb = Rgb { red: 0x26, green: 0x26, blue: 0x26 };

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SettingsPalette {
    pub accent: Rgb,
    pub accent_hover: Rgb,
    pub accent_pressed: Rgb,
    pub accent_text: Rgb,
    pub background: Rgb,
    pub card: Rgb,
    pub card_stroke: Rgb,
    pub caution: Rgb,
    pub control: Rgb,
    pub control_hover: Rgb,
    pub control_pressed: Rgb,
    pub control_stroke: Rgb,
    pub control_strong_stroke: Rgb,
    pub danger: Rgb,
    pub flyout: Rgb,
    pub flyout_stroke: Rgb,
    pub nav_hover: Rgb,
    pub nav_pressed: Rgb,
    pub nav_selected: Rgb,
    pub scrollbar: Rgb,
    pub smoke: Rgb,
    pub switch_off: Rgb,
    pub text: Rgb,
    pub text_disabled: Rgb,
    pub text_placeholder: Rgb,
    pub text_secondary: Rgb,
}

pub mod settings_windows {
    use super::{Rgb, SettingsPalette};

    pub const LIGHT: SettingsPalette = SettingsPalette {
        accent: Rgb { red: 0x00, green: 0x5F, blue: 0xB8 },
        accent_hover: Rgb { red: 0x1A, green: 0x6F, blue: 0xBF },
        accent_pressed: Rgb { red: 0x33, green: 0x83, blue: 0xCA },
        accent_text: Rgb { red: 0xFF, green: 0xFF, blue: 0xFF },
        background: Rgb { red: 0xF3, green: 0xF3, blue: 0xF3 },
        card: Rgb { red: 0xFB, green: 0xFB, blue: 0xFB },
        card_stroke: Rgb { red: 0xE5, green: 0xE5, blue: 0xE5 },
        caution: Rgb { red: 0x9D, green: 0x5D, blue: 0x00 },
        control: Rgb { red: 0xFF, green: 0xFF, blue: 0xFF },
        control_hover: Rgb { red: 0xF9, green: 0xF9, blue: 0xF9 },
        control_pressed: Rgb { red: 0xF5, green: 0xF5, blue: 0xF5 },
        control_stroke: Rgb { red: 0xC4, green: 0xC4, blue: 0xC4 },
        control_strong_stroke: Rgb { red: 0x8A, green: 0x8A, blue: 0x8A },
        danger: Rgb { red: 0xC4, green: 0x2B, blue: 0x1C },
        flyout: Rgb { red: 0xF9, green: 0xF9, blue: 0xF9 },
        flyout_stroke: Rgb { red: 0xD9, green: 0xD9, blue: 0xD9 },
        nav_hover: Rgb { red: 0xED, green: 0xED, blue: 0xED },
        nav_pressed: Rgb { red: 0xE5, green: 0xE5, blue: 0xE5 },
        nav_selected: Rgb { red: 0xEA, green: 0xEA, blue: 0xEA },
        scrollbar: Rgb { red: 0x8A, green: 0x8A, blue: 0x8A },
        smoke: Rgb { red: 0x00, green: 0x00, blue: 0x00 },
        switch_off: Rgb { red: 0x7A, green: 0x7A, blue: 0x7A },
        text: Rgb { red: 0x1B, green: 0x1B, blue: 0x1B },
        text_disabled: Rgb { red: 0xA0, green: 0xA0, blue: 0xA0 },
        text_placeholder: Rgb { red: 0x5F, green: 0x5F, blue: 0x5F },
        text_secondary: Rgb { red: 0x5F, green: 0x5F, blue: 0x5F },
    };
    pub const DARK: SettingsPalette = SettingsPalette {
        accent: Rgb { red: 0x60, green: 0xCD, blue: 0xFF },
        accent_hover: Rgb { red: 0x57, green: 0xBF, blue: 0xEB },
        accent_pressed: Rgb { red: 0x4E, green: 0xAA, blue: 0xD3 },
        accent_text: Rgb { red: 0x00, green: 0x00, blue: 0x00 },
        background: Rgb { red: 0x20, green: 0x20, blue: 0x20 },
        card: Rgb { red: 0x2B, green: 0x2B, blue: 0x2B },
        card_stroke: Rgb { red: 0x1D, green: 0x1D, blue: 0x1D },
        caution: Rgb { red: 0xFC, green: 0xE1, blue: 0x00 },
        control: Rgb { red: 0x37, green: 0x37, blue: 0x37 },
        control_hover: Rgb { red: 0x3C, green: 0x3C, blue: 0x3C },
        control_pressed: Rgb { red: 0x32, green: 0x32, blue: 0x32 },
        control_stroke: Rgb { red: 0x4A, green: 0x4A, blue: 0x4A },
        control_strong_stroke: Rgb { red: 0x9A, green: 0x9A, blue: 0x9A },
        danger: Rgb { red: 0xFF, green: 0x99, blue: 0xA4 },
        flyout: Rgb { red: 0x2C, green: 0x2C, blue: 0x2C },
        flyout_stroke: Rgb { red: 0x3D, green: 0x3D, blue: 0x3D },
        nav_hover: Rgb { red: 0x29, green: 0x29, blue: 0x29 },
        nav_pressed: Rgb { red: 0x26, green: 0x26, blue: 0x26 },
        nav_selected: Rgb { red: 0x2D, green: 0x2D, blue: 0x2D },
        scrollbar: Rgb { red: 0x9F, green: 0x9F, blue: 0x9F },
        smoke: Rgb { red: 0x00, green: 0x00, blue: 0x00 },
        switch_off: Rgb { red: 0x9A, green: 0x9A, blue: 0x9A },
        text: Rgb { red: 0xFF, green: 0xFF, blue: 0xFF },
        text_disabled: Rgb { red: 0x78, green: 0x78, blue: 0x78 },
        text_placeholder: Rgb { red: 0x9D, green: 0x9D, blue: 0x9D },
        text_secondary: Rgb { red: 0xCF, green: 0xCF, blue: 0xCF },
    };
}

pub mod handwriting_windows {
    pub mod light {
        use crate::Rgb;

        pub const CLOSE_HOVER: Rgb = Rgb { red: 0xC4, green: 0x2B, blue: 0x1C };
        pub const CLOSE_PRESSED: Rgb = Rgb { red: 0xB3, green: 0x27, blue: 0x1A };
        pub const CLOSE_TEXT: Rgb = Rgb { red: 0xFF, green: 0xFF, blue: 0xFF };
    }
    pub mod dark {
        use crate::Rgb;

        pub const CLOSE_HOVER: Rgb = Rgb { red: 0xC4, green: 0x2B, blue: 0x1C };
        pub const CLOSE_PRESSED: Rgb = Rgb { red: 0xB3, green: 0x27, blue: 0x1A };
        pub const CLOSE_TEXT: Rgb = Rgb { red: 0xFF, green: 0xFF, blue: 0xFF };
    }
}

pub mod onboarding_stage {
    pub mod indigo {
        use crate::Rgb;

        pub const GROUND: Rgb = Rgb { red: 0x34, green: 0x38, blue: 0x9B };
        pub const DISC: Rgb = Rgb { red: 0x4A, green: 0x50, blue: 0xC4 };
        pub const TEXT: Rgb = Rgb { red: 0xFF, green: 0xFF, blue: 0xFF };
    }
    pub mod blue {
        use crate::Rgb;

        pub const GROUND: Rgb = Rgb { red: 0x1D, green: 0x5B, blue: 0xB0 };
        pub const DISC: Rgb = Rgb { red: 0x32, green: 0x77, blue: 0xCF };
        pub const TEXT: Rgb = Rgb { red: 0xFF, green: 0xFF, blue: 0xFF };
    }
    pub mod violet {
        use crate::Rgb;

        pub const GROUND: Rgb = Rgb { red: 0x5F, green: 0x47, blue: 0xBB };
        pub const DISC: Rgb = Rgb { red: 0x7A, green: 0x62, blue: 0xD6 };
        pub const TEXT: Rgb = Rgb { red: 0xFF, green: 0xFF, blue: 0xFF };
    }
    pub mod teal {
        use crate::Rgb;

        pub const GROUND: Rgb = Rgb { red: 0x0B, green: 0x6A, blue: 0x74 };
        pub const DISC: Rgb = Rgb { red: 0x17, green: 0x87, blue: 0x91 };
        pub const TEXT: Rgb = Rgb { red: 0xFF, green: 0xFF, blue: 0xFF };
    }
    pub mod orange {
        use crate::Rgb;

        pub const GROUND: Rgb = Rgb { red: 0xB4, green: 0x57, blue: 0x0F };
        pub const DISC: Rgb = Rgb { red: 0xCC, green: 0x70, blue: 0x26 };
        pub const TEXT: Rgb = Rgb { red: 0xFF, green: 0xFF, blue: 0xFF };
    }
    pub mod crimson {
        use crate::Rgb;

        pub const GROUND: Rgb = Rgb { red: 0xA9, green: 0x2F, blue: 0x52 };
        pub const DISC: Rgb = Rgb { red: 0xC6, green: 0x4A, blue: 0x6C };
        pub const TEXT: Rgb = Rgb { red: 0xFF, green: 0xFF, blue: 0xFF };
    }
    pub mod navy {
        use crate::Rgb;

        pub const GROUND: Rgb = Rgb { red: 0x20, green: 0x24, blue: 0x4A };
        pub const DISC: Rgb = Rgb { red: 0x35, green: 0x3B, blue: 0x70 };
        pub const TEXT: Rgb = Rgb { red: 0xFF, green: 0xFF, blue: 0xFF };
    }
    pub mod green {
        use crate::Rgb;

        pub const GROUND: Rgb = Rgb { red: 0x22, green: 0x69, blue: 0x4A };
        pub const DISC: Rgb = Rgb { red: 0x36, green: 0x85, blue: 0x5F };
        pub const TEXT: Rgb = Rgb { red: 0xFF, green: 0xFF, blue: 0xFF };
    }
}

pub mod onboarding_parts {
    pub mod part {
        use crate::Rgb;

        pub const KEYCAP: Rgb = Rgb { red: 0xFF, green: 0xFF, blue: 0xFF };
        pub const KEYCAP_TEXT: Rgb = Rgb { red: 0x17, green: 0x18, blue: 0x1D };
        pub const HIGHLIGHT: Rgb = Rgb { red: 0xFF, green: 0xD3, blue: 0x4D };
        pub const HIGHLIGHT_TEXT: Rgb = Rgb { red: 0x20, green: 0x22, blue: 0x2B };
        pub const FOOTER: Rgb = Rgb { red: 0x0A, green: 0x0C, blue: 0x1C };
        pub const SHADOW: Rgb = Rgb { red: 0x00, green: 0x00, blue: 0x00 };
        pub const TERMINAL: Rgb = Rgb { red: 0x0D, green: 0x11, blue: 0x17 };
        pub const TERMINAL_TEXT: Rgb = Rgb { red: 0xD8, green: 0xF3, blue: 0xDC };
        pub const SKY: Rgb = Rgb { red: 0x7C, green: 0xC0, blue: 0xF0 };
        pub const GRASS: Rgb = Rgb { red: 0x5D, green: 0xA3, blue: 0x4A };
        pub const LEAF: Rgb = Rgb { red: 0x3C, green: 0x8B, blue: 0x3A };
        pub const TRUNK: Rgb = Rgb { red: 0x8A, green: 0x5A, blue: 0x34 };
        pub const PLAYER: Rgb = Rgb { red: 0xE8, green: 0x6A, blue: 0x3A };
        pub const STOP: Rgb = Rgb { red: 0xD9, green: 0x3A, blue: 0x50 };
        pub const PANEL: Rgb = Rgb { red: 0xDF, green: 0xE6, blue: 0xF7 };
    }
}

pub mod onboarding_sky {
    use crate::Rgb;

    pub const BACKDROP: Rgb = Rgb { red: 0x06, green: 0x07, blue: 0x1A };
    pub const PAPER: Rgb = Rgb { red: 0xFE, green: 0xFD, blue: 0xFA };
    pub const WHITE: Rgb = Rgb { red: 0xFF, green: 0xFD, blue: 0xF9 };
    pub const INK: Rgb = Rgb { red: 0x17, green: 0x15, blue: 0x1F };
    pub const QUIET_INK: Rgb = Rgb { red: 0x6A, green: 0x65, blue: 0x58 };
    pub const RULE: Rgb = Rgb { red: 0xE8, green: 0xE3, blue: 0xDA };
    pub const CARET: Rgb = Rgb { red: 0xFF, green: 0xDB, blue: 0xD6 };
    pub const CHIP: Rgb = Rgb { red: 0x5C, green: 0x57, blue: 0x70 };
    pub const NOTICE: Rgb = Rgb { red: 0xBF, green: 0x24, blue: 0x33 };
    pub const RIBBON: Rgb = Rgb { red: 0xF4, green: 0xF1, blue: 0xFF };
    pub const RIBBON_BACK: Rgb = Rgb { red: 0xFF, green: 0x9C, blue: 0x93 };
    pub const RIBBON_CARET: Rgb = Rgb { red: 0xFF, green: 0x7F, blue: 0x87 };
    pub const KEY: Rgb = Rgb { red: 0x80, green: 0x80, blue: 0x96 };
    pub const BACKDROP_OPACITY: f32 = 0.62;
    pub const THEMES: [[Rgb; 4]; 10] = [
        [
            Rgb { red: 0x2B, green: 0x1F, blue: 0xC4 },
            Rgb { red: 0x7A, green: 0x63, blue: 0xFF },
            Rgb { red: 0xFF, green: 0x6B, blue: 0x7E },
            Rgb { red: 0xFF, green: 0xC7, blue: 0xA0 },
        ],
        [
            Rgb { red: 0x1E, green: 0x33, blue: 0xD6 },
            Rgb { red: 0x5F, green: 0x86, blue: 0xFF },
            Rgb { red: 0xA6, green: 0xD0, blue: 0xFF },
            Rgb { red: 0xF0, green: 0xDB, blue: 0xFF },
        ],
        [
            Rgb { red: 0x14, green: 0x1A, blue: 0x4A },
            Rgb { red: 0x3E, green: 0x49, blue: 0xB0 },
            Rgb { red: 0x98, green: 0xA2, blue: 0xFF },
            Rgb { red: 0xFF, green: 0x9E, blue: 0x85 },
        ],
        [
            Rgb { red: 0x5B, green: 0x6B, blue: 0x86 },
            Rgb { red: 0x93, green: 0xA3, blue: 0xB8 },
            Rgb { red: 0xCD, green: 0xD3, blue: 0xDB },
            Rgb { red: 0xF2, green: 0xE6, blue: 0xD8 },
        ],
        [
            Rgb { red: 0x2A, green: 0x0A, blue: 0x5E },
            Rgb { red: 0x7A, green: 0x2A, blue: 0x9E },
            Rgb { red: 0xFF, green: 0x3F, blue: 0x9B },
            Rgb { red: 0xFF, green: 0xC7, blue: 0x66 },
        ],
        [
            Rgb { red: 0xA8, green: 0x32, blue: 0x3C },
            Rgb { red: 0xE8, green: 0x70, blue: 0x5A },
            Rgb { red: 0xF6, green: 0xB0, blue: 0x7C },
            Rgb { red: 0xFC, green: 0xE6, blue: 0xBC },
        ],
        [
            Rgb { red: 0x45, green: 0x10, blue: 0x9A },
            Rgb { red: 0xC5, green: 0x27, blue: 0xB0 },
            Rgb { red: 0xFF, green: 0x5A, blue: 0x9D },
            Rgb { red: 0x74, green: 0xE8, blue: 0xEE },
        ],
        [
            Rgb { red: 0x0A, green: 0x5A, blue: 0x45 },
            Rgb { red: 0x2F, green: 0xA0, blue: 0x6C },
            Rgb { red: 0xA9, green: 0xDD, blue: 0x86 },
            Rgb { red: 0xF8, green: 0xEA, blue: 0x94 },
        ],
        [
            Rgb { red: 0x2F, green: 0x58, blue: 0x80 },
            Rgb { red: 0x78, green: 0xA9, blue: 0xC8 },
            Rgb { red: 0xCF, green: 0xE0, blue: 0xE0 },
            Rgb { red: 0xFA, green: 0xD5, blue: 0xB8 },
        ],
        [
            Rgb { red: 0x10, green: 0x10, blue: 0x14 },
            Rgb { red: 0x4A, green: 0x4A, blue: 0x55 },
            Rgb { red: 0x00, green: 0xA5, blue: 0xB8 },
            Rgb { red: 0xFF, green: 0xE6, blue: 0x00 },
        ],
    ];
    pub const CHAPTERS: [[Rgb; 4]; 10] = [
        [
            Rgb { red: 0x0F, green: 0x2F, blue: 0x9E },
            Rgb { red: 0x2F, green: 0x7B, blue: 0xFF },
            Rgb { red: 0x6F, green: 0xD0, blue: 0xF5 },
            Rgb { red: 0xD9, green: 0xF4, blue: 0xE6 },
        ],
        [
            Rgb { red: 0x4A, green: 0x1D, blue: 0x9E },
            Rgb { red: 0x9A, green: 0x5B, blue: 0xEE },
            Rgb { red: 0xF5, green: 0x8B, blue: 0xC2 },
            Rgb { red: 0xFF, green: 0xDD, blue: 0xB8 },
        ],
        [
            Rgb { red: 0x06, green: 0x50, blue: 0x5A },
            Rgb { red: 0x15, green: 0x9C, blue: 0x94 },
            Rgb { red: 0x8F, green: 0xDD, blue: 0xB0 },
            Rgb { red: 0xF6, green: 0xEF, blue: 0xAE },
        ],
        [
            Rgb { red: 0xB2, green: 0x33, blue: 0x1B },
            Rgb { red: 0xF2, green: 0x75, blue: 0x3A },
            Rgb { red: 0xFF, green: 0xB5, blue: 0x5E },
            Rgb { red: 0xFF, green: 0xE7, blue: 0xB0 },
        ],
        [
            Rgb { red: 0x7E, green: 0x11, blue: 0x40 },
            Rgb { red: 0xE0, green: 0x42, blue: 0x6A },
            Rgb { red: 0xFF, green: 0x94, blue: 0x86 },
            Rgb { red: 0xFF, green: 0xDD, blue: 0xB4 },
        ],
        [
            Rgb { red: 0x0C, green: 0x1B, blue: 0x4D },
            Rgb { red: 0x2C, green: 0x4F, blue: 0xA8 },
            Rgb { red: 0x7C, green: 0x9B, blue: 0xE8 },
            Rgb { red: 0xF2, green: 0xC7, blue: 0xD8 },
        ],
        [
            Rgb { red: 0x0C, green: 0x51, blue: 0x36 },
            Rgb { red: 0x3C, green: 0x9A, blue: 0x5E },
            Rgb { red: 0xB3, green: 0xDB, blue: 0x82 },
            Rgb { red: 0xFA, green: 0xEF, blue: 0xA6 },
        ],
        [
            Rgb { red: 0x2A, green: 0x23, blue: 0x93 },
            Rgb { red: 0x6A, green: 0x6B, blue: 0xF0 },
            Rgb { red: 0xB9, green: 0xA6, blue: 0xFF },
            Rgb { red: 0xFF, green: 0xD2, blue: 0xCC },
        ],
        [
            Rgb { red: 0x82, green: 0x20, blue: 0x5E },
            Rgb { red: 0xE2, green: 0x56, blue: 0x8F },
            Rgb { red: 0xFF, green: 0xA1, blue: 0x7E },
            Rgb { red: 0xFF, green: 0xE3, blue: 0xA6 },
        ],
        [
            Rgb { red: 0x14, green: 0x32, blue: 0x4F },
            Rgb { red: 0x3B, green: 0x78, blue: 0xA2 },
            Rgb { red: 0x9F, green: 0xCF, blue: 0xD2 },
            Rgb { red: 0xF7, green: 0xE0, blue: 0xBE },
        ],
    ];
    pub const RAIN: [Rgb; 4] = [
        Rgb { red: 0x17, green: 0x3A, blue: 0x9E },
        Rgb { red: 0x4A, green: 0x7F, blue: 0xE0 },
        Rgb { red: 0x8F, green: 0xB9, blue: 0xEC },
        Rgb { red: 0xC9, green: 0xDD, blue: 0xF2 },
    ];
    pub const SUN: [Rgb; 4] = [
        Rgb { red: 0xE8, green: 0x47, blue: 0x2B },
        Rgb { red: 0xFF, green: 0x8A, blue: 0x3A },
        Rgb { red: 0xFF, green: 0xBE, blue: 0x55 },
        Rgb { red: 0xFF, green: 0xE9, blue: 0xAE },
    ];
    pub const NIGHT: [Rgb; 4] = [
        Rgb { red: 0x08, green: 0x0C, blue: 0x38 },
        Rgb { red: 0x24, green: 0x2A, blue: 0x85 },
        Rgb { red: 0x5B, green: 0x4F, blue: 0xC0 },
        Rgb { red: 0xB7, green: 0xA2, blue: 0xF0 },
    ];
    pub const STILL: [Rgb; 4] = [
        Rgb { red: 0x3C, green: 0x3C, blue: 0x49 },
        Rgb { red: 0x63, green: 0x63, blue: 0x6F },
        Rgb { red: 0x8B, green: 0x8B, blue: 0x97 },
        Rgb { red: 0xB4, green: 0xB4, blue: 0xBE },
    ];
}

pub mod size {
    pub mod space {
        pub const XXS: f32 = 2.0;
        pub const XS: f32 = 4.0;
        pub const SM: f32 = 8.0;
        pub const MD: f32 = 12.0;
        pub const LG: f32 = 16.0;
        pub const XL: f32 = 24.0;
        pub const FINE: f32 = 2.0;
        pub const INSET: f32 = 4.0;
        pub const INLINE: f32 = 4.0;
        pub const STACK: f32 = 4.0;
        pub const GROUP: f32 = 8.0;
        pub const SECTION: f32 = 12.0;
        pub const WINDOW: f32 = 12.0;
        pub const PAGE: f32 = 24.0;
    }
    pub mod text {
        pub const CANDIDATE: f32 = 15.0;
        pub const CANDIDATE_LINE: f32 = 20.0;
        pub const BODY: f32 = 13.0;
        pub const BODY_LINE: f32 = 20.0;
        pub const SMALL: f32 = 11.0;
        pub const SMALL_LINE: f32 = 16.0;
        pub const TAG: f32 = 10.0;
        pub const TAG_LINE: f32 = 12.0;
    }
    pub mod part {
        pub const WINDOW_RADIUS: f32 = 12.0;
        pub const CARD_RADIUS: f32 = 12.0;
        pub const ROW_HEIGHT: f32 = 28.0;
        pub const ROW_PADDING_X: f32 = 4.0;
        pub const ROW_RADIUS: f32 = 8.0;
        pub const FIELD_HEIGHT: f32 = 28.0;
        pub const FIELD_PADDING_X: f32 = 8.0;
        pub const FIELD_PADDING_Y: f32 = 4.0;
        pub const FIELD_RADIUS: f32 = 8.0;
        pub const TAG_HEIGHT: f32 = 16.0;
        pub const TAG_PADDING_X: f32 = 4.0;
        pub const TAG_PADDING_Y: f32 = 2.0;
        pub const TAG_GLYPH_GAP: f32 = 2.0;
        pub const TAG_RADIUS: f32 = 4.0;
        pub const BADGE_SIZE: f32 = 16.0;
        pub const BADGE_GAP: f32 = 8.0;
        pub const ICON_SIZE: f32 = 16.0;
        pub const ICON_PADDING: f32 = 3.0;
        pub const ICON_RADIUS: f32 = 4.0;
        pub const STROKE: f32 = 1.0;
        pub const PILL_PADDING_X: f32 = 28.0;
        pub const PILL_PADDING_X_CHOICE: f32 = 20.0;
        pub const PILL_PADDING_X_SMALL: f32 = 18.0;
        pub const KEY_PILL_PADDING_X: f32 = 13.0;
        pub const KEY_PILL_GAP: f32 = 6.0;
        pub const PAGE_DOT_GAP: f32 = 7.0;
    }
    pub mod candidate {
        pub const ROW_HEIGHT: f32 = 28.0;
        pub const FONT_SIZE: f32 = 15.0;
        pub const FONT_SIZE_MIN: f32 = 12.0;
        pub const FONT_SIZE_MAX: f32 = 24.0;
        pub const INDEX_WIDTH: f32 = 18.0;
        pub const PADDING_X: f32 = 8.0;
        pub const FRAME_WIDTH: f32 = 1.0;
        pub const BEVEL_WIDTH: f32 = 1.0;
        pub const MAX_VISIBLE: f32 = 9.0;
        pub const SHADOW_OFFSET: f32 = 2.0;
        pub const LABEL_FONT_SIZE: f32 = 11.0;
        pub const VARIANT_PADDING_X: f32 = 4.0;
        pub const SECTION_PADDING_Y: f32 = 4.0;
        pub const MIN_WIDTH: f32 = 180.0;
        pub const MAX_WIDTH: f32 = 720.0;
        pub const GRID_MAX_WIDTH: f32 = 960.0;
        pub const SCREEN_MARGIN: f32 = 16.0;
        pub const TRUNCATION_CONTEXT: f32 = 4.0;
        pub const DETAIL_GAP: f32 = 8.0;
        pub const COLUMN_GAP: f32 = 8.0;
    }
    pub mod mode_indicator {
        pub const FONT_SIZE: f32 = 14.0;
        pub const PADDING_X: f32 = 8.0;
        pub const PADDING_Y: f32 = 4.0;
        pub const SYSTEM_INDICATOR_CLEARANCE: f32 = 32.0;
    }
    pub mod branch {
        pub const TRUNK_GAP: f32 = 12.0;
        pub const BRANCH_INDENT: f32 = 16.0;
        pub const BRANCH_STEM_X: f32 = 4.0;
        pub const LINE_WIDTH: f32 = 1.0;
        pub const LINE_WIDTH_SELECTED: f32 = 2.0;
        pub const UNDERLINE_OFFSET: f32 = 2.0;
        pub const SPLIT_BADGE_SIZE: f32 = 13.0;
        pub const SPLIT_BADGE_FONT_SIZE: f32 = 9.0;
        pub const SPLIT_BADGE_GAP: f32 = 2.0;
    }
    pub mod branch_map {
        pub const STOP_SIZE: f32 = 8.0;
        pub const STOP_SIZE_SELECTED: f32 = 10.0;
        pub const RAIL_HEIGHT: f32 = 16.0;
        pub const SEGMENT_GAP: f32 = 8.0;
        pub const STEM_GAP: f32 = 8.0;
        pub const STATION_GAP: f32 = 12.0;
        pub const ROW_GAP: f32 = 12.0;
        pub const MEANING_INDENT: f32 = 8.0;
        pub const MEANING_WIDTH: f32 = 240.0;
        pub const GRIP_SIZE: f32 = 3.0;
        pub const MORE_SIZE: f32 = 4.0;
        pub const BADGE_RADIUS: f32 = 5.0;
        pub const PAGE_DOT_SIZE: f32 = 4.0;
        pub const PAGE_DOT_PITCH: f32 = 8.0;
        pub const PAGE_DOT_LIMIT: f32 = 12.0;
        pub const STUB_LENGTH: f32 = 24.0;
        pub const FADE_WIDTH: f32 = 48.0;
    }
    pub mod settings {
        pub const WINDOW_WIDTH: f32 = 820.0;
        pub const WINDOW_HEIGHT: f32 = 580.0;
        pub const SIDEBAR_WIDTH: f32 = 190.0;
        pub const KEYMAP_STATE_WIDTH: f32 = 120.0;
        pub const KEYMAP_KEY_WIDTH: f32 = 150.0;
        pub const KEYMAP_MARK_WIDTH: f32 = 22.0;
        pub const KEYMAP_CAPTURE_HEIGHT: f32 = 22.0;
        pub const RULE_TABLE_HEIGHT: f32 = 220.0;
        pub const COMMAND_EDITOR_WIDTH: f32 = 460.0;
        pub const IMPORT_PREVIEW_WIDTH: f32 = 640.0;
        pub const IMPORT_PREVIEW_TABLE_HEIGHT: f32 = 360.0;
        pub const IMPORT_PREVIEW_LINE_COLUMN_WIDTH: f32 = 56.0;
        pub const IMPORT_PREVIEW_KIND_COLUMN_WIDTH: f32 = 112.0;
        pub const RULE_SEARCH_WIDTH: f32 = 160.0;
        pub const PREVIEW_CHIP_PADDING_X: f32 = 8.0;
        pub const PREVIEW_CHIP_PADDING_Y: f32 = 2.0;
        pub const PREVIEW_CHIP_RADIUS: f32 = 6.0;
        pub const PREVIEW_CHIP_GAP: f32 = 4.0;
        pub const PREVIEW_BUTTON_GAP: f32 = 8.0;
        pub const RULE_CHECK_COLUMN_WIDTH: f32 = 40.0;
        pub const RULE_KEY_COLUMN_WIDTH: f32 = 160.0;
        pub const RULE_VALUE_COLUMN_WIDTH: f32 = 150.0;
        pub const RULE_NOTE_FIELD_GAP: f32 = 8.0;
        pub const RULE_KIND_COLUMN_WIDTH: f32 = 120.0;
        pub const COMMAND_READING_COLUMN_WIDTH: f32 = 110.0;
        pub const COMMAND_TITLE_COLUMN_WIDTH: f32 = 120.0;
        pub const COMMAND_KIND_COLUMN_WIDTH: f32 = 130.0;
        pub const RULE_PROFILE_COLUMN_WIDTH: f32 = 210.0;
        pub const FORM_MARGIN: f32 = 20.0;
        pub const TABLE_HEADER_INSET: f32 = 10.0;
        pub const TABLE_COLUMN_SPACING: f32 = 17.0;
        pub const TABLE_POPUP_TEXT_INSET: f32 = 21.0;
        pub const THEME_EDITOR_WIDTH: f32 = 640.0;
        pub const THEME_EDITOR_HEIGHT: f32 = 720.0;
        pub const USER_DICTIONARY_TABLE_HEIGHT: f32 = 280.0;
        pub const PREVIEW_PADDING: f32 = 24.0;
        pub const KEY_FILTER_RADIUS: f32 = 5.0;
        pub const FONT_SLIDER_WIDTH: f32 = 220.0;
        pub const SECONDS_SLIDER_WIDTH: f32 = 180.0;
        pub const SECONDS_LABEL_WIDTH: f32 = 52.0;
        pub const THEME_SWATCH_WIDTH: f32 = 40.0;
        pub const ABOUT_ICON: f32 = 64.0;
        pub const THEME_SWATCH_HEIGHT: f32 = 20.0;
        pub const THEME_SWATCH_GAP: f32 = 4.0;
        pub const THEME_SWATCH_FONT_SIZE: f32 = 11.0;
        pub const THEME_SWATCH_SELECTION_WIDTH: f32 = 12.0;
        pub const THEME_SWATCH_SELECTION_HEIGHT: f32 = 10.0;
        pub const THEME_SWATCH_RADIUS: f32 = 6.0;
    }
    pub mod glass {
        pub const CORNER_RADIUS: f32 = 12.0;
        pub const WINDOW_PADDING: f32 = 12.0;
        pub const COMPACT_PADDING_X: f32 = 8.0;
        pub const COMPACT_PADDING_Y: f32 = 4.0;
        pub const SEPARATOR_GAP: f32 = 12.0;
        pub const ROW_PADDING_X: f32 = 4.0;
        pub const HEADER_HEIGHT: f32 = 16.0;
        pub const ROW_HEIGHT: f32 = 28.0;
        pub const LABEL_FONT_SIZE: f32 = 11.5;
        pub const KEY_FONT_SIZE: f32 = 10.5;
        pub const BADGE_SIZE: f32 = 16.0;
        pub const BADGE_GAP: f32 = 8.0;
        pub const SELECTION_RADIUS: f32 = 8.0;
        pub const KEYCAP_RADIUS: f32 = 4.0;
        pub const KEYCAP_PADDING_X: f32 = 4.0;
        pub const KEYCAP_PADDING_Y: f32 = 3.0;
        pub const KEYCAP_HEIGHT: f32 = 16.0;
        pub const HINT_GAP: f32 = 8.0;
        pub const EDITING_CARET_WIDTH: f32 = 2.0;
        pub const EDITING_MIN_WIDTH: f32 = 16.0;
        pub const HINT_LINE_GAP: f32 = 4.0;
        pub const FOOTER_HEIGHT: f32 = 28.0;
        pub const TRUNK_GAP: f32 = 8.0;
        pub const BRANCH_INDENT: f32 = 28.0;
        pub const BRANCH_STEM_X: f32 = 12.0;
        pub const LINE_WIDTH: f32 = 1.5;
        pub const LINE_WIDTH_SELECTED: f32 = 2.0;
        pub const UNDERLINE_OFFSET: f32 = 4.0;
        pub const MODE_INDICATOR_SIZE: f32 = 32.0;
        pub const MODE_INDICATOR_FONT_SIZE: f32 = 17.0;
        pub const SELECTION_INSET_Y: f32 = 2.0;
        pub const BRANCH_TURN_RADIUS: f32 = 8.0;
        pub const DOT_PITCH: f32 = 5.0;
        pub const KEYCAP_PART_GAP: f32 = 2.0;
        pub const KEYCAP_GAP: f32 = 4.0;
        pub const SHADOW_RADIUS: f32 = 12.0;
        pub const SHADOW_OFFSET_Y: f32 = 3.0;
        pub const TAG_HEIGHT: f32 = 16.0;
        pub const TAG_PADDING_X: f32 = 4.0;
        pub const TAG_RADIUS: f32 = 4.0;
        pub const NOTE_ICON_SIZE: f32 = 16.0;
        pub const COMMAND_ICON_SIZE: f32 = 18.0;
        pub const COMMAND_ICON_RADIUS: f32 = 5.0;
        pub const NOTE_GAP: f32 = 8.0;
    }
    pub mod meaning {
        pub const MARKER_WIDTH: f32 = 16.0;
        pub const MARKER_GAP: f32 = 4.0;
        pub const HEADER_GAP: f32 = 8.0;
        pub const SENSE_GAP: f32 = 8.0;
        pub const EXAMPLE_GAP: f32 = 4.0;
        pub const EXAMPLE_INDENT: f32 = 12.0;
        pub const EXAMPLE_BAR_WIDTH: f32 = 2.0;
        pub const MEANING_PITCH: f32 = 20.0;
        pub const EXAMPLE_PITCH: f32 = 16.0;
        pub const OTHERS_GAP: f32 = 12.0;
        pub const PART_OF_SPEECH_GAP: f32 = 4.0;
        pub const PART_OF_SPEECH_HEIGHT: f32 = 16.0;
        pub const PART_OF_SPEECH_PADDING_X: f32 = 4.0;
        pub const TAG_GAP: f32 = 4.0;
        pub const HEADWORD_FONT_SIZE: f32 = 15.0;
        pub const BODY_FONT_SIZE: f32 = 13.0;
        pub const EXAMPLE_FONT_SIZE: f32 = 11.0;
        pub const PART_OF_SPEECH_FONT_SIZE: f32 = 10.0;
        pub const NUMBER_FONT_SIZE: f32 = 10.0;
        pub const ICON_SIZE: f32 = 13.0;
        pub const LIST_WIDTH: f32 = 288.0;
        pub const MEANING_LINES: f32 = 3.0;
        pub const EXAMPLE_LINES: f32 = 2.0;
    }
    pub mod handwriting {
        pub const WIDTH: f32 = 284.0;
        pub const HEIGHT: f32 = 332.0;
        pub const CANVAS_SIZE: f32 = 260.0;
        pub const CANVAS_PADDING: f32 = 12.0;
        pub const STROKE_WIDTH: f32 = 5.0;
        pub const FRAME_WIDTH: f32 = 1.0;
        pub const GUIDE_DASH: f32 = 4.0;
        pub const ANCHOR_GAP: f32 = 4.0;
        pub const CANDIDATE_GAP: f32 = 8.0;
        pub const CANDIDATE_FONT_SIZE: f32 = 18.0;
        pub const TITLE_HEIGHT: f32 = 32.0;
        pub const CAPTION_BUTTON_WIDTH: f32 = 46.0;
        pub const CAPTION_FONT_SIZE: f32 = 12.0;
        pub const CAPTION_ICON_SIZE: f32 = 10.0;
        pub const CONTROL_HEIGHT: f32 = 32.0;
        pub const CONTROL_RADIUS: f32 = 4.0;
        pub const CONTROL_PADDING_X: f32 = 12.0;
        pub const LABEL_FONT_SIZE: f32 = 14.0;
        pub const ICON_BUTTON_WIDTH: f32 = 32.0;
        pub const ICON_SIZE: f32 = 16.0;
        pub const RESIZE_BORDER: f32 = 6.0;
        pub const SCROLL_FADE: f32 = 20.0;
        pub const WHEEL_STEP: f32 = 48.0;
        pub const PROMPT_PADDING_Y: f32 = 4.0;
    }
    pub mod prediction {
        pub const GAP: f32 = 8.0;
        pub const PADDING_X: f32 = 8.0;
        pub const PADDING_Y: f32 = 4.0;
        pub const KEY_GAP: f32 = 8.0;
    }
    pub mod reading {
        pub const GAP: f32 = 4.0;
        pub const PADDING_X: f32 = 8.0;
        pub const PADDING_Y: f32 = 2.0;
        pub const MAX_WIDTH: f32 = 320.0;
    }
    pub mod palette {
        pub const PADDING: f32 = 12.0;
        pub const SECTION_GAP: f32 = 12.0;
        pub const GROUP_GAP: f32 = 8.0;
        pub const ITEM_GAP: f32 = 4.0;
        pub const INSET: f32 = 2.0;
        pub const CONTROL_HEIGHT: f32 = 28.0;
        pub const CONTROL_PADDING_X: f32 = 8.0;
        pub const SEARCH_RADIUS: f32 = 8.0;
        pub const SEARCH_FONT_SIZE: f32 = 14.0;
        pub const SEARCH_ICON_SIZE: f32 = 13.0;
        pub const MODE_FONT_SIZE: f32 = 12.0;
        pub const TAB_ICON_SIZE: f32 = 14.0;
        pub const TEXT_ROW_HEIGHT: f32 = 16.0;
        pub const HEADING_FONT_SIZE: f32 = 11.0;
        pub const CELL_RADIUS: f32 = 6.0;
        pub const EMOJI_SCALE: f32 = 0.7;
        pub const SYMBOL_SCALE: f32 = 0.55;
        pub const KAOMOJI_SCALE: f32 = 0.4;
        pub const KAOMOJI_MIN_FONT_SIZE: f32 = 9.0;
        pub const KAOMOJI_PADDING_X: f32 = 4.0;
        pub const SELECTION_STROKE: f32 = 2.0;
        pub const SCROLLBAR_WIDTH: f32 = 3.0;
        pub const SCROLLBAR_MIN_LENGTH: f32 = 16.0;
        pub const TILE_SIZE: f32 = 48.0;
        pub const TILE_PADDING: f32 = 8.0;
        pub const PREVIEW_GLYPH_SIZE: f32 = 40.0;
        pub const PREVIEW_SYMBOL_BOOST: f32 = 1.2;
        pub const PREVIEW_KAOMOJI_FONT_SIZE: f32 = 18.0;
        pub const PREVIEW_KAOMOJI_WIDTH: f32 = 0.45;
        pub const PREVIEW_HEADING_HEIGHT: f32 = 20.0;
        pub const PREVIEW_LABEL_FONT_SIZE: f32 = 10.0;
        pub const PREVIEW_NAME_LINES: f32 = 2.0;
        pub const CHIP_PADDING_X: f32 = 4.0;
        pub const CHIP_PADDING_Y: f32 = 2.0;
        pub const CHIP_RADIUS: f32 = 3.0;
        pub const NAME_FONT_SIZE: f32 = 13.0;
        pub const DETAIL_FONT_SIZE: f32 = 11.0;
        pub const CODE_FONT_SIZE: f32 = 10.0;
        pub const PREVIEW_CHIP_SMALL_FONT_SIZE: f32 = 8.0;
        pub const SKIN_BUTTON_PADDING: f32 = 3.0;
        pub const PICKER_CELL_SIZE: f32 = 36.0;
        pub const CELL_PADDING: f32 = 4.0;
        pub const PROBE_FONT_SIZE: f32 = 20.0;
        pub const OPEN_RISE: f32 = 6.0;
        pub const CONTENT_SHIFT: f32 = 18.0;
        pub const POP_SCALE: f32 = 0.9;
        pub const PIN_BOUNCE: f32 = 1.35;
    }
    pub mod snapshot {
        pub const MARGIN: f32 = 16.0;
        pub const SCALE: f32 = 2.0;
    }
    pub mod settings_windows {
        pub const PAGE_PADDING_X: f32 = 36.0;
        pub const SCROLL_LINE: f32 = 40.0;
        pub const LIST_HEIGHT: f32 = 220.0;
        pub const BUTTON_WIDTH: f32 = 96.0;
        pub const BUTTON_PADDING_X: f32 = 12.0;
        pub const PAGE_PADDING_TOP: f32 = 20.0;
        pub const TITLE_FONT_SIZE: f32 = 28.0;
        pub const SECTION_FONT_SIZE: f32 = 14.0;
        pub const HEADING_FONT_SIZE: f32 = 18.0;
        pub const BODY_FONT_SIZE: f32 = 14.0;
        pub const CAPTION_FONT_SIZE: f32 = 12.0;
        pub const ICON_FONT_SIZE: f32 = 16.0;
        pub const SECTION_GAP: f32 = 36.0;
        pub const FIRST_SECTION_GAP: f32 = 24.0;
        pub const SECTION_TITLE_HEIGHT: f32 = 36.0;
        pub const CARD_GAP: f32 = 4.0;
        pub const CARD_RADIUS: f32 = 4.0;
        pub const CARD_PADDING_X: f32 = 16.0;
        pub const ROW_HEIGHT: f32 = 48.0;
        pub const CONTROL_HEIGHT: f32 = 32.0;
        pub const DROPDOWN_HEIGHT: f32 = 384.0;
        pub const CONTROL_WIDTH: f32 = 240.0;
        pub const SWITCH_WIDTH: f32 = 40.0;
        pub const SWITCH_HEIGHT: f32 = 20.0;
        pub const RESET_SIZE: f32 = 28.0;
        pub const NAV_ITEM_HEIGHT: f32 = 36.0;
        pub const NAV_HEADER_HEIGHT: f32 = 32.0;
        pub const NAV_PADDING_X: f32 = 12.0;
        pub const NAV_INDICATOR_WIDTH: f32 = 3.0;
        pub const NAV_INDICATOR_HEIGHT: f32 = 16.0;
        pub const NAV_ICON_GAP: f32 = 12.0;
        pub const SEARCH_HEIGHT: f32 = 32.0;
        pub const NOTE_LINE_HEIGHT: f32 = 18.0;
        pub const TITLE_HEIGHT: f32 = 52.0;
        pub const BODY_LINE_HEIGHT: f32 = 20.0;
        pub const CONTENT_MAX_WIDTH: f32 = 1000.0;
        pub const CONTROL_GAP: f32 = 8.0;
        pub const TOGGLE_WIDTH: f32 = 96.0;
        pub const STEPPER_WIDTH: f32 = 160.0;
        pub const SECONDS_LABEL_WIDTH: f32 = 56.0;
        pub const NAV_WIDTH: f32 = 280.0;
        pub const WINDOW_WIDTH: f32 = 1000.0;
        pub const WINDOW_HEIGHT: f32 = 700.0;
        pub const WINDOW_MIN_WIDTH: f32 = 640.0;
        pub const WINDOW_MIN_HEIGHT: f32 = 480.0;
        pub const NAV_GROUP_GAP: f32 = 12.0;
        pub const NAV_HEADER_FONT_SIZE: f32 = 12.0;
        pub const CONTROL_RADIUS: f32 = 4.0;
        pub const FIELD_PADDING_X: f32 = 11.0;
        pub const FIELD_PADDING_Y: f32 = 5.0;
        pub const FOCUS_STROKE: f32 = 2.0;
        pub const CHEVRON_SIZE: f32 = 12.0;
        pub const FLYOUT_PADDING: f32 = 4.0;
        pub const FLYOUT_ITEM_HEIGHT: f32 = 32.0;
        pub const FLYOUT_RADIUS: f32 = 8.0;
        pub const TABLE_ROW_HEIGHT: f32 = 30.0;
        pub const TABLE_HEADER_HEIGHT: f32 = 32.0;
        pub const SCROLLBAR_THIN: f32 = 2.0;
        pub const SCROLLBAR_WIDE: f32 = 6.0;
        pub const SCROLLBAR_MARGIN: f32 = 2.0;
        pub const SCROLLBAR_HIT: f32 = 14.0;
        pub const SCROLLBAR_MIN_THUMB: f32 = 24.0;
        pub const PROGRESS_RING_SIZE: f32 = 32.0;
        pub const PROGRESS_RING_STROKE: f32 = 3.0;
        pub const PAGE_ENTER_OFFSET: f32 = 12.0;
        pub const WHEEL_STEP: f32 = 48.0;
        pub const WIZARD_WIDTH: f32 = 920.0;
        pub const WIZARD_HEIGHT: f32 = 640.0;
        pub const WIZARD_TEXT_WIDTH: f32 = 380.0;
        pub const WIZARD_FOOTER_HEIGHT: f32 = 72.0;
        pub const WIZARD_STEP_BAR: f32 = 4.0;
        pub const WIZARD_OPTION_HEIGHT: f32 = 44.0;
        pub const WIZARD_OPTION_NOTE_HEIGHT: f32 = 64.0;
        pub const WIZARD_RADIO_SIZE: f32 = 20.0;
        pub const WIZARD_DEMO_FONT_SIZE: f32 = 20.0;
        pub const WIZARD_DEMO_LINE_HEIGHT: f32 = 34.0;
        pub const WIZARD_KEYCAP_HEIGHT: f32 = 40.0;
        pub const WIZARD_KEYCAP_MIN_WIDTH: f32 = 48.0;
        pub const WIZARD_MODE_SIZE: f32 = 28.0;
        pub const WIZARD_HERO_SIZE: f32 = 72.0;
        pub const STEPPER_BUTTON_WIDTH: f32 = 32.0;
        pub const ICON_BUTTON_WIDTH: f32 = 40.0;
        pub const DIALOG_RADIUS: f32 = 8.0;
        pub const SLIDER_TRACK_HEIGHT: f32 = 4.0;
        pub const SLIDER_THUMB_SIZE: f32 = 20.0;
        pub const SLIDER_THUMB_INNER: f32 = 12.0;
        pub const SLIDER_THUMB_INNER_HOVER: f32 = 14.0;
        pub const CARD_PADDING_Y: f32 = 12.0;
        pub const FOOTER_GAP: f32 = 8.0;
        pub const LABEL_MIN_WIDTH: f32 = 160.0;
        pub const RADIO_SIZE: f32 = 20.0;
        pub const RADIO_DOT: f32 = 10.0;
        pub const THEME_SWATCH_WIDTH: f32 = 40.0;
        pub const THEME_SWATCH_HEIGHT: f32 = 20.0;
        pub const THEME_SWATCH_GAP: f32 = 4.0;
        pub const THEME_SWATCH_SELECTION_WIDTH: f32 = 12.0;
        pub const THEME_SWATCH_SELECTION_HEIGHT: f32 = 10.0;
        pub const THEME_SWATCH_RADIUS: f32 = 6.0;
        pub const THEME_SWATCH_FONT_SIZE: f32 = 11.0;
        pub const ABOUT_ICON: f32 = 64.0;
        pub const KEYMAP_LIST_HEIGHT: f32 = 400.0;
        pub const SEGMENT_INSET: f32 = 2.0;
        pub const LIST_ARROW_WIDTH: f32 = 24.0;
        pub const TITLE_BAR_HEIGHT: f32 = 32.0;
        pub const TITLE_BAR_ICON_SIZE: f32 = 16.0;
        pub const TITLE_BAR_PADDING_X: f32 = 16.0;
        pub const ABOUT_TITLE_FONT_SIZE: f32 = 20.0;
        pub const SWITCH_KNOB_OFF: f32 = 12.0;
        pub const SWITCH_KNOB_ON: f32 = 14.0;
        pub const SWITCH_KNOB_PRESSED: f32 = 2.0;
        pub const SEGMENT_MIN_WIDTH: f32 = 120.0;
        pub const TABLE_ROW_INSET: f32 = 2.0;
        pub const TABLE_INDICATOR_INSET: f32 = 8.0;
        pub const TOOLTIP_OFFSET: f32 = 24.0;
        pub const PREVIEW_LINES: f32 = 2.0;
        pub const MACRO_PREVIEW_LINES: f32 = 5.0;
        pub const REPORT_LINES: f32 = 4.0;
        pub const STATUS_LINES: f32 = 3.0;
        pub const PAGE_SCROLL: f32 = 0.8;
        pub const TABLE_PAGE_ROWS: f32 = 4.0;
    }
    pub mod standard_theme {
        pub const CORNER_RADIUS: f32 = 12.0;
    }
    pub mod onboarding {
        pub const WIDTH: f32 = 900.0;
        pub const HEIGHT: f32 = 600.0;
        pub const STAGE_WIDTH: f32 = 440.0;
        pub const PADDING: f32 = 24.0;
        pub const STAGE_PADDING: f32 = 24.0;
        pub const FIELD_TOP: f32 = 96.0;
        pub const CARD_RADIUS: f32 = 12.0;
        pub const CARD_PADDING: f32 = 12.0;
        pub const CARD_GAP: f32 = 8.0;
        pub const THEME_SAMPLE_WIDTH: f32 = 48.0;
        pub const DOT_SIZE: f32 = 7.0;
        pub const DOT_GAP: f32 = 4.0;
        pub const FIELD_HEIGHT: f32 = 46.0;
        pub const FIELD_RADIUS: f32 = 10.0;
        pub const FIELD_FONT_SIZE: f32 = 19.0;
        pub const APPLICATION_TAB_FONT_SIZE: f32 = 12.0;
        pub const INFO_SYMBOL_WIDTH: f32 = 28.0;
        pub const DEMO_GAP: f32 = 8.0;
        pub const BADGE_RADIUS: f32 = 6.0;
        pub const COUNTER_HEIGHT: f32 = 16.0;
        pub const CHECK_SIZE: f32 = 20.0;
        pub const BADGE_HEIGHT: f32 = 18.0;
        pub const SLIDER_THUMB: f32 = 20.0;
        pub const SLIDER_RAIL: f32 = 4.0;
        pub const BUTTON_MIN_WIDTH: f32 = 64.0;
        pub const FIELD_ROOMY_TOP: f32 = 150.0;
        pub const FIELD_HEAD_HEIGHT: f32 = 28.0;
        pub const BUBBLE_HEIGHT: f32 = 32.0;
        pub const STAGE_FOOTER_HEIGHT: f32 = 96.0;
        pub const MODE_HEIGHT: f32 = 28.0;
        pub const STILL_SIZE: f32 = 22.0;
        pub const KEYCAP_HEIGHT: f32 = 42.0;
        pub const KEYCAP_SMALL_HEIGHT: f32 = 28.0;
        pub const KEYCAP_DEPTH: f32 = 4.0;
        pub const KEYCAP_RADIUS: f32 = 10.0;
        pub const METER_HEIGHT: f32 = 3.0;
        pub const DISC_SIZE: f32 = 420.0;
        pub const TOP_HEIGHT: f32 = 32.0;
        pub const ROW_HEIGHT: f32 = 48.0;
        pub const SLIDER_WIDTH: f32 = 130.0;
        pub const VALUE_WIDTH: f32 = 84.0;
        pub const CHAPTER_MARK_WIDTH: f32 = 10.0;
        pub const CHAPTER_MARK_HEIGHT: f32 = 26.0;
        pub const DOT_CURRENT_WIDTH: f32 = 20.0;
        pub const KEY_WIDTH: f32 = 118.0;
        pub const CHIP_HEIGHT: f32 = 28.0;
        pub const CONTENTS_LINE_HEIGHT: f32 = 20.0;
        pub const THEME_SAMPLE_HEIGHT: f32 = 44.0;
        pub const CELL_SIZE: f32 = 34.0;
        pub const CELL_GAP: f32 = 4.0;
        pub const SCREEN_WIDTH: f32 = 380.0;
        pub const SCREEN_TABLE_WIDTH: f32 = 392.0;
        pub const SCREEN_ROW_HEIGHT: f32 = 40.0;
        pub const SCREEN_LABEL_WIDTH: f32 = 108.0;
        pub const ILLUSTRATION_WIDTH: f32 = 392.0;
        pub const ILLUSTRATION_HEIGHT: f32 = 220.0;
        pub const ENTER_LIFT: f32 = 24.0;
    }
    pub mod bubble {
        pub const WIDTH: f32 = 288.0;
        pub const PADDING: f32 = 12.0;
        pub const RADIUS: f32 = 12.0;
        pub const POINTER_LENGTH: f32 = 8.0;
        pub const POINTER_WIDTH: f32 = 16.0;
        pub const GAP: f32 = 4.0;
        pub const SCREEN_MARGIN: f32 = 12.0;
    }
}

pub mod motion {
    pub mod mode_indicator {
        pub const VISIBLE: f32 = 800.0;
        pub const FADE: f32 = 120.0;
    }
    pub mod reading {
        pub const FADE: f32 = 120.0;
    }
    pub mod correction_underline {
        pub const APPEAR: f32 = 80.0;
    }
    pub mod branch_map {
        pub const HINT_HOLD: f32 = 100.0;
        pub const HINT_FADE: f32 = 50.0;
        pub const SHRINK: f32 = 250.0;
        pub const SHRINK_EASE_X1: f32 = 0.215;
        pub const SHRINK_EASE_Y1: f32 = 0.61;
        pub const SHRINK_EASE_X2: f32 = 0.355;
        pub const SHRINK_EASE_Y2: f32 = 1.0;
    }
    pub mod candidate_rest {
        pub const FADE_IN: f32 = 250.0;
    }
    pub mod candidate_window {
        pub const RESIZE: f32 = 150.0;
        pub const UPDATE: f32 = 120.0;
    }
    pub mod settings {
        pub const DISCLOSURE: f32 = 167.0;
        pub const SELECTION_SETTLE: f32 = 100.0;
    }
    pub mod settings_windows {
        pub const PAGE_ENTER: f32 = 167.0;
        pub const HOVER: f32 = 83.0;
        pub const TOGGLE: f32 = 167.0;
        pub const FLYOUT: f32 = 167.0;
        pub const NAV_INDICATOR: f32 = 167.0;
        pub const SCROLL: f32 = 200.0;
        pub const SCROLLBAR_IDLE: f32 = 1200.0;
        pub const SCROLLBAR_FADE: f32 = 250.0;
        pub const PROGRESS_RING: f32 = 1400.0;
    }
    pub mod onboarding {
        pub const KEYSTROKE: f32 = 95.0;
        pub const HOLD: f32 = 900.0;
        pub const PAGE: f32 = 220.0;
        pub const KEY_PRESS: f32 = 380.0;
        pub const DIRECT_LEAD: f32 = 200.0;
        pub const METER_MINIMUM: f32 = 150.0;
        pub const LOOP_GAP: f32 = 900.0;
        pub const CONVERT: f32 = 320.0;
        pub const CORRECT: f32 = 500.0;
        pub const PANEL_OPEN: f32 = 300.0;
        pub const SCREEN_OPEN: f32 = 400.0;
        pub const COMMIT: f32 = 450.0;
        pub const CARET: f32 = 1100.0;
    }
    pub mod palette {
        pub const OPEN: f32 = 140.0;
        pub const SELECTION: f32 = 110.0;
        pub const INDICATOR: f32 = 200.0;
        pub const CONTENT: f32 = 170.0;
        pub const POP: f32 = 220.0;
    }
}

pub mod opacity {
    pub mod glass {
        pub const LINE: f32 = 0.26;
        pub const LINE_CONTRAST: f32 = 0.5;
        pub const BADGE: f32 = 0.1;
        pub const BADGE_CONTRAST: f32 = 0.26;
        pub const FOCUS_TINT: f32 = 0.16;
        pub const FOCUS_TINT_CONTRAST: f32 = 0.3;
        pub const CORRECTION_TAG: f32 = 0.16;
        pub const CORRECTION_TAG_CONTRAST: f32 = 0.3;
        pub const COMMAND_TAG: f32 = 0.16;
        pub const COMMAND_TAG_CONTRAST: f32 = 0.3;
    }
    pub mod rounded {
        pub const BADGE: f32 = 0.12;
        pub const BADGE_CONTRAST: f32 = 0.25;
        pub const FOCUS_TINT: f32 = 0.2;
        pub const FOCUS_TINT_CONTRAST: f32 = 0.35;
    }
    pub mod badge {
        pub const SELECTED: f32 = 0.25;
    }
    pub mod variant {
        pub const UNAVAILABLE: f32 = 0.4;
    }
    pub mod keycap {
        pub const DESK_FILL: f32 = 0.12;
        pub const DESK_STROKE: f32 = 0.6;
    }
    pub mod shadow {
        pub const WINDOW: f32 = 0.22;
    }
    pub mod settings {
        pub const KEY_FILTER: f32 = 0.15;
        pub const SUBTLE_SELECTED: f32 = 0.08;
        pub const SUBTLE_HOVER: f32 = 0.05;
    }
    pub mod onboarding {
        pub const STAGE_GLOW: f32 = 0.32;
        pub const STAGE_GLOW_SECONDARY: f32 = 0.18;
        pub const CARD_SELECTED: f32 = 0.12;
        pub const CARD_IDLE: f32 = 0.05;
        pub const FIELD: f32 = 0.82;
        pub const FIELD_STROKE: f32 = 0.14;
        pub const CAPTION: f32 = 0.92;
        pub const CAPTION_STROKE: f32 = 0.1;
        pub const SLIDER_RAIL: f32 = 0.6;
        pub const SLIDER_RAIL_DISABLED: f32 = 0.3;
        pub const SWATCH_TEXT: f32 = 0.7;
        pub const SWATCH_FRAME: f32 = 0.6;
        pub const STAGE_FOOTER: f32 = 0.42;
        pub const STAGE_BUTTON: f32 = 0.16;
        pub const KEYCAP_OLD: f32 = 0.45;
        pub const KEYCAP_SHADOW: f32 = 0.32;
        pub const STAGE_KEY: f32 = 0.2;
        pub const SELECTION: f32 = 0.35;
        pub const SKY: f32 = 0.85;
    }
    pub mod palette {
        pub const SCROLLBAR: f32 = 0.45;
    }
    pub mod settings_windows {
        pub const DISABLED_OVERLAY: f32 = 0.4;
        pub const ACCENT_DISABLED: f32 = 0.35;
        pub const LINK: f32 = 0.4;
        pub const LINK_HOVER_MIX: f32 = 0.35;
        pub const SLIDER_TRACK_DISABLED: f32 = 0.5;
        pub const PREVIEW_CHIP: f32 = 0.06;
        pub const TABLE_STRIPE: f32 = 0.035;
        pub const SMOKE: f32 = 0.3;
    }
    pub mod candidate {
        pub const UNSELECTABLE_NUMBER: f32 = 0.4;
        pub const SELECTED_DETAIL: f32 = 0.7;
        pub const EDITING_STALE: f32 = 0.35;
    }
}
