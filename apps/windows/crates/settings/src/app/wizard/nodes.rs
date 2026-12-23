#![forbid(unsafe_code)]

//! 押せるものの一覧と，キーボードで移る順，読み上げの要素．見本は，見出しをつないだ 1 つの要素にする(見本の文字だけで，利用者の入力は含まない)

use super::*;
use uia::{Act, Node, Role};

/// 読み上げの要素の番号(押せるものは，種類ごとの頭の番号に，行と番号を足す)
const KIND: i32 = 10_000;
const ROW: usize = 100;
const NODE_DEMO: i32 = 1;
const NODE_PAGE: i32 = 2;

/// 押せるものの番号
fn id(target: Target) -> i32 {
    let (kind, index) = match target {
        Target::Finish => (1, 2),
        Target::Back => (1, 3),
        Target::Next => (1, 4),
        Target::EditPlace => (1, 6),
        Target::Details => (1, 7),
        Target::AddInput => (1, 14),
        Target::Contents => (1, 15),
        Target::Resume => (1, 16),
        Target::Dot(index) => (2, index),
        Target::Chapter(index) => (3, index),
        Target::Choice(row, index) => (4, row * ROW + index),
        Target::Theme(row, index) => (5, row * ROW + index),
        Target::Switch(row) => (6, row),
        Target::Slider(row) => (7, row),
        Target::Menu(row) => (8, row),
        Target::Edit(row) => (9, row),
        Target::MenuItem(index) => (11, index),
    };
    kind * KIND + index as i32
}

impl Wizard {
    /// 今の画面の押せるものと場所(ウィンドウの座標)
    pub(super) fn targets(&self) -> Vec<(Target, Rect)> {
        if self.uses_scene() {
            return self.scene_targets();
        }
        self.side_targets()
    }

    /// Tab で移る順: 設定，戻る・次へ，一覧など，見本のボタン．選択肢のまとまりは，選んでいるものに 1 回だけ止まる
    pub(super) fn focusables(&self) -> Vec<Target> {
        let mut focusables: Vec<Target> = Vec::new();
        for (target, _) in self.targets() {
            if !self.enabled(target) || matches!(target, Target::Dot(_)) {
                continue;
            }
            if let Target::Choice(row, index) | Target::Theme(row, index) = target {
                let selected = self.chosen_index(row).unwrap_or(0);
                if index != selected {
                    continue;
                }
            }
            focusables.push(target);
        }
        focusables
    }

    /// row の設定の，今の値の選択肢の番号
    fn chosen_index(&self, row: usize) -> Option<usize> {
        if self.uses_scene() && row == 0 {
            return self.scene_chosen();
        }
        let name = self.row_name(row)?;
        let current = self.value(&name)?;
        self.guide
            .settings
            .get(&name)?
            .options
            .iter()
            .position(|option| current == json!(option.value))
    }

    pub(super) fn focus_node(&self) -> i32 {
        match &self.menu {
            Some(menu) => id(Target::MenuItem(menu.highlighted)),
            None => id(self.focus),
        }
    }

    fn setting_label(&self, row: usize) -> String {
        self.row_name(row)
            .and_then(|name| self.guide.settings.get(&name))
            .map_or(String::new(), |setting| setting.label.clone())
    }

    fn option_label(&self, row: usize, index: usize) -> String {
        self.row_name(row)
            .and_then(|name| self.guide.settings.get(&name))
            .and_then(|setting| setting.options.get(index))
            .map_or(String::new(), |option| match &option.note {
                Some(note) => format!("{} {note}", option.label.text()),
                None => option.label.text().to_string(),
            })
    }

