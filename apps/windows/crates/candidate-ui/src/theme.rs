#![forbid(unsafe_code)]

//! 設定と OS の外観から決めた，描画に使う色と書体(macOS の ResolvedTheme と同じ決め方)．
//!
//! 描き方は 2 通り．
//! - 角丸と曲線の枝(is_rounded): glass と，和紙・ネオン・端末・北欧・高コントラスト・インディゴ．glass だけ背景をすりガラスにし，ほかは背景を色で塗る
//! - 四角い枠とベベル: platinum と desk

use ipc::CustomTheme;
use tokens::{opacity, size, Palette, Rgb};

/// 0〜1 の色．alpha は不透明度
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Color {
    pub red: f32,
    pub green: f32,
    pub blue: f32,
    pub alpha: f32,
}

/// 文字と背景に求めるコントラスト比(core の DefaultSettings.minimumTextContrast)
const MINIMUM_TEXT_CONTRAST: f64 = 4.5;

/// 説明の文字の色を決めていないカスタムテーマの説明の文字．補助の文字と同じ色にする．補助の文字が文字と同じ色なら，
/// 説明が候補と見分けられるよう，背景に近づけて薄くする(core の CustomTheme.defaultTextDetail と同じ決め方)
pub fn default_text_detail(text: Color, text_muted: Color, surface: Color) -> Color {
    if text_muted == text {
        text.faded_toward(surface, opacity::candidate::SELECTED_DETAIL)
    } else {
        text_muted
    }
}

/// 選んでいる行の説明の文字．選択中の文字と選択の色から決める(利用者には選ばせない)
fn selection_detail(selection_text: Color, selection: Color) -> Color {
    selection_text.faded_toward(selection, opacity::candidate::SELECTED_DETAIL)
}

impl Color {
    pub fn rgb(rgb: Rgb) -> Self {
        Self {
            red: f32::from(rgb.red) / 255.0,
            green: f32::from(rgb.green) / 255.0,
            blue: f32::from(rgb.blue) / 255.0,
            alpha: 1.0,
        }
    }

    pub const CLEAR: Self = Self {
        red: 0.0,
        green: 0.0,
        blue: 0.0,
        alpha: 0.0,
    };

    /// 不透明度を置き換える
    pub fn with_alpha(self, alpha: f32) -> Self {
        Self { alpha, ..self }
    }

    /// 今の不透明度に掛ける(薄く出すとき)
    pub fn faded(self, factor: f32) -> Self {
        Self {
            alpha: self.alpha * factor,
            ..self
        }
    }

    /// 0〜255 の成分(不透明度は見ない)
    fn channels(self) -> [u8; 3] {
        [self.red, self.green, self.blue]
            .map(|channel| (channel.clamp(0.0, 1.0) * 255.0).round() as u8)
    }

    /// WCAG 2.2 の相対輝度(core の HexColor.relativeLuminance と同じ式)
    fn relative_luminance(self) -> f64 {
        let [red, green, blue] = self.channels().map(|channel| {
            let value = f64::from(channel) / 255.0;
            if value <= 0.04045 {
                value / 12.92
            } else {
                ((value + 0.055) / 1.055).powf(2.4)
            }
        });
        0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    /// WCAG 2.2 のコントラスト比(1〜21)
    fn contrast_ratio(self, other: Self) -> f64 {
        let (own, other) = (self.relative_luminance(), other.relative_luminance());
        (own.max(other) + 0.05) / (own.min(other) + 0.05)
    }

    /// background に近づけて薄くした色．opacity の濃さから始め，MINIMUM_TEXT_CONTRAST に届くまで 1% ずつ濃くする．
    /// もとの色が届かなければもとの色(core の HexColor.faded と同じ計算)
    fn faded_toward(self, background: Self, opacity: f32) -> Self {
        let (own, under) = (self.channels(), background.channels());
        let start = (opacity * 100.0).round() as u32;
        (start..100)
            .map(|percent| {
                let channel = |index: usize| {
                    let mixed =
                        u32::from(own[index]) * percent + u32::from(under[index]) * (100 - percent);
                    ((mixed + 50) / 100) as u8
                };
                Self::rgb(Rgb {
                    red: channel(0),
                    green: channel(1),
                    blue: channel(2),
                })
            })
            .find(|color| color.contrast_ratio(background) >= MINIMUM_TEXT_CONTRAST)
            .unwrap_or(self)
    }
}

impl From<&ipc::Color> for Color {
    fn from(color: &ipc::Color) -> Self {
        Self::rgb(Rgb {
            red: color.red,
            green: color.green,
            blue: color.blue,
        })
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    /// すりガラスの背景に角丸と曲線の枝．既定
    Glass,
    Platinum,
    Desk,
    Washi,
    Neon,
    Terminal,
    Nordic,
    Contrast,
    Indigo,
    IndigoNight,
}

impl Kind {
    /// 設定の値(ThemePreference の rawValue)から．標準(automatic)・古い native・知らない値は glass
    pub fn named(name: &str) -> Self {
        match name {
            "platinum" => Self::Platinum,
            "desk" => Self::Desk,
            "washi" => Self::Washi,
            "neon" => Self::Neon,
            "terminal" => Self::Terminal,
            "nordic" => Self::Nordic,
            "contrast" => Self::Contrast,
            "indigo" => Self::Indigo,
            "indigoNight" => Self::IndigoNight,
            _ => Self::Glass,
        }
    }

