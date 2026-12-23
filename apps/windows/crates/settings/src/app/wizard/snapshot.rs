#![forbid(unsafe_code)]

//! すべてのページを PNG に書き出す(--setup --render-snapshots <書き出し先>)．動きを減らす設定で見せる 1 コマを，
//! 明るい・暗い・高コントラストの見た目で描く．詳細設定を開いたページも描く．見本の値で開くので，利用者の設定は読まない

use super::super::ffi::d2d;
use super::*;
use std::path::Path;

/// 高コントラストで描くページの数(部品の種類がそろう，基本の設定の章)
const CONTRAST_CHAPTER: usize = 0;

impl Wizard {
    pub(super) fn write_snapshots(&mut self, directory: &Path) {
        if std::fs::create_dir_all(directory).is_err() {
            return;
        }
        self.animations = false;
        // 見本の値(sample.json)は既定から変えてある．画面の画像では，初めて開いた人が見る既定の値を出す
        if let Some(model) = self.model.as_mut().filter(|_| self.offline) {
            let _ = model.restore_defaults();
        }
        let looks = [
            ("light", ForcedTheme::Light),
            ("dark", ForcedTheme::Dark),
            ("contrast", ForcedTheme::Contrast),
        ];
        for (name, look) in looks {
            self.theme = look.theme(ffi::BASE_DPI);
            self.stage.reset();
            self.write_preparing(directory, name);
            for index in 0..self.guide.pages.len() {
                if name == "contrast" && self.guide.chapter_of(index) != CONTRAST_CHAPTER {
                    continue;
                }
                // 初めて開いたときの見た目にする(前に描いたページを「閲覧済み」にしない)
                self.seen.clear();
                self.enter(index);
                let id = format!("{:02}-{}", index + 1, self.guide.pages[index].id);
                self.write_snapshot(&directory.join(format!("{id}-{name}.png")));
                // 場面ごとの 1 コマも書き出す(動きで伝わるかを，並べて見るため)
                if name == "light" {
                    let shown = self.frame;
                    for (at, frame) in self.stills.clone().into_iter().enumerate() {
                        self.frame = frame;
                        self.write_snapshot(&directory.join(format!("scene-{id}-{}.png", at + 1)));
                    }
                    self.frame = shown;
                }
                if !self.guide.pages[index].more.is_empty() && name == "light" {
                    self.details_open = true;
                    self.write_snapshot(&directory.join(format!("{id}-details-{name}.png")));
                }
            }
        }
    }

    /// エンジンの準備が終わるまでの，最初のページと，基本の設定の最後のページ
    fn write_preparing(&mut self, directory: &Path, name: &str) {
        let model = self.model.take();
        let ready = self
            .guide
            .pages
            .iter()
            .position(|page| page.kind == Some(PageKind::Ready));
        for (index, id) in [(Some(0), "preparing"), (ready, "preparing-ready")] {
            if let Some(index) = index {
                self.enter(index);
                self.write_snapshot(&directory.join(format!("{id}-{name}.png")));
            }
        }
        self.model = model;
    }

    fn write_snapshot(&mut self, path: &Path) {
        self.update_overlay();
        self.measure_scroll();
        let now = self.now();
        let _ = d2d::write_png(
            &self.graphics,
            (board::WIDTH, board::HEIGHT),
            1.0,
            self.background(),
            path,
            self.stage.pixels(),
            |canvas| self.paint_window(canvas, now),
        );
    }
}