    /// 読み上げる名前
    fn target_name(&self, target: Target) -> String {
        let ui = &self.guide.ui;
        let title = |page: usize| self.guide.pages[page].title.clone();
        match target {
            Target::Finish => self.close_label().to_string(),
            Target::Back => ui.back.clone(),
            Target::Next => self.next_label().to_string(),
            Target::AddInput if self.input_failed => {
                format!("{} {}", ui.add_input, ui.add_input_failed)
            }
            Target::AddInput => format!("{} {}", ui.add_input, ui.add_input_note),
            Target::Details => ui.details.clone(),
            Target::Dot(page) => title(page),
            Target::Chapter(chapter) => self.guide.chapters[chapter].name.clone(),
            Target::Contents => ui.list.clone(),
            Target::Resume => ui.resume.clone(),
            Target::Choice(row, index) => format!(
                "{} {}",
                self.setting_label(row),
                self.option_label(row, index)
            ),
            Target::Theme(row, index) => self.option_label(row, index),
            Target::MenuItem(index) => self
                .menu
                .as_ref()
                .map_or(String::new(), |menu| self.option_label(menu.row, index)),
            Target::Switch(row) | Target::Slider(row) | Target::Menu(row) => {
                self.setting_label(row)
            }
            Target::Edit(row) => {
                let place = self
                    .row_name(row)
                    .and_then(|name| self.guide.settings.get(&name)?.place.clone())
                    .unwrap_or_else(|| "keys".into());
                format!("{} {}", self.setting_label(row), self.place_text(&place))
            }
            Target::EditPlace => self
                .current_page()
                .link
                .as_ref()
                .map_or(String::new(), |place| self.place_text(place)),
        }
    }

    /// 「設定の「…」で編集」
    pub(super) fn place_text(&self, place: &str) -> String {
        let title = self.guide.places.get(place).map_or("", String::as_str);
        self.guide.ui.edit_in.replace("%@", title)
    }

    /// 入力ソースに足したあとの案内．確かめられない環境では読まない
    fn input_note(&self) -> Option<String> {
        let ui = &self.guide.ui;
        match self.input_state {
            InputState::Unknown | InputState::Missing => None,
            InputState::NeedsLogin => Some(ui.input_needs_login.clone()),
            InputState::Added => Some(match self.input.switch_key() {
                Some(key) => format!("{} {}", ui.input_added, ui.input_switch.replace("%@", key)),
                None => ui.input_added.clone(),
            }),
        }
    }

    fn node(&self, id: i32, role: Role, name: String, rect: &Rect) -> Node {
        // 読み上げのソフトは，画面の上の位置で部品を囲んだり，指した所の部品を探したりする
        let (left, top) = self.window_origin();
        let (x, y) = ffi::to_screen(
            self.window,
            self.theme.px(rect.x + left),
            self.theme.px(rect.y + top),
        );
        Node {
            id,
            role,
            name,
            rect: (x, y, self.theme.px(rect.width), self.theme.px(rect.height)),
            enabled: true,
            focused: id == self.focus_node(),
            toggled: None,
            expanded: None,
            value: None,
            selected: None,
            host: None,
            parent: None,
        }
    }

    fn target_node(&self, target: Target, rect: &Rect) -> Node {
        let mut name = self.target_name(target);
        if !self.ready() && !self.enabled(target) {
            name = format!("{name} {}", self.guide.ui.preparing);
        }
        let base = |role: Role| Node {
            enabled: self.enabled(target),
            ..self.node(id(target), role, name.clone(), rect)
        };
        match target {
            Target::Choice(row, index) | Target::Theme(row, index) => Node {
                selected: Some(self.chosen_index(row) == Some(index)),
                ..base(Role::RadioButton)
            },
            Target::Switch(row) => Node {
                toggled: Some(self.row_name(row).is_some_and(|name| self.is_on(&name))),
                ..base(Role::CheckBox)
            },
            Target::Slider(row) => Node {
                value: self.row_name(row).and_then(|name| {
                    let setting = self.guide.settings.get(&name)?;
                    Some(setting.number_text(self.number(&name)))
                }),
                ..base(Role::Slider)
            },
            Target::Menu(row) => Node {
                expanded: Some(self.menu.as_ref().is_some_and(|menu| menu.row == row)),
                value: self
                    .chosen_index(row)
                    .map(|index| self.option_label(row, index)),
                ..base(Role::ComboBox)
            },
            Target::Details => Node {
                expanded: Some(self.details_open),
                ..base(Role::Button)
            },
            Target::Dot(page) => Node {
                selected: Some(page == self.page),
                ..base(Role::ListItem)
            },
            _ => base(Role::Button),
        }
    }