    fn token_name(self) -> &'static str {
        match self {
            Self::Glass | Self::Nordic => "nordic",
            Self::Platinum => "platinum",
            Self::Desk => "desk",
            Self::Washi => "washi",
            Self::Neon => "neon",
            Self::Terminal => "terminal",
            Self::Contrast => "contrast",
            Self::Indigo => "indigo",
            Self::IndigoNight => "indigo-night",
        }
    }
}

/// 書体の系統．テーマの個性を出す
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Typeface {
    System,
    /// 明朝体(和紙)
    Mincho,
    /// 等幅(端末)
    Monospaced,
    /// 丸みのある書体(ネオン)
    Rounded,
}

/// OS の外観．アプリの層(app)が OS から読んで渡す
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct SystemLook {
    pub dark: bool,
    /// 選択に使うアクセントカラー(ライトとダークで OS が使い分ける色を選んだもの)．読めなければ None
    pub accent: Option<Rgb>,
    /// 「コントラストを上げる」に当たる設定(Windows はハイコントラスト)
    pub increase_contrast: bool,
    /// 背景をすりガラスにできるか(Windows 11 の DWM の背景)
    pub backdrop: bool,
}

#[derive(Debug, Clone, PartialEq)]
pub struct ResolvedTheme {
    pub kind: Kind,
    pub surface: Color,
    pub bevel_light: Color,
    pub bevel_shadow: Color,
    pub frame: Color,
    pub text: Color,
    /// 候補の横に添える説明(絵文字の名前)の文字
    pub text_detail: Color,
    /// 選んでいる行の説明の文字．選択中の文字を選択の色に近づけて薄くしたもの
    pub selection_detail: Color,
    pub text_muted: Color,
    pub selection: Color,
    pub selection_text: Color,
    pub correction: Color,
    /// 枝と区切りの線
    pub line: Color,
    /// 注目している文節の背景(角丸のテーマ．選択より弱い色)
    pub focus_tint: Color,
    /// 番号の丸とキーキャップの背景
    pub badge: Color,
    pub typeface: Typeface,
    /// 角の丸さ(角丸のテーマ)．カスタムテーマで変わる
    pub corner_radius: f32,
    /// 枝を曲線でなく直線で描く(カスタムテーマ)
    pub straight_branches: bool,
    /// 候補の書体の名前(カスタムテーマ)．None ならテーマの書体
    pub font_name: Option<String>,
    /// 背景をすりガラスにする(glass で，OS が背景をぼかせるとき)
    pub backdrop: bool,
}

impl ResolvedTheme {
    /// 分岐図のキーの案内の面．文字の色にし，背景と反転させて候補の中身と見分ける(macOS の Theme.hintFill)
    pub fn hint_fill(&self) -> Color {
        self.text
    }

    /// 分岐図のキーの案内の文字．背景の色(すりガラスの背景は透かさない色)
    pub fn hint_ink(&self) -> Color {
        self.surface.with_alpha(1.0)
    }

    /// 補正の色を薄く敷いた背景(候補の横の「修正」のタグと，案内の頭のアイコンの丸)
    pub fn correction_tint(&self) -> Color {
        self.correction.with_alpha(if self.kind == Kind::Contrast {
            opacity::glass::CORRECTION_TAG_CONTRAST
        } else {
            opacity::glass::CORRECTION_TAG
        })
    }

    /// アクセントの色を薄く敷いた背景(コマンドの候補のタグと，種類のアイコンの四角)
    pub fn command_tint(&self) -> Color {
        self.selection.with_alpha(if self.kind == Kind::Contrast {
            opacity::glass::COMMAND_TAG_CONTRAST
        } else {
            opacity::glass::COMMAND_TAG
        })
    }

    /// 設定から描き方を決める．カスタムテーマを使っていれば，元のテーマの描き方に色・書体・形を重ねる
    pub fn resolve(theme: &str, custom: Option<&CustomTheme>, look: &SystemLook) -> Self {
        let Some(custom) = custom else {
            return Self::preset(Kind::named(theme), look);
        };
        let base = Self::preset(Kind::named(&custom.base), look);
        let text = Color::from(&custom.text);
        let selection = Color::from(&custom.selection);
        let line = Color::from(&custom.line);
        let surface = Color::from(&custom.surface);
        let text_muted = Color::from(&custom.text_muted);
        let selection_text = Color::from(&custom.selection_text);
        Self {
            kind: if base.kind == Kind::Glass {
                Kind::Nordic
            } else {
                base.kind
            },
            surface,
            frame: line,
            text,
            text_detail: custom.text_detail.as_ref().map_or_else(
                || default_text_detail(text, text_muted, surface),
                Color::from,
            ),
            selection_detail: selection_detail(selection_text, selection),
            text_muted,
            selection,
            selection_text,
            correction: Color::from(&custom.correction),
            line,
            focus_tint: selection.with_alpha(opacity::rounded::FOCUS_TINT),
            badge: text.with_alpha(opacity::rounded::BADGE),
            corner_radius: custom.corner_radius as f32,
            straight_branches: custom.straight_branches,
            font_name: custom.font_name.clone().filter(|name| !name.is_empty()),
            backdrop: false,
            ..base
        }
    }

    fn preset(kind: Kind, look: &SystemLook) -> Self {
        let contrast = look.increase_contrast;
        match kind {
            Kind::Glass => Self::standard(contrast),
            Kind::Platinum | Kind::Desk => Self::bevelled(kind, contrast),
            Kind::Washi => Self::rounded(kind, Typeface::Mincho, contrast),
            Kind::Neon => Self::rounded(kind, Typeface::Rounded, contrast),
            Kind::Terminal => Self::rounded(kind, Typeface::Monospaced, contrast),
            Kind::Nordic | Kind::Indigo | Kind::IndigoNight => {
                Self::rounded(kind, Typeface::System, contrast)
            }
            // 高コントラストのテーマも説明は薄く見せる．文字と同じ色にするのは，OS のコントラストを上げる設定のときだけ
            Kind::Contrast => Self::rounded(kind, Typeface::System, true)
                .with_detail(&palette(kind), look.increase_contrast),
        }
    }

    /// 標準のテーマ．暗い背景に青い選択と赤い補正，丸い書体と直線の枝(色は tokens.json の theme.standard)．
    /// macOS と同じく，角丸の描き方に色・書体・形を重ねる．書体は丸ゴシックの系統(同梱の Kiwi Maru)
    fn standard(contrast: bool) -> Self {
        Self {
            corner_radius: size::standard_theme::CORNER_RADIUS,
            straight_branches: true,
            ..Self::rounded_with(
                Kind::Nordic,
                standard_palette(),
                Typeface::Rounded,
                contrast,
            )
        }
    }

    /// 角丸のテーマを色のトークンで塗る．線は外枠の色，番号の丸とキーキャップは文字の色を薄くしたもの
    fn rounded(kind: Kind, typeface: Typeface, contrast: bool) -> Self {
        Self::rounded_with(kind, palette(kind), typeface, contrast)
    }

    fn rounded_with(kind: Kind, palette: Palette, typeface: Typeface, contrast: bool) -> Self {
        let text = Color::rgb(palette.text);
        let selection = Color::rgb(palette.selection);
        Self {
            kind,
            surface: Color::rgb(palette.surface),
            bevel_light: Color::rgb(palette.bevel_light),
            bevel_shadow: Color::rgb(palette.bevel_shadow),
            frame: Color::rgb(palette.frame),
            text,
            text_detail: text,
            selection_detail: Color::rgb(palette.selection_text),
            text_muted: if contrast {
                text
            } else {
                Color::rgb(palette.text_muted)
            },
            selection,
            selection_text: Color::rgb(palette.selection_text),
            correction: Color::rgb(palette.correction),
            line: if contrast {
                Color::rgb(palette.text_muted)
            } else {
                Color::rgb(palette.frame)
            },
            focus_tint: selection.with_alpha(if contrast {
                opacity::rounded::FOCUS_TINT_CONTRAST
            } else {
                opacity::rounded::FOCUS_TINT
            }),
            badge: text.with_alpha(if contrast {
                opacity::rounded::BADGE_CONTRAST
            } else {
                opacity::rounded::BADGE
            }),
            typeface,
            corner_radius: size::glass::CORNER_RADIUS,
            straight_branches: false,
            font_name: None,
            backdrop: false,
        }
        .with_detail(&palette, contrast)
    }