    pub(super) fn nodes(&self) -> Vec<Node> {
        let mut nodes = Vec::new();
        // ページの見出しと説明
        let page = self.current_page();
        let layout = self.side_layout();
        let mut text = format!("{} {}", page.title, self.guide.plain(&page.body));
        if page.kind == Some(PageKind::Ready) {
            if let Some(note) = self.input_note() {
                text.push(' ');
                text.push_str(&note);
            }
        }
        for note in self.guide.notes(page) {
            text.push(' ');
            text.push_str(&note);
        }
        for operation in &page.ops {
            let keys: Vec<&str> = operation
                .key
                .split('+')
                .map(|key| self.guide.key_label(key, values::SWITCH_SEPARATE))
                .collect();
            text.push_str(&format!(" {} {}", keys.join("+"), operation.text));
        }
        nodes.push(self.node(NODE_PAGE, Role::Document, text, &layout.title));
        // 見本は，動きを見なくても分かるよう，場面の見出しを順に読む
        let mut captions: Vec<String> = Vec::new();
        for frame in &self.frames {
            let caption = self.guide.plain(&frame.caption);
            if !caption.is_empty() && captions.last() != Some(&caption) {
                captions.push(caption);
            }
        }
        nodes.push(self.node(
            NODE_DEMO,
            Role::Document,
            format!("{} {}", self.guide.ui.demo, captions.join("、")),
            &Rect::new(0.0, 0.0, board::STAGE_WIDTH, board::HEIGHT),
        ));
        nodes.extend(
            self.targets()
                .iter()
                .map(|(target, rect)| self.target_node(*target, rect)),
        );
        if let Some(menu) = &self.menu {
            let count = self
                .row_name(menu.row)
                .and_then(|name| self.guide.settings.get(&name))
                .map_or(0, |setting| setting.options.len());
            for index in 0..count {
                let target = Target::MenuItem(index);
                nodes.push(Node {
                    selected: Some(self.chosen_index(menu.row) == Some(index)),
                    ..self.node(
                        id(target),
                        Role::ListItem,
                        self.target_name(target),
                        &side::menu_row(menu, index),
                    )
                });
            }
        }
        nodes
    }

    pub(super) fn act(&mut self, node: i32, act: Act) {
        let mut targets: Vec<Target> = self.targets().into_iter().map(|(t, _)| t).collect();
        if let Some(menu) = &self.menu {
            let count = self
                .row_name(menu.row)
                .and_then(|name| self.guide.settings.get(&name))
                .map_or(0, |setting| setting.options.len());
            targets.extend((0..count).map(Target::MenuItem));
        }
        let Some(target) = targets.into_iter().find(|target| id(*target) == node) else {
            return;
        };
        match act {
            Act::Focus => {
                self.focus = target;
                self.reveal_focus();
                ffi::invalidate(self.window);
            }
            Act::Collapse if matches!(target, Target::Menu(_)) => {
                self.menu = None;
                ffi::invalidate(self.window);
            }
            _ => self.press(target),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 読み上げの番号は重ならない() {
        let mut ids: Vec<i32> = [
            Target::Finish,
            Target::Back,
            Target::Next,
            Target::AddInput,
            Target::EditPlace,
            Target::Details,
        ]
        .into_iter()
        .map(id)
        .collect();
        for index in 0..76 {
            ids.extend([
                id(Target::Dot(index)),
                id(Target::Choice(index % 12, index % 10)),
                id(Target::Theme(1, index)),
            ]);
        }
        ids.extend([NODE_DEMO, NODE_PAGE]);
        ids.sort_unstable();
        let count = ids.len();
        ids.dedup();
        // Choice は 12 行と 10 個の組で，重なるのは同じ組だけ
        assert!(count - ids.len() < 76);
    }
}