    /// 説明の文字の色を入れる．コントラストを上げるときは，薄くせずに文字と同じ色にする
    fn with_detail(self, palette: &Palette, contrast: bool) -> Self {
        let (text_detail, selection_detail) = if contrast {
            (self.text, self.selection_text)
        } else {
            (
                Color::rgb(palette.text_detail),
                selection_detail(self.selection_text, self.selection),
            )
        };
        Self {
            text_detail,
            selection_detail,
            ..self
        }
    }

    /// platinum と desk．「コントラストを上げる」が有効なときは，ベベルを外枠と同じ色にする
    fn bevelled(kind: Kind, contrast: bool) -> Self {
        let palette = palette(kind);
        let frame = Color::rgb(palette.frame);
        let bevel_light = if contrast {
            frame
        } else {
            Color::rgb(palette.bevel_light)
        };
        let bevel_shadow = if contrast {
            frame
        } else {
            Color::rgb(palette.bevel_shadow)
        };
        Self {
            kind,
            surface: Color::rgb(palette.surface),
            bevel_light,
            bevel_shadow,
            frame,
            text: Color::rgb(palette.text),
            text_detail: Color::rgb(palette.text_detail),
            selection_detail: Color::rgb(palette.selection_text),
            text_muted: Color::rgb(palette.text_muted),
            selection: Color::rgb(palette.selection),
            selection_text: Color::rgb(palette.selection_text),
            correction: Color::rgb(palette.correction),
            // 区画を分ける線は，platinum は暗い線，desk は暗い面なので明るい線の色
            line: if kind == Kind::Desk {
                bevel_light
            } else {
                bevel_shadow
            },
            focus_tint: Color::rgb(palette.selection),
            badge: Color::rgb(palette.surface),
            typeface: Typeface::System,
            corner_radius: 0.0,
            straight_branches: true,
            font_name: None,
            backdrop: false,
        }
        .with_detail(&palette, contrast)
    }

    /// 角丸と曲線の枝で描くか(platinum と desk のほか)
    pub fn is_rounded(&self) -> bool {
        !matches!(self.kind, Kind::Platinum | Kind::Desk)
    }

    pub fn has_drop_shadow(&self) -> bool {
        self.kind == Kind::Desk
    }

    /// 枝を曲線で描くか
    pub fn curved_branches(&self) -> bool {
        self.is_rounded() && !self.straight_branches
    }

    /// 文字の書体・太さ・大きさ
    pub fn font(&self, font: Font, font_size: f32) -> FontSpec {
        let rounded = self.is_rounded();
        let contrast = self.kind == Kind::Contrast;
        let label_size = if rounded {
            size::glass::LABEL_FONT_SIZE
        } else {
            size::candidate::LABEL_FONT_SIZE
        };
        // 長めの文(候補，語の意味と使い方の例)は細めにする
        let body = if contrast {
            Weight::Medium
        } else {
            Weight::Regular
        };
        let (face, weight, size) = match font {
            Font::Candidate => (self.face(), body, font_size),
            Font::Trunk => (
                self.face(),
                if contrast {
                    Weight::Semibold
                } else {
                    Weight::Medium
                },
                font_size,
            ),
            Font::Label => (self.label_face(), Weight::Medium, label_size),
            Font::Emphasis => (self.label_face(), Weight::Semibold, label_size),
            Font::Note => (
                self.label_face(),
                Weight::Medium,
                size::glass::LABEL_FONT_SIZE,
            ),
            Font::Key => (
                self.key_face(),
                Weight::Semibold,
                size::glass::KEY_FONT_SIZE,
            ),
            Font::SplitKey => (
                self.key_face(),
                Weight::Semibold,
                size::branch::SPLIT_BADGE_FONT_SIZE,
            ),
            Font::Mode if rounded => (
                Face::Ui,
                Weight::Semibold,
                size::glass::MODE_INDICATOR_FONT_SIZE,
            ),
            Font::Mode => (
                self.label_face(),
                Weight::Medium,
                size::mode_indicator::FONT_SIZE,
            ),
            Font::Sized(role, points) => {
                let (face, weight) = match role {
                    Role::Candidate => (self.face(), body),
                    Role::Label => (self.label_face(), Weight::Medium),
                    Role::Emphasis => (self.label_face(), Weight::Semibold),
                    Role::Code => (Face::Code, Weight::Regular),
                    Role::Annotation => (self.annotation_face(), Weight::Medium),
                    Role::Emoji => (Face::Emoji, Weight::Regular),
                    Role::Icon => (Face::Icon, Weight::Regular),
                };
                (face, weight, f32::from(points))
            }
            Font::MeaningHeadword => (
                self.face(),
                Weight::Semibold,
                size::meaning::HEADWORD_FONT_SIZE,
            ),
            Font::MeaningBody => (self.face(), body, size::meaning::BODY_FONT_SIZE),
            Font::MeaningExample => (self.face(), body, size::meaning::EXAMPLE_FONT_SIZE),
            Font::MeaningExampleStrong => (
                self.face(),
                Weight::Semibold,
                size::meaning::EXAMPLE_FONT_SIZE,
            ),
            Font::MeaningTag => (
                self.label_face(),
                Weight::Medium,
                size::meaning::PART_OF_SPEECH_FONT_SIZE,
            ),
            Font::MeaningNumber => (
                self.key_face(),
                Weight::Semibold,
                size::meaning::NUMBER_FONT_SIZE,
            ),
        };
        FontSpec { face, weight, size }
    }

    fn face(&self) -> Face {
        if let Some(name) = &self.font_name {
            return Face::Named(name.clone());
        }
        match self.typeface {
            Typeface::System => Face::System,
            Typeface::Mincho => Face::Mincho,
            Typeface::Monospaced => Face::Monospaced,
            Typeface::Rounded => Face::Rounded,
        }
    }

    /// 小さな注記の書体．カスタムテーマの書体・明朝・等幅はそのまま使い，それ以外はかなを詰めない書体にする
    /// (欧文の UI の書体やかなを詰める UI の書体では，カタカナの項目名が英字の項目名より小さく見える)
    fn annotation_face(&self) -> Face {
        match self.face() {
            Face::System | Face::Rounded if self.kind == Kind::Glass => Face::Readable,
            Face::System | Face::Rounded => Face::SystemReadable,
            face => face,
        }
    }

    /// 番号・案内・タグの書体．glass は欧文の UI の書体
    fn label_face(&self) -> Face {
        if self.kind == Kind::Glass {
            Face::Ui
        } else {
            self.face()
        }
    }

    /// 番号の丸とキーキャップの中の文字．システムの書体のテーマは欧文の UI の書体(数字の幅がそろう)
    fn key_face(&self) -> Face {
        if self.typeface == Typeface::System {
            Face::Ui
        } else {
            self.face()
        }
    }
}

/// Windows の AccentPalette(4 バイト [赤・緑・青・不透明度] の色が，明るいものから 8 つ)から，選択に使う色を選ぶ．
/// Windows と同じく，ライトでは 1 段暗い色(5 番目)，ダークでは 2 段明るい色(2 番目)を使う
pub fn accent_from_palette(bytes: &[u8], dark: bool) -> Option<Rgb> {
    const LIGHT_2: usize = 1;
    const DARK_1: usize = 4;
    let index = if dark { LIGHT_2 } else { DARK_1 };
    let color = bytes.get(index * 4..index * 4 + 3)?;
    Some(Rgb {
        red: color[0],
        green: color[1],
        blue: color[2],
    })
}

/// 標準のテーマの色(tokens.json の theme.standard)
fn standard_palette() -> Palette {
    tokens::THEMES
        .iter()
        .find(|(theme, _)| *theme == "standard")
        .map_or(tokens::GLASS_DARK, |(_, palette)| *palette)
}

fn palette(kind: Kind) -> Palette {
    let name = kind.token_name();
    tokens::THEMES
        .iter()
        .find(|(theme, _)| *theme == name)
        .map_or(tokens::GLASS_LIGHT, |(_, palette)| *palette)
}

/// 描く文字の種類
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Font {
    /// 候補の文字
    Candidate,
    /// 分岐図の幹の文字．候補より少し太い
    Trunk,
    /// 番号・案内・位置
    Label,
    /// 案内の中で強める語(使い分けの語)．Label と同じ大きさで太い
    Emphasis,
    /// 入力位置の下の案内(どのテーマでも glass の大きさ)
    Note,
    /// 番号の丸とキーキャップの中
    Key,
    /// 文節を区切る位置の番号
    SplitKey,
    /// モード表示
    Mode,
    /// 語の意味のカードの見出しの語
    MeaningHeadword,
    /// 語の意味の文
    MeaningBody,
    /// 使い方の例
    MeaningExample,
    /// 使い方の例の中で強める見出しの語．MeaningExample と同じ大きさで太い
    MeaningExampleStrong,
    /// 品詞のタグ
    MeaningTag,
    /// 意味の番号(角丸の四角の中)
    MeaningNumber,
    /// 大きさを決めて描く文字(パレット．macOS の candidateFont(size:)・labelFont(size:) などに当たる)．大きさは DIP を整数に丸めたもの
    Sized(Role, u16),
}

impl Font {
    /// 大きさの決まった種類すべて(Sized を除く)．描く層が書体を前もって作るときに使う
    pub const ALL: [Self; 14] = [
        Self::Candidate,
        Self::Trunk,
        Self::Label,
        Self::Emphasis,
        Self::Note,
        Self::Key,
        Self::SplitKey,
        Self::Mode,
        Self::MeaningHeadword,
        Self::MeaningBody,
        Self::MeaningExample,
        Self::MeaningExampleStrong,
        Self::MeaningTag,
        Self::MeaningNumber,
    ];

    /// 大きさを決めて描く文字．大きさは整数に丸める(macOS のパレットも丸めた大きさで描く)
    pub fn sized(role: Role, size: f32) -> Self {
        Self::Sized(role, size.round().clamp(1.0, f32::from(u16::MAX)) as u16)
    }
}

/// 大きさを決めて描く文字の書体と太さ
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Role {
    /// 候補と同じ書体(探す欄の文字と記号)
    Candidate,
    /// 番号と案内の書体
    Label,
    /// 強める語(文字の名前)
    Emphasis,
    /// 等幅(英語の名前と符号位置)．英数字だけを描くので，欧文の等幅の書体にする
    Code,
    /// 小さな文字の注記(パレットの説明の項目名と値)．かなを詰めない書体にし，英字と日本語の字の大きさをそろえる
    Annotation,
    /// 色の付いた絵文字の書体
    Emoji,
    /// アイコンの書体
    Icon,
}

/// 書体の系統．書体の名前はアプリの層が OS ごとに決める
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub enum Face {
    /// 日本語の UI の書体
    System,
    /// 欧文の UI の書体(数字と記号)．日本語は OS が代わりの書体で描く
    Ui,
    Mincho,
    Monospaced,
    Rounded,
    /// カスタムテーマで選んだ書体
    Named(String),
    /// 色の付いた絵文字の書体
    Emoji,
    /// アイコンの書体(macOS の SF Symbols に当たる)
    Icon,
    /// 欧文の等幅の書体(ショートコードとコードポイント)
    Code,
    /// かなを詰めない，小さな字で読みやすい書体(glass の注記)
    Readable,
    /// 日本語の UI の書体で，代わりの書体にもかなを詰めない書体を使う(glass 以外の注記)
    SystemReadable,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Weight {
    Regular,
    Medium,
    Semibold,
}

#[derive(Debug, Clone, PartialEq)]
pub struct FontSpec {
    pub face: Face,
    pub weight: Weight,
    pub size: f32,
}

#[cfg(test)]
mod tests {
    use super::*;

    fn look() -> SystemLook {
        SystemLook::default()
    }

    fn custom(base: &str) -> CustomTheme {
        let color = |red, green, blue| ipc::Color { red, green, blue };
        CustomTheme {
            base: base.into(),
            surface: color(0x2B, 0x1B, 0x17),
            text: color(0xFF, 0xE8, 0xD6),
            text_detail: None,
            text_muted: color(0xC9, 0xA6, 0x8F),
            selection: color(0xFF, 0x7A, 0x3D),
            selection_text: color(0x1A, 0x0E, 0x0A),
            correction: color(0xFF, 0xD2, 0x3F),
            line: color(0x6B, 0x4A, 0x3E),
            font_name: Some("Yu Mincho".into()),
            corner_radius: 4.0,
            straight_branches: true,
        }
    }

    #[test]
    fn 標準と知らない値は標準のテーマ() {
        for name in ["automatic", "native", "", "unknown"] {
            let theme = ResolvedTheme::resolve(name, None, &look());
            assert_eq!(theme.surface, Color::rgb(standard_palette().surface));
            assert_eq!(theme.selection, Color::rgb(standard_palette().selection));
            assert_eq!(theme.corner_radius, size::standard_theme::CORNER_RADIUS);
            assert!(theme.straight_branches);
        }
        assert_eq!(
            ResolvedTheme::resolve("desk", None, &look()).kind,
            Kind::Desk
        );
    }

    #[test]
    fn 標準のテーマはライトとダークで色を変えない() {
        let dark = SystemLook {
            dark: true,
            ..look()
        };
        let theme = ResolvedTheme::resolve("automatic", None, &dark);
        assert_eq!(
            theme.text,
            ResolvedTheme::resolve("automatic", None, &look()).text
        );
    }

    #[test]
    fn アクセントカラーはライトとダークで段を変える() {
        let bytes: Vec<u8> = (0..8u8)
            .flat_map(|index| [index, index * 2, index * 3, 0xFF])
            .collect();
        assert_eq!(
            accent_from_palette(&bytes, false),
            Some(Rgb {
                red: 4,
                green: 8,
                blue: 12
            })
        );
        assert_eq!(
            accent_from_palette(&bytes, true),
            Some(Rgb {
                red: 1,
                green: 2,
                blue: 3
            })
        );
        assert_eq!(accent_from_palette(&bytes[..8], false), None);
    }

    #[test]
    fn コントラストを上げると線と弱い文字を濃くする() {
        let normal = ResolvedTheme::resolve("washi", None, &look());
        let contrast = SystemLook {
            increase_contrast: true,
            ..look()
        };
        let strong = ResolvedTheme::resolve("washi", None, &contrast);
        assert_eq!(strong.text_muted, strong.text);
        assert!(strong.badge.alpha > normal.badge.alpha);
        let platinum = ResolvedTheme::resolve("platinum", None, &contrast);
        assert_eq!(platinum.bevel_light, platinum.frame);
        // ハイコントラストのときは，すりガラスにしない
        let glass = ResolvedTheme::resolve(
            "automatic",
            None,
            &SystemLook {
                backdrop: true,
                ..contrast
            },
        );
        assert!(!glass.backdrop);
    }

    const PRESETS: [&str; 10] = [
        "automatic",
        "platinum",
        "desk",
        "washi",
        "neon",
        "terminal",
        "nordic",
        "contrast",
        "indigo",
        "indigoNight",
    ];

    #[test]
    fn 説明の文字は候補の文字より薄く_どのテーマでも読める() {
        for name in PRESETS {
            let theme = ResolvedTheme::resolve(name, None, &look());
            for (detail, text, ground) in [
                (theme.text_detail, theme.text, theme.surface),
                (
                    theme.selection_detail,
                    theme.selection_text,
                    theme.selection,
                ),
            ] {
                let ratio = detail.contrast_ratio(ground);
                assert!(ratio >= MINIMUM_TEXT_CONTRAST, "{name} {ratio}");
                assert!(ratio < text.contrast_ratio(ground), "{name} {ratio}");
            }
        }
    }

    #[test]
    fn コントラストを上げる設定では説明の文字を薄くしない() {
        let contrast = SystemLook {
            increase_contrast: true,
            ..look()
        };
        for name in PRESETS {
            let theme = ResolvedTheme::resolve(name, None, &contrast);
            assert_eq!(theme.text_detail, theme.text, "{name}");
            assert_eq!(theme.selection_detail, theme.selection_text, "{name}");
        }
    }

    #[test]
    fn 説明の文字が無いカスタムテーマは補助の文字から決める() {
        let mut old = custom("automatic");
        let theme = ResolvedTheme::resolve("automatic", Some(&old), &look());
        assert_eq!(theme.text_detail, theme.text_muted);
        // 補助の文字が文字と同じ色なら薄くする．値は core の CustomTheme.defaultTextDetail のテストと同じ
        let white = ipc::Color {
            red: 0xFF,
            green: 0xFF,
            blue: 0xFF,
        };
        old.surface = ipc::Color {
            red: 0x1E,
            green: 0x1E,
            blue: 0x1E,
        };
        old.text = white.clone();
        old.text_muted = white.clone();
        let theme = ResolvedTheme::resolve("automatic", Some(&old), &look());
        assert_eq!(theme.text_detail.channels(), [0xBC, 0xBC, 0xBC]);
        // 選んだ色はそのまま使う
        old.text_detail = Some(white);
        let theme = ResolvedTheme::resolve("automatic", Some(&old), &look());
        assert_eq!(theme.text_detail, theme.text);
    }

    #[test]
    fn 薄くすると読めなくなる色は_読めるところまで濃くする() {
        let rgb = |red, green, blue| Color::rgb(Rgb { red, green, blue });
        let (white, blue) = (rgb(0xFF, 0xFF, 0xFF), rgb(0x33, 0x66, 0x99));
        // core の HexColor.faded のテストと同じ値
        assert_eq!(white.faded_toward(blue, 0.7).channels(), [0xD8, 0xE2, 0xEC]);
        // もとの色が届かなければ変えない
        let gray = rgb(0x99, 0x99, 0x99);
        assert_eq!(gray.faded_toward(white, 0.7), gray);
    }

    #[test]
    fn カスタムテーマは元のテーマの描き方に色と形を重ねる() {
        let theme = ResolvedTheme::resolve("platinum", Some(&custom("automatic")), &look());
        // glass を元にしたら，背景を色で塗る角丸のテーマにする
        assert_eq!(theme.kind, Kind::Nordic);
        assert_eq!(
            theme.surface,
            Color::rgb(Rgb {
                red: 0x2B,
                green: 0x1B,
                blue: 0x17
            })
        );
        assert_eq!(theme.frame, theme.line);
        assert_eq!(theme.corner_radius, 4.0);
        assert!(!theme.curved_branches());
        assert_eq!(
            theme.font(Font::Candidate, 15.0).face,
            Face::Named("Yu Mincho".into())
        );
        let washi = ResolvedTheme::resolve("automatic", Some(&custom("washi")), &look());
        assert_eq!(washi.kind, Kind::Washi);
        assert_eq!(washi.typeface, Typeface::Mincho);
        let desk = ResolvedTheme::resolve("automatic", Some(&custom("desk")), &look());
        assert!(!desk.is_rounded());
    }

    #[test]
    fn 大きさを決めた文字はテーマの書体と絵文字とアイコンの書体() {
        let washi = ResolvedTheme::resolve("washi", None, &look());
        let symbol = washi.font(Font::sized(Role::Candidate, 19.8), 15.0);
        assert_eq!((symbol.face, symbol.size), (Face::Mincho, 20.0));
        assert_eq!(
            washi.font(Font::sized(Role::Emoji, 25.2), 15.0).face,
            Face::Emoji
        );
        assert_eq!(
            washi.font(Font::sized(Role::Icon, 14.0), 15.0).face,
            Face::Icon
        );
        assert_eq!(
            washi.font(Font::sized(Role::Emphasis, 13.0), 15.0).weight,
            Weight::Semibold
        );
        let contrast = ResolvedTheme::resolve("contrast", None, &look());
        assert_eq!(
            contrast
                .font(Font::sized(Role::Candidate, 14.0), 15.0)
                .weight,
            Weight::Medium
        );
        assert_eq!(Font::sized(Role::Label, 0.0), Font::Sized(Role::Label, 1));
    }

    #[test]
    fn テーマごとの書体() {
        let washi = ResolvedTheme::resolve("washi", None, &look());
        assert_eq!(washi.font(Font::Candidate, 15.0).face, Face::Mincho);
        assert_eq!(washi.font(Font::Key, 15.0).face, Face::Mincho);
        let terminal = ResolvedTheme::resolve("terminal", None, &look());
        assert_eq!(terminal.font(Font::Trunk, 15.0).face, Face::Monospaced);
        let standard = ResolvedTheme::resolve("automatic", None, &look());
        assert_eq!(standard.font(Font::Candidate, 15.0).face, Face::Rounded);
        let contrast = ResolvedTheme::resolve("contrast", None, &look());
        assert_eq!(contrast.font(Font::Candidate, 15.0).weight, Weight::Medium);
        let platinum = ResolvedTheme::resolve("platinum", None, &look());
        assert_eq!(
            platinum.font(Font::Label, 15.0).size,
            size::candidate::LABEL_FONT_SIZE
        );
    }
}
